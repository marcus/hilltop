import UserNotifications

@MainActor final class PhoneNotifications: SystemNotifications {
    init(store: ChatStore) {
        super.init(store: store, options: [.alert, .sound, .badge])
    }

    func badge(_ count: Int) {
        Task { try? await UNUserNotificationCenter.current().setBadgeCount(count) }
    }
}
