import UserNotifications

/// Shared by the foreground listener and the notification extension.
func noticeText<M>(_ messages: [M], line: (M) -> (String?, String)) -> String {
    let shown = messages.suffix(3).map { message in
        let (name, words) = line(message)
        return name.map { "\($0): \(words)" } ?? words
    }
    let more = messages.count - shown.count
    return ((more > 0 ? ["\(more) earlier"] : []) + shown).joined(separator: "\n")
}

/// Answering a message where it shows, as in Messages. The app offers this for every notification that has words in it.
enum ReplyAction {
    static let category = "message", id = "reply"
    static var all: Set<UNNotificationCategory> {
        // Only you can speak as you, so a locked phone wants to see your face first.
        let reply = UNTextInputNotificationAction(identifier: id, title: "Reply", options: .authenticationRequired, icon: UNNotificationActionIcon(systemImageName: "arrowshape.turn.up.left"),
                                                  textInputButtonTitle: "Send", textInputPlaceholder: "Reply")
        return [UNNotificationCategory(identifier: category, actions: [reply], intentIdentifiers: [])]
    }
}

extension UNMutableNotificationContent {
    /// Where the messages were, for opening them and for answering.
    func leads(to chat: String, thread: String?, seen: String?) {
        threadIdentifier = chat
        userInfo["chat"] = chat
        if let thread { userInfo["thread"] = thread }
        if let seen { userInfo["seen"] = seen; categoryIdentifier = ReplyAction.category }
    }
}

extension UNNotificationRequest {
    // Apple gives remote notifications their own identifiers. Local ones use the chat.
    var chat: String { content.userInfo["chat"] as? String ?? identifier }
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
            let from: Sender?
            let id, thread: String?
            let inChat: Bool?
            let text: String
            let summary: String?
        }
        let title: String
        let thread: String?
        let messages: [Line]
        var seen: String? { messages.last { thread == nil ? $0.inChat != false : $0.thread == thread || $0.id == thread }?.id }
    }
    let found, shouldNotify, alreadyRead: Bool
    let chat, title: String?
    let wake: Preview?
    let unreadTotal: Int
    let offline: Bool?

    func notification(_ original: UNNotificationContent, delivered: [UNNotificationRequest], sound: NotificationSound)
        -> (content: UNNotificationContent, remove: [String]) {
        let content = original.mutableCopy() as! UNMutableNotificationContent
        content.badge = NSNumber(value: unreadTotal)
        var previous: [UNNotificationRequest] = []
        if found, let chat {
            content.leads(to: chat, thread: wake?.thread, seen: shouldNotify ? wake?.seen : nil)
            previous = delivered.filter { $0.belongs(to: chat) }
        }
        if shouldNotify {
            content.interruptionLevel = .active
            content.sound = previous.contains { !$0.passive } ? nil : sound.sound
            content.title = (wake?.title ?? title ?? original.title).printable()
            // Offline, the original “New message” is all we have.
            if let wake, !wake.messages.isEmpty {
                content.body = noticeText(wake.messages) {
                    ($0.from?.name.printable(), MessageBlock.gist($0.text.printable(lines: true), summary: $0.summary?.printable()))
                }
            }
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
