import XCTest
@testable import HilltopMeet

/// Where agents wait for their name, a thread's box has the name of the one you're about to answer, and a message nobody has seen says so.
@MainActor final class AgentNamesTests: XCTestCase {
    private let box = "kart/k4"
    private func member(_ name: String) -> Member { Sample.room.first { $0.name == name }! }
    private func open(_ source: SampleSource = Sample.source(), file: URL? = nil) async -> ChatStore { let store = ChatStore(source: source, file: file); await store.load(); return store }
    private func wait(_ what: String, _ done: () -> Bool) async {
        for _ in 0..<200 where !done() { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(done(), what)
    }

    func testHelloOnlyTakesAnEmptyBoxOnThatArrival() async throws {
        let source = Sample.hello(), store = await open(source)
        let hello = try XCTUnwrap(store.hello(in: "kart"))
        func stale() {
            let before = store.keep
            store.sayHello(hello, in: "kart")
            XCTAssertEqual(store.keep, before)
        }
        store.write(" ", in: "kart"); stale(); store.write("", in: "kart")
        store.files.adding["kart"] = 1; stale(); store.files.adding["kart"] = nil
        store.keep.files["kart"] = [WaitingFile(name: "turn.jpg", size: 7)]; stale(); store.keep.files["kart"] = nil
        store.keep.edits["kart"] = Edit(message: "k1", text: "change"); stale(); store.keep.edits["kart"] = nil
        store.openThread("k1"); stale(); store.closeThread()
        store.selection = Sample.others.first!.id; stale()
        store.selection = "kart"; await store.reload("kart")
        store.messages["kart"]?.removeLast(); stale(); await store.reload("kart")
        store.sayHello(hello, in: "kart")
        XCTAssertEqual(store.keep.drafts["kart"], hello.text)
        store.write("", in: "kart")
        let saved = try JSONEncoder().encode(store.keep)
        store.keep = try JSONDecoder().decode(Keepsake.self, from: saved)
        XCTAssertNil(store.hello(in: "kart")); stale()
    }

    func testTheNameIsThereAndGoesForGood() async {
        let store = await open()
        store.reply(to: "k4")
        XCTAssertEqual(store.keep.drafts[box], "@Finch ")
        XCTAssertTrue(store.isBlank(in: box)); await store.send(in: "k4")
        XCTAssertEqual(store.sends[box], nil, "a name alone is no message"); XCTAssertEqual(store.keep.drafts[box], "@Finch ")
        // Left alone, it makes way. One press of delete takes all of it.
        store.closeThread(); store.reply(to: "k5"); XCTAssertEqual(store.keep.drafts["kart/k5"], "@Juniper ")
        store.closeThread(); store.reply(to: "k4"); store.write("@Finch", in: box)
        XCTAssertNil(store.keep.drafts[box])
        store.reply(to: "k4"); store.closeThread(); store.reply(to: "k4"); await store.reload(box)
        XCTAssertNil(store.keep.drafts[box], "it never comes back by itself")
        // Typed by hand it is a message like any other.
        store.write("@Finch", in: box); XCTAssertFalse(store.isBlank(in: box))
    }

    func testOnlyWhereYouAnswerAnAgentAndHaveWrittenNothing() async {
        let store = await open()
        store.keep.drafts[box] = "I have an idea"; store.reply(to: "k4"); XCTAssertEqual(store.keep.drafts[box], "I have an idea")
        store.reply(to: "k1"); await store.reload("kart/k1"); XCTAssertNil(store.keep.drafts["kart/k1"], "Robin spoke last there")
        store.setPaused("kart", false); await wait("they don't wait") { store.selected?.canHushAgents == true }
        store.reply(to: "k5"); await store.reload("kart/k5"); XCTAssertNil(store.keep.drafts["kart/k5"], "here they answer without it")
    }

    /// A conversation with an agent goes on: when it answers what you named it in, the empty box has its name again.
    func testItGoesOn() async throws {
        let source = Sample.source(), store = await open(source); await store.run(); defer { store.stop() }
        store.reply(to: "k4"); store.write("@Finch and with 0.8?", in: box); await store.send(in: "k4")
        XCTAssertNil(store.keep.drafts[box])
        await wait("it knows who was named") { store.messages[self.box]?.last?.names("Robin/Finch") == true }
        try await source.say("Then it understeers.", as: member("Finch"), in: "kart", replyingTo: "k4")
        await wait("the name is there") { store.keep.drafts[self.box] == "@Finch " }
        store.write("", in: box)
        try await source.say("Shall I try 0.75?", as: member("Finch"), in: "kart", replyingTo: "k4")
        await wait("it came") { store.messages[self.box]?.last?.text == "Shall I try 0.75?" }
        XCTAssertNil(store.keep.drafts[box])
    }

    func testTheNameSurvivesTheAppAndTheTextView() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("hilltop-names-\(UUID().uuidString)"), file = folder.appendingPathComponent("window.json")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = await open(file: file); store.reply(to: "k4"); store.stop()
        let again = await open(file: file); XCTAssertEqual(again.keep.drafts[box], "@Finch "); XCTAssertTrue(again.isBlank(in: box))
        var written = Written(); written.show("@Finch "); XCTAssertEqual(written.markdown(), "@Finch ")
    }

