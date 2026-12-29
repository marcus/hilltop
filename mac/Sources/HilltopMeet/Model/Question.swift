import Foundation

/// The card on a message that asks for a decision. The message's text says the same in words.
public struct Question: Codable, Equatable, Sendable {
    public struct Choice: Codable, Equatable, Sendable {
        /// Markdown, and so is what is said about it. It can be a whole sentence.
        public var text: String
        public var about: String?
        /// One of the message's files.
        public var file: Attachment.ID?
        /// The asker would take this one.
        public var suggested: Bool?
        public var by: [Author]?
        public init(text: String, about: String? = nil, file: Attachment.ID? = nil, suggested: Bool? = nil, by: [Author]? = nil) {
            self.text = text; self.about = about; self.file = file; self.suggested = suggested; self.by = by
        }

        /// Its words without their looks, for a button, a tooltip and VoiceOver.
        var name: String { MessageBlock.plainText(text) }
        var isSuggested: Bool { suggested == true }
        var who: [Author] { by ?? [] }
    }

    /// One of several questions on a card. The card's own title and words are about all of them.
    public struct Part: Codable, Equatable, Sendable {
        public var title: String
        public var body: String?
        public var choices: [Choice]?
        public var several: Bool?
        public init(title: String, body: String? = nil, choices: [Choice]? = nil, several: Bool? = nil) { self.title = title; self.body = body; self.choices = choices; self.several = several }
    }
    /// What was said to one of several. Questions and choices are counted from 0.
    public struct Said: Codable, Equatable, Sendable {
        public var question: Int
        public var choices: [Int]?
        public var text: String?
        public init(question: Int, choices: [Int] = [], text: String = "") { self.question = question; self.choices = choices.isEmpty ? nil : choices; self.text = text.isEmpty ? nil : text }
        fileprivate enum CodingKeys: String, CodingKey { case question, choices, text }
    }

    /// What one member said to it. Choices are counted from 0.
    public struct Answer: Codable, Equatable, Identifiable, Sendable {
        public var from: Author
        public var choices: [Int]?
        public var text: String?
        public var pass: Bool?
        /// To several questions. The words above are then about all of them.
        public var each: [Said]?
        public var at: Int64
        fileprivate enum CodingKeys: String, CodingKey { case from, choices, text, pass, each, at }
        public var id: String { from.id }
        var words: String { text ?? "" }
    }

    /// How it ended. It can be in words alone.
    public struct Closing: Codable, Equatable, Sendable {
        public var by: Author
        public var choices: [Int]?
        public var text: String?
        public var each: [Said]?
        public var at: Int64
        fileprivate enum CodingKeys: String, CodingKey { case by, choices, text, each, at }
        var words: String { text ?? "" }
    }

    /// All that you answer, each time. Nothing at all takes your answer back.
    public struct Response: Codable, Equatable, Sendable {
        public var choices: [Int]
        public var text: String
        public var pass: Bool
        public var each: [Said]
        public init(choices: [Int] = [], text: String = "", pass: Bool = false, each: [Said] = []) { self.choices = choices; self.text = text; self.pass = pass; self.each = each }
        var isNothing: Bool { choices.isEmpty && text.isEmpty && !pass && each.isEmpty }
    }

    public var title: String
    /// Markdown. A picture among the words is `![words](file:ID)`, with the ID of one of the message's files.
    public var body: String?
    public var choices: [Choice]?
    public var several: Bool?
    /// Several questions, answered together. There are no choices beside theirs.
    public var parts: [Part]?
    /// Nobody in particular is everyone.
    public var whom: [Author]?
    public var asked: Int
    public var answered: Int
    /// What happens if nobody answers, in the asker's words.
    public var otherwise: String?
    public var answers: [Answer]?
    public var mine: Answer?
    /// It asks you, and you haven't answered.
    public var waiting: Bool?
    /// Something said here has still to be sent.
    public var pending: Bool?
    public var canClose: Bool?
    public var closed: Closing?

    enum CodingKeys: String, CodingKey {
        case title, body, choices, several, parts = "questions", whom = "for", asked, answered, otherwise, answers, mine, waiting, pending, canClose, closed
    }

