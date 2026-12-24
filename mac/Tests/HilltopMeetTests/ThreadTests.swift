import XCTest
@testable import HilltopMeet

@MainActor final class ThreadTests: XCTestCase {
    private func ready(_ source: ChatSource, _ file: URL? = nil) async -> ChatStore {
        let store = ChatStore(source: source, file: file)
        await store.load()
        return store
    }
    private func wait(_ what: String, line: UInt = #line, until done: () -> Bool) async {
        for _ in 0..<400 where !done() { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(done(), what, line: line)
    }
    private func member(_ name: String) -> Member { Sample.room.first { $0.name == name }! }
    private func texts(_ store: ChatStore, _ place: String) -> [String] { store.messages[place]?.map(\.text) ?? [] }

    func testPreferredThreadWidthSurvivesNarrowWindowsAndRelaunch() throws {
        let wide = ThreadWidth(available: 1200), narrow = ThreadWidth(available: 496)
        XCTAssertEqual(wide.fit(nil), 420)
        XCTAssertEqual(wide.fit(100), 288)
        XCTAssertEqual(wide.fit(900), 640)
        XCTAssertEqual(ThreadWidth(available: 800).fit(640), 480, "room for the chat")
        var keep = Keepsake()
        keep.threadWidth = wide.fit(520)
        XCTAssertEqual(narrow.fit(keep.threadWidth), 248, "share the smallest window")
        let saved = try JSONEncoder().encode(keep)
        let reopened = try JSONDecoder().decode(Keepsake.self, from: saved)
        XCTAssertEqual(wide.fit(reopened.threadWidth), 520)
    }

    func testAReplyOpensAThreadBesideTheChat() async {
        let store = await ready(Sample.source())
        XCTAssertEqual(store.messages["kart"]?.map(\.id), ["k1", "k2", "k4", "k5", "k6"], "replies are not in the chat")
        XCTAssertEqual(store.messages["kart"]?.first?.replies?.label, "3 replies")
        store.keep.drafts["kart"] = "For the chat"
        store.showsInfo = true
        store.reply(to: "k1")
        XCTAssertFalse(store.showsInfo, "one panel at a time")
        await wait("the replies load") { store.messages["kart/k1"]?.map(\.id) == ["k1", "k3", "k7", "k8"] }

        // Each place keeps its own words, and they go where they were written.
        store.keep.drafts["kart/k1"] = "For the thread"
        await store.send(in: "k1")
        XCTAssertEqual(store.messages["kart/k1"]?.last?.text, "For the thread")
        XCTAssertFalse(texts(store, "kart").contains("For the thread"))
        XCTAssertEqual(store.keep.drafts, ["kart": "For the chat"])

        // ⌘R starts at the newest message and goes back.
        store.replyToPrevious(); XCTAssertEqual(store.thread, "k1", "nothing is earlier than the first")
        store.closeThread()
        store.replyToPrevious(); XCTAssertEqual(store.thread, "k6")
        store.replyToPrevious(); XCTAssertEqual(store.thread, "k5")
        XCTAssertEqual(store.messages["kart/k5"]?.map(\.id), ["k5"], "the message is there at once")
        store.showsInfo = true
        XCTAssertNil(store.thread)
    }

    func testAlsoSendingToTheChat() async {
        let source = Sample.source(), store = await ready(source)
        store.reply(to: "k1")
        await wait("it opens") { store.messages["kart/k1"]?.count == 4 }
        store.keep.drafts["kart/k1"] = "Both, then"; store.keep.alsoToChat = ["kart/k1"]
        await source.fail(with: ChatProblem(code: "failed", message: "No."))
        await store.send(in: "k1")
        XCTAssertEqual(store.keep.drafts["kart/k1"], "Both, then")
        XCTAssertEqual(store.keep.alsoToChat, ["kart/k1"], "the choice comes back with the words")
        XCTAssertEqual(store.problem(in: "k1"), "No."); XCTAssertNil(store.problem(in: nil), "the thread says so")
        store.closeThread()
        XCTAssertEqual(store.problem(in: nil), "No.", "nobody would see it in there")
        store.reply(to: "k1")
        await source.fail(with: nil)
        await source.hold(true)
        let sending = Task { await store.send(in: "k1") }
        await wait("it shows in both at once") { ["kart", "kart/k1"].allSatisfy { self.texts(store, $0).last == "Both, then" } }
        XCTAssertTrue(store.keep.alsoToChat.isEmpty, "the next reply stays in the thread unless you say so")
        for _ in 0..<200 { if await source.holding == 1 { break }; try? await Task.sleep(for: .milliseconds(5)) }
        for place in ["kart", "kart/k1"] {
            await store.reload(place)
            XCTAssertEqual(texts(store, place).filter { $0 == "Both, then" }.count, 1, place)
        }
        await source.hold(false); await sending.value
        for place in ["kart", "kart/k1"] { XCTAssertEqual(texts(store, place).filter { $0 == "Both, then" }.count, 1, place) }
    }

    func testReadingTheChatLeavesNewRepliesToFind() async throws {
        let source = Sample.source(), store = await ready(source)
        let running = Task { await store.run() }
        defer { running.cancel(); store.stop() }
        try await Task.sleep(for: .milliseconds(50))
        store.isWatching = true
        try await source.say("The tuning is in.", as: member("Wren"), in: "kart", replyingTo: "k6")
        await wait("the chat says so") { store.newReplies.map(\.id) == ["k6"] && store.messages["kart"]?.last?.replies?.isUnread == true }
        XCTAssertEqual(store.selected?.unread, 1)
        XCTAssertFalse(texts(store, "kart").contains("The tuning is in."))
        // It can be found from another chat too.
        store.show("Mika")
        XCTAssertTrue(store.hasNewReplies)
        await store.openNewReplies()
        XCTAssertEqual(store.selection, "kart"); XCTAssertEqual(store.thread, "k6")
        await wait("opening it reads it") { store.selected?.unread == 0 && !store.hasNewReplies && store.messages["kart"]?.last?.replies?.isUnread == false }
        XCTAssertEqual(store.newFrom["kart/k6"], 8, "the line above the new reply stays")

        // While the thread is scrolled back, what arrives waits.
        store.scrolled(toBottom: false, in: "kart/k6")
        try await source.say("And tested.", as: member("Wren"), in: "kart", replyingTo: "k6")
        await wait("it arrives") { self.texts(store, "kart/k6").last == "And tested." && store.selected?.unread == 1 }
        XCTAssertTrue(store.newReplies.isEmpty, "you have it open")
        store.scrolled(toBottom: true, in: "kart/k6")
        await wait("then it is read") { store.selected?.unread == 0 }
    }

    /// What was said in the open thread while nobody was listening starts below a line there, as it does in a chat.
    func testMissedRepliesGetALineAndNewOnesDoNot() async throws {
        let clock = Clock(), source = SampleSource(name: "Sam", chats: [Sample.kart], messages: ["kart": Sample.kartTalk], now: { clock.now }), store = await ready(source)
        let start = clock.now, place = "kart/k1", wren = member("Wren")
        func say(_ text: String) async throws { try await source.say(text, as: wren, in: "kart", replyingTo: "k1") }
        /// It is here, and the command knows it has been read.
        func read(_ text: String) -> Bool {
            guard let list = store.messages[place], list.last?.text == text, let replies = list.first?.replies else { return false }
            return replies.count == list.count - 1 && !replies.isUnread
        }
        store.now = { start }; store.isWatching = true
        store.reply(to: "k1")
        await store.run()
        defer { store.stop() }
        await wait("the thread is read") { read(Sample.kartTalk.first { $0.id == "k8" }!.text) }
        clock.now = start.addingTimeInterval(1)
        try await say("Good to see you")
        await wait("it is read") { read("Good to see you") }
        XCTAssertNil(store.newFrom[place], "you were there when it was said")
        let after = try XCTUnwrap(store.messages[place]?.last?.pos)
        clock.now = start.addingTimeInterval(-60)
        try await say("Are you there?")
        await wait("the line above a reply that arrives late") { store.newFrom[place] == after && read("Are you there?") }
        // The next one was missed as well. The line stays above the first.
        try await say("The corner is fixed.")
        await wait("the second is read") { read("The corner is fixed.") }
        XCTAssertEqual(store.newFrom[place], after)
        XCTAssertNil(store.newFrom["kart"], "the chat has nothing new")

        let late = try XCTUnwrap(store.messages[place]?.last?.pos)
        store.stop(); store.isWatching = false
        clock.now = start.addingTimeInterval(60)
        try await say("Back yet?")
        store.now = { start.addingTimeInterval(120) }; store.isWatching = true
        await store.run()
        await wait("the line above replies from while it was away") { store.newFrom[place] == late && read("Back yet?") }
    }
    private final class Clock: @unchecked Sendable { var now = Date(timeIntervalSince1970: 1_800_000_000) }

    /// A reply can be on screen before the command has said what is new in its thread. Reading it then would lose the line.
    func testAReplyIsReadOnceItsThreadIsUpToDate() async throws {
        let source = Sample.source(), store = await ready(source)
        store.reply(to: "k1"); store.isWatching = true
        await wait("the thread is there") { store.messages["kart/k1"]?.count == 4 }
        try await source.say("Are you there?", as: member("Wren"), in: "kart", replyingTo: "k1")
        let all = try await source.messages("kart", thread: "k1", before: nil, limit: 100), said = try XCTUnwrap(all.last)
        store.insert(said); store.scrolled(toBottom: true, in: "kart/k1")
        try await Task.sleep(for: .milliseconds(50))
        let waiting = await source.threads(in: "kart").first?.replies?.unread
        XCTAssertEqual(waiting, 1, "it isn't read yet")
        await store.reload("kart/k1")
        await wait("now it is") { store.messages["kart"]?.first?.replies?.isUnread == false }
    }

    /// All that is new can be in a thread. Then the chat has no line, and the next thing said there doesn't get one either.
    func testNewRepliesPutNoLineInTheChat() async throws {
        let source = Sample.source()
        try await source.say("The tuning is in.", as: member("Wren"), in: "kart", replyingTo: "k6")
        let store = await ready(source)
        XCTAssertEqual(store.selection, "kart"); XCTAssertEqual(store.selected?.unread, 1)
        await wait("no line") { store.messages["kart"] != nil && store.newFrom["kart"] == nil }
        store.show("Mika"); store.show("kart")
        await wait("nor the next time") { store.newFrom["kart"] == nil }
        try await source.say("Lunch?", as: member("Wren"), in: "kart")
        store.show("Mika"); await store.load(); store.show("kart")
        await wait("a new message gets one") { store.newFrom["kart"] != nil }
    }

    /// An iPhone may still show the chat or the thread you just left when you open it again, scrolled up as it was. Only the screen can say it is at the end.
    func testComingStraightBackReadsNothingOnAnIPhone() async throws {
        let source = Sample.source(), store = ChatStore(source: source)
        store.restsOnList = true; store.isWatching = true
        let running = Task { await store.run() }
        defer { running.cancel(); store.stop() }
        await wait("it rests on its list") { store.phase == .ready && store.selection == nil }
        func newReplies() async -> Bool { await source.threads(in: "kart").first { $0.id == "k1" }?.replies?.isUnread == true }

        store.show("kart"); await wait("the chat is there") { store.messages["kart"] != nil && store.selected?.unread == 0 }
        store.scrolled(toBottom: false, in: "kart")
        try await source.say("Lunch?", as: member("Lee"), in: "kart")
        await wait("it arrives below") { self.texts(store, "kart").last == "Lunch?" && store.selected?.unread == 1 }
        store.selection = nil; store.show("kart")
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(store.selected?.unread, 1, "nobody has seen it"); XCTAssertNotNil(store.newFrom["kart"])
        store.scrolled(toBottom: true, in: "kart")
        await wait("at the end it is read") { store.selected?.unread == 0 }

        store.reply(to: "k1"); await wait("the thread is there") { store.messages["kart/k1"]?.count == 4 }
        store.scrolled(toBottom: false, in: "kart/k1")
        try await source.say("And tested.", as: member("Wren"), in: "kart", replyingTo: "k1")
        await wait("a reply arrives below") { self.texts(store, "kart/k1").last == "And tested." }
        store.closeThread(); store.reply(to: "k1")
        try await Task.sleep(for: .milliseconds(100))
        var isNew = await newReplies(); XCTAssertTrue(isNew, "nobody has seen the reply")
        store.scrolled(toBottom: true, in: "kart/k1")
        for _ in 0..<400 { isNew = await newReplies(); if !isNew { break }; try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertFalse(isNew, "at the end it is read")
    }

    /// An iPad draws the chat and its thread again when its window gets another layout. They go on where you were reading, and so does a chat you come back to.
    func testWhereYouWereReadingIsStillThereWhenYouComeBack() async throws {
        let store = await ready(Sample.source())
        store.restsOnList = true
        store.show("kart"); store.reply(to: "k1")
        store.readingAt["kart"] = .init(message: "k3", at: 0.2); store.readingAt["kart/k1"] = .init(message: "k1", at: 0)
        store.closeThread(); store.reply(to: "k1")
        XCTAssertNil(store.readingAt["kart/k1"], "a thread you open again starts anew")
        XCTAssertEqual(store.readingAt["kart"]?.message, "k3", "the chat behind it is where it was")
        store.show("kart"); XCTAssertNotNil(store.readingAt["kart"])
        store.show("Mika"); store.show("kart")
        XCTAssertEqual(store.readingAt["kart"]?.message, "k3", "and so is a chat you come back to")
        store.show("Mika"); store.open(notified: "kart")
        XCTAssertNil(store.readingAt["kart"], "a notification is about what was just said")
    }

    /// On an iPhone the thread is all you see. What is said in the chat behind it waits until you go back.
    func testAThreadCoversTheChatOnAnIPhone() async throws {
        let source = Sample.source(), store = ChatStore(source: source)
        store.restsOnList = true; store.isWatching = true
        let running = Task { await store.run() }
        defer { running.cancel(); store.stop() }
        await wait("it rests on its list") { store.phase == .ready && store.selection == nil }
        try await source.say("The tuning is in.", as: member("Wren"), in: "kart", replyingTo: "k6")
        store.show("kart")
        await wait("opening the chat leaves the reply to find") { store.newReplies.map(\.id) == ["k6"] && store.selected?.unread == 1 }
        store.reply(to: "k6")
        await wait("opening its thread reads it") { store.selected?.unread == 0 && !store.hasNewReplies }

        let read = try XCTUnwrap(store.selected?.me?.readTo)
        try await source.say("Lunch?", as: member("Lee"), in: "kart")
        await wait("it arrives behind the thread") { self.texts(store, "kart").last == "Lunch?" }
        store.scrolled(toBottom: true, in: "kart")
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(store.selected?.unread, 1, "nobody has seen it")
        store.closeThread()
        XCTAssertEqual(store.newFrom["kart"], read, "it is below a line when you're back")
        await wait("and then read") { store.selected?.unread == 0 }

        // The list leads to the chat again, and what you had typed in the thread is still there.
        store.reply(to: "k6"); store.keep.drafts["kart/k6"] = "Half a thought"
        store.selection = nil; store.show("kart")
        XCTAssertNil(store.thread); XCTAssertEqual(store.keep.drafts["kart/k6"], "Half a thought")

        // Straight from the thread to the list. What was said behind it is still unread there.
        store.reply(to: "k6")
        try await source.say("Or dinner?", as: member("Lee"), in: "kart")
        await wait("it arrives behind the thread") { self.texts(store, "kart").last == "Or dinner?" }
        store.selection = nil
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(store.chats.first { $0.id == "kart" }?.unread, 1)

        // Opened again inside a thread. The chat behind it is still not being read.
        let again = ChatStore(source: source)
        again.restsOnList = true; again.isWatching = true; again.keep.selection = "kart"; again.keep.threads["kart"] = "k6"
        await again.load()
        XCTAssertEqual(again.thread, "k6")
        await wait("the thread loads") { again.messages["kart/k6"]?.count == 2 }
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(again.selected?.unread, 1)
        again.closeThread()
        await wait("going back reads it") { again.selected?.unread == 0 }
    }

    func testALongThreadLoadsEarlierRepliesUnderItsFirstMessage() async throws {
        let source = Sample.source(), lee = member("Lee")
        for i in 1...250 { try await source.say("Note \(i)", as: lee, in: "kart", replyingTo: "k2") }
        let store = await ready(source)
        store.reply(to: "k2")
        await wait("the end loads") { store.messages["kart/k2"]?.count == 100 }
        XCTAssertEqual(store.messages["kart/k2"]?.first?.id, "k2"); XCTAssertEqual(texts(store, "kart/k2")[1], "Note 152")
        XCTAssertEqual(store.hasEarlier["kart/k2"], true)
        await store.loadEarlier("kart/k2")
        XCTAssertEqual(store.messages["kart/k2"]?.first?.id, "k2"); XCTAssertEqual(texts(store, "kart/k2")[1], "Note 52")
        try await source.say("Note 251", as: lee, in: "kart", replyingTo: "k2")
        await store.reload("kart/k2")
        XCTAssertEqual(Array(texts(store, "kart/k2").dropFirst()), (52...251).map { "Note \($0)" })
        XCTAssertEqual(store.hasEarlier["kart/k2"], true)
        await store.loadEarlier("kart/k2")
        XCTAssertEqual(Array(texts(store, "kart/k2").dropFirst()), (1...251).map { "Note \($0)" })
        XCTAssertEqual(store.hasEarlier["kart/k2"], false)
    }

    func testAThreadAndItsDraftAreStillThereNextTime() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("window.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let first = await ready(Sample.source(), file)
        first.reply(to: "k4"); first.keep.drafts["kart/k4"] = "Half a thought"; first.keep.alsoToChat = ["kart/k4"]
        XCTAssertTrue(first.saveNow())
        let second = await ready(Sample.source(), file)
        XCTAssertEqual(second.thread, "k4"); XCTAssertEqual(second.messages["kart/k4"]?.map(\.id), ["k4"])
        XCTAssertEqual(second.keep.drafts["kart/k4"], "Half a thought"); XCTAssertEqual(second.keep.alsoToChat, ["kart/k4"])
        // A draft in a thread goes when its chat does.
        await second.leave(); await second.forget()
        XCTAssertTrue(second.keep.drafts.isEmpty && second.keep.threads.isEmpty && second.keep.alsoToChat.isEmpty)

        // A reply begun before threads, to a message that is now in one.
        try Data(#"{"selection":"kart","drafts":{"kart":"I can test that"},"replies":{"kart":"k3","Mika":"gone"}}"#.utf8).write(to: file)
        let updated = await ready(Sample.source(), file)
        XCTAssertEqual(updated.thread, "k1")
        XCTAssertEqual(updated.keep.drafts, ["kart/k1": "I can test that"])
        XCTAssertTrue(updated.keep.replies.isEmpty)
        // One that isn't there any more closes by itself.
        updated.openThread("gone")
        await wait("it closes") { updated.thread == nil }
    }

    func testANoticeOpensItsThread() async throws {
        let store = await ready(Sample.source())
        let reply = Message(id: "x", chat: "kart", pos: 9, at: 1, kind: "message", text: "Done", thread: "k4", inChat: false)
        let notice = try XCTUnwrap(Notice("kart", Wake(title: "Tiny Kart", reason: "reply", messages: [reply], thread: "k4")))
        store.show("Mika")
        store.open(notified: notice.chat, thread: notice.thread)
        XCTAssertEqual(store.selection, "kart"); XCTAssertEqual(store.thread, "k4")
    }

    func testFailedThreadReadRetriesOnNextView() async throws {
        let source = Sample.source(), store = await ready(source)
        let running = Task { await store.run() }
        defer { running.cancel(); store.stop() }
        try await Task.sleep(for: .milliseconds(50))
        store.isWatching = true
        try await source.say("Check this.", as: member("Wren"), in: "kart", replyingTo: "k6")
        await wait("the reply is unread") { store.newReplies.map(\.id) == ["k6"] }

        await source.fail(with: ChatProblem(code: "offline", message: "No connection."))
        store.openThread("k6")
        await wait("the thread loads") { self.texts(store, "kart/k6").last == "Check this." }
        try await Task.sleep(for: .milliseconds(50))
        store.closeThread()
        XCTAssertEqual(store.newReplies.map(\.id), ["k6"], "a failed read leaves it unread")

        await source.fail(with: nil)
        store.openThread("k6")
        await wait("reopening retries and clears it") { store.selected?.unread == 0 && !store.hasNewReplies }
    }
}
