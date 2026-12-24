import SwiftUI

@main
struct HilltopApp: App {
    @UIApplicationDelegateAdaptor(PushDelegate.self) private var push
    @State private var store: ChatStore
    private let notifications: PhoneNotifications?
    @Environment(\.scenePhase) private var phase

    init() {
        #if DEBUG
        if let scene = ProcessInfo.processInfo.environment["HILLTOP_SCENE"], !scene.isEmpty {
            let store = Scenes.store(scene)
            store.permission = .unasked
            notifications = nil
            _store = State(initialValue: store)
            return
        }
        #endif
        let folder = Place.folder
        let store = ChatStore(source: CommandSource(runner: LinkedRunner(profileFolder: folder.appendingPathComponent("profile"))), file: folder.appendingPathComponent("app/window.json"))
        notifications = PhoneNotifications(store: store)
        store.notifier = notifications
        store.restsOnList = true
        store.savesPasswordsToKeychain = true
        _store = State(initialValue: store)
    }

    var body: some Scene {
        WindowGroup {
            PhoneRoot(store: store)
                .modifier(Themed())
                .onOpenURL { url in
                    Task {
                        if let pairURL = PairingLink.extract(from: url.absoluteString) {
                            await store.openPairingLink(pairURL)
                        } else {
                            await store.open(link: url.absoluteString)
                        }
                    }
                }
                .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                    guard let url = activity.webpageURL else { return }
                    Task {
                        if let pairURL = PairingLink.extract(from: url.absoluteString) {
                            await store.openPairingLink(pairURL)
                        } else {
                            await store.open(link: url.absoluteString)
                        }
                    }
                }
        }
        // With a keyboard, on an iPad.
        .commands {
            CommandGroup(after: .pasteboard) { Button("Search") { store.beginSearch() }.keyboardShortcut("f") }
            CommandMenu("Chat") { Button("Go To…") { store.beginSearch() }.keyboardShortcut("k") }
        }
        // A background launch to sync read marks has no chat list yet.
        .onChange(of: store.phase == .ready && store.permission == .on ? store.unreadTotal : nil) { _, count in
            if let count { notifications?.badge(count) }
        }
        // A new shared chat, including someone joining a chat you started. Skip the initial list.
        .onChange(of: sharedChats) { before, after in
            if let before, let after, !after.isSubset(of: before) { notifications?.ask() }
        }
        .onChange(of: phase, initial: true) { _, now in
            if now == .active {
                Awake.begin(store)
                notifications?.permissionUpdated = push.update
                notifications?.refresh()
                notifications?.removePassive()
            } else {
                notifications?.permissionUpdated = nil
            }
            store.isWatching = now == .active
            if now == .background { Awake.end(store) }
        }
    }

    private var sharedChats: Set<Chat.ID>? {
        guard store.phase == .ready else { return nil }
        return Set(store.chats.filter { $0.isActive && !$0.isJustYou }.map(\.id))
    }
}

/// Where everything is kept. The app and its notification extension share it.
enum Place {
    static let folder: URL = {
        let shared = sharedContainer ?? .applicationSupportDirectory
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
    /// Off screen, with files still on their way.
    private static var leaving: Task<Void, Never>?
    private static var outOfTime = false

    static func begin(_ store: ChatStore) {
        Door.shared.reopen()
        // Back before they had all gone. It never stopped listening, unless iOS called time just now.
        if let leaving {
            leaving.cancel(); self.leaving = nil; listening = !outOfTime
            if listening { store.returned() }
        }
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
    /// Your files keep going for as long as iOS allows. What hasn't gone by then goes on from there when you return.
    static func end(_ store: ChatStore) {
        guard listening else { return }
        listening = false
        outOfTime = false
        let time = BackgroundTime { outOfTime = true; store.stop(); Door.shared.giveUp() }
        store.saveNow()
        leaving = Task {
            while !outOfTime, !Task.isCancelled, store.isSending { try? await Task.sleep(for: .milliseconds(250)) }
            guard !Task.isCancelled else { return time.end() }
            leaving = nil
            store.stop()
            await Door.shared.close(); time.end()
        }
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
        // iOS gives none when there is none left.
        if id == .invalid { outOfTime() }
    }
    func end() { if id != .invalid { UIApplication.shared.endBackgroundTask(id); id = .invalid } }
}
