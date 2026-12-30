import UserNotifications

/// How many messages a notification has the words of.
let noticeLines = 3
/// Shared by the foreground listener and the notification extension.
func noticeText<M>(_ messages: [M], line: (M) -> (String?, String, asks: Bool)) -> String {
    let shown = messages.suffix(noticeLines).map { message in
        let (name, words, asks) = line(message)
        return name.map { "\($0)\(asks ? " asks" : ""): \(words)" } ?? words
    }
    let more = messages.count - shown.count
    return ((more > 0 ? ["\(more) earlier"] : []) + shown).joined(separator: "\n")
}

/// A question on its own says who asks and where. In a chat with only them, that is their name already.
func askedTitle(_ name: String, in chat: String) -> String { chat == name || chat.isEmpty ? "\(name) asks" : "\(name) asks in \(chat)" }

/// Answering an invitation where it shows.
enum InviteAction { static let category = "invitation", join = "join", ignore = "ignore" }

/// Answering a message where it shows, as in Messages. The app offers this for every notification that has words in it.
enum ReplyAction {
    static let category = "message", id = "reply"
    static var all: Set<UNNotificationCategory> {
        // Only you can speak as you, so a locked phone wants to see your face first.
        let reply = UNTextInputNotificationAction(identifier: id, title: "Reply", options: .authenticationRequired, icon: UNNotificationActionIcon(systemImageName: "arrowshape.turn.up.left"),
                                                  textInputButtonTitle: "Send", textInputPlaceholder: "Reply")
        // Joining opens Hilltop there. Ignoring doesn't.
        let join = UNNotificationAction(identifier: InviteAction.join, title: "Join", options: .foreground), ignore = UNNotificationAction(identifier: InviteAction.ignore, title: "Ignore", options: .authenticationRequired)
        return [UNNotificationCategory(identifier: category, actions: [reply], intentIdentifiers: []), UNNotificationCategory(identifier: InviteAction.category, actions: [join, ignore], intentIdentifiers: [])]
    }
}

extension UNMutableNotificationContent {
    /// Where the messages were, for opening them and for answering.
    func leads(to chat: String, thread: String?, seen: String?, messages: [String]) {
        threadIdentifier = chat
        userInfo["chat"] = chat
        userInfo["messages"] = messages
        if let thread { userInfo["thread"] = thread }
        if let seen { userInfo["seen"] = seen; categoryIdentifier = ReplyAction.category }
    }
    /// Who asks, and for which group. Offline that isn't known, and pressing it leads to the list.
    func asks(_ invitation: PersonalInvitation?) {
        userInfo["invitation"] = invitation?.id ?? ""
        guard let invitation else { body = "New invitation"; return }
        title = invitation.title; body = invitation.line; categoryIdentifier = InviteAction.category
    }
}

extension UNNotificationRequest {
    // Apple gives remote notifications their own identifiers. Local ones use the chat.
    var chat: String { content.userInfo["chat"] as? String ?? identifier }
    var invitation: PersonalInvitation.ID? { content.userInfo["invitation"] as? String }
    /// It has the words of this message. One from an older Hilltop says only which was the last.
    func shows(_ message: String) -> Bool { (content.userInfo["messages"] as? [String] ?? [content.userInfo["seen"] as? String].compactMap { $0 }).contains(message) }
    var passive: Bool { content.interruptionLevel == .passive }

    func belongs(to id: String) -> Bool {
        identifier == id || content.threadIdentifier == id || chat == id
    }

    func presentation(shouldNotify: (String) async -> Bool) async -> UNNotificationPresentationOptions {
        guard !passive, await shouldNotify(chat) else { return [] }
        return content.sound == nil ? [.banner, .list] : [.banner, .list, .sound]
    }
}

/// Only the parts of `push wake` the extension draws. No chat store, views or attachments.
struct PushWakeView: Decodable {
    struct Preview: Decodable {
        struct Line: Decodable {
            struct Sender: Decodable { let name: String }
            struct Card: Decodable { let title: String }
            let from: Sender?
            let id, thread: String?
            let inChat: Bool?
            let text: String
            let summary: String?
            let question, announcement, invitation: Card?
            var gist: String { (question ?? announcement)?.title.printable() ?? invitation.map { "Join \($0.title.isEmpty ? "a chat" : $0.title.printable())" } ?? MessageBlock.gist(text.printable(lines: true), summary: summary?.printable()) }
        }
        let title: String
        let groupTitle: String?
        let thread: String?
        let messages: [Line]
        var seen: String? { messages.last { thread == nil ? $0.inChat != false : $0.thread == thread || $0.id == thread }?.id }
    }
    let found, shouldNotify, alreadyRead: Bool
    let chat, title, groupTitle: String?
    let wake: Preview?
    let unreadTotal: Int
    let offline: Bool?
    /// The push was about these and no chat.
    let invitations: [PersonalInvitation]?

    /// “General” alone could be any of them.
    private static func named(_ title: String, _ group: String?) -> String { [title, group ?? ""].filter { !$0.isEmpty }.joined(separator: ", ") }
    func notification(_ original: UNNotificationContent, delivered: [UNNotificationRequest], sound: NotificationSound)
        -> (content: UNNotificationContent, remove: [String]) {
        let content = original.mutableCopy() as! UNMutableNotificationContent
        content.badge = NSNumber(value: unreadTotal)
        var previous: [UNNotificationRequest] = []
        if found, let chat {
            content.leads(to: chat, thread: wake?.thread, seen: shouldNotify ? wake?.seen : nil, messages: shouldNotify ? wake?.messages.suffix(noticeLines).compactMap(\.id) ?? [] : [])
            previous = delivered.filter { $0.belongs(to: chat) }
        }
        if shouldNotify {
            content.interruptionLevel = .active
            content.sound = previous.contains { !$0.passive } ? nil : sound.sound
            content.title = (wake.map { Self.named($0.title, $0.groupTitle) } ?? title.map { Self.named($0, groupTitle) } ?? original.title).printable()
            // Offline, the original “New message” is all we have.
            if let wake, !wake.messages.isEmpty {
                if wake.messages.count == 1, let one = wake.messages.first, one.question != nil, let name = one.from?.name.printable() {
                    content.title = askedTitle(name, in: content.title); content.body = one.gist
                } else { content.body = noticeText(wake.messages) { ($0.from?.name.printable(), $0.gist, $0.question != nil) } }
            }
            if found, chat == nil { content.asks(invitations?.first?.printable) }
        } else {
            content.interruptionLevel = .passive
            content.sound = nil
            content.userInfo["passive"] = true
        }
        // Fetching a chat also sends what was waiting in it.
        let gone = offline == true ? [] : delivered.filter { $0.content.userInfo["waiting"] as? String == chat && chat != nil }
        return (content, (previous.filter { $0.passive || alreadyRead } + gone).map(\.identifier))
    }
}
