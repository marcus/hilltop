import Foundation

/// Questions from an agent in every state, for renders and tests. Sam is the reader, Wren is Sam's agent, and Finch is Robin's.
extension Sample {
    public enum Ask: String, CaseIterable, Sendable {
        /// Three pictures, asked, answered by some, by you, and decided.
        case asked, answered, noted, decided
        /// Without pictures.
        case plain, several, words, wordsAnswered = "words-answered", said, pending
        /// Whole sentences with code and links, and fifteen of them.
        case sentences, many
        /// Before and after among the words, a video, and a file that belongs to nothing on the card.
        case among
        case severalPictures = "several-pictures", mixed, passed, crowd, long
        /// Three questions on one card: asked, two of them answered, all of them, and decided.
        case set, setSome = "set-some", setAnswered = "set-answered", setDecided = "set-decided"
    }

    private static func person(_ name: String) -> Author { Author(room.first { $0.name == name }!) }
    private static func picture(_ id: String, _ d: Drawing) -> Attachment { Attachment(id: id, name: d.name, type: "image/png", size: 482_113, picture: true, width: d.width, height: d.height, placed: true) }

    /// `looks` are the pictures of the three choices.
    public static func question(_ ask: Ask, looks: [Drawing], from asker: String = "Wren") -> SampleSource {
        let shots = zip(["painterly", "pixel", "flat"], looks).map { picture($0, $1) }
        var files: [Attachment] = [], urls: [String: URL] = [:]
        func answer(_ who: String, _ choices: [Int] = [], _ text: String = "", pass: Bool = false) -> (Author, Question.Response) { (person(who), .init(choices: choices, text: text, pass: pass)) }
        var q: Question, said: [(Author, Question.Response)] = [], end: Question.Closing?
        let whom = ["Sam", "Robin", "Finch"].map(person)

        func look() -> Question {
            files = shots
            return Question(title: "Which look for the start screen?", body: "All three run at 60 fps on an old phone. **Painterly** needs about a week more of drawing.",
                            choices: [.init(text: "Painterly", file: "painterly", suggested: true), .init(text: "Pixel", about: "Quickest to finish", file: "pixel"), .init(text: "Flat", about: "Easiest to animate", file: "flat")],
                            whom: whom, asked: 3, otherwise: "I start on Painterly.")
        }
        func tracks() -> Question {
            Question(title: "Which tracks go in the first test?", choices: [.init(text: "Harbor", about: "Finished"), .init(text: "Old Town", about: "Finished"), .init(text: "Night Pass", about: "The lights still flicker")],
                     several: true, whom: ["Sam", "Robin"].map(person), asked: 2)
        }
        func three() -> Question {
            files = shots
            return Question(title: "Three things before Friday’s build", parts: [
                .init(title: "Which look for the start screen?", choices: look().choices),
                .init(title: "Can I move the save files?", body: "Old saves come along.", choices: [.init(text: "Move them", suggested: true), .init(text: "Keep them where they are")]),
                .init(title: "What is the last corner called?"),
            ], whom: [person("Sam")], asked: 1, otherwise: "I start on Painterly and leave the files.")
        }
        func answers(_ who: String, _ each: [Question.Said]) -> (Author, Question.Response) { (person(who), .init(each: each)) }
        let two: [Question.Said] = [.init(question: 0, choices: [0], text: "With **bolder** shapes, please."), .init(question: 1, choices: [0])]
        switch ask {
        case .set: q = three()
        case .setSome: q = three(); said = [answers("Sam", two)]
        case .setAnswered, .setDecided:
            q = three(); q.whom = ["Sam", "Robin"].map(person); q.asked = 2
            said = [answers("Sam", two + [.init(question: 2, text: "Keeper’s Bend")])] + (ask == .setDecided ? [answers("Robin", [.init(question: 0, choices: [2]), .init(question: 2, text: "Lantern Corner")])] : [])
            if ask == .setDecided { end = .init(by: person(asker), text: "It all goes into Friday’s build.", each: [.init(question: 0, choices: [0]), .init(question: 1, choices: [0], text: "Once build 50 is out."), .init(question: 2, text: "Keeper’s Bend")], at: at(9, 48).milliseconds) }
        case .asked: q = look()
        case .answered: q = look(); said = [answer("Robin", [0]), answer("Finch", [2]), answer("Sam", [0])]
        case .noted: q = look(); said = [answer("Robin", [0], "But keep the sun from Flat. It’s the first thing you see."), answer("Sam", [0], "With **bolder** shapes, please.")]
        case .decided:
            q = look(); said = [answer("Robin", [0]), answer("Sam", [0]), answer("Finch", [2])]
            end = .init(by: person(asker), choices: [0], text: "The bold shapes go on the menu.", at: at(9, 48).milliseconds)
        case .plain, .pending:
            q = Question(title: "Can I move the save files?", body: "They would go from `~/kart` to `~/.local/share/kart`. Old saves come along.",
                         choices: [.init(text: "Move them", suggested: true), .init(text: "Keep them where they are")], whom: [person("Sam")], asked: 1, canClose: true)
            if ask == .pending { said = [answer("Sam", [0])] }
        case .several: q = tracks(); said = [answer("Robin", [0, 2])]
        case .words, .wordsAnswered:
            q = Question(title: "What should the last corner be called?", body: "It’s the tight one by the lighthouse. The name goes on the sign.", asked: 3)
            said = [answer("Robin", [], "Keeper’s Bend")] + (ask == .words ? [] : [answer("Sam", [], "Lantern Corner, because you see the light first")])
        case .said:
            q = Question(title: "Can I move the save files?", choices: [.init(text: "Move them", suggested: true), .init(text: "Keep them where they are")], whom: [person("Sam")], asked: 1)
            end = .init(by: person(asker), text: "Robin said in the chat that build 50 moves them anyway.", at: at(9, 48).milliseconds)
        case .sentences:
            q = Question(title: "How should the kart behave when two players hit the same gate at once, given that the replay has to come out the same on both computers?",
                         body: "The server only sees who asked first. I wrote it up in [the plan](https://example.org/plan).",
                         choices: [.init(text: "Whoever is **ahead on the lap** gets the gate, and the other one bounces off it with `restitution = 0.4`", about: "Feels fair, and the replay stays the same. It needs one more field in [the lap file](https://example.org/lap), which old replays don’t have.", suggested: true),
                                   .init(text: "Both go through, and the gate closes a moment later", about: "Nobody is ever angry about it."),
                                   .init(text: "The one with the lower ping wins, as it does now")],
                         whom: ["Sam", "Robin"].map(person), asked: 2, otherwise: "I leave it as it is, and write down in the plan that it isn’t decided.")
            said = [answer("Robin", [1])]
        case .many:
            let names = ["Harbor", "Old Town", "Night Pass", "Lighthouse", "Windmill", "Salt Flats", "Cedar Hill", "Canal Loop", "Quarry", "Glasshouse", "North Pier", "Long Meadow", "Tin Roof", "Snow Gate", "Orchard"]
            q = Question(title: "Which one is the first level?", choices: names.map { .init(text: $0) }, asked: 3)
            said = [answer("Robin", [3]), answer("Lee", [9])]
        case .among:
            files = [picture("before", looks[0]), picture("after", looks[1]), Attachment(id: "lap", name: "new-corner.mov", type: "video/quicktime", size: 8_400_000, placed: true), Attachment(id: "laps", name: "laps-build-48.csv", type: "text/csv", size: 48_200)]
            q = Question(title: "Is the new corner better?", body: "I moved the second gate and raised `drift_grip`:\n\n![Before](file:before)\n![After](file:after)\n\nA whole lap with it:\n\n![One lap](file:lap)",
                         choices: [.init(text: "Yes, keep it"), .init(text: "No, go back")], asked: 2)
        case .severalPictures: q = look(); q.title = "Which looks should I draw a second screen for?"; q.several = true; q.otherwise = nil; said = [answer("Robin", [1])]
        case .mixed:
            q = look(); files = [shots[0], Attachment(id: "pixel", name: "pixel.mov", type: "video/quicktime", size: 8_400_000, placed: true)]
            q.choices?[2].file = nil
        case .passed: q = look(); said = [answer("Robin", [1]), answer("Sam", pass: true)]
        case .crowd: q = look(); q.whom = nil; q.asked = 3; said = [answer("Robin", [0]), answer("Finch", [0]), answer("Lee", [0]), answer("Juniper", [0]), answer("Sam", [0])]
        case .long:
            q = tracks()
            said = [answer("Robin", [0], "Harbor first, because it is the only one where the kart never leaves the road.\n\nOld Town is finished too, but two people got stuck behind the fountain, and I would rather hear about the corner than about that. Night Pass has the best jump of all three. The lights are a small thing, and nobody will mind them if we say so before the test.\n\nWhat I would like to see:\n- One long lap in each\n- The same kart for everybody\n- A note about every place where someone went back")]
        }
        for shot in shots { if let d = looks.first(where: { $0.name == shot.name }) { urls[shot.id] = d.url } }
        if looks.count > 1 { urls["before"] = looks[0].url; urls["after"] = looks[1].url }
        q.waiting = q.whom?.contains(where: \.isMe) != false ? true : nil
        for (n, (who, response)) in said.enumerated() { q = q.with(response, from: who, at: at(9, 43 + n).milliseconds, pending: ask == .pending ? true : nil) }
        // Your own agent's question can be closed by you.
        q.canClose = person(asker).mine == true ? true : nil
        if let end { q.closed = end; q.waiting = nil; q.canClose = nil }

        let text = "**\(q.title)**\n\n" + q.options.enumerated().map { "\($0 + 1). \($1.text)" }.joined(separator: "\n")
        let message = Message(id: "ask", chat: "kart", pos: 2, at: at(9, 42).milliseconds, kind: "message", from: person(asker), text: text, question: q, files: files.isEmpty ? nil : files, summary: Message.summary(files))
        return alone(message, asks: q.waiting == true ? Asks(message: "ask", pos: 2, title: q.title, from: person(asker), count: 1) : nil, urls)
    }

