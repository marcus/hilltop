import XCTest
@testable import HilltopMeet

/// Remembers what was asked, and what was written on standard input.
private actor Recorder: CommandRunner {
    private(set) var asked: [([String], String?)] = []
    let answer: String
    init(answer: String) { self.answer = answer }
    func run(_ arguments: [String], input: String?) -> Data { asked.append((arguments, input)); return Data(answer.utf8) }
    nonisolated func lines(_ arguments: [String]) -> AsyncStream<Data> { AsyncStream { $0.finish() } }
}

@MainActor final class QuestionTests: XCTestCase {
    private func member(_ name: String) -> Member { Sample.room.first { $0.name == name }! }
    private func wait(_ what: String, line: UInt = #line, until done: () -> Bool) async {
        for _ in 0..<400 where !done() { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(done(), what, line: line)
    }
    private func open(_ ask: Sample.Ask) async -> (ChatStore, SampleSource) {
        let looks = ["painterly", "pixel", "flat"].map { Sample.Drawing(name: "\($0).png", url: URL(fileURLWithPath: "/dev/null"), width: 16, height: 10) }
        let source = Sample.question(ask, looks: looks), store = ChatStore(source: source)
        store.now = { Sample.now }
        await store.run(); store.show("kart")
        addTeardownBlock { @MainActor in store.stop() }
        await wait("the chat loads") { store.messages["kart"]?.count == 2 }
        return (store, source)
    }
    private func message(_ store: ChatStore) -> Message { store.messages["kart"]!.first { $0.id == "ask" }! }
    private func question(_ store: ChatStore) -> Question { message(store).question! }
    private func who(_ store: ChatStore, _ choice: Int) -> [String] { question(store).options[choice].who.map(\.name) }

    private static let said = ##"""
    {"id":"m1","chat":"kart","pos":3,"at":1,"kind":"message","from":{"seat":"s1","agent":"Wren","name":"Wren","label":"Wren (Sam's agent)"},"text":"**Which look?**\n\n1. Painterly\n2. Pixel",
     "files":[{"id":"f1","name":"painterly.png","type":"image/png","size":9,"picture":true,"width":16,"height":10,"placed":true},{"id":"f2","name":"notes.txt","type":"text/plain","size":9}],
     "question":{"title":"Which look?","body":"See ![all](file:f1).","choices":[{"text":"**Painterly**","about":"A week","file":"f1","suggested":true,"by":[{"seat":"s2","name":"Robin","label":"Robin"}]},{"text":"Pixel"}],"several":true,
      "for":[{"seat":"s1","name":"Sam","label":"Sam","mine":true},{"seat":"s2","name":"Robin","label":"Robin"}],"asked":2,"answered":1,"otherwise":"I start on Painterly.",
      "answers":[{"from":{"seat":"s2","name":"Robin","label":"Robin"},"choices":[1],"text":"Bold shapes","at":2}],"waiting":true,"pending":true,"can_close":true}}
    """##

    func testReadingWhatTheCommandSays() throws {
        let m: Message = try CommandSource.read(Data(Self.said.utf8)), q = try XCTUnwrap(m.printable.question)
        XCTAssertEqual(q.options.map(\.name), ["Painterly", "Pixel"]); XCTAssertEqual(q.options[0].who.map(\.name), ["Robin"])
        XCTAssertEqual(q.whom?.map(\.name), ["Sam", "Robin"]); XCTAssertEqual(q.answers?.first?.choices, [0]); XCTAssertNil(q.mine)
        XCTAssertEqual([q.takesSeveral, q.waiting, q.pending, q.canClose, q.isOpen], [true, true, true, true, true])
        XCTAssertEqual(m.files?.map { $0.placed == true }, [true, false]); XCTAssertEqual(m.gist, "Which look?")
        XCTAssertTrue(q.introduced.hasPrefix("Question: Which look? See "), q.introduced)
        let closed: Question = try CommandSource.read(Data(#"{"title":"Now?","asked":1,"answered":0,"closed":{"by":{"seat":"s1","agent":"Wren","name":"Wren","label":"Wren"},"text":"Not needed","at":5}}"#.utf8))
        XCTAssertFalse(closed.isOpen); XCTAssertEqual(closed.ending, "Not needed")
        // The command counts choices from 1.
        let went: Question = try CommandSource.read(Data(#"{"title":"Which?","choices":[{"text":"A"},{"text":"B"}],"asked":1,"answered":0,"closed":{"by":{"seat":"s1","name":"Sam","label":"Sam"},"choices":[2],"at":5}}"#.utf8))
        XCTAssertEqual(went.closed?.choices, [1]); XCTAssertEqual(try JSONDecoder().decode(Question.self, from: JSONEncoder().encode(went)), went)
        let chat: Chat = try CommandSource.read(Data(#"{"id":"kart","title":"Tiny Kart","state":"active","members":[],"unread":0,"pending":0,"head":3,"asks":{"message":"m1","title":"Which look?","from":{"seat":"s1","agent":"Wren","name":"Wren","label":"Wren"},"count":1}}"#.utf8))
        XCTAssertEqual(chat.line, "Asks you: Which look?")
    }

    func testWordsInItsNotificationAnswerIt() async throws {
        let (store, source) = await open(.among), said = store.messages["kart"]!.count
        await store.send(HilltopMeet.Answer(chat: "kart", seen: "ask", title: "Wren asks", text: " Flat, but bolder\n"))
        await wait("the card has it") { question(store).mine?.text == "Flat, but bolder" }
        XCTAssertNotEqual(question(store).waiting, true); XCTAssertEqual(store.messages["kart"]?.count, said); XCTAssertTrue(store.keep.answers.isEmpty)
        // It no longer waits, so more words are a message.
        await store.send(HilltopMeet.Answer(chat: "kart", seen: "ask", title: "Wren asks", text: "And soon"))
        await wait("it is in the chat") { store.messages["kart"]?.last?.text == "And soon" }
        XCTAssertEqual(question(store).mine?.text, "Flat, but bolder"); XCTAssertTrue(store.keep.answers.isEmpty)

        // Without a connection it is kept until the question has it.
        let (away, waiting) = await open(.among)
        _ = source; await waiting.hold(true)
        let sending = Task { await away.send(HilltopMeet.Answer(chat: "kart", seen: "ask", title: "Wren asks", text: "Pixel")) }
        await wait("the card shows it") { question(away).mine?.text == "Pixel" }
        XCTAssertEqual(away.keep.answers.count, 1)
        await waiting.hold(false)
        let settled = await sending.value
        XCTAssertFalse(settled); XCTAssertEqual(away.keep.answers.count, 1)
        try await waiting.answer(question: "ask", in: "kart", with: .init(text: "Pixel"), as: waiting.chats().first { $0.id == "kart" }!.me!)
        await wait("it has gone") { away.keep.answers.isEmpty }
    }

    func testTheCommandIsAsked() async throws {
        let runner = Recorder(answer: Self.said), source = CommandSource(runner: runner)
        _ = try await source.answer(question: "m1", in: "kart", with: .init(choices: [0, 2], text: "Both, --please"))
        _ = try await source.answer(question: "m1", in: "kart", with: .init(choices: [1]))
        _ = try await source.answer(question: "m1", in: "kart", with: .init(text: "Neither"))
        _ = try await source.answer(question: "m1", in: "kart", with: .init())
        _ = try await source.answer(question: "m1", in: "kart", with: .init(pass: true))
        _ = try await source.close(question: "m1", in: "kart", with: .init())
        let asked = await runner.asked, head = ["--json", "answer", "kart", "m1", "--local"]
        XCTAssertEqual(asked.map(\.0), [head + ["--choice", "1", "--choice", "3", "-"], head + ["--choice", "2"], head + ["-"], head + ["--take-back"], head + ["--pass"], ["--json", "close", "kart", "m1", "--local"]])
        XCTAssertEqual(asked.map(\.1), ["Both, --please", nil, "Neither", nil, nil, nil])
    }

    func testSeveralGoToTheCommandTogether() async throws {
        let runner = Recorder(answer: Self.said), source = CommandSource(runner: runner)
        _ = try await source.answer(question: "m1", in: "kart", with: .init(text: "Thanks", each: [.init(question: 0, choices: [1]), .init(question: 2, text: "--No")]))
        let asked = await runner.asked
        XCTAssertEqual(asked[0].0, ["--json", "answer", "kart", "m1", "--local", "--from-json"])
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: Data((asked[0].1 ?? "").utf8)) as? NSDictionary)
        XCTAssertEqual(sent, ["text": "Thanks", "each": [["question": 1, "choices": [2]], ["question": 3, "text": "--No"]]] as NSDictionary)
    }

    func testReadingSeveralQuestionsAndNews() throws {
        let q: Question = try CommandSource.read(Data(#"{"title":"Two things","questions":[{"title":"Which?","choices":[{"text":"A"},{"text":"B"}]},{"title":"Why?"}],"asked":2,"answered":1,"answers":[{"from":{"seat":"s2","name":"Robin","label":"Robin"},"each":[{"question":1,"choices":[2]},{"question":2,"text":"Because"}],"at":2}],"mine":{"from":{"seat":"s1","name":"Sam","label":"Sam","mine":true},"each":[{"question":2,"text":"Hm"}],"at":3}}"#.utf8))
        XCTAssertEqual(q.places, [0, 1]); XCTAssertEqual(q.part(0).answers?.first?.choices, [1]); XCTAssertNil(q.part(0).mine); XCTAssertEqual(q.part(1).mine?.words, "Hm"); XCTAssertEqual(q.part(1).spoken.map(\.words), ["Because"])
        XCTAssertEqual(q.foot, "You answered 1 of 2 · 1 of 2 answered"); XCTAssertTrue(q.introduced.hasPrefix("2 questions: Two things"), q.introduced)
        XCTAssertEqual(try JSONDecoder().decode(Question.self, from: JSONEncoder().encode(q)), q)
        let m: Message = try CommandSource.read(Data(##"{"id":"m1","chat":"kart","pos":3,"at":1,"kind":"message","from":{"seat":"s1","name":"Sam","label":"Sam","mine":true},"text":"**Out**","announcement":{"title":"Out","body":"Now","picture":"f1","button":{"text":"Get it","url":"https://example.org/a","host":"example.org"}}}"##.utf8))
        XCTAssertEqual(m.gist, "Out"); XCTAssertTrue(m.isCard); XCTAssertEqual(m.printable.announcement, m.announcement); XCTAssertNotNil(m.announcement?.button?.page)
        XCTAssertNil(Announcement.Link(text: "x", url: "file:///etc", host: "").page)
    }

    /// Each has its own marks and words, and one press of Answer sends them.
    func testSeveralQuestionsAreAnsweredTogether() async throws {
        let (store, _) = await open(.set)
        func m() -> Message { message(store) }
        func send() async { store.sendAnswer(to: m()); await store.reacting?.value }
        store.choose(1, on: m(), 0); store.choose(0, on: m(), 0); store.choose(0, on: m(), 1); store.write(" With bolder shapes ", on: m(), 0)
        XCTAssertEqual(store.marks(on: m(), 0), [0]); XCTAssertEqual(store.marks(on: m()), []); XCTAssertNil(question(store).mine)
        store.stopWriting(on: m(), 0); store.stopWriting(on: m()); XCTAssertEqual(store.words(on: m(), 0), " With bolder shapes ", "Esc loses nothing"); XCTAssertEqual(store.marks(on: m(), 1), [0])
        store.write(on: m(), 2); store.stopWriting(on: m(), 2); XCTAssertEqual(store.response(to: m()).each.count, 2)
        await send()
        XCTAssertTrue(store.keep.answering.isEmpty); XCTAssertEqual(question(store).mine?.each, [.init(question: 0, choices: [0], text: "With bolder shapes"), .init(question: 1, choices: [0])])
        XCTAssertEqual(question(store).waiting, true, "what you skip stays open"); XCTAssertEqual(question(store).answered, 0); XCTAssertNotNil(store.selected?.asks); XCTAssertEqual(question(store).foot, "You answered 2 of 3")

        XCTAssertFalse(m().canPass(in: try XCTUnwrap(store.selected)), "that would take back the other two")
        store.write("Keeper’s Bend", on: m(), 2); XCTAssertFalse(store.isChanging(m()))
        store.choose(1, on: m(), 0); XCTAssertTrue(store.isChanging(m())); store.stopWriting(on: m()); XCTAssertEqual(store.marks(on: m(), 0), [0]); XCTAssertEqual(store.words(on: m(), 2), "Keeper’s Bend", "Cancel leaves what is new")
        await send()
        XCTAssertEqual(question(store).mine?.each?.count, 3); XCTAssertNotEqual(question(store).waiting, true); XCTAssertEqual(question(store).foot, "You answered all three"); await wait("the list no longer asks") { store.selected?.asks == nil }

        store.changeAnswers(on: m()); XCTAssertEqual(store.words(on: m(), 2), "Keeper’s Bend"); XCTAssertFalse(store.hasAnswer(to: m()))
        store.write("Lantern Corner", on: m(), 2); store.stopWriting(on: m(), 2); XCTAssertEqual(store.words(on: m(), 2), "Keeper’s Bend", "Esc leaves that answer as it was")
        store.choose(1, on: m(), 1); store.stopWriting(on: m()); XCTAssertNil(store.keep.answering["ask"]); XCTAssertEqual(store.marks(on: m(), 1), [0], "Cancel leaves all of them")
        store.choose(0, on: m(), 0); store.write("", on: m(), 0); store.choose(0, on: m(), 1); store.write("", on: m(), 2)
        XCTAssertTrue(store.response(to: m()).isNothing); XCTAssertTrue(store.hasAnswer(to: m())); await send()
        XCTAssertNil(question(store).mine, "taken back"); XCTAssertEqual(question(store).waiting, true)
    }

    /// It ends while you write: what you hadn't sent stays at its question.
    func testSeveralQuestionsAreClosed() async throws {
        let (store, source) = await open(.set), place = ChatStore.place("kart", "ask")
        func m() -> Message { message(store) }
        store.choose(1, on: m(), 1); store.write("But dark", on: m(), 0); store.write("Keeper’s Bend", on: m(), 2)
        try await source.close(question: "ask", in: "kart", with: .init(text: "All in.", each: [.init(question: 0, choices: [2])]), as: Author(member("Wren")))
        await wait("it is closed") { !self.question(store).isOpen }
        XCTAssertEqual(question(store).part(0).closed?.choices, [2]); XCTAssertNil(question(store).part(1).closed?.choices); XCTAssertEqual(question(store).foot, "All in.")
        XCTAssertEqual(store.keep.answering["ask"]?.each, [0: .init(text: "But dark"), 2: .init(text: "Keeper’s Bend")])
        store.sendInThread(m()); store.openThread("ask")
        await wait("it is in the thread") { store.messages[place]?.last?.text.hasSuffix("**Which look for the start screen?**\nBut dark\n\n**What is the last corner called?**\nKeeper’s Bend") == true }

        let (mine, _) = await open(.setSome), card = message(mine)
        mine.beginClosing(card); XCTAssertEqual(mine.marks(on: card, 0), []); mine.choose(1, on: card, 0); mine.write("Done", on: card); mine.sendAnswer(to: card)
        await wait("closed") { !self.question(mine).isOpen }
        XCTAssertEqual(question(mine).closed?.each, [.init(question: 0, choices: [1])]); XCTAssertEqual(question(mine).closed?.text, "Done")
    }

    /// Marks and answers, as someone does it.
    private func answer(_ choice: Int, in store: ChatStore) async { store.choose(choice, on: message(store)); store.sendAnswer(to: message(store)); await store.reacting?.value }

    func testAPressOnlyMarksAndAnswerSends() async throws {
        let (store, _) = await open(.asked)
        XCTAssertNotNil(store.selected?.asks)
        store.choose(1, on: message(store)); store.choose(0, on: message(store))
        XCTAssertEqual(store.marks(on: message(store)), [0], "one at a time"); XCTAssertNil(question(store).mine); XCTAssertEqual(who(store, 0), []); XCTAssertNotNil(store.selected?.asks)
        store.choose(0, on: message(store)); XCTAssertNil(store.keep.answering["ask"], "pressing it again leaves the card as it was")
        await answer(1, in: store); XCTAssertEqual(who(store, 1), ["Sam"])
        await wait("nothing waits in the list") { store.selected?.asks == nil }
        await answer(0, in: store)
        await wait("another instead") { self.who(store, 0) == ["Sam"] && self.who(store, 1) == [] && self.question(store).answered == 1 }
        store.choose(0, on: message(store)); XCTAssertEqual(who(store, 0), ["Sam"]); XCTAssertTrue(store.response(to: message(store)).isNothing)
        store.sendAnswer(to: message(store)); await store.reacting?.value
        await wait("taken back") { self.question(store).mine == nil && self.question(store).waiting == true }
        await wait("it asks again") { store.selected?.asks?.title == "Which look for the start screen?" }
    }

    /// An answer is sent whole each time.
    func testTheNoteAndTheChoiceGoTogether() async throws {
        let (store, _) = await open(.asked)
        store.choose(0, on: message(store)); store.write("  With bolder shapes \n", on: message(store)); store.choose(1, on: message(store)); XCTAssertNil(question(store).mine)
        store.stopWriting(on: message(store)); XCTAssertEqual(store.marks(on: message(store)), [1]); XCTAssertEqual(store.words(on: message(store)), "  With bolder shapes \n", "Esc loses nothing")
        await answer(0, in: store)
        XCTAssertEqual(question(store).mine?.choices, [0]); XCTAssertEqual(question(store).mine?.words, "With bolder shapes"); XCTAssertTrue(store.keep.answering.isEmpty, "the field is gone")
        await answer(2, in: store)
        XCTAssertEqual(question(store).mine?.choices, [2]); XCTAssertEqual(question(store).mine?.words, "With bolder shapes", "another choice keeps the note")
        store.write(on: message(store)); XCTAssertEqual(store.words(on: message(store)), "With bolder shapes"); XCTAssertFalse(store.hasAnswer(to: message(store)))
        store.write("Just the sun", on: message(store)); store.choose(1, on: message(store)); store.stopWriting(on: message(store)); XCTAssertEqual(store.marks(on: message(store)), [2]); XCTAssertNil(store.keep.answering["ask"], "Cancel leaves the answer as it was")
        store.write("Just the sun", on: message(store)); store.sendAnswer(to: message(store)); await store.reacting?.value
        // News of the answer before it can still come in.
        await wait("another note keeps the choice") { self.question(store).mine?.choices == [2] && self.question(store).mine?.words == "Just the sun" }
        store.pass(message(store)); await store.reacting?.value
        await wait("you passed") { self.question(store).mine?.pass == true && self.question(store).waiting == nil }
    }

    func testSeveralAreMarkedAndThenSent() async throws {
        let (store, _) = await open(.several)
        store.choose(2, on: message(store)); store.choose(0, on: message(store))
        XCTAssertEqual(store.marks(on: message(store)), [0, 2]); XCTAssertNil(question(store).mine, "marking sends nothing"); XCTAssertTrue(store.hasAnswer(to: message(store)))
        store.choose(2, on: message(store)); store.choose(0, on: message(store)); XCTAssertFalse(store.hasAnswer(to: message(store)))
        store.choose(1, on: message(store)); store.sendAnswer(to: message(store)); await store.reacting?.value
        XCTAssertEqual(question(store).mine?.choices, [1]); XCTAssertFalse(store.hasAnswer(to: message(store)))
        store.choose(1, on: message(store)); XCTAssertTrue(store.hasAnswer(to: message(store))); store.sendAnswer(to: message(store)); await store.reacting?.value
        await wait("with none left it is taken back") { self.question(store).mine == nil }
    }

    func testAnAnswerThatCouldntBeSaidIsNotShown() async throws {
        let (store, source) = await open(.answered), before = question(store)
        await source.fail(with: ChatProblem(code: "failed", message: "That didn’t work."))
        store.write("Hm", on: message(store)); store.choose(1, on: message(store)); store.sendAnswer(to: message(store))
        XCTAssertEqual(store.marks(on: message(store)), [1]); await store.reacting?.value
        XCTAssertEqual(question(store), before); XCTAssertEqual(store.keep.answering["ask"]?.text, "Hm", "the words are still there"); XCTAssertEqual(store.problem, "That didn’t work.")
    }

    /// Someone else's answer that arrives while yours is on its way doesn't take yours off the card.
    func testNewsWhileYoursIsOnItsWay() async throws {
        let (store, source) = await open(.asked), without = message(store)
        await source.hold(true)
        store.choose(0, on: without); store.sendAnswer(to: without)
        var news = without; news.question = without.question!.with(.init(choices: [1]), from: Author(member("Robin")), at: 5)
        await store.apply(.reacted(news))
        XCTAssertEqual(who(store, 0), ["Sam"]); XCTAssertEqual(who(store, 1), ["Robin"]); XCTAssertEqual(question(store).answered, 2)
        await source.hold(false); await store.reacting?.value
        await wait("it stays") { self.who(store, 0) == ["Sam"] }
    }

    func testClosing() async throws {
        let (store, source) = await open(.several), chat = try XCTUnwrap(store.selected)
        XCTAssertTrue(message(store).canPass(in: chat)); XCTAssertFalse(message(store).canEdit(in: chat))
        store.choose(1, on: message(store)); store.write("Wait for me", on: message(store))
        try await source.close(question: "ask", in: "kart", with: .init(choices: [0], text: "It is ready."), as: Author(member("Wren")))
        await wait("it is closed") { !self.question(store).isOpen }
        XCTAssertEqual(question(store).ending, "**Went with Harbor.** It is ready.")
        XCTAssertEqual(store.keep.answering["ask"], Answering(chat: "kart", text: "Wait for me"), "your words stay where they are"); XCTAssertNil(store.keep.drafts[ChatStore.place("kart", "ask")])
        store.choose(1, on: message(store)); XCTAssertNil(question(store).mine); XCTAssertFalse(message(store).canPass(in: chat)); XCTAssertNil(store.selected?.asks)
    }

    /// What you had written can still be said, or left.
    func testWordsForAQuestionThatWasClosed() async throws {
        let (store, source) = await open(.asked), place = ChatStore.place("kart", "ask")
        store.write("With bolder shapes", on: message(store))
        try await source.close(question: "ask", in: "kart", with: .init(choices: [0]), as: Author(member("Wren")))
        await wait("it is closed") { !self.question(store).isOpen }
        store.write("With bolder shapes, please", on: message(store)); store.stopWriting(on: message(store)); XCTAssertEqual(store.words(on: message(store)), "With bolder shapes, please", "you can go on writing")
        await source.fail(with: ChatProblem(code: "failed", message: "That didn’t work."))
        store.sendInThread(message(store)); await wait("it is back") { store.problem == "That didn’t work." }
        XCTAssertEqual(store.words(on: message(store)), "With bolder shapes, please")
        await source.fail(with: nil)
        store.keep.drafts[place] = "Something else"
        store.sendInThread(message(store)); XCTAssertNil(store.keep.answering["ask"])
        store.openThread("ask"); await wait("it is in the thread") { store.messages[place]?.last?.text.hasSuffix("With bolder shapes, please") == true }
        XCTAssertEqual(store.keep.drafts[place], "Something else", "what is in its box stays there")

        let (other, there) = await open(.asked)
        other.write("Hm", on: message(other)); try await there.close(question: "ask", in: "kart", with: .init(), as: Author(member("Wren")))
        await wait("closed there") { !self.question(other).isOpen }
        other.discardWords(on: message(other)); XCTAssertNil(other.keep.answering["ask"])
    }

    /// Closed in the moment before you pressed Answer: the command doesn't take it, and your words are still there.
    func testClosedJustBeforeYouAnswered() async throws {
        let (store, source) = await open(.asked)
        store.choose(0, on: message(store)); store.write("With bolder shapes", on: message(store))
        await source.hold(true); await source.fail(with: ChatProblem(code: "closed", message: "This question is closed."))
        store.sendAnswer(to: message(store))
        var news = message(store); news.question = question(store).with(.init(), from: Author(member("Sam")), at: 5); news.question!.closed = .init(by: Author(member("Wren")), choices: [0], text: nil, at: 6); news.question!.waiting = nil
        await store.apply(.reacted(news)); await store.reacting?.value
        XCTAssertFalse(question(store).isOpen); XCTAssertEqual(store.keep.answering["ask"], Answering(chat: "kart", text: "With bolder shapes"))
        await source.hold(false)
    }

    /// Marks and words say how it ended, and nothing goes before you press the button.
    func testClosingOnTheCard() async throws {
        let (store, _) = await open(.asked), m = message(store)
        await answer(1, in: store)
        store.beginClosing(message(store))
        XCTAssertEqual(store.marks(on: m), [], "it is not your answer"); XCTAssertFalse(store.hasAnswer(to: message(store)))
        store.choose(1, on: m); store.choose(0, on: m); XCTAssertEqual(store.marks(on: m), [0]); XCTAssertTrue(question(store).isOpen); XCTAssertEqual(question(store).mine?.choices, [1])
        store.stopWriting(on: m); XCTAssertNil(store.keep.answering["ask"]); XCTAssertEqual(store.marks(on: message(store)), [1])
        store.beginClosing(message(store)); store.choose(0, on: message(store)); store.write("On the call", on: message(store)); store.sendAnswer(to: message(store))
        await wait("closed") { !self.question(store).isOpen }
        XCTAssertEqual(question(store).ending, "**Went with Painterly.** On the call"); XCTAssertNil(store.keep.answering["ask"]); XCTAssertNil(store.keep.drafts[ChatStore.place("kart", "ask")])
    }

    /// The list says that something is asked, so that is where the chat opens. With something new in it, it opens where it always does.
    func testAChatThatAsksOpensAtTheQuestion() async throws {
        let (store, source) = await open(.asked), robin = member("Robin")
        for n in 0..<60 { try await source.say("More \(n)", as: robin, in: "kart") }
        store.show("Mika"); await store.load(); XCTAssertTrue(store.chats.first { $0.id == "kart" }!.isUnread)
        store.openFromList("kart"); XCTAssertEqual(store.selection, "kart"); XCTAssertNil(store.landing)
        _ = try await source.read("kart", to: nil); store.show("Mika"); await store.load()
        await wait("all is read") { store.chats.first { $0.id == "kart" }?.isUnread == false }

        // It is further back than what is loaded, and comes with what was said around it.
        store.openFromList("kart"); await wait("it opens there") { store.selection == "kart" && store.landing?.reading.message == "ask" }
        XCTAssertEqual(store.readingAt["kart"]?.message, "ask"); XCTAssertTrue(store.messages["kart"]!.contains { $0.id == "ask" }); XCTAssertEqual(store.landing?.asked, true)
        let at = try XCTUnwrap(store.visibleChats.firstIndex { $0.id == "kart" }); store.show(store.visibleChats[at + 1].id); store.step(-1, browsing: true)
        await wait("and again, with the arrow keys") { store.selection == "kart" && store.landing?.count == 2 }; XCTAssertTrue(store.browsing, "the keyboard stays in the list")
        // It can be seen at the end, so the chat is at its end.
        store.scrolled(toBottom: true, in: "kart"); XCTAssertNil(store.landing); XCTAssertNil(store.readingAt["kart"])

        await answer(0, in: store); await wait("it is answered") { store.selected?.asks == nil }
        store.show("Mika"); store.openFromList("kart"); XCTAssertNil(store.landing)
    }

    func testANewQuestionOpensAtItsHeading() async throws {
        let (store, source) = await open(.set), robin = member("Robin"); store.openThread("ask"); store.show("Mika")
        func unread() async { var chat = store.chats.first { $0.id == "kart" }!; chat.unread = 1; await store.apply(.changed(chat)) }
        await unread(); XCTAssertEqual(store.chats.first { $0.id == "kart" }?.last?.id, "ask")
        store.openFromList("kart"); await wait("it opens there") { store.selection == "kart" && store.landing?.reading.message == "ask" }

        store.show("Mika"); await unread(); store.open(notified: "kart")
        await wait("and from its notification") { store.selection == "kart" && store.landing?.count == 2 }; XCTAssertNil(store.thread)

        // What was said after it is new as well, and at the end.
        store.show("Mika"); try await source.say("I like the first one", as: robin, in: "kart"); await store.load()
        XCTAssertEqual(store.chats.first { $0.id == "kart" }?.isUnread, true)
        store.open(notified: "kart"); XCTAssertEqual(store.selection, "kart"); XCTAssertEqual(store.landing?.count, 2)
    }

    /// `asked` hands the keyboard to the message box.
    func testTheFieldHasTheKeyboardUntilItGoes() async throws {
        let (store, _) = await open(.asked), before = store.asked
        store.write(on: message(store)); XCTAssertEqual(store.asked, before)
        store.stopWriting(on: message(store)); XCTAssertEqual(store.asked, before + 1)
        store.beginClosing(message(store)); XCTAssertEqual(store.asked, before + 1)
    }

    func testWhatYouHaveWrittenIsKept() throws {
        var keep = Keepsake(); keep.answering["ask"] = Answering(chat: "kart", choices: [1], text: "Half a thou")
        let back = try JSONDecoder().decode(Keepsake.self, from: JSONEncoder().encode(keep))
        XCTAssertEqual(back.answering["ask"], keep.answering["ask"])
        keep.answering["ask"]?[2] = .init(choices: [0], text: "One of several"); XCTAssertEqual(try JSONDecoder().decode(Keepsake.self, from: JSONEncoder().encode(keep)).answering, keep.answering)
        XCTAssertTrue(try JSONDecoder().decode(Keepsake.self, from: Data(#"{"drafts":{}}"#.utf8)).answering.isEmpty)
    }

    func testThePicturesOfTheChoicesAreNeighbours() async throws {
        let (store, _) = await open(.asked), m = message(store)
        store.view(m.files![1], of: m, among: true)
        XCTAssertEqual(store.gallery.map(\.file.id), ["painterly", "pixel", "flat"]); XCTAssertEqual(store.choice(with: store.viewed!.file, of: m), 1)
        store.viewNext(1); XCTAssertEqual(store.viewed?.file.id, "flat"); store.viewNext(1); XCTAssertEqual(store.viewed?.file.id, "flat"); XCTAssertEqual(store.viewing?.among, true)
        XCTAssertEqual(m.place(of: 0, among: 3, at: 0), "1 of 3 · Wren suggests this")
    }

    func testWordsAndPicturesInTheOrderTheyAreWritten() {
        func files(_ all: (String, String)...) -> QuestionPart { .files(all.map { .init(file: $0.0, words: $0.1) }) }
        XCTAssertEqual(QuestionPart.parts(of: "Two:\n\n![Before](file:a)\n![After](file:b)\n\nWell?"), [.words("Two:"), files(("a", "Before"), ("b", "After")), .words("Well?")])
        XCTAssertEqual(QuestionPart.parts(of: "One\n\nTwo"), [.words("One\n\nTwo")])
        XCTAssertEqual(QuestionPart.parts(of: "See ![the menu](file:a) here"), [.words("See the menu here"), files(("a", ""))])
        XCTAssertEqual(QuestionPart.parts(of: "```\n![no](file:a)\n```"), [.words("```\n![no](file:a)\n```")], "code stays code")
        XCTAssertEqual(QuestionPart.parts(of: "![](https://example.org/x.png)"), [.words("![](https://example.org/x.png)")], "nothing is fetched")
    }

    func testTheFootSaysWhoIsAskedAndThenHowManyAnswered() async {
        let (store, source) = await open(.asked)
        XCTAssertEqual(question(store).foot, "For **you**, **Robin**, and **Finch**. If nobody answers: I start on Painterly.")
        _ = try? await source.answer(question: "ask", in: "kart", with: .init(choices: [1]), as: member("Robin"))
        await wait("Robin's") { self.question(store).answered == 1 }
        XCTAssertFalse(question(store).foot.contains("If nobody")); XCTAssertTrue(question(store).foot.contains("1 of 3 answered"))
        // With one person there is nothing to count.
        var one = question(store); one.asked = 1; one.whom = [one.whom![0]]; one.mine = one.answers![0]
        XCTAssertNil(one.tally)
    }

    func testNotifications() throws {
        let ask: Message = try CommandSource.read(Data(Self.said.utf8))
        let alone = Notice("kart", Wake(title: "Tiny Kart", reason: "message", messages: [ask]))
        XCTAssertEqual(alone?.title, "Wren asks in Tiny Kart"); XCTAssertEqual(alone?.text, "Which look?")
        let two = Notice("kart", Wake(title: "Tiny Kart", reason: "message", messages: [ask, Message(id: "m2", chat: "kart", pos: 4, at: 2, kind: "message", from: ask.from, text: "And hi")]))
        XCTAssertEqual(two?.title, "Tiny Kart"); XCTAssertEqual(two?.text, "Wren asks: Which look?\nWren: And hi")
    }

    /// A folded group still shows the chat that asks.
    func testAFoldedGroupShowsWhoAsks() async {
        let store = ChatStore(source: Sample.groups()); await store.load(); store.show("presets")
        store.keep.folded = ["g-kart"]
        func shows() -> Bool { store.lines.contains { $0.chat?.id == "menu" } }
        XCTAssertFalse(shows()); await store.ask("Which look?", in: "menu"); XCTAssertTrue(shows())
    }
}
