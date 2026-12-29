import Foundation

extension Message {
    /// Anyone in the chat can, until it is closed.
    func canAnswer(in chat: Chat) -> Bool { question?.isOpen == true && canReact(in: chat) }
    /// It waits for you, and you have nothing to say to it.
    func canPass(in chat: Chat) -> Bool { question?.waiting == true && canAnswer(in: chat) }
    func canClose(in chat: Chat) -> Bool { question?.canClose == true && canAnswer(in: chat) }
    /// How much others have put on it since it was sent: emoji, answers, and the end of a question. The message grows with it.
    var added: Int { (reactions?.count ?? 0) + (question.map { ($0.answers?.count ?? 0) + ($0.isOpen ? 0 : 1) } ?? 0) }
}

/// An answer of yours that the command hasn't taken yet. It shows at once.
struct Saying {
    let turn = UUID()
    let response: Question.Response
    /// The question without it, for if the command doesn't take it.
    var was: Question?
}

extension ChatStore {
    /// The choices that show as yours: those you have marked, or those you have answered.
    func marks(on m: Message) -> [Int] {
        let draft = keep.answering[m.id]
        return draft?.choices ?? (draft?.closes == true ? [] : m.question?.mine?.choices ?? [])
    }
    /// The choice whose picture is on show, if it was opened from a question.
    func choice(with file: Attachment, of m: Message) -> Int? { m.question?.options.firstIndex { $0.file == file.id } }
    /// All that you would answer now.
    func response(to m: Message) -> Question.Response {
        guard let q = m.question else { return .init() }
        let draft = keep.answering[m.id]
        return .init(choices: marks(on: m), text: draft?.text == nil ? q.mine?.words ?? "" : draft!.words)
    }
    /// There is something to send that you haven't said yet.
    func hasAnswer(to m: Message) -> Bool {
        guard let q = m.question, let draft = keep.answering[m.id] else { return false }
        let now = response(to: m)
        if draft.closes == true { return !now.isNothing }
        return now.choices != q.response.choices || now.text != q.response.text
    }

    /// A press marks a choice or takes its mark away. Nothing goes before Answer.
    func choose(_ choice: Int, on m: Message) {
        guard let q = m.question, let chat = chat(m.chat), m.canAnswer(in: chat), q.options.indices.contains(choice) else { return }
        let marks = marks(on: m), now = marks.contains(choice) ? marks.filter { $0 != choice } : q.takesSeveral ? (marks + [choice]).sorted() : [choice]
        change(m) { $0.choices = $0.closes != true && now == q.mine?.choices ?? [] ? nil : now }
    }
    /// Sends the words, and the choices that are marked.
    func sendAnswer(to m: Message, in thread: Message.ID? = nil) {
        if keep.answering[m.id]?.closes == true { return closeQuestion(m, in: thread) }
        if hasAnswer(to: m) { asked += 1; respond(response(to: m), to: m, in: thread) } else { stopWriting(on: m) }
    }
    func pass(_ m: Message, in thread: Message.ID? = nil) { respond(.init(pass: true), to: m, in: thread) }

    /// Opens the field on the card, with what you said before.
    func write(on m: Message) { change(m) { $0.text = $0.text ?? m.question?.mine?.words ?? "" } }
    /// Leaves your answer as it was, and gives the keyboard back to the message box. What you marked for a first answer stays, with its note.
    func stopWriting(on m: Message) {
        asked += 1
        if m.question?.isOpen == true, keep.answering[m.id]?.closes == true || m.question?.mine != nil || marks(on: m).isEmpty { keep.answering[m.id] = nil }
    }
    /// The words in the field: what you have written, or else what you said before.
    func words(on m: Message) -> String { keep.answering[m.id].flatMap { $0.text ?? ($0.closes == true ? "" : nil) } ?? m.question?.mine?.words ?? "" }
    func write(_ words: String, on m: Message) { if words != self.words(on: m) { change(m) { $0.text = words } } }
    private func change(_ m: Message, _ edit: (inout Answering) -> Void) {
        var draft = keep.answering[m.id] ?? Answering(chat: m.chat)
        edit(&draft)
        keep.answering[m.id] = draft.isNothing ? nil : draft
    }

