import AppKit
import HilltopMeet
import UserNotifications

/// Shows notices as ordinary Mac notifications. Each chat has one at a time, named after the chat.
@MainActor final class Notifications: NSObject, Notifying, UNUserNotificationCenterDelegate {
    private let center = UNUserNotificationCenter.current(), store: ChatStore, openWindow: () -> Void

    init(store: ChatStore, openWindow: @escaping () -> Void) {
        self.store = store; self.openWindow = openWindow
        super.init()
        center.delegate = self
        refresh()
    }

    /// Someone may have changed their mind in System Settings.
    func refresh() {
        Task {
            store.permission = switch await center.notificationSettings().authorizationStatus {
            case .denied: .off
            case .notDetermined: .unasked
            default: .on
            }
        }
    }

    func ask() {
        Task { _ = try? await center.requestAuthorization(options: [.alert, .sound]); refresh() }
    }

    func show(_ notice: Notice) {
        Task {
            // Someone who has only read so far has not been asked yet. Their first message from a friend is a good reason.
            guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return refresh() }
            let content = UNMutableNotificationContent()
            content.title = notice.title; content.body = notice.text; content.threadIdentifier = notice.chat
            if let thread = notice.thread { content.userInfo = ["thread": thread] }
            // One sound until you look. A talkative chat replaces its notification without another.
            let waiting = await center.deliveredNotifications().contains { $0.request.identifier == notice.chat }
            if !waiting { content.sound = .default }
            // Answering the permission question takes a moment, and the chat may be open by now.
            if store.isLooking(at: notice.chat) { return }
            try? await center.add(UNNotificationRequest(identifier: notice.chat, content: content, trigger: nil))
        }
    }

    func clear(_ chat: Chat.ID) { center.removeDeliveredNotifications(withIdentifiers: [chat]) }

    /// Hilltop may be in front with another chat open. The chat on screen never gets this far.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        await store.isLooking(at: notification.request.identifier) ? [] : [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        let request = response.notification.request
        await open(request.identifier, thread: request.content.userInfo["thread"] as? String)
    }
    private func open(_ chat: Chat.ID, thread: Message.ID?) async {
        // A click can start the app, before the chats are loaded.
        for _ in 0..<100 where store.phase == .loading { try? await Task.sleep(for: .milliseconds(50)) }
        store.open(notified: chat, thread: thread)
        openWindow()
        NSApp.activate()
    }
}
