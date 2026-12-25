import XCTest
@testable import HilltopMeet

@MainActor final class ReplyingTests: XCTestCase {
    private final class Clock: @unchecked Sendable { var now = Sample.now }
    private final class Told: Notifying {
        var shown: [Notice] = []
        func ask() {}
        func show(_ notice: Notice) { shown.append(notice) }
        func clear(_ chat: Chat.ID) {}
    }
    private func member(_ name: String) -> Member { Sample.room.first { $0.name == name }! }
    private func wait(_ what: String, line: UInt = #line, until done: () -> Bool) async {
        for _ in 0..<400 where !done() { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(done(), what, line: line)
    }
    private func listening(_ clock: Clock = Clock()) async -> (ChatStore, SampleSource) {
        let source = Sample.source(), store = ChatStore(source: source)
        store.now = { clock.now }
        await store.run(); store.show("kart")
        addTeardownBlock { @MainActor in store.stop() }
        await wait("the chat loads") { store.messages["kart"]?.isEmpty == false }
        return (store, source)
    }
    private func names(_ store: ChatStore, _ thread: String? = nil) -> [String] { store.selected!.replying(in: thread, at: store.now()).map(\.name) }

    func testReadingWhatTheCommandSays() throws {
        func read(_ more: String) throws -> Member {
            try CommandSource.read(Data(#"{"seat":"s1","agent":"Finch","name":"Finch","label":"Finch (Robin's agent)","kind":"agent","owner":"Robin","state":"in","read_to":4\#(more)}"#.utf8))
        }
        XCTAssertNil(try read("").replying)
        XCTAssertEqual(try read(#","replying":[{"until":1797622544460},{"thread":"k1","until":1797622551022,"pending":true,"mood":{"new":[1]}}],"later":7"#).replying,
                       [Replying(until: 1_797_622_544_460), Replying(thread: "k1", until: 1_797_622_551_022, pending: true)])
    }

    func testWhoIsReplyingWhere() {
        let now = Sample.now, soon = now.milliseconds + 1
        var chat = Sample.kart
        func say(_ name: String, _ signs: [Replying]?) { chat.members[chat.members.firstIndex { $0.name == name }!].replying = signs }
        func names(_ thread: String? = nil, at time: Date = now) -> [String] { chat.replying(in: thread, at: time).map(\.name) }
        XCTAssertEqual(names(), [])
        say("Juniper", [Replying(until: soon), Replying(thread: "k1", until: soon + 5000)])
        say("Finch", [Replying(thread: "k1", until: soon)])
        XCTAssertEqual(names(), ["Juniper"]); XCTAssertEqual(names("k1"), ["Finch", "Juniper"], "in the order they joined, whoever said it last")
        XCTAssertEqual(names("k2"), [], "another thread")
        XCTAssertEqual(names("k1", at: now.addingTimeInterval(0.001)), ["Juniper"], "over at the very time it says")
        XCTAssertEqual(names(at: now.addingTimeInterval(0.001)), [])
        // Your own agent is shown once the others can see it too, and you know what you're doing yourself.
        say("Wren", [Replying(until: soon, pending: true)]); say("Sam", [Replying(until: soon)])
        XCTAssertEqual(names(), ["Juniper"])
        say("Wren", [Replying(until: soon)])
        XCTAssertEqual(names(), ["Wren", "Juniper"])
        chat.state = "left"
        XCTAssertEqual(names(), [])
    }

    func testNames() {
        XCTAssertEqual(ReplyingRow.names(["Finch"]), "Finch")
        XCTAssertEqual(ReplyingRow.names(["Finch", "Juniper"]), "Finch and Juniper")
        XCTAssertEqual(ReplyingRow.names(["Finch", "Juniper", "Wren"]), "Finch, Juniper and 1 other")
        XCTAssertEqual(ReplyingRow.names(["Finch", "Juniper", "Wren", "Lee"]), "Finch, Juniper and 2 others")
    }

    /// No event comes when the time is up.
    func testItGoesByItself() async throws {
        let clock = Clock(), (store, source) = await listening(clock), start = clock.now
        try await source.expect(replyFrom: member("Finch"), in: "kart", until: start.addingTimeInterval(0.2))
        try await source.expect(replyFrom: member("Juniper"), in: "kart", until: start.addingTimeInterval(60))
        await wait("both") { self.names(store) == ["Finch", "Juniper"] }
        // The time is this computer's clock, not how long the app has waited.
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(names(store), ["Finch", "Juniper"])
        clock.now = start.addingTimeInterval(1)
        await wait("Finch's is taken out, which draws the chat again") { store.selected?.members.first { $0.name == "Finch" }?.replying == nil }
        XCTAssertEqual(names(store), ["Juniper"])
        // Said again, it lasts longer.
        try await source.expect(replyFrom: member("Finch"), in: "kart", until: start.addingTimeInterval(1.2))
        try await source.expect(replyFrom: member("Finch"), in: "kart", until: start.addingTimeInterval(80))
        await wait("the later time") { store.selected?.members.first { $0.name == "Finch" }?.replying?.map(\.until) == [start.addingTimeInterval(80).milliseconds] }
        clock.now = start.addingTimeInterval(70)
        XCTAssertEqual(names(store), ["Finch"], "Juniper's is over, even before it is taken out")
    }

    func testTheMessageTakesItsPlace() async throws {
        let (store, source) = await listening(), finch = member("Finch")
        for thread in [nil, "k1"] { try await source.expect(replyFrom: finch, in: "kart", thread: thread) }
        try await source.expect(replyFrom: member("Juniper"), in: "kart")
        await wait("in both places") { self.names(store) == ["Finch", "Juniper"] && self.names(store, "k1") == ["Finch"] }
        func arrives(_ id: String, _ thread: String?, inChat: Bool, from who: Member, kind: String = "message") async {
            await store.apply(.message(Message(id: id, chat: "kart", pos: 90, at: 1, kind: kind, from: Author(seat: who.seat, agent: who.agent, name: who.name, label: who.label), text: "Here", thread: thread, inChat: inChat)))
        }
        // Only the message itself, before the command says that the chat changed.
        await arrives("a1", "k2", inChat: false, from: finch)
        await arrives("a2", nil, inChat: true, from: finch, kind: "title")
        await arrives("a3", nil, inChat: true, from: member("Robin"))
        XCTAssertEqual(names(store), ["Finch", "Juniper"], "none of those is Finch's answer here"); XCTAssertEqual(names(store, "k1"), ["Finch"])
        await arrives("a4", "k1", inChat: false, from: finch)
        XCTAssertEqual(names(store, "k1"), []); XCTAssertEqual(names(store), ["Finch", "Juniper"])
        // Those that come in one go are there at once.
        try await Task.sleep(for: .milliseconds(220))
        await arrives("a5", nil, inChat: true, from: finch)
        XCTAssertEqual(names(store), ["Juniper"]); XCTAssertEqual(store.arrival?.id, "a5"); XCTAssertEqual(store.arrival?.from, .dots, "it comes from where Finch was replying")
        // One that is here already, and is only now sent or seen, says nothing about the next.
        try await source.expect(replyFrom: finch, in: "kart")
        await wait("again") { self.names(store) == ["Finch", "Juniper"] }
        store.insert(Message(id: "k4", chat: "kart", pos: 4, at: 1, kind: "message", from: Author(seat: finch.seat, agent: finch.agent, name: finch.name, label: finch.label), text: "I replayed 200 laps"))
        XCTAssertEqual(names(store), ["Finch", "Juniper"])
    }

    func testItIsNotAMessage() async throws {
        let (store, source) = await listening(), told = Told()
        store.notifier = told
        let order = store.chats.map(\.id), was = try XCTUnwrap(store.chats.first { $0.id == "Mika" }), unread = store.unreadTotal, talk = store.messages["kart"]
        try await source.expect(replyFrom: was.members[0], in: "Mika")
        try await source.expect(replyFrom: member("Finch"), in: "kart")
        await wait("it is known") { self.names(store) == ["Finch"] && store.chats.contains { $0.id == "Mika" && !$0.replying(at: store.now()).isEmpty } }
        let now = try XCTUnwrap(store.chats.first { $0.id == "Mika" })
        XCTAssertEqual(store.chats.map(\.id), order); XCTAssertEqual(now.preview, was.preview); XCTAssertEqual(now.isUnread, was.isUnread)
        XCTAssertEqual(store.unreadTotal, unread); XCTAssertEqual(store.messages["kart"], talk); XCTAssertEqual(told.shown, [])
    }
}
