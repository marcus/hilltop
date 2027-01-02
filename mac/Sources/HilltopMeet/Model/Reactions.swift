import Foundation

public struct ReactionArt: Codable, Identifiable, Equatable, Sendable {
    public let id: String, name: String, picture: String
    var choice: String { ":" + id }
}

struct ReactionDraft: Identifiable {
    let id = UUID()
    let message: Message, file: Attachment, thread: Message.ID?
}

extension Message {
    /// One emoji on a message, and who put it there, the first of them first.
    public struct Reaction: Codable, Identifiable, Equatable, Sendable {
        public var emoji: String
        public var art: String?
        public var by: [Author]
        /// You are one of them. The command says so, because one emoji can be written in more than one way.
        public var mine: Bool?
        public init(emoji: String, by: [Author], mine: Bool? = nil, art: String? = nil) { self.emoji = emoji; self.art = art; self.by = by; self.mine = mine }

        public var id: String { art.map { ":" + $0 } ?? emoji }
        var isMine: Bool { mine == true }
        func shown(in chat: Chat) -> Self {
            guard let art, let item = chat.art?.first(where: { $0.id == art }) else { return self }
            var current = self
            current.emoji = item.name
            return current
        }
        /// Agents with whose they are.
        var names: String { by.map { $0.isMe ? "You" : $0.label }.formatted(.list(type: .and)) }
        var spoken: String {
            if by.count == 1 { return "\(emoji), \(isMine ? "you" : names)" }
            return "\(emoji), \(by.count) people" + (isMine ? ", including you" : "")
        }
    }

    /// One press away. Every other emoji comes from the system.
    static let quickEmoji = ["👍", "❤️", "😂", "👀", "🎉"]

    func canReact(in chat: Chat) -> Bool { chat.isActive && isTalk && pos != nil && deleted != true }
}

/// One time of asking the system's own emoji for a message, in the chat or in the open thread. Asking again for the same message is another time,
/// so what comes back late is known from what is asked for now.
struct Choosing: Equatable, Identifiable {
    let id = UUID()
    let chat: Chat.ID, message: Message.ID, thread: Message.ID?
    func isFor(_ message: Message, in thread: Message.ID?) -> Bool { chat == message.chat && self.message == message.id && self.thread == thread }
}

extension String {
    /// It can be one emoji as people see it, which can be many characters long: a family, a flag, a key, a color of skin. The command knows for certain.
    /// Words that arrive where an emoji was asked for, dictated or pasted, are not, and never go to it.
    var isOneEmoji: Bool {
        guard count == 1, let first = unicodeScalars.first else { return false }
        let rest = unicodeScalars.dropFirst(), flags: ClosedRange<UInt32> = 0x1f1e6...0x1f1ff
        // A flag is two letters of its own kind.
        if flags.contains(first.value) { return rest.count == 1 && flags.contains(rest.first!.value) }
        // A digit is an emoji only as a key.
        if first.isASCII { return first.properties.isEmoji && rest.filter { $0 != "\u{fe0f}" }.map(\.value) == [0x20e3] }
        return first.properties.isEmoji
    }
    /// What arrives where an emoji was asked for: that emoji, or nothing chosen. A letter, a word and a key that takes one away are nothing chosen.
    var chosenEmoji: String? { isOneEmoji ? self : nil }
}

/// An emoji you have just picked, and where it was in the window. It goes from there to its place.
struct Thrown: Equatable {
    let message: Message.ID, thread: Message.ID?, emoji: String, from: CGPoint, at = ContinuousClock.now
    /// The command answers in a moment. After a longer wait nobody remembers where it was.
    func isFor(_ message: Message.ID, _ thread: Message.ID?, _ emoji: String) -> Bool { self.message == message && self.thread == thread && self.emoji == emoji && at.duration(to: .now) < .milliseconds(600) }
}

extension ChatStore {
    /// Puts an emoji on a message as you, or takes yours off. What goes wrong shows where you did it.
    func react(_ emoji: String, to message: Message, in thread: Message.ID? = nil, remove: Bool = false, from: CGPoint? = nil) {
        guard let chat = chats.first(where: { $0.id == message.chat }), message.canReact(in: chat) else { return }
        problem = nil
        thrown = from.map { Thrown(message: message.id, thread: thread, emoji: emoji, from: $0) }
        // One after another, so that the last answer is the latest.
        let before = reacting
        reacting = Task {
            await before?.value
            reactingTo = message.id
            do {
                let answer = try await source.react(emoji, to: message.id, in: chat.id, remove: remove)
                // The listener can be faster, and then its news is newer than this answer.
                if reactingTo == message.id { replace(answer) }
            } catch {
                if selection == chat.id { problem = ChatProblem.of(error).message; problemThread = thread }
            }
        }
    }
    func toggle(_ reaction: Message.Reaction, on message: Message, in thread: Message.ID? = nil) { react(reaction.id, to: message, in: thread, remove: reaction.isMine) }

    func canMakeReaction(_ file: Attachment, of message: Message) -> Bool {
        guard let chat = chat(message.chat) else { return false }
        return file.isPicture && file.gone != true && !message.isPlaceholder && message.canReact(in: chat)
    }

    func makeReaction(_ file: Attachment, of message: Message, in thread: Message.ID?) {
        makingReaction = ReactionDraft(message: message, file: file, thread: thread)
    }

    func addReaction(_ name: String, picture: URL, to message: Message) async throws {
        defer { try? FileManager.default.removeItem(at: picture) }
        await reacting?.value
        reactingTo = message.id
        let answer = try await source.react(name, to: message.id, in: message.chat, remove: false, picture: picture)
        if let fresh = try? await source.chats().first(where: { $0.id == message.chat }) { update(fresh) }
        if reactingTo == message.id { replace(answer) }
        viewing = nil
    }

    /// The system's own emoji are asked for.
    func choose(for message: Message, in thread: Message.ID? = nil) { choosing = Choosing(chat: message.chat, message: message.id, thread: thread) }
    /// What comes back, or nothing, for one time of asking. It can come late, when that is over or another has begun, and then it changes nothing.
    func chose(_ emoji: String?, for asked: Choosing) {
        guard choosing == asked else { return }
        choosing = nil
        guard selection == asked.chat, let emoji, let message = messages[Self.place(asked.chat, asked.thread)]?.first(where: { $0.id == asked.message }) else { return }
        react(emoji, to: message, in: asked.thread)
    }

    /// For the menu bar: the newest message in the open thread, or in the chat.
    var newest: Message? { (openPlace ?? selection).flatMap { messages[$0] }?.last { $0.isTalk && $0.pos != nil } }
}
