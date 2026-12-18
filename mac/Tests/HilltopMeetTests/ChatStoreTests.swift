import XCTest
@testable import HilltopMeet

@MainActor final class ChatStoreTests: XCTestCase {
    private func ready(_ source: SampleSource, file: URL? = nil) async -> ChatStore {
        let store = ChatStore(source: source, file: file)
        await store.load()
        return store
    }
    private func wait(_ what: String, until done: () -> Bool) async {
        for _ in 0..<300 where !done() { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(done(), what)
    }

    func testStartingNeedsOnlyANameAndATitle() async {
        let store = await ready(SampleSource())
        XCTAssertTrue(store.isNew)
        store.keep.name = " Sam "; store.keep.newTitle = "Cabin weekend"
        await store.start()
        XCTAssertEqual(store.selected?.title, "Cabin weekend")
        XCTAssertEqual(store.selected?.me?.name, "Sam")
        XCTAssertNotNil(IconCatalog.entry(named: store.selected?.me?.icon ?? ""))
        XCTAssertEqual(store.keep.newTitle, "")
    }

    func testJoiningPicksAnIconNobodyHereHas() async {
        let source = SampleSource(), store = await ready(source)
        store.keep.name = "Sam"; store.keep.icon = IconCatalog.all.first { $0.kind == .person }!.name
        // The invitation predates Robin choosing the very icon Sam likes.
        await source.offer(Invitation(title: "Garden plans", inviter: "Robin", inviterIcon: store.keep.icon, iconsTaken: [], chat: "g"), link: Sample.link)
        await store.open(link: "hilltop:" + Sample.link)
        XCTAssertEqual(store.joining?.invitation?.title, "Garden plans")
        await store.join()
        XCTAssertNil(store.joining)
        let icons = store.selected!.members.map(\.icon)
        XCTAssertEqual(Set(icons).count, 2, "\(icons)")
    }

    func testALinkThatNoLongerWorksSaysSoAndKeepsTheWayBack() async {
        let store = await ready(SampleSource())
        await store.open(link: Sample.link)
        XCTAssertEqual(store.joining?.problem, "This link does not work. Ask for a new one.")
        await store.open(link: "nonsense")
        XCTAssertNotNil(store.joining?.problem)
    }

    func testLinks() {
        let link = "https://chat.example.org/join#abc"
        for text in [link, " \(link)\n", "hilltop:\(link)", "hilltop-next:\(link)"] { XCTAssertEqual(ChatStore.link(in: text), link) }
        for text in ["", "hello", "file:///join#a", "https://chat.example.org/join", "https://chat.example.org/#a", "hilltop:rm"] { XCTAssertNil(ChatStore.link(in: text), text) }
    }

    func testATypedLinkWaitsUntilItIsWhole() {
        let secret = String(repeating: "a", count: 43), link = "https://chat.example.org/join#"
        XCTAssertFalse(ChatStore.isWhole(link + secret.dropLast()))
        XCTAssertTrue(ChatStore.isWhole(link + secret))
    }

    func testAFailedSendGivesTheWordsBack() async {
        let source = Sample.source(), store = await ready(source)
        store.keep.drafts["garden"] = "On my way"; store.reply(to: "g4")
        await source.fail(with: ChatProblem(code: "failed", message: "No."))
        await store.send()
        XCTAssertEqual(store.keep.drafts["garden"], "On my way")
        XCTAssertEqual(store.keep.replies["garden"], "g4")
        XCTAssertEqual(store.problem, "No.")
        XCTAssertFalse(store.messages["garden"]!.contains { $0.text == "On my way" })
        await source.fail(with: nil)
        await store.send()
        XCTAssertEqual(store.messages["garden"]?.filter { $0.text == "On my way" }.count, 1)
        XCTAssertEqual(store.messages["garden"]?.last?.replyTo?.id, "g4")
        XCTAssertNil(store.keep.drafts["garden"])
    }

    func testEarlierPagesSurviveNewMessages() async throws {
        let room = Sample.garden, robin = room.members[0]
        let author = Author(seat: robin.seat, name: robin.name, label: robin.label)
        let long = (1...1_250).map { Message(id: "n\($0)", chat: "garden", pos: Int64($0), at: Int64($0), kind: "message", from: author, text: "Note \($0)") }
        var chat = room; chat.head = 1_250
        let source = SampleSource(name: "Sam", chats: [chat], messages: ["garden": long]), store = await ready(source)
        for _ in 0..<11 { await store.loadEarlier("garden") }
        XCTAssertEqual(store.messages["garden"]?.count, 1_200)
        try await source.say("One more", as: robin, in: "garden")
        await store.reload("garden")
        XCTAssertEqual(store.messages["garden"]?.count, 1_201)
        XCTAssertEqual(store.messages["garden"]?.first?.text, "Note 51")
        XCTAssertEqual(store.hasEarlier["garden"], true)
        XCTAssertEqual(store.messages["garden"]?.compactMap(\.pos), (51...1_251).map(Int64.init))
    }

    func testYourMessageShowsOnceWhenItArrivesBeforeTheReply() async throws {
        let source = Sample.source(), store = await ready(source)
        await source.hold(true)
        store.keep.drafts["garden"] = "ok"
        let first = Task { await store.send() }
        await wait("the first is on its way") { store.messages["garden"]?.filter { $0.text == "ok" }.count == 1 }
        store.keep.drafts["garden"] = "ok"
        let second = Task { await store.send() }
        await wait("so is the second") { store.messages["garden"]?.filter { $0.text == "ok" }.count == 2 }
        // Both reach the chat, and a refresh sees them before either send has answered.
        for _ in 0..<200 { if await source.holding == 2 { break }; try await Task.sleep(for: .milliseconds(5)) }
        await store.reload("garden")
        XCTAssertEqual(store.messages["garden"]?.filter { $0.text == "ok" }.count, 2)
        XCTAssertFalse(store.messages["garden"]!.contains { $0.id.hasPrefix("sending-") })
        await source.hold(false)
        await first.value; await second.value
        XCTAssertEqual(store.messages["garden"]?.filter { $0.text == "ok" }.count, 2)
    }

    func testReplyStepsBackThroughMessages() async {
        let store = await ready(Sample.source())
        store.replyToPrevious(); XCTAssertEqual(store.keep.replies["garden"], "g6")
        store.replyToPrevious(); XCTAssertEqual(store.keep.replies["garden"], "g5")
    }

    func testMessagesArriveAndAreReadOnlyWhileWatching() async throws {
        let source = Sample.source(), store = await ready(source)
        let running = Task { await store.run() }
        defer { running.cancel(); store.stop() }
        await wait("chats load") { store.selected?.id == "garden" }
        let lee = store.selected!.members.first { $0.name == "Lee" }!
        try await Task.sleep(for: .milliseconds(50))
        try await source.say("Soil is here", as: lee, in: "garden")
        await wait("the message shows") { store.messages["garden"]?.last?.text == "Soil is here" }
        await wait("it is unread") { store.selected?.unread == 1 }
        store.isWatching = true
        await wait("looking reads it") { store.selected?.unread == 0 }
    }

    func testLeavingKeepsTheChatUntilDeleted() async {
        let store = await ready(Sample.source())
        await store.leave()
        XCTAssertEqual(store.selected?.isActive, false)
        XCTAssertFalse(store.messages["garden"]!.isEmpty)
        await store.forget()
        XCTAssertFalse(store.chats.contains { $0.id == "garden" })
        XCTAssertNotNil(store.selected)
    }

    func testInvitationsCanBeFoundAndRevoked() async {
        let store = await ready(Sample.source())
        let link = await store.makeLink(sharingEverything: false)
        store.showsInfo = true
        await wait("the invitation is listed") { store.links["garden"]?.count == 1 }
        await store.revoke(link!)
        await wait("it is gone") { store.links["garden"]?.isEmpty == true }
    }

    func testDraftsSurviveAQuit() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("window.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let store = await ready(Sample.source(), file: file)
        store.keep.drafts["garden"] = "Half a thought"
        store.stop()
        let again = await ready(Sample.source(), file: file)
        XCTAssertEqual(again.keep.drafts["garden"], "Half a thought")
        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
    }
}
