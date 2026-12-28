import UIKit
import UserNotifications

@MainActor final class PhoneNotifications: SystemNotifications {
    init(store: ChatStore) {
        super.init(store: store, options: [.alert, .sound, .badge])
    }

    func badge(_ count: Int) {
        Task { try? await UNUserNotificationCenter.current().setBadgeCount(count) }
    }

    /// iOS opens the app without showing it, and gives it about half a minute.
    override func answer(_ answer: Answer) async {
        guard let store else { return }
        var over = false
        let time = BackgroundTime { over = true; hilltop_give_up() }
        defer { time.end() }
        await Away.$works.withValue(true) {
            var settled = await store.send(answer)
            if !over, let chats = try? await store.source.chats() {
                if chats.contains(where: { $0.id == answer.chat && !$0.isUnread }) { await Self.removeDelivered(in: [answer.chat]) }
                badge(chats.filter(\.isActive).reduce(0) { $0 + max($1.unread, $1.markedUnread == true ? 1 : 0) })
            }
            // The phone may only just be finding its connection. If it isn't quick, you hear that it waits, and it goes on trying.
            // Sending it takes that away again. On screen it goes by itself, as soon as it can.
            for (n, pause) in [2, 4, 6].enumerated() where !settled && !over {
                // iOS stretches a wait in the background unless it's told not to.
                try? await Task.sleep(for: .seconds(pause), tolerance: .milliseconds(100))
                if !over { settled = await store.send(answer) }
                if n == 0, !settled, UIApplication.shared.applicationState == .background { notSent(answer, why: nil) }
            }
            // Your other devices can let go of what you answered. Nothing depends on it.
            if settled, !over { _ = try? await (store.source as? CommandSource)?.runner.run(["--json", "push", "read-marks", "--publish"], input: nil) }
        }
    }

    override func ignore(_ id: PersonalInvitation.ID) async {
        let time = BackgroundTime { hilltop_give_up() }
        defer { time.end() }
        await Away.$works.withValue(true) { await super.ignore(id) }
    }

    func removePassive() {
        Task {
            let center = UNUserNotificationCenter.current()
            let ids = await center.deliveredNotifications().filter { $0.request.passive }.map(\.request.identifier)
            if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
        }
    }

    static func removeDelivered(deleted messages: Set<String>, in chat: String) async {
        guard !messages.isEmpty else { return }
        let center = UNUserNotificationCenter.current()
        let ids = await center.deliveredNotifications().map(\.request)
            .filter { $0.belongs(to: chat) && messages.contains(where: $0.shows) }
            .map(\.identifier)
        if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
    }
}

struct BackgroundWakeView: Decodable {
    let found, alreadyRead, deviceRemoved: Bool
    let chat: String?
    let unreadTotal: Int
    let offline: Bool?
    let deleted: [String]?
}

@MainActor final class PushDelegate: NSObject, UIApplicationDelegate {
    private lazy var runner = LinkedRunner(profileFolder: Place.folder.appendingPathComponent("profile"))
    private var token: String?
    private var enabled = false
    private var registration: Task<Void, Never>?

    func update(_ permission: NoticePermission) {
        switch permission {
        case .on:
            let wasEnabled = enabled
            enabled = true
            UIApplication.shared.registerForRemoteNotifications()
            if !wasEnabled, let token { register(token) }
        case .off:
            enabled = false
            send(["push", "unregister"])
        case .unasked: break
        }
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let hex = deviceToken.map { String(format: "%02x", $0) }.joined()
        token = hex
        if enabled { register(hex) }
    }

    private func register(_ token: String) {
        #if DEBUG
        let environment = "sandbox"
        #else
        let environment = "production"
        #endif
        send(["push", "register", "--token", token, "--env", environment])
    }

    // Let an earlier registration finish before changing or taking it back.
    private func send(_ arguments: [String]) {
        registration = Task { [registration, runner] in
            await registration?.value
            _ = try? await runner.run(["--json"] + arguments, input: nil)
        }
    }

    func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any]) async -> UIBackgroundFetchResult {
        let sync = userInfo["sync"] as? String
        guard sync == "read" || sync == "chat" else { return .noData }
        let time = BackgroundTime { hilltop_give_up() }
        defer { time.end() }
        do {
            if sync == "read" {
                let view = try await runner.readMarks()
                await SystemNotifications.removeDelivered(in: view.cleared)
                try await UNUserNotificationCenter.current().setBadgeCount(view.unreadTotal)
                return view.chatsRead.isEmpty ? .noData : .newData
            }
            guard let tag = userInfo["t"] as? String else { return .noData }
            let view = try await runner.backgroundWake(tag: tag)
            if view.offline == true { return .failed }
            guard view.found, !view.deviceRemoved, let chat = view.chat else { return .noData }
            if view.alreadyRead {
                await SystemNotifications.removeDelivered(in: [chat])
            } else if let deleted = view.deleted {
                await PhoneNotifications.removeDelivered(deleted: Set(deleted), in: chat)
            }
            try await UNUserNotificationCenter.current().setBadgeCount(view.unreadTotal)
            return .newData
        } catch {
            return .failed
        }
    }
}
