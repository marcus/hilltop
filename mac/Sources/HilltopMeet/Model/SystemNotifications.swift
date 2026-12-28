import UserNotifications

/// The apps share one notification per chat, with one sound until you look.
@MainActor open class SystemNotifications: NSObject, Notifying, UNUserNotificationCenterDelegate {
    private let center = UNUserNotificationCenter.current()
    weak var store: ChatStore?
    var permissionUpdated: ((NoticePermission) -> Void)?
    private let options: UNAuthorizationOptions
    private var clearing: Set<Chat.ID> = []
    private var posting: [Chat.ID: Task<Void, Never>] = [:]

    public init(store: ChatStore, options: UNAuthorizationOptions) {
        self.store = store
        self.options = options
        super.init()
        center.delegate = self
        center.setNotificationCategories(ReplyAction.all)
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
            content.leads(to: id, thread: notice.thread, seen: notice.seen, messages: notice.messages)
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

    public func deleted(_ message: Message.ID, in chat: Chat.ID) {
        let last = posting[chat]
        Task {
            // One on its way has the words too.
            await last?.value
            let ids = await center.deliveredNotifications().map(\.request).filter { $0.belongs(to: chat) && $0.shows(message) }.map(\.identifier)
            if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
        }
    }

    // MARK: Invitations

    public func show(_ invitation: PersonalInvitation) {
        Task {
            // A phone may have heard of it while Hilltop was closed.
            guard await authorize(), await !center.deliveredNotifications().contains(where: { $0.request.invitation == invitation.id }),
                  let store, store.invitations.contains(where: { $0.id == invitation.id }) else { return }
            let content = UNMutableNotificationContent()
            content.asks(invitation)
            content.sound = store.keep.notificationSound.sound
            try? await center.add(UNNotificationRequest(identifier: "invitation " + invitation.id, content: content, trigger: nil))
            // Answered on another device in the meantime.
            if !store.invitations.contains(where: { $0.id == invitation.id }) { clear(invitation: invitation.id) }
        }
    }
    public func clear(invitation id: PersonalInvitation.ID) {
        Task {
            let ids = await center.deliveredNotifications().map(\.request).filter { $0.invitation == id }.map(\.identifier)
            if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
        }
    }
    /// Without opening Hilltop.
    func ignore(_ id: PersonalInvitation.ID) async { await store?.ignore(id) }
    /// Brings Hilltop up. A phone does it by itself.
    open func comeForward() {}
    /// Pressing it leads to the list, where the invitation is.
    private func answer(invitation id: PersonalInvitation.ID, with action: String) async {
        switch action {
        case InviteAction.ignore: await ignore(id)
        case InviteAction.join: comeForward(); await store?.accept(id)
        case UNNotificationDefaultActionIdentifier: store?.showInvitations(); comeForward()
        default: break
        }
    }

    /// Sends what you wrote in a notification.
    func answer(_ answer: Answer) async { await store?.send(answer) }

    public func sent(_ message: Message.ID) { Self.takeBack(notSent: message) }
    public func notSent(_ answer: Answer, why: String?) { Self.post(notSent: answer, why: why, sound: store?.keep.notificationSound ?? .system) }

    static func takeBack(notSent id: Message.ID) { UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["answer " + id]) }

    /// Also from the share sheet, which is gone by then.
    static func post(notSent answer: Answer, why: String?, sound: NotificationSound) {
        let content = UNMutableNotificationContent(), words = MessageBlock.gist(answer.text, summary: nil)
        content.title = answer.title
        content.body = (why == nil ? "Not sent yet" : "Not sent") + ": “\(words.count > 120 ? words.prefix(120) + "…" : words)”\n" + (why ?? "Open Hilltop to send it.")
        // Not part of what was said in the chat, so reading that doesn't take this away.
        content.userInfo["answer"] = answer.chat
        if why == nil { content.userInfo["waiting"] = answer.chat }
        if let thread = answer.thread { content.userInfo["thread"] = thread }
        content.sound = sound.sound
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "answer " + answer.id, content: content, trigger: nil))
    }

    public func looked(at chat: Chat.ID) {
        Task {
            let ids = await center.deliveredNotifications().map(\.request).filter { $0.content.userInfo["answer"] as? String == chat }.map(\.identifier)
            if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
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
        let answered = request.content.userInfo["answer"] as? String
        let invited = request.invitation != nil
        Task { @MainActor in
            let show: Bool = if passive {
                false
            } else if invited {
                // The listener tells of it too while Hilltop is open.
                !isPush && self.store?.seesInvitations == false
            } else if let answered {
                self.store?.isLooking(at: answered) == false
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
        let chat = request.content.userInfo["answer"] as? String ?? request.chat
        let thread = request.content.userInfo["thread"] as? String
        let written = response.actionIdentifier == ReplyAction.id ? (response as? UNTextInputNotificationResponse)?.userText : nil
        let answer = written.map { Answer(chat: chat, thread: thread, seen: request.content.userInfo["seen"] as? String, title: request.content.title, text: $0) }
        let invitation = request.invitation, action = response.actionIdentifier
        Task { @MainActor in
            if let invitation {
                await self.answer(invitation: invitation, with: action)
            } else if isDefault {
                self.open(chat, thread: thread)
            } else if let answer {
                await self.answer(answer)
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
