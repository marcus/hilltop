import Foundation

extension Message {
    /// Anyone in the chat can, until it is closed.
    func canAnswer(in chat: Chat) -> Bool { question?.isOpen == true && canReact(in: chat) }
    /// It waits for you, and you have nothing to say to it. After an answer to one of several that would take it back.
    func canPass(in chat: Chat) -> Bool { question?.waiting == true && question?.mine == nil && canAnswer(in: chat) }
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
    /// `part` is one of several questions on a card, here and below.
    func marks(on m: Message, _ part: Int? = nil) -> [Int] {
        let draft = keep.answering[m.id]
        return draft?[part].choices ?? (draft?.closes == true ? [] : m.question?.part(part).mine?.choices ?? [])
    }
    /// The choice whose picture is on show, if it was opened from a question.
    func choice(with file: Attachment, of m: Message, _ part: Int? = nil) -> Int? { m.question?.part(part).options.firstIndex { $0.file == file.id } }
    /// All that you would answer now.
    func response(to m: Message) -> Question.Response {
        guard let q = m.question else { return .init() }
        func words(_ part: Int?) -> String { keep.answering[m.id].flatMap { $0[part].text == nil ? nil : $0[part].words } ?? self.words(on: m, part) }
        let each = q.places.compactMap { $0 }.map { Question.Said(question: $0, choices: marks(on: m, $0), text: words($0)) }
        return .init(choices: marks(on: m), text: words(nil), each: each.filter { $0.choices != nil || $0.text != nil })
    }
    /// There is something to send that you haven't said yet.
    func hasAnswer(to m: Message) -> Bool {
        guard let q = m.question, let draft = keep.answering[m.id] else { return false }
        let now = response(to: m)
        if draft.closes == true { return !now.isNothing }
        return now.choices != q.response.choices || now.text != q.response.text || now.each != q.response.each
    }

    /// A press marks a choice or takes its mark away. Nothing goes before Answer.
    func choose(_ choice: Int, on m: Message, _ part: Int? = nil) {
        guard let q = m.question?.part(part), let chat = chat(m.chat), m.canAnswer(in: chat), q.options.indices.contains(choice) else { return }
        let marks = marks(on: m, part), now = marks.contains(choice) ? marks.filter { $0 != choice } : q.takesSeveral ? (marks + [choice]).sorted() : [choice]
        change(m) { $0[part].choices = $0.closes != true && now == q.mine?.choices ?? [] ? nil : now }
    }
    /// Sends the words, and the choices that are marked.
    func sendAnswer(to m: Message, in thread: Message.ID? = nil) {
        if keep.answering[m.id]?.closes == true { return closeQuestion(m, in: thread) }
        if hasAnswer(to: m) { asked += 1; respond(response(to: m), to: m, in: thread) } else { stopWriting(on: m) }
    }
    func pass(_ m: Message, in thread: Message.ID? = nil) { respond(.init(pass: true), to: m, in: thread) }

    /// Opens the field on the card, with what you said before.
    func write(on m: Message, _ part: Int? = nil) { let words = words(on: m, part); change(m) { $0[part].text = words } }
    /// Opens all that you have said on a card with several.
    func changeAnswers(on m: Message) {
        for said in m.question?.mine?.each ?? [] { write(on: m, said.question) }
        if m.question?.mine?.words.isEmpty == false { write(on: m) }
    }
    /// Leaves your answer as it was, and gives the keyboard back to the message box. What you marked for a first answer stays, with its note.
    func stopWriting(on m: Message) {
        asked += 1
        // On a card with several, what you have marked or written where you hadn't answered stays too.
        if let q = m.question, q.parts != nil, q.isOpen, let draft = keep.answering[m.id], draft.closes != true {
            var left = Answering(chat: m.chat)
            for part in q.places where q.part(part).mine == nil { left[part] = draft[part] }
            keep.answering[m.id] = left.isNothing ? nil : left
            return
        }
        if m.question?.isOpen == true, keep.answering[m.id]?.closes == true || m.question?.mine != nil || marks(on: m).isEmpty { keep.answering[m.id] = nil }
    }
    /// You are changing what you answered, and not only adding to it.
    func isChanging(_ m: Message) -> Bool {
        guard let q = m.question, q.mine != nil, let draft = keep.answering[m.id], draft.closes != true else { return false }
        return draft.text != nil || q.places.contains { q.part($0).mine != nil && draft[$0] != .init() }
    }
    /// Esc in the field of one of several. An empty one closes, and an answer from before stays as it was.
    func stopWriting(on m: Message, _ part: Int) {
        guard let q = m.question, q.isOpen, keep.answering[m.id]?.closes != true else { return stopWriting(on: m) }
        asked += 1
        if q.part(part).mine != nil || words(on: m, part).allSatisfy(\.isWhitespace) && !q.part(part).options.isEmpty && marks(on: m, part).isEmpty { change(m) { $0[part] = .init() } }
    }
    /// The words in the field: what you have written, or else what you said before.
    func words(on m: Message, _ part: Int? = nil) -> String { keep.answering[m.id].flatMap { $0[part].text ?? ($0.closes == true ? "" : nil) } ?? m.question?.part(part).mine?.words ?? "" }
    func write(_ words: String, on m: Message, _ part: Int? = nil) { if words != self.words(on: m, part) { change(m) { $0[part].text = words } } }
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
        var left: Answering? = Answering(chat: m.chat)
        for part in [nil] + q.places.compactMap({ $0 }) {
            let one = draft[part], q = q.part(part)
            if !one.words.isEmpty, one.words != q.mine?.words, draft.closes != true || one.words != q.closed?.text { left?[part].text = one.text }
        }
        if left?.isNothing == true { left = nil }
        if left != draft { keep.answering[m.id] = left }
    }
    func discardWords(on m: Message) { asked += 1; keep.answering[m.id] = nil }
    func sendInThread(_ m: Message, in thread: Message.ID? = nil) {
        guard let draft = keep.answering[m.id], !draft.words.isEmpty, let chat = chat(m.chat), chat.isActive else { return }
        asked += 1; problem = nil
        keep.answering[m.id] = nil
        let source = source, written = m.question?.inThread(draft) ?? draft.words, words = chat.agentsPaused == true ? naming(m.from, in: chat, written) : written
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

extension Question {
    /// Words left on a closed card, each under the question it was for.
    fileprivate func inThread(_ draft: Answering) -> String {
        (places.compactMap { $0 } + [nil]).compactMap { part in
            let words = draft[part].words
            return words.isEmpty ? nil : part == nil ? words : "**\(self.part(part).title)**\n\(words)"
        }.joined(separator: "\n\n")
    }
}

extension Author {
    init(_ m: Member) { self.init(seat: m.seat, agent: m.agent, name: m.name, label: m.label, icon: m.icon, mine: m.mine) }
}
