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

    func testDraftPlacesReopenTheRightBoxWithoutDiscardingAnEdit() async throws {
        let store = await ready()
        let root = try XCTUnwrap(store.chat("kart")?.last?.threadID)
        let place = ChatStore.place("kart", root)
        store.keep.drafts = ["kart": "One more lap", place: "@Finch ", "Mika": "  ", "gone": "Old"]
        store.keep.named[place] = "@Finch"
        XCTAssertEqual(store.draftPlaces, ["kart"])
        let picture = WaitingFile(name: "Corner.png", size: 10, width: 30, height: 20)
        store.keep.files[place] = [picture]
        store.keep.edits[place] = Edit(message: "earlier", text: "Keep my correction")
        store.selection = "Mika"
        store.keep.threads["kart"] = "other"
        XCTAssertEqual(store.draftPlaces, ["kart", place])
        store.resumeDraft(place)
        XCTAssertEqual(store.openPlace, place)
        XCTAssertEqual(store.waiting(in: place), [picture])
        XCTAssertEqual(store.keep.unsaved[place]?.first?.text, "Keep my correction")
        store.resumeDraft("kart")
        XCTAssertEqual(store.selection, "kart")
        XCTAssertNil(store.thread)
        XCTAssertEqual(store.keep.drafts["kart"], "One more lap")
        store.keep.files[place] = nil
        XCTAssertEqual(store.draftPlaces, ["kart"])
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
        store.openFound(message: found)
        for _ in 0..<300 where store.landing == nil { try await Task.sleep(for: .milliseconds(10)) }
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

    /// After sleep, one of your own messages can be here before the many that were said ahead of it.
    func testNothingIsMissingBeforeYourOwnMessage() async throws {
        let talk = TalkListTests.talk(300); var kart = Sample.kart; kart.head = 300; kart.last = talk.last
        for reading in [nil, "k120"] {
            let source = SampleSource(name: "Sam", chats: [kart, Sample.others[0]], messages: ["kart": Array(talk[..<150]), Sample.others[0].id: [Sample.others[0].last!]], now: { Sample.now })
            let store = ChatStore(source: source); store.now = { Sample.now }; store.isWatching = true; store.restsOnList = true
            await store.run(); defer { store.stop() }
            store.selection = "kart"
            for _ in 0..<2000 where store.messages["kart"]?.last?.id != "k150" { try? await Task.sleep(for: .milliseconds(5)) }
            await source.missed(Array(talk[150...]), in: "kart"); store.insert(talk[299])
            store.readingAt["kart"] = reading.map { .init(message: $0, at: 0) }
            await store.reload("kart")
            // One that was under way already does it again by itself.
            for _ in 0..<2000 where store.messages["kart"]?.contains(where: { $0.id == "k299" }) != true { try? await Task.sleep(for: .milliseconds(5)) }
            let all = store.messages["kart"]?.compactMap(\.pos) ?? []
            XCTAssertEqual(all, Array((301 - Int64(all.count))...300), "nothing is missing")
            if let reading { XCTAssertEqual(store.readingAt["kart"]?.message, reading); XCTAssertTrue(store.messages["kart"]!.contains { $0.id == reading }, "what you were reading stays") }
        }
    }

    /// What is said while you are far back waits below, and your own words take you to the newest.
    func testWritingAndHearingFarBack() async throws {
        let talk = TalkListTests.talk(300); var kart = Sample.kart; kart.head = 300; kart.unread = 2; kart.last = talk.last
        for i in kart.members.indices where kart.members[i].isMe { kart.members[i].readTo = 298 }
        let source = SampleSource(name: "Sam", chats: [kart, Sample.others[0]], messages: ["kart": talk, Sample.others[0].id: [Sample.others[0].last!]], now: { Sample.now })
        let store = ChatStore(source: source); store.now = { Sample.now }; store.isWatching = true; store.restsOnList = true
        await store.run(); defer { store.stop() }
        store.selection = Sample.others[0].id
        func until(_ so: () -> Bool) async { for _ in 0..<2000 where !so() { try? await Task.sleep(for: .milliseconds(5)) } }
        store.openFound(message: FoundMessage(chat: "kart", title: "Tiny Kart", id: "k100", pos: 100, at: 0, from: talk[0].from!, thread: "k100", inChat: true, words: []))
        await until { store.landing != nil }
        XCTAssertEqual(store.selection, "kart"); XCTAssertEqual(store.readingAt["kart"]?.message, "k100")
        try await source.say("Is anyone there?", as: kart.members.first { !$0.isMe }!, in: "kart")
        // The chat says so after the message has come.
        await until { store.selected?.unread != 2 }
        XCTAssertEqual(store.selected?.unread, 3, "nobody has read them")
        XCTAssertEqual(store.messages["kart"]?.last?.id, "k150", "it would look as if it came right after")
        store.keep.drafts["kart"] = "I am"
        await store.send()
        await until { store.messages["kart"]?.contains { $0.text == "Is anyone there?" } == true }
        XCTAssertEqual(store.messages["kart"]?.suffix(3).map { String($0.text.prefix(4)) }, ["300.", "Is a", "I am"])
        let all = store.messages["kart"]?.compactMap(\.pos) ?? []
        XCTAssertEqual(all.last, 302); XCTAssertEqual(all, Array((302 - Int64(all.count) + 1)...302), "nothing is missing on the way there")
        XCTAssertNil(store.hasLater["kart"]); XCTAssertNil(store.readingAt["kart"])
    }

    /// Where the words are in a message, for one that is taller than the window.
    func testWhereTheWordsAre() throws {
        let code = (1...60).map { "lap(\($0))" }.joined(separator: "\n")
        let text = "# Notes\nThe corner.\n\n- One lap\n- The *wind*mill\n\n```\n\(code)\n```\n| a | b |\n|--|--|\n| gate | 2 |\n\nUnlapped. Lap it."
        func at(_ words: String) -> SoughtPart? { SoughtPart.of(words, in: text) }
        XCTAssertEqual(at("the corner"), SoughtPart(block: 1, part: 0)); XCTAssertEqual(at("the windmill"), SoughtPart(block: 2, item: 1, part: 0))
        XCTAssertEqual(at("lap")?.item, 0, "the first one that begins a word")
        let deep = try XCTUnwrap(at("lap(45)")); XCTAssertEqual(deep.block, 3); XCTAssertEqual(deep.part, 44.5 / 60, accuracy: 0.001); XCTAssertEqual(deep.folded, code, "it shows only once the code is open")
        XCTAssertNil(at("lap(3)")?.folded); XCTAssertEqual(at("gate")?.part, 0.75); XCTAssertEqual(at("mill")?.block, 2, "inside a word when it begins none"); XCTAssertNil(at("ghost"))
        let long = SoughtPart.of("end", in: String(repeating: "word ", count: 400) + "end"); XCTAssertEqual(try XCTUnwrap(long).part, 1, accuracy: 0.05)
    }
}
