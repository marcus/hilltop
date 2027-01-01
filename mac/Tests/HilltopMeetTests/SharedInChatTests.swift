import XCTest
@testable import HilltopMeet

@MainActor final class SharedInChatTests: XCTestCase {
    private func until(_ so: () -> Bool) async { for _ in 0..<400 where !so() { try? await Task.sleep(for: .milliseconds(5)) } }
    private func opened(_ talk: [Message]) async -> (ChatStore, SampleSource) {
        var kart = Sample.kart; kart.head = Int64(talk.count); kart.last = talk.last
        let source = SampleSource(name: "Sam", chats: [kart, Sample.others[0]], messages: ["kart": talk], now: { Sample.now })
        let store = ChatStore(source: source)
        await store.run()
        await until { store.phase == .ready }
        store.selection = "kart"; store.showsInfo = true
        await until { store.shared["kart"] != nil }
        return (store, source)
    }
    private func said(_ n: Int, _ text: String, files: [Attachment]? = nil, thread: Message.ID? = nil) -> Message {
        Message(id: "k\(n)", chat: "kart", pos: Int64(n), at: Int64(n), kind: "message", from: Sample.kartTalk[0].from, text: text, thread: thread, inChat: thread == nil, files: files)
    }
    private let corner = Attachment(id: "corner", name: "corner.png", type: "image/png", size: 9, picture: true, width: 4, height: 3), laps = Attachment(id: "laps", name: "laps.csv", size: 9)

    func testEachThingShowsWithItsKind() async throws {
        let (store, source) = await opened([
            said(1, "Both", files: [corner, laps]),
            said(2, "See https://github.com/tinykart/hilltop/pull/12, [the plan](https://example.org/plan) and lee@example.org"),
        ])
        defer { store.stop() }
        let list = try XCTUnwrap(store.shared["kart"])
        XCTAssertEqual(list.title, "Pictures, Files and Links")
        XCTAssertEqual(list.kinds.map { list.parts[$0]!.items.map(\.name) }, [["corner.png"], ["laps.csv"], ["hilltop #12", "the plan"]])
        XCTAssertEqual(list.parts[.links]!.items.map { $0.detail(Date(milliseconds: 2)).hasPrefix("example.org, ") }, [false, true], "someone's own words say where they lead")

        try await source.say("And https://example.org/new", as: Sample.kart.members.first { !$0.isMe }!, in: "kart")
        await until { store.shared["kart"]?.parts[.links]?.items.count == 3 }
        XCTAssertEqual(store.shared["kart"]?.parts[.links]?.items.first?.name, "https://example.org/new")
    }

    func testWhatIsDeletedOrEditedAwayGoes() async throws {
        let mine = Sample.kart.members.first(where: \.isMe)!, me = Author(seat: mine.seat, name: mine.name, label: mine.label, mine: true)
        func said(_ n: Int, _ text: String) -> Message { Message(id: "k\(n)", chat: "kart", pos: Int64(n), at: Int64(n), kind: "message", from: me, text: text, inChat: true) }
        let (store, source) = await opened([said(1, "https://example.org/one"), said(2, "https://example.org/two"), said(3, "Hello")])
        defer { store.stop() }
        await store.reload("kart")
        store.delete(try XCTUnwrap(store.messages["kart"]?.first { $0.id == "k1" }))
        await until { store.shared["kart"]?.parts[.links]?.items.count == 1 }
        XCTAssertEqual(store.shared["kart"]?.parts[.links]?.items.map(\.name), ["https://example.org/two"])
        _ = try await source.edit("Never mind", message: "k2", in: "kart")
        await until { store.shared["kart"]?.kinds == [] }
        XCTAssertEqual(store.shared["kart"]?.kinds, [])
    }

    func testAChatWithoutAnyShowsNothing() async {
        let (store, _) = await opened([said(1, "Hello"), said(2, "```\ncurl https://example.org/a\n```")])
        defer { store.stop() }
        XCTAssertEqual(store.shared["kart"]?.kinds, [], "an address in code is code")
    }

    func testOlderOnesFollowAndCodeIsPassedOver() async throws {
        let links = (1...150).map { said($0, "https://example.org/\($0)") }, code = (151...230).map { said($0, "`https://example.org/\($0)`") }
        let (store, _) = await opened(links + code)
        defer { store.stop() }
        XCTAssertEqual(store.shared["kart"]?.parts[.links]?.items.first?.name, "https://example.org/150", "it read on past the code")
        for _ in 0..<5 {
            let had = store.shared["kart"]!.parts[.links]!.read
            store.loadOlderShared(.links, in: "kart")
            await until { store.shared["kart"]!.parts[.links]!.read > had || store.shared["kart"]!.parts[.links]!.before == nil }
        }
        XCTAssertEqual(store.shared["kart"]?.parts[.links]?.items.map(\.name), (1...150).reversed().map { "https://example.org/\($0)" })
        XCTAssertNil(store.shared["kart"]?.parts[.links]?.before)
    }

