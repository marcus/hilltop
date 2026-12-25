import Foundation

/// A member has said that a reply is coming, in the chat or in one thread. The command leaves out those that are over.
public struct Replying: Codable, Equatable, Sendable {
    /// The thread's first message. Missing for the chat.
    public var thread: Message.ID?
    /// When to stop showing it, by this computer's clock. No event comes then.
    public var until: Int64
    /// From this computer and still waiting to be sent, so nobody else can see it.
    public var pending: Bool?

    public init(thread: Message.ID? = nil, until: Int64, pending: Bool? = nil) { self.thread = thread; self.until = until; self.pending = pending }

    func isOver(at now: Date) -> Bool { until <= now.milliseconds }
    /// This is the message it was about.
    func isAnswered(by m: Message) -> Bool { thread.map { $0 == m.threadID } ?? m.showsInChat }
}

/// How far down an icon and three dots are.
struct DotsPlace: Equatable { var row = 0.0 as CGFloat, line = 0.0 as CGFloat }

extension Chat {
    /// Who else has a reply on its way to the chat, or to one thread, in the order they joined.
    /// One the others can't see yet isn't shown here either.
    func replying(in thread: Message.ID? = nil, at now: Date) -> [Member] {
        guard isActive else { return [] }
        return others.filter { ($0.replying ?? []).contains { $0.thread == thread && $0.pending != true && !$0.isOver(at: now) } }
    }

    /// The same chat without some of those signs, or nil if it has none of them.
    func dropping(_ gone: (Member, Replying) -> Bool) -> Chat? {
        var chat = self
        for i in members.indices {
            guard let signs = members[i].replying else { continue }
            let left = signs.filter { !gone(members[i], $0) }
            chat.members[i].replying = left.isEmpty ? nil : left
        }
        return chat == self ? nil : chat
    }
}