    private func respond(_ response: Question.Response, to m: Message, in thread: Message.ID?) {
        guard let q = m.question, let chat = chat(m.chat), let me = chat.me, m.canAnswer(in: chat) else { return }
        let draft = keep.answering[m.id], source = source
        keep.answering[m.id] = nil
        let saying = Saying(response: response, was: self.saying[m.id]?.was ?? q)
        self.saying[m.id] = saying
        var now = m
        now.question = q.with(response, from: Author(me), at: self.now().milliseconds)
        show(now)
        ask(about: m, in: thread) { try await source.answer(question: m.id, in: m.chat, with: response) } settled: { [self] answer in
            // You may have changed your mind meanwhile. Then that is what shows.
            guard self.saying[m.id]?.turn == saying.turn else { return false }
            let was = self.saying.removeValue(forKey: m.id)?.was
            if answer == nil {
                if var before = messages.values.lazy.compactMap({ $0.first { $0.id == m.id } }).first { before.question = was; show(before) }
                if keep.answering[m.id] == nil { keep.answering[m.id] = draft }
                // It may have been closed just before.
                if let was { var now = m; now.question = was; tidy(question: now) }
            }
            return true
        }
    }
    /// Closing happens on the card too: you mark what was chosen, write how it ended, or both.
    func beginClosing(_ m: Message) { keep.answering[m.id] = Answering(chat: m.chat, text: "", closes: true) }
    private func closeQuestion(_ m: Message, in thread: Message.ID?) {
        guard let chat = chat(m.chat), m.canClose(in: chat), hasAnswer(to: m) else { return }
        asked += 1
        let source = source, response = response(to: m)
        ask(about: m, in: thread) { try await source.close(question: m.id, in: m.chat, with: response) } settled: { [self] answer in
            if answer != nil { keep.answering[m.id] = nil }
            return true
        }
    }

    /// One after another, with reactions, so that the last answer is the latest. `settled` says whether what the command answers should show.
    private func ask(about m: Message, in thread: Message.ID?, _ act: @escaping () async throws -> Message, settled: @escaping (Message?) -> Bool) {
        problem = nil
        let before = reacting
        reacting = Task {
            await before?.value
            reactingTo = m.id
            do {
                let answer = try await act()
                // The listener can be faster, and then its news is newer than this answer.
                if settled(answer), reactingTo == m.id { replace(answer) }
            } catch {
                _ = settled(nil)
                if selection == m.chat { problem = ChatProblem.of(error).message; problemThread = thread }
            }
        }
    }

    /// News of a question while your own answer is on its way there: it shows with that answer.
    func withSaying(_ m: Message) -> Message {
        guard let mine = saying[m.id], let q = m.question else { return m }
        saying[m.id]?.was = q
        guard q.isOpen, let me = chat(m.chat)?.me else { return m }
        var m = m
        m.question = q.with(mine.response, from: Author(me), at: q.mine?.at ?? now().milliseconds)
        return m
    }
    /// It was closed while you were writing. Your words stay on the card until you send them in its thread or discard them.
    func tidy(question m: Message) {
        guard let q = m.question, !q.isOpen, let draft = keep.answering[m.id] else { return }
        let said = [q.mine?.words, draft.closes == true ? q.closed?.text : nil]
        let left = draft.words.isEmpty || said.contains(draft.words) ? nil : Answering(chat: m.chat, text: draft.text)
        if left != draft { keep.answering[m.id] = left }
    }
    func discardWords(on m: Message) { asked += 1; keep.answering[m.id] = nil }
    func sendInThread(_ m: Message, in thread: Message.ID? = nil) {
        guard let draft = keep.answering[m.id], !draft.words.isEmpty, let chat = chat(m.chat), chat.isActive else { return }
        asked += 1; problem = nil
        keep.answering[m.id] = nil
        let source = source, words = chat.agentsPaused == true ? naming(m.from, in: chat, draft.words) : draft.words
        Task {
            do { insert(answer: try await source.send(words, to: chat.id, replyingTo: m.threadID, alsoToChat: false, id: Message.makeID(), preview: true)) } catch {
                if keep.answering[m.id] == nil { keep.answering[m.id] = draft }
                if selection == m.chat { problem = ChatProblem.of(error).message; problemThread = thread }
            }
        }
    }
    /// An agent that waits for its name hears of it only with that.
    private func naming(_ who: Author?, in chat: Chat, _ words: String) -> String {
        guard let who, who.agent != nil, let agent = chat.members.first(where: { $0.id == who.id }), !words.contains("@" + agent.name) else { return words }
        return "@" + agent.name + (words.contains("\n") ? "\n" : " ") + words
    }
}

extension Author {
    init(_ m: Member) { self.init(seat: m.seat, agent: m.agent, name: m.name, label: m.label, icon: m.icon, mine: m.mine) }
}