    func testDecisionsUseBothPositionsAndStayOutOfThePicker() async throws {
        let json = #"{"pictures":[],"links":[],"files":[],"decisions":[{"id":"k3","chat":"kart","thread":"k2","in_chat":false,"pos":3,"closed_pos":84,"at":1000,"title":"**Last turn**","text":"Keep the **lighthouse**."}]}"#
        let decoded: SharedMessages = try CommandSource.read(Data(json.utf8))
        let one = try XCTUnwrap(decoded.decisions.first)
        XCTAssertEqual(one.conclusion, "Keep the lighthouse.")
        XCTAssertEqual(one.detail(Date(milliseconds: 1000)), "Last turn · Today")
        XCTAssertFalse(one.showsInChat)
        XCTAssertEqual(one.closedPos, 84)
        let talk = (1...65).map { n -> Message in
            var m = said(n, "Turn", thread: n == 3 ? "k2" : nil)
            m.question = Question(title: "Turn", closed: .init(by: m.from!, text: "Exit \(n)", at: Int64(1000 - n)))
            return m
        }
        let (store, _) = await opened(talk)
        defer { store.stop() }
        XCTAssertEqual(store.shared["kart"]?.kinds, [])
        XCTAssertEqual(store.shared["kart"]?.parts[.decisions]?.before, 940)
        store.sharedPage = .decisions
        store.loadOlderShared(.decisions, in: "kart")
        await until { store.shared["kart"]?.parts[.decisions]?.before == nil }
        let all = try XCTUnwrap(store.shared["kart"]?.parts[.decisions]?.decisions)
        XCTAssertEqual(all.map(\.id), talk.map(\.id))
        store.go(to: try XCTUnwrap(all.last))
        await until { store.landing?.reading.message == "k65" }
        XCTAssertEqual(store.landing?.reading.message, "k65")
        XCTAssertTrue(store.showsInfo)
        store.go(to: one)
        await until { store.thread != nil }
        XCTAssertEqual(store.thread, "k2")
        XCTAssertEqual(store.landing?.reading.message, "k3")
        XCTAssertFalse(store.showsInfo)
    }

    func testDecisionAppearsOnCloseAndReturnsToInfoOnDelete() async throws {
        var card = said(2, "Last turn")
        card.question = Question(title: card.text)
        let (store, source) = await opened([said(1, "https://example.org"), card])
        defer { store.stop() }
        XCTAssertEqual(store.shared["kart"]?.hasDecisions, false)
        _ = try await source.close(question: card.id, in: card.chat, with: .init(text: "Widen it."))
        await until { store.shared["kart"]?.hasDecisions == true }
        XCTAssertEqual(store.shared["kart"]?.parts[.decisions]?.decisions.first?.conclusion, "Widen it.")
        store.sharedPage = .decisions
        _ = try await source.delete(card.id, in: card.chat)
        await until { store.sharedPage == nil }
        XCTAssertNil(store.sharedPage)
        XCTAssertEqual(store.shared["kart"]?.kinds, [.links])
    }

    func testGoingToAMessage() async throws {
        let talk = [said(1, "Far back", files: [corner])] + (2...300).map { said($0, "Lap \($0)") } + [said(301, "In a thread", files: [laps], thread: "k1")]
        let (store, _) = await opened(talk)
        defer { store.stop() }
        let picture = try XCTUnwrap(store.shared["kart"]?.parts[.pictures]?.items.first), file = try XCTUnwrap(store.shared["kart"]?.parts[.files]?.items.first)
        store.sharedPage = .pictures
        store.go(to: picture.message)
        await until { store.landing != nil }
        XCTAssertEqual(store.readingAt["kart"]?.message, "k1"); XCTAssertEqual(store.messages["kart"]?.first?.id, "k1")
        XCTAssertTrue(store.showsInfo, "the list stays beside the chat on a Mac")
        store.go(to: file.message)
        await until { store.thread != nil }
        XCTAssertEqual(store.thread, "k1"); XCTAssertFalse(store.showsInfo, "the thread takes its place")

        store.closeThread(); store.showsInfo = true
        XCTAssertNil(store.sharedPage, "Chat Info opens at its front")
        store.sharedPage = .files; store.restsOnList = true
        store.go(to: picture.message)
        await until { !store.showsInfo }
        XCTAssertFalse(store.showsInfo, "on an iPhone it covers the chat")
        store.selection = Sample.others[0].id
        XCTAssertNil(store.sharedPage)
    }
}