    /// News from an agent, with or without a picture.
    public static func announcement(_ picture: Drawing?, from teller: String = "Wren") -> SampleSource {
        let shot = picture.map { Self.picture("hero", $0) }
        let news = shot == nil ? Announcement(title: "The server moves on Saturday", body: "From **10 to 11** in the morning nobody can race online. Everything else keeps working.", button: .init(text: "Read the Plan", url: "https://tinykart.example/plan", host: "tinykart.example"))
            : Announcement(title: "Tiny Kart 0.4 is out", body: "Night races are here, and the last corner no longer slides.\n\n- **Three new tracks**, all after dark\n- Your saves moved along\n- Controllers work in the menu", picture: "hero",
                           button: .init(text: "See What’s New", url: "https://tinykart.example/0.4", host: "tinykart.example"))
        var message = Message(id: "news", chat: "kart", pos: 2, at: at(9, 42).milliseconds, kind: "message", from: person(teller), text: "**\(news.title)**\n\n\(news.body!)", files: shot.map { [$0] }, summary: shot == nil ? nil : "Picture")
        message.announcement = news
        message.reactions = [.init(emoji: "🎉", by: ["Robin", "Lee", "Mina"].compactMap { name in room.first { $0.name == name }.map(Author.init) }), .init(emoji: "🏁", by: [person("Robin")])]
        return alone(message, asks: nil, picture.map { ["hero": $0.url] } ?? [:])
    }

