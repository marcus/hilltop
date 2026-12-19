import Foundation

/// Whether the system lets Hilltop notify you.
public enum NoticePermission: Equatable, Sendable { case unasked, on, off }

/// Puts a notice on screen and takes it away again. The app does this with the Mac's notifications.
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

    static let lines = 3

    init?(_ chat: Chat.ID, _ wake: Wake) {
        guard !wake.messages.isEmpty else { return nil }
        self.chat = chat; thread = wake.thread; title = wake.title
        let shown = wake.messages.suffix(Self.lines).map { m in
            let words = m.gist
            return m.from.map { "\($0.name): \(words)" } ?? words
        }
        let more = wake.messages.count - shown.count
        text = ((more > 0 ? ["\(more) earlier"] : []) + shown).joined(separator: "\n")
    }
}
