import UserNotifications

/// The apps share one notification per chat, with one sound until you look.
@MainActor open class SystemNotifications: NSObject, Notifying, UNUserNotificationCenterDelegate {
    private let center = UNUserNotificationCenter.current()
    private weak var store: ChatStore?
    var permissionUpdated: ((NoticePermission) -> Void)?
    private let options: UNAuthorizationOptions
    private var clearing: Set<Chat.ID> = []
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
            let permission: NoticePermission = switch status {
            case .denied: .off
            case .notDetermined: .unasked
            default: .on
            }
            store?.permission = permission
            permissionUpdated?(permission)
        }
    }

    private func authorize() async -> Bool {
        let allowed = (try? await center.requestAuthorization(options: options)) == true
        if store?.permission != (allowed ? .on : .off) { refresh() }
        return allowed
    }

    public func ask() { Task { _ = await authorize() } }

    public func show(_ notice: Notice) {
        let id = notice.chat
        posting[id]?.cancel()
        posting[id] = Task {
            defer { if !Task.isCancelled { posting[id] = nil } }
            guard await authorize() else { return }
            let waiting = await center.deliveredNotifications().contains { !$0.request.passive && $0.request.belongs(to: id) }
            // Permission and delivery checks take time. A read on either device cancels this task.
            guard !Task.isCancelled, let store, store.shouldNotify(id) else { return }
            let content = UNMutableNotificationContent()
            content.title = notice.title
            content.body = notice.text
            content.threadIdentifier = id
            content.userInfo["chat"] = id
            if let thread = notice.thread { content.userInfo["thread"] = thread }
            if !waiting { content.sound = store.keep.notificationSound.sound }
            try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
            // If the read crossed add(), remove the late delivery without clearing a newer message.
            if Task.isCancelled, !store.shouldNotify(id) { center.removeDeliveredNotifications(withIdentifiers: [id]) }
        }
    }

    public func clear(_ chat: Chat.ID) {
        posting.removeValue(forKey: chat)?.cancel()
        // A reload may clear many chats. Ask the system for the list just once.
        let first = clearing.isEmpty
        clearing.insert(chat)
        guard first else { return }
        Task {
            let chats = clearing
            clearing.removeAll()
            await Self.removeDelivered(in: chats)
        }
    }

    static func removeDelivered(in chats: Set<String>) async {
        guard !chats.isEmpty else { return }
        let center = UNUserNotificationCenter.current()
        let before = Date()
        center.removeDeliveredNotifications(withIdentifiers: Array(chats))
        let delivered = await center.deliveredNotifications()
        let ids = delivered.filter { item in
            item.date <= before && chats.contains { item.request.belongs(to: $0) }
        }.map(\.request.identifier)
        if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
    }

    // Use completion-handler delegates and finish on the main actor. A nonisolated async
    // delegate runs Swift's synthesized completion handler on a background thread, which
    // trips UIKit's main-thread assertion when tapping a notification on iOS.
    nonisolated public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping @Sendable (UNNotificationPresentationOptions) -> Void
    ) {
        let request = notification.request
        let chat = request.chat
        let isPush = request.trigger is UNPushNotificationTrigger
        let hasChat = request.content.userInfo["chat"] is String
        let passive = request.passive
        let hasSound = request.content.sound != nil
        Task { @MainActor in
            let show: Bool = if passive {
                false
            } else if isPush {
                // The extension may have claimed the wake before the listener refreshed the chat.
                hasChat && self.store?.isLooking(at: chat) == false
            } else {
                self.store?.shouldNotify(chat) == true
            }
            let options: UNNotificationPresentationOptions = show ? (hasSound ? [.banner, .list, .sound] : [.banner, .list]) : []
            completionHandler(options)
        }
    }

    nonisolated public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping @Sendable () -> Void
    ) {
        let isDefault = response.actionIdentifier == UNNotificationDefaultActionIdentifier
        let request = response.notification.request
        let chat = request.chat
        let thread = request.content.userInfo["thread"] as? String
        Task { @MainActor in
            if isDefault {
                self.open(chat, thread: thread)
            }
            completionHandler()
        }
    }

    open func open(_ chat: Chat.ID, thread: Message.ID?) {
        store?.open(notified: chat, thread: thread)
    }
}

struct ReadMarksView: Decodable {
    struct Reading: Decodable { let chat: String, unread: Int }
    let chatsRead: [Reading]
    let unreadTotal: Int
    var cleared: Set<String> { Set(chatsRead.filter { $0.unread == 0 }.map(\.chat)) }
}
