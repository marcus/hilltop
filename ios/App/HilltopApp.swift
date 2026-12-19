import SwiftUI

@main
struct HilltopApp: App {
    @State private var store: ChatStore
    @Environment(\.scenePhase) private var phase

    init() {
        #if DEBUG
        if let scene = ProcessInfo.processInfo.environment["HILLTOP_SCENE"], !scene.isEmpty { _store = State(initialValue: Scenes.store(scene)); return }
        #endif
        let folder = Place.folder
        let store = ChatStore(source: CommandSource(runner: LinkedRunner(profileFolder: folder.appendingPathComponent("profile"))), file: folder.appendingPathComponent("app/window.json"))
        store.restsOnList = true
        _store = State(initialValue: store)
    }

    var body: some Scene {
        WindowGroup {
            PhoneRoot(store: store)
                .modifier(Themed())
                .onOpenURL { url in Task { await store.open(link: url.absoluteString) } }
                .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                    if let url = activity.webpageURL { Task { await store.open(link: url.absoluteString) } }
                }
        }
        .onChange(of: phase, initial: true) { _, now in
            store.isWatching = now == .active
            switch now {
            case .active: Awake.begin(store)
            case .background: Awake.end(store)
            default: break
            }
        }
    }
}

/// Where everything is kept. The app and its notification extension share it.
enum Place {
    static let group = "group.com.opentangle.Hilltop"
    static let folder: URL = {
        let shared = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) ?? .applicationSupportDirectory
        var folder = shared.appendingPathComponent("Hilltop", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // The keys to your chats stay on this iPhone. A copy in iCloud could be read by others than you.
        var kept = URLResourceValues(); kept.isExcludedFromBackup = true
        try? folder.setResourceValues(kept)
        return folder
    }()
}

/// Listens while Hilltop is on screen. iOS suspends it soon after it leaves.
@MainActor enum Awake {
    private static var listening = false

    static func begin(_ store: ChatStore) {
        Door.shared.reopen()
        guard !listening else { return }
        listening = true
        Task {
            #if DEBUG
            // A build from source has no server. `sim.sh run` passes the one to use.
            if let server = ProcessInfo.processInfo.environment["HILLTOP_USE_SERVER"], !server.isEmpty {
                _ = try? await LinkedRunner(profileFolder: Place.folder.appendingPathComponent("profile")).run(["server", "use", server], input: nil)
            }
            #endif
            await store.run()
        }
    }

    /// Words still typed are saved, and the profile is let go of, before iOS stops the app.
    static func end(_ store: ChatStore) {
        guard listening else { return }
        listening = false
        // Out of time: what is still being sent stays in the profile and goes when you return.
        let time = BackgroundTime { hilltop_give_up() }
        store.stop()
        Task { await Door.shared.close(); time.end() }
    }
}

/// A little longer to finish something after the app leaves the screen.
@MainActor final class BackgroundTime {
    private var id = UIBackgroundTaskIdentifier.invalid
    init(outOfTime: @escaping @MainActor () -> Void) {
        id = UIApplication.shared.beginBackgroundTask {
            MainActor.assumeIsolated {
                outOfTime()
                // It normally ends by itself right after. iOS won't wait longer than this.
                Task { try? await Task.sleep(for: .seconds(2)); self.end() }
            }
        }
    }
    func end() { if id != .invalid { UIApplication.shared.endBackgroundTask(id); id = .invalid } }
}
