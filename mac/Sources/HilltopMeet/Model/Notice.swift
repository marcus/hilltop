import Foundation

/// Whether the system lets Hilltop notify you.
public enum NoticePermission: Equatable, Sendable { case unasked, on, off }

/// Puts a notice on screen and takes it away again.
@MainActor public protocol Notifying: AnyObject {
    /// Asks to be allowed, if that hasn't been settled yet.
    func ask()
    func show(_ notice: Notice)
    func clear(_ chat: Chat.ID)
    /// Nobody should read its words any more, also where an earlier run or a push showed them.
    func deleted(_ message: Message.ID, in chat: Chat.ID)
    /// A message of yours has gone. If you were told that it hadn't yet, that is over.
    func sent(_ message: Message.ID)
    /// It hasn't. Without a reason, it waits until Hilltop is open again.
    func notSent(_ answer: Answer, why: String?)
    /// You're in the chat, where it says the same.
    func looked(at chat: Chat.ID)
    /// Someone asks you to join. You can answer there.
    func show(_ invitation: PersonalInvitation)
    func clear(invitation: PersonalInvitation.ID)
}

public extension Notifying {
    func deleted(_ message: Message.ID, in chat: Chat.ID) {}
    func sent(_ message: Message.ID) {}
    func notSent(_ answer: Answer, why: String?) {}
    func looked(at chat: Chat.ID) {}
    func show(_ invitation: PersonalInvitation) {}
    func clear(invitation: PersonalInvitation.ID) {}
}

/// One notification. A chat has at most one, showing its latest messages.
public struct Notice: Equatable, Sendable {
    public var chat: Chat.ID
    /// The thread to open with it.
    public var thread: Message.ID?
    /// The last message in it from there. Answering means you've read that far.
    public var seen: Message.ID?
    /// Those whose words it has.
    public var messages: [Message.ID]
    public var title: String
    public var text: String

    init?(_ chat: Chat.ID, _ wake: Wake) {
        guard !wake.messages.isEmpty else { return nil }
        self.chat = chat; thread = wake.thread; title = wake.title; messages = wake.messages.suffix(noticeLines).map(\.id)
        seen = wake.messages.last { wake.thread == nil ? $0.showsInChat : $0.threadID == wake.thread }?.id
        text = noticeText(wake.messages) { ($0.from?.name, $0.gist, $0.question != nil) }
        if wake.messages.count == 1, let one = wake.messages.first, one.question != nil, let name = one.from?.name { title = askedTitle(name, in: title); text = one.gist }
    }
}
