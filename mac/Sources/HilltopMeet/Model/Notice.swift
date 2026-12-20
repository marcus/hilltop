import Foundation

/// Whether the system lets Hilltop notify you.
public enum NoticePermission: Equatable, Sendable { case unasked, on, off }

/// Puts a notice on screen and takes it away again.
@MainActor public protocol Notifying: AnyObject {
    /// Asks to be allowed, if that hasn't been settled yet.
    func ask()
    func show(_ notice: Notice)
    func clear(_ chat: Chat.ID)
}

/// One notification. A chat has at most one, showing its latest messages.
public struct Notice: Equatable, Sendable {
    public var chat: Chat.ID
    /// The thread to open with it.
    public var thread: Message.ID?
    public var title: String
    public var text: String

    init?(_ chat: Chat.ID, _ wake: Wake) {
        guard !wake.messages.isEmpty else { return nil }
        self.chat = chat; thread = wake.thread; title = wake.title
        text = noticeText(wake.messages) { ($0.from?.name, $0.gist) }
    }
}
