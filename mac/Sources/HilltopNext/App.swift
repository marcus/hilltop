import AppKit
import HilltopMeet
import HilltopUpdating
import SwiftUI

/// Hilltop on the new core. Builds beside the current app until it takes over.
///
/// `--profile DIR` keeps everything, drafts included, in one folder. `--helper PATH` chooses the command
/// when running outside a bundle.
@main
struct HilltopNextApp: App {
    @NSApplicationDelegateAdaptor(Delegate.self) private var delegate
    @StateObject private var updates = UpdateController()
    private let store: ChatStore

    init() {
        func option(_ name: String) -> URL? {
            let args = CommandLine.arguments
            return args.firstIndex(of: name).flatMap { $0 + 1 < args.count ? URL(fileURLWithPath: args[$0 + 1]) : nil }
        }
        let profile = option("--profile"), bundled = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/hilltop")
        let beside = Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("hilltop-next")
        let helper = Bundle.main.bundleURL.pathExtension == "app" ? bundled : option("--helper") ?? beside
        let support = URL.applicationSupportDirectory.appendingPathComponent(Bundle.main.bundleIdentifier ?? "Hilltop Next")
        store = ChatStore(source: CommandSource(executable: helper, profile: profile), file: (profile?.appendingPathComponent("app") ?? support).appendingPathComponent("window.json"))
        delegate.store = store
    }

    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        Window("Hilltop", id: "main") {
            MainWindow(store: store)
                .frame(minWidth: 760, minHeight: 520)
                .background(WindowSetup())
                .modifier(UpdateWindowObserver(updates: updates))
                .ignoresSafeArea()
                .task {
                    updates.prepareForUpdate = { store.saveNow() }
                    updates.pauseSync = { store.stop() }
                    updates.resumeSync = { Task { await store.run() } }
                    delegate.openWindow = { openWindow(id: "main") }
                    if CommandLine.arguments.contains("--check-for-updates"), !delegate.checkedForUpdates { delegate.checkedForUpdates = true; await updates.check() }
                }
                .onOpenURL { url in Task { await store.open(link: url.absoluteString) } }
        }
        .defaultSize(width: 980, height: 680)
        .windowStyle(.hiddenTitleBar)
        .commands { ChatCommands(store: store); UpdateCommands(updates: updates) }
        Window("Hilltop Updates", id: "updates") { UpdateView(updates: updates, tint: .accentColor) }.windowResizability(.contentSize)
    }
}

/// What goes on whether or not the window is open. Closing it leaves Hilltop running, so messages still reach you.
@MainActor final class Delegate: NSObject, NSApplicationDelegate {
    var store: ChatStore?
    var openWindow: () -> Void = {}
    var checkedForUpdates = false
    private var notifications: Notifications?

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let store else { return }
        // Outside a bundle there is no Info.plist to say this is an ordinary app, and no notifications.
        if Bundle.main.bundleURL.pathExtension != "app" { NSApp.setActivationPolicy(.regular) } else {
            notifications = Notifications(store: store) { [weak self] in self?.openWindow() }
            store.notifier = notifications
        }
        for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.willCloseNotification, NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(look), name: name, object: nil)
        }
        badge()
        Task { await store.run() }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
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
        DispatchQueue.main.async { view.window?.isMovableByWindowBackground = true }
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {}
}
