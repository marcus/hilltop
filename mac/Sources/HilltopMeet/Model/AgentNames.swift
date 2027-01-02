import Foundation

/// Where agents wait for their name, the one you're about to answer in a thread has it in the message box already.
/// You can see it and take it out, and then it stays out until you've sent something there.
extension ChatStore {
    /// Only the main message box can take a greeting. Both the chat and its last row must still agree.
    func hello(in place: String) -> Chat.Hello? {
        guard let chat = selected, chat.id == place, let hello = chat.hello, chat.isActive, thread == nil,
              hasLater[place] != true, messages[place]?.last?.id == hello.event, keep.greeted[place] != hello.event,
              keep.edits[place] == nil, keep.drafts[place] == nil, preparingDraft != place, attaching != place, isBlank(in: place) else { return nil }
        return hello
    }

    func sayHello(_ greeting: Chat.Hello, in place: String) {
        guard hello(in: place) == greeting else { return }
        keep.greeted[place] = greeting.event
        write(greeting.text, in: place)
        browsing = false
        asked += 1
    }

    /// Nothing is there to send. The name alone isn't, as long as it is the one that was put there.
    func isBlank(in place: String) -> Bool {
        let words = (keep.drafts[place] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return (words.isEmpty || words == keep.named[place]) && waiting(in: place).isEmpty && (files.adding[place] ?? 0) == 0
    }
    private func isUntouched(in place: String) -> Bool { keep.named[place].map { !$0.isEmpty && keep.drafts[place] == $0 + " " } ?? false }

    /// What someone types. The name goes whole when they begin to delete it.
    func write(_ words: String, in place: String) {
        keep.drafts[place] = words.isEmpty || isUntouched(in: place) && words == keep.named[place] ? nil : words
    }

    /// Once a file is attached the name addresses that reply, even without more words.
    func forgetName(in place: String) { if isUntouched(in: place), isBlank(in: place) { keep.drafts[place] = nil; keep.named[place] = nil } }

    /// Only in an empty box, and only once for each answer.
    func putName(in place: String, answering: Author? = nil) {
        guard place == openPlace, let chat = selected, chat.isActive, chat.agentsPaused == true, keep.named[place] == nil, keep.drafts[place] == nil, isBlank(in: place),
              let who = answering ?? lastToSpeak(in: place), who.agent != nil, let agent = chat.members.first(where: { $0.id == who.id }) else { return }
        keep.named[place] = "@" + agent.name
        keep.drafts[place] = "@" + agent.name + " "
    }
    private func lastToSpeak(in place: String) -> Author? {
        guard let said = messages[place], let first = said.first else { return nil }
        // Until the replies are here, the first message knows who wrote them.
        return said.dropFirst().last { $0.isTalk && $0.from?.isMe != true }?.from ?? first.replies?.from.first { !$0.isMe } ?? (first.from?.isMe == true ? nil : first.from)
    }

    /// An agent you had named has answered in the open thread, so what you say next is probably for it too.
    func answeredInThread(_ m: Message) {
        let place = Self.place(m.chat, m.threadID)
        guard m.isTalk, let from = m.from, from.agent != nil, messages[place]?.last(where: { $0.isTalk && $0.from?.isMe == true })?.names(from.id) == true else { return }
        putName(in: place, answering: from)
    }
}

extension Message {
    func names(_ member: Member.ID) -> Bool { mentions?.contains { $0.id == member } == true }
}

/// Your newest message that an agent it names has shown no sign of seeing, a minute on. An edited one never says so, because an edit wakes nobody.
struct Overlooked: Equatable, Sendable {
    let message: Message.ID, words: String
    let yours: [String]

    var instructions: String {
        if yours.count == 1 { return "In the app where you run \(yours[0]), ask it to catch up and start listening for Hilltop mentions again." }
        return "Ask \(yours.formatted(.list(type: .and))) to catch up and start listening for Hilltop mentions again, each in the app where you run it."
    }
}
extension Chat {
    static let patience: TimeInterval = 60

    /// A reply that shows in the chat too can have its answer in the thread, as far as that is loaded.
    func overlooked(in talk: [Message], thread: (Message.ID) -> [Message] = { _ in [] }, at now: Date) -> Overlooked? {
        // Without a connection, nobody here can tell.
        guard isActive, offline != true else { return nil }
        for (i, m) in talk.enumerated().reversed() where isWaiting(m) && now.timeIntervalSince(m.date) >= Self.patience {
            // Whoever spoke in the thread since you last did comes before you there.
            let since = m.id == m.threadID ? [] : talk.first { $0.id == m.threadID }?.replies?.from.prefix { !$0.isMe }.map(\.id) ?? []
            let after = talk[(i + 1)...] + thread(m.threadID).filter { $0.pos ?? 0 > m.pos ?? 0 }
            let left = members.filter { agent in agent.kind == .agent && m.names(agent.id) && !since.contains(agent.id) && !hasSeen(agent, m, after) }
            if !left.isEmpty {
                let names = left.map(\.name).formatted(.list(type: .and))
                return Overlooked(message: m.id, words: "\(names) \(left.count == 1 ? "hasn’t" : "haven’t") seen this yet",
                                  yours: left.filter { $0.yourAgent == true }.map(\.name))
            }
        }
        return nil
    }
    /// When to look again. No event comes then.
    func looksAgain(in talk: [Message], at now: Date) -> Date? {
        guard isActive else { return nil }
        return talk.lazy.filter { isWaiting($0) }.map { $0.date.addingTimeInterval(Self.patience) }.filter { $0 > now }.min()
    }
    private func isWaiting(_ m: Message) -> Bool { m.isTalk && m.pos != nil && m.edited != true && m.from?.isMe == true && m.mentions?.contains { $0.agent != nil } == true }
    private func hasSeen(_ agent: Member, _ m: Message, _ after: ArraySlice<Message>) -> Bool {
        seenBy(for: m)?.contains { $0.id == agent.id } == true || after.contains { $0.from?.id == agent.id }
            || m.replies?.from.contains { $0.id == agent.id } == true || m.reactions?.contains { $0.by.contains { $0.id == agent.id } } == true
            || agent.replying?.contains { $0.isAnswered(by: m) } == true
    }
}