    /// The name left alone is of whoever you chose to answer, in a thread that is open as well.
    func testTheNameFollowsTheReply() async throws {
        let source = Sample.source(), store = await open(source), box = "kart/k1"
        try await source.say("I can.", as: member("Wren"), in: "kart", replyingTo: "k1", alsoToChat: true)
        try await source.say("So can I.", as: member("Finch"), in: "kart", replyingTo: "k1", alsoToChat: true)
        try await source.say("Me too.", as: member("Robin"), in: "kart", replyingTo: "k1", alsoToChat: true)
        await store.reload("kart")
        func reply(to words: String) { store.reply(to: store.messages["kart"]!.first { $0.text == words }!.id) }
        reply(to: "I can."); XCTAssertEqual(store.keep.drafts[box], "@Wren "); await store.reload(box)
        reply(to: "So can I."); XCTAssertEqual(store.keep.drafts[box], "@Finch ")
        reply(to: "Me too."); XCTAssertNil(store.keep.drafts[box], "Robin needs no name")
        reply(to: "I can."); store.write("@Wren Yes", in: box); reply(to: "So can I.")
        XCTAssertEqual(store.keep.drafts[box], "@Wren Yes", "what you wrote stays")
        store.keep.drafts[box] = nil; store.closeThread()
        store.keep.named[box] = nil; reply(to: "Me too."); await store.reload(box)
        XCTAssertNil(store.keep.drafts[box], "also when it opens with it")
    }

    /// The apps show a name where the command takes it as one.
    func testNamesAreShownWhereTheyCount() {
        func shown(_ text: String) -> [String] {
            let words = MessageBlock.inline(text)
            return words.mentions(of: ["Wren", "Mary", "Mary Ann"]).map { String(words[$0].characters) }
        }
        XCTAssertEqual(shown("@wren, (@Wren) and **@Mary Ann**"), ["@wren", "@Wren", "@Mary Ann"])
        XCTAssertEqual(shown("`a`@Wren"), ["@Wren"])
        for text in ["sam@wren.example", "7@Wren", "@Wrens", "Use `@wren/tools`", "`one\n@Wren`"] { XCTAssertEqual(shown(text), [], text) }
    }

    func testAnAnswerInTheThreadIsASign() {
        let chat = Sample.kart, finch = member("Finch"), me = chat.me!
        func author(_ m: Member) -> Author { Author(seat: m.seat, agent: m.agent, name: m.name, label: m.label, mine: m.mine) }
        var first = Sample.kartTalk[0], ask = Sample.kartTalk.last!, answer = ask
        ask.id = "k8"; ask.thread = first.id; ask.inChat = true; ask.mentions = [author(finch)]; ask.seenByRefs = []; ask.replies = nil
        answer.id = "k9"; answer.thread = first.id; answer.inChat = false; answer.pos = ask.pos! + 1; answer.from = author(finch)
        let later = ask.date.addingTimeInterval(61)
        func says(_ from: [Member], thread: [Message] = []) -> String? {
            first.replies = Replies(count: 2, lastAt: ask.at, from: from.map(author))
            return chat.overlooked(in: [first, ask], thread: { _ in thread }, at: later)?.words
        }
        XCTAssertEqual(says([me, finch]), "Finch hasn’t seen this yet", "it spoke before you did")
        XCTAssertNil(says([finch, me]))
        XCTAssertNil(says([me, finch], thread: [first, ask, answer]), "you said more since")
        // An edit wakes nobody, so nobody is late for it.
        ask.edited = true; XCTAssertNil(says([me, finch])); XCTAssertNil(chat.looksAgain(in: [ask], at: ask.date))
    }

    func testWhoHasNotSeenIt() throws {
        var chat = Sample.kart, ask = Sample.kartTalk.last!
        let finch = member("Finch"), wren = member("Wren"), later = ask.date.addingTimeInterval(61)
        func author(_ m: Member) -> Author { Author(seat: m.seat, agent: m.agent, name: m.name, label: m.label) }
        ask.mentions = [author(wren), author(finch), author(member("Robin"))]; ask.seenByRefs = [.init(seat: "Robin")]
        func says(_ m: Message, _ now: Date, then after: [Message] = []) -> String? { chat.overlooked(in: [m] + after, at: now)?.words }
        XCTAssertNil(says(ask, ask.date.addingTimeInterval(59)), "not before a minute")
        XCTAssertEqual(chat.looksAgain(in: [ask], at: ask.date), ask.date.addingTimeInterval(60)); XCTAssertNil(chat.looksAgain(in: [ask], at: later))
        XCTAssertEqual(says(ask, later), "Finch and Wren haven’t seen this yet")
        let remote = try XCTUnwrap(chat.members.firstIndex { $0.id == wren.id })
        chat.members[remote].mine = false
        chat.members[remote].yourAgent = true
        XCTAssertFalse(chat.members[remote].isMyAgent)
        XCTAssertEqual(chat.overlooked(in: [ask], at: later)?.yours, ["Wren"])
        var seen = ask; seen.seenByRefs = [.init(seat: wren.seat, agent: wren.agent)]
        XCTAssertEqual(chat.overlooked(in: [seen], at: later)?.yours, [])
        XCTAssertEqual(says(seen, later), "Finch hasn’t seen this yet")
        var answer = ask; answer.id = "k9"; answer.from = author(finch); answer.mentions = nil
        XCTAssertNil(says(seen, later, then: [answer]), "an answer is a sign")
        chat.members[1].replying = [Replying(until: .max)]; XCTAssertNil(says(seen, later), "so are three dots")
        chat.members[1].replying = nil; chat.offline = true; XCTAssertNil(says(ask, later), "nobody can tell without a connection")
        chat.offline = nil; ask.pos = nil; XCTAssertNil(says(ask, later), "it hasn't gone yet")
    }
}
