import Foundation

/// What you wrote in a notification. It is kept until it has gone, or until you have heard that it can't.
public struct Answer: Codable, Equatable, Identifiable, Sendable {
    public var id = Message.makeID()
    public var chat: Chat.ID
    /// Nil for the chat itself.
    public var thread: Message.ID?
    /// The last message you were shown there. It and what came before it are read. A question that waits for you gets the words as your answer.
    public var seen: Message.ID?
    /// The chat's name, for telling you about it before the chats have loaded.
    public var title: String
    public var text: String
}

extension ChatStore {
    /// Sends what you wrote in a notification, whatever else the app is doing. Hilltop may have been opened just for this,
    /// and can be stopped at any moment. So the words are saved first, and asking again never sends them twice.
    /// It gives back false while they wait for a connection.
    @discardableResult public func send(_ answer: Answer) async -> Bool {
        guard !answer.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, answering.insert(answer.id).inserted else { return true }
        defer { answering.remove(answer.id) }
        if !keep.answers.contains(where: { $0.id == answer.id }) { keep.answers.append(answer); saveNow() }
        do {
            let sent = try await source.answer(answer)
            insert(answer: sent)
            // Words that answered a question come back as the question.
            return sent.id == answer.id ? settle(sent) : settle(question: sent)
        } catch {
            guard take(answer.id) != nil else { return true }
            // Nothing took the words, so they wait in the message box they were meant for. A thread that is gone has none.
            let problem = ChatProblem.of(error), place = Self.place(answer.chat, problem.code == "no_message" ? nil : answer.thread)
            keep.drafts[place] = [keep.drafts[place] ?? "", answer.text].filter { !$0.isEmpty }.joined(separator: "\n")
            saveNow()
            notifier?.notSent(answer, why: problem.message)
            return true
        }
    }

    /// What was still waiting when Hilltop last stopped, or when a chat ended.
    func sendAnswers(to chat: Chat.ID? = nil) {
        let waiting = keep.answers.filter { chat == nil || $0.chat == chat }
        guard !waiting.isEmpty else { return }
        Task { for answer in waiting { await send(answer) } }
    }

    /// It has gone, or it never will. In the chat it says so under the message, so you hear about it only if you're elsewhere.
    @discardableResult func settle(_ message: Message) -> Bool {
        guard let answer = keep.answers.first(where: { $0.id == message.id }) else {
            // The share sheet may have told you that this one was still waiting.
            if message.from?.isMe == true, message.pos != nil { notifier?.sent(message.id) }
            return true
        }
        let why = message.failed ?? ""
        guard message.pos != nil || !why.isEmpty else { return false }
        _ = take(answer.id); saveNow()
        if why.isEmpty { notifier?.sent(answer.id) } else if !isLooking(at: answer.chat) { notifier?.notSent(answer, why: why) }
        return true
    }

    /// The question has what you wrote in its notification. Without a connection it waits there.
    @discardableResult func settle(question message: Message) -> Bool {
        guard let question = message.question, question.pending != true else { return false }
        for answer in keep.answers where answer.seen == message.id && question.mine?.text == answer.text.trimmingCharacters(in: .whitespacesAndNewlines) {
            _ = take(answer.id); saveNow(); notifier?.sent(answer.id)
        }
        return true
    }

    func take(_ id: Answer.ID) -> Answer? { keep.answers.firstIndex { $0.id == id }.map { keep.answers.remove(at: $0) } }
}
