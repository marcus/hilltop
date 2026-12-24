import AppKit
import HilltopMeet
import HilltopUpdating
import QuartzCore
import SwiftUI

/// Hilltop for Mac.
///
/// `--profile DIR` keeps everything, drafts included, in one folder. `--helper PATH` chooses the command
/// when running outside a bundle. `--clipboard NAME` copies and pastes messages there, and leaves yours alone.
@main
struct HilltopApp: App {
    @NSApplicationDelegateAdaptor(Delegate.self) private var delegate
    private let store: ChatStore

    init() {
        func option(_ name: String) -> URL? {
            let args = CommandLine.arguments
            return args.firstIndex(of: name).flatMap { $0 + 1 < args.count ? URL(fileURLWithPath: args[$0 + 1]) : nil }
        }
        let profile = option("--profile"), bundled = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/hilltop")
        let beside = Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("hilltop")
        let helper = Bundle.main.bundleURL.pathExtension == "app" ? bundled : option("--helper") ?? beside
        if let name = option("--clipboard")?.lastPathComponent { Clipboard.board = NSPasteboard(name: .init(name)) }
        let support = URL.applicationSupportDirectory.appendingPathComponent(Bundle.main.bundleIdentifier ?? "Hilltop")
        store = ChatStore(source: CommandSource(executable: helper, profile: profile), file: (profile?.appendingPathComponent("app") ?? support).appendingPathComponent("window.json"))
        store.savesPasswordsToKeychain = true
        delegate.store = store
    }

    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        Window("Hilltop", id: "main") {
            MainWindow(store: store)
                .frame(minWidth: 760, minHeight: 520)
                .background(WindowSetup())
                .ignoresSafeArea()
                .task { delegate.openWindow = { openWindow(id: "main") } }
                .onOpenURL { url in
                    Task {
                        if let pairURL = PairingLink.extract(from: url.absoluteString) {
                            await store.openPairingLink(pairURL)
                        } else {
                            await store.open(link: url.absoluteString)
                        }
                    }
                }
        }
        .defaultSize(width: 980, height: 680)
        .windowStyle(.hiddenTitleBar)
        .commands { FormatCommands(store: store); ChatCommands(store: store); UpdateCommands(store: store) }
        Settings { SettingsView(store: store, version: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) }
    }
}

/// What goes on whether or not the window is open. Closing it leaves Hilltop running, so messages still reach you.
@MainActor final class Delegate: NSObject, NSApplicationDelegate {
    var store: ChatStore?
    var openWindow: () -> Void = {}
    private var notifications: Notifications?, updater: Updater?
    private var dressed = false

    /// Before any window, so none opens in the wrong colors first.
    func applicationWillFinishLaunching(_ notification: Notification) { dress() }
    private func dress() {
        guard let store else { return }
        let appearance = withObservationTracking { store.keep.appearance } onChange: { [weak self] in Task { @MainActor in self?.dress() } }
        let next: NSAppearance? = switch appearance {
        case .auto: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
        let animate = dressed && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        dressed = true
        let transition = animate && {
            let wasDark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let willBeDark: Bool = switch appearance {
            case .light: false
            case .dark: true
            case .auto: UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
            }
            return wasDark != willBeDark
        }()
        let windows = transition ? NSApp.windows.filter(\.isVisible) : []
        for window in windows {
            guard let host = window.contentView?.superview ?? window.contentView else { continue }
            host.wantsLayer = true
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.28
            fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            host.layer?.add(fade, forKey: "appearance")
        }
        NSApp.appearance = next
        for window in windows {
            window.layoutIfNeeded()
            window.displayIfNeeded()
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let store else { return }
        // Outside a bundle there is no Info.plist to say this is an ordinary app, and no notifications.
        if Bundle.main.bundleURL.pathExtension != "app" { NSApp.setActivationPolicy(.regular) } else {
            notifications = Notifications(store: store) { [weak self] in self?.openWindow() }
            store.notifier = notifications
            updater = Updater(store: store)
            store.updater = updater
            updater?.start()
            if CommandLine.arguments.contains("--check-for-updates") { updater?.check() }
        }
        for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.willCloseNotification, NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(look), name: name, object: nil)
        }
        Clipboard.watchCopies()
        // ⌘+ is on the = key, and works without Shift.
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command, event.charactersIgnoringModifiers == "=" else { return event }
            if !store.stepText(1) { NSSound.beep() }
            return nil
        }
        badge()
        Task { await store.run() }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    /// The Dock, or opening Hilltop again, brings back a closed window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        // Settings may be the only window left.
        if !NSApp.windows.contains(where: { $0.title == "Hilltop" && ($0.isVisible || $0.isMiniaturized) }) { openWindow(); return false }
        return true
    }
    func applicationWillTerminate(_ notification: Notification) { store?.stop() }

    /// Messages count as read only while the app is in front and its window can be seen.
    @objc private func look() {
        notifications?.refresh()
        // A closing window is still there until this returns.
        DispatchQueue.main.async { [store] in
            let seen = NSApp.windows.contains { $0.title == "Hilltop" && $0.isVisible && !$0.isMiniaturized && $0.occlusionState.contains(.visible) }
            store?.isWatching = NSApp.isActive && seen
        }
    }

    private func badge() {
        guard let store else { return }
        let n = withObservationTracking { store.unreadTotal } onChange: { [weak self] in Task { @MainActor in self?.badge() } }
        NSApp.dockTile.badgeLabel = n > 0 ? "\(n)" : nil
    }
}

/// With no title bar, the space around the content moves the window.
private struct WindowSetup: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            window.isMovableByWindowBackground = true
            // AppKit places the traffic lights at the center of the unified toolbar.
            // The chat and sidebar draw their own controls on the same row.
            let toolbar = NSToolbar()
            toolbar.showsBaselineSeparator = false
            window.toolbarStyle = .unified
            window.toolbar = toolbar
            window.titlebarAppearsTransparent = true
            context.coordinator.watch(window)
        }
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {}
    func makeCoordinator() -> FullScreen { FullScreen() }

    /// In full screen AppKit moves the toolbar into a window of its own, which lies on the row
    /// where the chat and sidebar draw their controls and takes their clicks. There are no
    /// traffic lights to place there, so the window gives its toolbar up on the way in and
    /// gets it back once it is out. Hiding the toolbar is not enough: on the way in AppKit
    /// shows it again.
    @MainActor final class FullScreen {
        private var watching: [NSObjectProtocol] = []
        private var kept: NSToolbar?
        func watch(_ window: NSWindow) {
            let center = NotificationCenter.default
            watching = [
                center.addObserver(forName: NSWindow.willEnterFullScreenNotification, object: window, queue: .main) { [weak self, weak window] _ in
                    MainActor.assumeIsolated { self?.take(from: window) }
                },
                center.addObserver(forName: NSWindow.didExitFullScreenNotification, object: window, queue: .main) { [weak self, weak window] _ in
                    MainActor.assumeIsolated { self?.giveBack(to: window) }
                },
            ]
            if window.styleMask.contains(.fullScreen) { take(from: window) }
        }
        private func take(from window: NSWindow?) {
            guard let window, let toolbar = window.toolbar else { return }
            kept = toolbar
            window.toolbar = nil
        }
        private func giveBack(to window: NSWindow?) {
            guard let window, let toolbar = kept else { return }
            window.toolbar = toolbar
            kept = nil
        }
        deinit { watching.forEach(NotificationCenter.default.removeObserver) }
    }
}
