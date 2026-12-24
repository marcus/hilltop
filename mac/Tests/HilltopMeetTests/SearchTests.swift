import XCTest
@testable import HilltopMeet

@MainActor final class SearchTests: XCTestCase {
    private func ready(_ source: SampleSource = Sample.source()) async -> ChatStore {
        let store = ChatStore(source: source)
        await store.load()
        return store
    }
    private func search(_ words: String, in store: ChatStore) async {
        store.search = words
        for _ in 0..<300 where store.found == nil && store.searchProblem == nil { try? await Task.sleep(for: .milliseconds(10)) }
    }

    func testReturnOpensTheChatAndAMessageKeepsTheResults() async throws {
        let store = await ready()
        store.selection = "Mika"
        await search("kart", in: store)
        XCTAssertEqual(store.pick, .chat("kart"), "the first result, before you choose")
        store.openPick()
        XCTAssertEqual(store.selection, "kart"); XCTAssertEqual(store.search, ""); XCTAssertNil(store.found); XCTAssertNil(store.pick)

        store.selection = "Mika"
        await search("skid", in: store)
        let found = try XCTUnwrap(store.found?.messages.first)
        XCTAssertEqual(store.picks, [.message(found.id)], "no chat is called that")
        store.movePick(1); store.movePick(1)
        XCTAssertEqual(store.pick, .message(found.id), "it stops at the last")
        store.openPick()
        XCTAssertEqual(store.selection, found.chat); XCTAssertEqual(store.search, "skid"); XCTAssertFalse(store.browsing, "the message box has the keyboard")
    }

    func testAReplyOpensItsThread() async throws {
        let source = Sample.source(), store = await ready(source)
        let robin = try XCTUnwrap(store.chats.first { $0.id == "kart" }?.members.first { $0.name == "Robin" })
        let first = try XCTUnwrap(store.chats.first { $0.id == "kart" }?.last)
        try await source.say("The windmill turns twice", as: robin, in: "kart", replyingTo: first.id)
        store.selection = "Mika"
        await search("windm", in: store)
        let found = try XCTUnwrap(store.found?.messages.first)
        XCTAssertEqual(found.words, [.init(text: "The "), .init(text: "windm", match: true), .init(text: "ill turns twice")])
        store.go(to: found)
        XCTAssertEqual(store.selection, "kart"); XCTAssertEqual(store.thread, first.threadID)
    }

    /// ⌘F shows the field when only the icons did, and folds them again afterwards.
    func testSearchingFromTheIcons() async {
        let store = await ready()
        store.keep.sidebarCollapsed = true
        store.beginSearch()
        XCTAssertFalse(store.keep.sidebarCollapsed); XCTAssertTrue(store.wantsSearch)
        store.endSearch()
        XCTAssertTrue(store.keep.sidebarCollapsed)
        store.keep.sidebarCollapsed = false
        store.beginSearch(); store.endSearch()
        XCTAssertFalse(store.keep.sidebarCollapsed, "it was open already")
    }

    func testAPersonIsNamedUnderTheirChats() async throws {
        let store = await ready()
        store.search = "robin"
        let kart = try XCTUnwrap(store.visibleChats.first { $0.id == "kart" })
        XCTAssertEqual(store.who(in: kart), "Robin")
        store.search = "tiny"
        XCTAssertNil(store.who(in: kart), "its title matched")
    }

    func testChatsAreStillFoundWhenMessagesCannotBe() async {
        let source = Sample.source(), store = await ready(source)
        await source.stopSearch("Search isn’t available right now.")
        await search("tiny", in: store)
        XCTAssertEqual(store.searchProblem, "Search isn’t available right now."); XCTAssertEqual(store.visibleChats.map(\.id), ["kart"])
        store.search = ""
        XCTAssertNil(store.searchProblem)
    }
}
