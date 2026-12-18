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

    /// Messages count as read only while the app is in front and its window can be seen.
    private func look() {
        let seen = NSApp.windows.contains { $0.title == "Hilltop" && !$0.isMiniaturized && $0.occlusionState.contains(.visible) }
        store.isWatching = NSApp.isActive && seen
    }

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
                    if CommandLine.arguments.contains("--check-for-updates") { await updates.check() }
                    await store.run()
                }
                .onOpenURL { url in Task { await store.open(link: url.absoluteString) } }
                .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification)) { _ in look() }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in look() }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in look() }
                .onChange(of: store.unreadTotal, initial: true) { _, n in NSApp.dockTile.badgeLabel = n > 0 ? "\(n)" : nil }
        }
        .defaultSize(width: 980, height: 680)
        .windowStyle(.hiddenTitleBar)
        .commands { ChatCommands(store: store); UpdateCommands(updates: updates) }
        Window("Hilltop Updates", id: "updates") { UpdateView(updates: updates, tint: .accentColor) }.windowResizability(.contentSize)
    }
}

final class Delegate: NSObject, NSApplicationDelegate {
    @MainActor var store: ChatStore?
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Outside a bundle there is no Info.plist to say this is an ordinary app.
        if Bundle.main.bundleURL.pathExtension != "app" { NSApp.setActivationPolicy(.regular) }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) { MainActor.assumeIsolated { store?.stop() } }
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