    public init(title: String, body: String? = nil, choices: [Choice]? = nil, several: Bool? = nil, parts: [Part]? = nil, whom: [Author]? = nil, asked: Int = 1, answered: Int = 0, otherwise: String? = nil,
                answers: [Answer]? = nil, waiting: Bool? = nil, canClose: Bool? = nil, closed: Closing? = nil) {
        self.title = title; self.body = body; self.choices = choices; self.several = several; self.parts = parts; self.whom = whom; self.asked = asked; self.answered = answered
        self.otherwise = otherwise; self.answers = answers; self.waiting = waiting; self.canClose = canClose; self.closed = closed
    }

    var options: [Choice] { choices ?? [] }
    var takesSeveral: Bool { several == true }
    var isOpen: Bool { closed == nil }
    /// Your answer as it stands.
    var response: Response { Response(choices: mine?.choices ?? [], text: mine?.words ?? "", pass: mine?.pass == true, each: mine?.each ?? []) }
    /// Those who said something in words, the first of them first.
    var spoken: [Answer] { (answers ?? []).filter { !$0.words.isEmpty } }
}

// MARK: Several on one card

extension Question {
    /// Where there is something to answer: nil for a question by itself, and the number of each of several.
    var places: [Int?] { parts.map { $0.indices.map { $0 } } ?? [nil] }
    /// One of several, as a question by itself. Nil is the whole card.
    func part(_ i: Int?) -> Question {
        guard let i, let one = parts?[i] else { return self }
        func said(_ each: [Said]?) -> Said? { each?.first { $0.question == i } }
        func here(_ a: Answer) -> Answer? { said(a.each).map { Answer(from: a.from, choices: $0.choices, text: $0.text, at: a.at) } }
        var q = Question(title: one.title, body: one.body, choices: one.choices, several: one.several, whom: whom, asked: asked)
        q.answers = answers?.compactMap(here); q.mine = mine.flatMap(here)
        q.closed = closed.map { Closing(by: $0.by, choices: said($0.each)?.choices, text: said($0.each)?.text, at: $0.at) }
        return q
    }
    /// It leaves nothing open.
    func isWhole(_ r: Response) -> Bool { !r.isNothing && (r.pass || !r.text.isEmpty || r.each.count >= parts?.count ?? 0) }
}

/// The newest question that waits for you in a chat, and how many do.
public struct Asks: Codable, Equatable, Sendable {
    public var message: Message.ID
    public var pos: Int64?
    /// The thread it is in, if the chat doesn't show it.
    public var thread: Message.ID?
    public var title: String
    public var from: Author
    public var count: Int
}

// MARK: What stands under the choices

extension Question {
    /// Who it is for, with the names to stand out in **bold**.
    var audience: String {
        guard let whom, !whom.isEmpty else { return "For everyone" }
        // Whoever looks comes first, and without a capital: “For you, Robin and Finch”.
        let names = whom.filter(\.isMe).map { _ in "you" } + whom.filter { !$0.isMe }.map(\.name)
        return "For " + names.map { "**\(RichText.literal($0))**" }.formatted(.list(type: .and))
    }
    /// With one person asked there is nothing to count.
    var tally: String? { asked > 1 && answered > 0 ? "\(answered) of \(asked) answered" : nil }

    /// Before you answer it says who is asked and what happens without an answer. After that, how many have.
    var foot: String {
        if closed != nil { return ending }
        let settled = mine != nil || waiting != true && answered > 0
        if mine?.pass == true { return ["You passed", tally].compactMap { $0 }.joined(separator: " · ") }
        if let parts, let mine {
            let n = mine.each?.count ?? 0, all = parts.count
            let said = n == all ? "You answered \(all == 2 ? "both" : "all \(Self.number(all))")" : n > 0 ? "You answered \(n) of \(all)" : "You answered"
            return [said, tally].compactMap { $0 }.joined(separator: " · ")
        }
        if settled { return tally ?? audience }
        // Once someone has answered, “if nobody answers” is over.
        if let tally { return takesSeveral ? "Choose as many as you like · \(tally)" : "\(audience) · \(tally)" }
        let first = takesSeveral ? "\(audience). Choose as many as you like" : audience
        guard let otherwise, !otherwise.isEmpty, answered == 0 else { return first }
        return "\(first). If nobody answers: \(otherwise)"
    }

