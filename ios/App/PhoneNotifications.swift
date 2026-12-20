import UIKit
import UserNotifications

@MainActor final class PhoneNotifications: SystemNotifications {
    init(store: ChatStore) {
        super.init(store: store, options: [.alert, .sound, .badge])
    }

    func badge(_ count: Int) {
        Task { try? await UNUserNotificationCenter.current().setBadgeCount(count) }
    }

    func removePassive() {
        Task {
            let center = UNUserNotificationCenter.current()
            let ids = await center.deliveredNotifications().filter { $0.request.passive }.map(\.request.identifier)
            if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
        }
    }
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
        guard userInfo["sync"] as? String == "read" else { return .noData }
        let time = BackgroundTime { hilltop_give_up() }
        defer { time.end() }
        do {
            let view = try await runner.readMarks()
            await SystemNotifications.removeDelivered(in: view.cleared)
            try await UNUserNotificationCenter.current().setBadgeCount(view.unreadTotal)
            return view.chatsRead.isEmpty ? .noData : .newData
        } catch {
            return .failed
        }
    }
}