    /// The Tiny Kart chat with one message from before, and this one.
    private static func alone(_ message: Message, asks: Asks?, _ urls: [String: URL]) -> SampleSource {
        let first = kartTalk[0]
        var chat = kart
        chat.last = message; chat.head = 2; chat.lastAt = message.at
        chat.asks = asks
        for i in chat.members.indices { chat.members[i].readTo = 2 }
        var before = first; before.pos = 1; before.at = at(9, 38).milliseconds; before.replies = nil
        return SampleSource(name: "Sam", chats: [chat] + others, messages: Dictionary(uniqueKeysWithValues: [("kart", [before, message])] + others.map { ($0.id, [$0.last!]) }), files: urls, now: { now })
    }
}

extension ChatStore {
    /// For renders: what someone has written or marked on a card.
    public func answer(_ message: Message.ID, with words: String?, choices: [Int]?) {
        guard let m = selection.flatMap({ messages[$0]?.first { $0.id == message } }) else { return }
        keep.answering[message] = Answering(chat: m.chat, choices: choices, text: words)
    }
    /// The same on a card with several questions.
    public func answer(_ message: Message.ID, _ part: Int, with words: String?, choices: [Int]?) {
        guard let m = selection.flatMap({ messages[$0]?.first { $0.id == message } }) else { return }
        var draft = keep.answering[message] ?? Answering(chat: m.chat)
        draft[part] = .init(choices: choices, text: words); keep.answering[message] = draft
    }
    public func changeAnswers(_ message: Message.ID) { if let m = selection.flatMap({ messages[$0]?.first { $0.id == message } }) { changeAnswers(on: m) } }
    public func beginClosing(_ message: Message.ID) { if let m = selection.flatMap({ messages[$0]?.first { $0.id == message } }) { beginClosing(m) } }
    /// It was asked a while ago, and you have read all that was said since.
    public func openAfterMore(_ source: SampleSource) async throws {
        for n in 0..<8 { try await source.say(["The menu works with a controller now.", "Nice. Does it wrap around at the end?", "It does, and the sound follows.", "I’ll try it on the old phone tonight."][n % 4], as: Sample.room.first { $0.name == (n % 2 == 0 ? "Lee" : "Robin") }!, in: "kart") }
        _ = try await source.read("kart", to: nil)
        show("Mika"); await load(); await reload("kart")
        for _ in 0..<50 where chats.first(where: { $0.id == "kart" })?.isUnread == true { try await Task.sleep(for: .milliseconds(20)) }
        selection = restsOnList ? nil : selection; try await Task.sleep(for: .milliseconds(700)); openFromList("kart")
    }
    /// Wren asks something in a chat that isn't open.
    public func ask(_ title: String, in chat: Chat.ID) async {
        guard var asked = chats.first(where: { $0.id == chat }) else { return }
        asked.asks = Asks(message: "ask", title: title, from: Author(Sample.room.first { $0.name == "Wren" }!), count: 1)
        await apply(.changed(asked))
    }
    public func viewChoice(_ n: Int, of message: Message.ID) { let all = choices(of: message); if all.indices.contains(n) { view(all[n].file, of: all[n].message, among: true) } }
}