    private static func number(_ n: Int) -> String { let words = ["three", "four", "five", "six", "seven", "eight", "nine", "ten"]; return words.indices.contains(n - 3) ? words[n - 3] : "\(n)" }

    /// “**Went with Painterly.** The bold shapes go on the menu.” Whole sentences aren't said again, since they have the check.
    var ending: String {
        guard let closed else { return "" }
        let names = (closed.choices ?? []).filter(options.indices.contains).map { RichText.literal(options[$0].name) }
        guard !names.isEmpty else { return closed.words.isEmpty ? "**Closed**" : closed.words }
        let all = names.formatted(.list(type: .and))
        let went = all.count > 80 ? "Decided." : "Went with \(all)" + (all.last.map { ".!?…".contains($0) } == true ? "" : ".")
        return closed.words.isEmpty ? "**\(went)**" : "**\(went)** \(closed.words)"
    }

    /// What VoiceOver says of it. The choices and what others answered come after that, one by one.
    var introduced: String { [(parts.map { "\($0.count) questions: " } ?? "Question: ") + MessageBlock.spoken(title), body.map(MessageBlock.spoken), MessageBlock.spoken(foot)].compactMap { $0 }.filter { !$0.isEmpty }
        .reduce("") { $0.isEmpty ? $1 : $0 + ($0.last.map { ".!?…:".contains($0) } == true ? " " : ". ") + $1 } }

    /// Who has said what, for the count's tooltip.
    var whoAnswered: String? {
        let all = answers ?? []
        guard !all.isEmpty else { return nil }
        func names(_ some: [Answer]) -> String { some.map { $0.from.isMe ? "You" : $0.from.label }.formatted(.list(type: .and)) }
        let said = all.filter { $0.pass != true }, passed = all.filter { $0.pass == true }
        return [said.isEmpty ? nil : names(said) + " answered", passed.isEmpty ? nil : names(passed) + " passed"].compactMap { $0 }.joined(separator: ". ")
    }
}

// MARK: Your answer before the command has it

extension Question {
    /// As it stands once someone has said this.
    func with(_ response: Response, from who: Author, at: Int64, pending: Bool? = nil) -> Question {
        var q = self
        let has = !response.isNothing, whole = isWhole(response)
        let had = answers?.first { $0.from.id == who.id }.map { isWhole(Response(choices: $0.choices ?? [], text: $0.words, pass: $0.pass == true, each: $0.each ?? [])) } == true
        let answer = has ? Answer(from: who, choices: response.choices.isEmpty ? nil : response.choices, text: response.text.isEmpty ? nil : response.text, pass: response.pass ? true : nil, each: response.each.isEmpty ? nil : response.each, at: at) : nil
        var all = answers ?? []
        if let i = all.firstIndex(where: { $0.from.id == who.id }) { if let answer { all[i] = answer } else { all.remove(at: i) } } else if let answer { all.append(answer) }
        q.answers = all.isEmpty ? nil : all
        for i in q.options.indices {
            let on = all.filter { $0.choices?.contains(i) == true }.map(\.from)
            q.choices?[i].by = on.isEmpty ? nil : on
        }
        for n in (parts ?? []).indices {
            for i in (parts?[n].choices ?? []).indices {
                let on = all.filter { $0.each?.contains { $0.question == n && $0.choices?.contains(i) == true } == true }.map(\.from)
                q.parts?[n].choices?[i].by = on.isEmpty ? nil : on
            }
        }
        // Anyone can answer. Only those who are asked count.
        let isAsked = whom?.contains { $0.id == who.id } ?? (who.agent == nil)
        if isAsked, had != whole { q.answered = max(0, min(asked, answered + (whole ? 1 : -1))) }
        if who.isMe { q.mine = answer; q.waiting = isAsked && !whole ? true : nil }
        if let pending { q.pending = pending }
        return q
    }
}

