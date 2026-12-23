import Foundation

extension Message {
    /// One emoji on a message, and who put it there, the first of them first.
    public struct Reaction: Codable, Identifiable, Equatable, Sendable {
        public var emoji: String
        public var by: [Author]
        /// You are one of them. The command says so, because one emoji can be written in more than one way.
        public var mine: Bool?
        public init(emoji: String, by: [Author], mine: Bool? = nil) { self.emoji = emoji; self.by = by; self.mine = mine }

        public var id: String { emoji }
        var isMine: Bool { mine == true }
        /// Agents with whose they are.
        var names: String { by.map { $0.isMe ? "You" : $0.label }.formatted(.list(type: .and)) }
        var spoken: String {
            if by.count == 1 { return "\(emoji), \(isMine ? "you" : names)" }
            return "\(emoji), \(by.count) people" + (isMine ? ", including you" : "")
        }
    }

    /// One press away. Every other emoji comes from the system.
    static let quickEmoji = ["👍", "❤️", "😂", "👀", "🎉"]

    func canReact(in chat: Chat) -> Bool { chat.isActive && isTalk && pos != nil }
}

/// A message that gets the next emoji chosen from the system's own, in the chat or in the open thread.
struct Choosing: Equatable { let message: Message.ID, thread: Message.ID? }

extension ChatStore {
    /// Puts an emoji on a message as you, or takes yours off. What goes wrong shows where you did it.
    func react(_ emoji: String, to message: Message, in thread: Message.ID? = nil, remove: Bool = false) {
        guard let chat = chats.first(where: { $0.id == message.chat }), message.canReact(in: chat) else { return }
        problem = nil
        // One after another, so that the last answer is the latest.
        let before = reacting
        reacting = Task {
            await before?.value
            do { replace(try await source.react(emoji, to: message.id, in: chat.id, remove: remove)) } catch {
                if selection == chat.id { problem = ChatProblem.of(error).message; problemThread = thread }
            }
        }
    }
    func toggle(_ reaction: Message.Reaction, on message: Message, in thread: Message.ID? = nil) { react(reaction.emoji, to: message, in: thread, remove: reaction.isMine) }

    /// The system's own emoji are asked for. What comes back goes to the command, which knows whether it is one.
    func chose(_ emoji: String?) {
        guard let choosing, let chat = selection else { return }
        self.choosing = nil
        if let emoji, let message = messages[Self.place(chat, choosing.thread)]?.first(where: { $0.id == choosing.message }) { react(emoji, to: message, in: choosing.thread) }
    }

    /// For the menu bar: the newest message in the open thread, or in the chat.
    var newest: Message? { (openPlace ?? selection).flatMap { messages[$0] }?.last { $0.isTalk && $0.pos != nil } }
}
