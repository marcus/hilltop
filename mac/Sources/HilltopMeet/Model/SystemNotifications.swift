import UserNotifications

/// The apps share one notification per chat, with one sound until you look.
@MainActor open class SystemNotifications: NSObject, Notifying, UNUserNotificationCenterDelegate {
    private let center = UNUserNotificationCenter.current()
    private weak var store: ChatStore?
    private let options: UNAuthorizationOptions
    private var posting: [Chat.ID: Task<Void, Never>] = [:]

    public init(store: ChatStore, options: UNAuthorizationOptions) {
        self.store = store
        self.options = options
        super.init()
        center.delegate = self
        refresh()
    }

    public func refresh() {
        Task {
            let status = await center.notificationSettings().authorizationStatus
            store?.permission = switch status {
            case .denied: .off
            case .notDetermined: .unasked
            default: .on
            }
        }
    }

    private func authorize() async -> Bool {
        if let permission = store?.permission, permission != .unasked { return permission == .on }
        let allowed = try? await center.requestAuthorization(options: options)
        refresh()
        return allowed == true
    }

    public func ask() { Task { _ = await authorize() } }

    public func show(_ notice: Notice) {
        let id = notice.chat
        posting[id]?.cancel()
        posting[id] = Task {
            defer { if !Task.isCancelled { posting[id] = nil } }
            guard await authorize() else { return }
            let waiting = await center.deliveredNotifications().contains { $0.request.identifier == id }
            // Permission and delivery checks take time. A read on either device cancels this task.
            guard !Task.isCancelled, let store, store.shouldNotify(id) else { return }
            let content = UNMutableNotificationContent()
            content.title = notice.title
            content.body = notice.text
            content.threadIdentifier = id
            if let thread = notice.thread { content.userInfo = ["thread": thread] }
            if !waiting { content.sound = store.keep.notificationSound.sound }
            try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
            // If the read crossed add(), remove the late delivery without clearing a newer message.
            if Task.isCancelled, !store.shouldNotify(id) { center.removeDeliveredNotifications(withIdentifiers: [id]) }
        }
    }

    public func clear(_ chat: Chat.ID) {
        posting.removeValue(forKey: chat)?.cancel()
        center.removeDeliveredNotifications(withIdentifiers: [chat])
    }

    nonisolated public func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        let request = notification.request
        guard await store?.shouldNotify(request.identifier) == true else { return [] }
        return request.content.sound == nil ? [.banner, .list] : [.banner, .list, .sound]
    }

    nonisolated public func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        let request = response.notification.request
        await open(request.identifier, thread: request.content.userInfo["thread"] as? String)
    }

    open func open(_ chat: Chat.ID, thread: Message.ID?) {
        store?.open(notified: chat, thread: thread)
    }
}