extension Question {
    var printable: Question {
        var q = self
        q.title = title.printable(); q.body = body?.printable(lines: true); q.otherwise = otherwise?.printable(lines: true)
        q.choices = choices?.map(\.printable)
        q.parts = parts?.map { Part(title: $0.title.printable(), body: $0.body?.printable(lines: true), choices: $0.choices?.map(\.printable), several: $0.several) }
        q.whom = whom?.map(\.printable); q.answers = answers?.map(\.printable); q.mine = mine?.printable
        if let closed { q.closed = Closing(by: closed.by.printable, choices: closed.choices, text: closed.text?.printable(lines: true), each: closed.each?.map(\.printable), at: closed.at) }
        return q
    }
}
extension Question.Answer {
    var printable: Question.Answer { var a = self; a.from = from.printable; a.text = text?.printable(lines: true); a.each = each?.map(\.printable); return a }
}
extension Question.Said {
    var printable: Question.Said { var s = self; s.text = text?.printable(lines: true); return s }
}
extension Question.Choice {
    var printable: Question.Choice { var c = self; c.text = text.printable(lines: true); c.about = about?.printable(lines: true); c.by = by?.map(\.printable); return c }
}
extension Asks {
    var printable: Asks { var a = self; a.title = title.printable(); a.from = from.printable; return a }
}

/// What you have marked or written on a card and not sent. It is kept like a draft.
struct Answering: Codable, Equatable, Sendable {
    let chat: Chat.ID
    /// Where several can be chosen, those marked now.
    var choices: [Int]?
    /// The words in the field, while it is open.
    var text: String?
    /// They say how the question ended, and close it.
    var closes: Bool?
    /// The same for each of several questions on the card.
    var each: [Int: Mark]?
    var isNothing: Bool { choices == nil && text == nil && closes == nil && each == nil }

    /// A field has been written in, or is open.
    var isWritten: Bool { text != nil || each?.values.contains { $0.text != nil } == true }

    struct Mark: Codable, Equatable, Sendable {
        var choices: [Int]?, text: String?
        var words: String { (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
    }
    /// One of several, or the card itself.
    subscript(part: Int?) -> Mark {
        get { part.map { each?[$0] ?? Mark() } ?? Mark(choices: choices, text: text) }
        set {
            guard let part else { choices = newValue.choices; text = newValue.text; return }
            each = each ?? [:]; each?[part] = newValue == Mark() ? nil : newValue
            if each?.isEmpty == true { each = nil }
        }
    }
    /// What is written anywhere on it.
    var words: String { ([text] + (each ?? [:]).sorted { $0.key < $1.key }.map(\.value.text)).compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n\n") }
}

// MARK: As the command has it

/// The command counts choices from 1, as people do. Here they are places in the list.
private extension KeyedDecodingContainer {
    func places(_ key: Key) throws -> [Int]? { try decodeIfPresent([Int].self, forKey: key)?.map { $0 - 1 } }
}
private extension KeyedEncodingContainer {
    mutating func encode(places: [Int]?, _ key: Key) throws { try encodeIfPresent(places?.map { $0 + 1 }, forKey: key) }
}
extension Question.Said {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(question: try c.decode(Int.self, forKey: .question) - 1, choices: try c.places(.choices) ?? [], text: try c.decodeIfPresent(String.self, forKey: .text) ?? "")
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(question + 1, forKey: .question); try c.encode(places: choices, .choices); try c.encodeIfPresent(text, forKey: .text)
    }
}
extension Question.Answer {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(from: try c.decode(Author.self, forKey: .from), choices: try c.places(.choices), text: try c.decodeIfPresent(String.self, forKey: .text), pass: try c.decodeIfPresent(Bool.self, forKey: .pass), each: try c.decodeIfPresent([Question.Said].self, forKey: .each), at: try c.decode(Int64.self, forKey: .at))
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(from, forKey: .from); try c.encode(places: choices, .choices); try c.encodeIfPresent(text, forKey: .text); try c.encodeIfPresent(pass, forKey: .pass); try c.encodeIfPresent(each, forKey: .each); try c.encode(at, forKey: .at)
    }
}
extension Question.Closing {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(by: try c.decode(Author.self, forKey: .by), choices: try c.places(.choices), text: try c.decodeIfPresent(String.self, forKey: .text), each: try c.decodeIfPresent([Question.Said].self, forKey: .each), at: try c.decode(Int64.self, forKey: .at))
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(by, forKey: .by); try c.encode(places: choices, .choices); try c.encodeIfPresent(text, forKey: .text); try c.encodeIfPresent(each, forKey: .each); try c.encode(at, forKey: .at)
    }
}
