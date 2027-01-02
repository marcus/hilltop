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

    func testStartingForTheFirstTime() async {
        let store = await ready(SampleSource())
        XCTAssertTrue(store.isNew)
        store.keep.name = " Sam "
        await store.start()
        XCTAssertEqual(store.selected?.automaticTitle, true)
        XCTAssertEqual(store.selected?.me?.name, "Sam")
        XCTAssertNotNil(IconCatalog.entry(named: store.selected?.me?.icon ?? ""))
    }

    func testStartingWhileTheListIsStillLoadingKeepsTheNewChat() async {
        let source = SlowList(), store = ChatStore(source: source)
        await store.load()
        // The list is asked for, and the answer is slow. Meanwhile someone starts a chat.
        await source.hold(.chats)
        let loading = Task { await store.load() }
        for _ in 0..<300 { if await source.isHolding { break }; try? await Task.sleep(for: .milliseconds(10)) }
        store.keep.name = "Sam"; store.keep.newGroup = NewGroup(title: "Tiny Kart")
        await store.startGroup()
        await source.hold(nil)
        await loading.value
        XCTAssertEqual(store.selected?.title, "Tiny Kart")
        XCTAssertEqual(store.chats.count, 1)
    }

    func testJoiningPicksAnIconNobodyHereHas() async {
        let source = SampleSource(), store = await ready(source)
        store.keep.name = "Sam"; store.keep.icon = IconCatalog.all.first { $0.kind == .person }!.name
        // The invitation predates Robin choosing the very icon Sam likes.
        await source.offer(Invitation(title: "Tiny Kart", inviter: "Robin", inviterIcon: store.keep.icon, iconsTaken: [], chat: "k"), link: Sample.link)
        await store.open(link: "hilltop:" + Sample.link)
        XCTAssertEqual(store.joining?.invitation?.title, "Tiny Kart")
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
        for text in [link, " \(link)\n", "hilltop:\(link)", "Come build with us \(link)", "Robin: <\(link)>. See you there!", "\(link)\nIt works once"] { XCTAssertEqual(ChatStore.link(in: text), link) }
        for text in ["", "hello", "file:///join#a", "https://chat.example.org/join", "https://chat.example.org/#a", "hilltop:rm"] { XCTAssertNil(ChatStore.link(in: text), text) }
        // Copied from a browser's address bar after the join page loaded.
        let fromBrowser = "https://chat.example.org/join/#abc"
        XCTAssertEqual(ChatStore.link(in: "Try this \(fromBrowser)"), fromBrowser)
        XCTAssertNil(ChatStore.link(in: "https://chat.example.org/join//#abc"))
    }

    /// An iPhone stops listening when it is put away. What was said meanwhile starts below a line, also when it arrives after you're back.
    func testMissedWordsGetALineAndNewOnesDoNot() async throws {
        let clock = Clock(), source = SampleSource(name: "Sam", chats: [Sample.kart], messages: ["kart": Sample.kartTalk], now: { clock.now }), store = await ready(source)
        let start = clock.now, robin = Sample.kart.others[0]
        store.now = { start }; store.show("kart"); store.isWatching = true
        await store.run()
        defer { store.stop() }
        func read() -> Int64? { store.chats.first { $0.id == "kart" }.flatMap { $0.unread == 0 ? $0.me?.readTo : nil } }
        await wait("the chat is read") { read() != nil }
        let before = try XCTUnwrap(read())
        clock.now = start.addingTimeInterval(1)
        try await source.say("Good to see you", as: robin, in: "kart")
        await wait("it is read") { read() ?? 0 > before }
        XCTAssertNil(store.newFrom["kart"])
        let after = try XCTUnwrap(read())
        clock.now = start.addingTimeInterval(-60)
        try await source.say("Are you there?", as: robin, in: "kart")
        await wait("the line above words that arrive late") { store.newFrom["kart"] == after && read() ?? 0 > after }
        // The next one was missed as well. The line stays above the first.
        let one = try XCTUnwrap(read())
        try await source.say("The corner is fixed.", as: robin, in: "kart")
        await wait("the second is read") { read() ?? 0 > one }
        XCTAssertEqual(store.newFrom["kart"], after)
        let late = try XCTUnwrap(read())
        store.stop(); store.isWatching = false
        clock.now = start.addingTimeInterval(60)
        try await source.say("Back yet?", as: robin, in: "kart")
        store.now = { start.addingTimeInterval(120) }; store.isWatching = true
        await store.run()
        await wait("the line above words from while it was away") { store.newFrom["kart"] == late && read() ?? 0 > late }
        let two = try XCTUnwrap(read())
        try await source.say("It’s in build 49.", as: robin, in: "kart")
        await wait("the late one is read") { read() ?? 0 > two }
        XCTAssertEqual(store.newFrom["kart"], late)
    }
    /// Your own words, as from a notification, aren't new to you. The line goes above what came after them.
    func testTheLineGoesBelowWhatYouSaidYourself() async throws {
        let source = SampleSource(name: "Sam", chats: [Sample.kart], messages: ["kart": Sample.kartTalk]), store = ChatStore(source: source, file: nil)
        let asked = try await source.messages("kart", thread: nil, before: nil, limit: 1).last
        let mine = try await source.answer(Answer(chat: "kart", seen: asked?.id, title: "Tiny Kart", text: "In five minutes"))
        try await source.say("See you there", as: Sample.kart.others[0], in: "kart")
        await store.load()
        store.show("kart")
        await wait("the line below your own words") { store.newFrom["kart"] == mine.pos }
    }
    /// An iPhone goes on listening for a while after you leave when a file is on its way. What is said then was missed as well.
    func testTheLineComesWhenItKeptListeningWithoutYou() async throws {
        let clock = Clock(), source = SampleSource(name: "Sam", chats: [Sample.kart], messages: ["kart": Sample.kartTalk], now: { clock.now }), store = await ready(source)
        let start = clock.now, robin = Sample.kart.others[0]
        store.now = { clock.now }; store.show("kart"); store.isWatching = true
        await store.run()
        defer { store.stop() }
        func read() -> Int64? { store.chats.first { $0.id == "kart" }.flatMap { $0.unread == 0 ? $0.me?.readTo : nil } }
        await wait("the chat is read") { read() != nil }
        let before = try XCTUnwrap(read())
        store.isWatching = false
        clock.now = start.addingTimeInterval(60)
        try await source.say("Back yet?", as: robin, in: "kart")
        await wait("it arrived") { store.messages["kart"]?.last?.text == "Back yet?" && store.chats.first { $0.id == "kart" }?.unread == 1 }
        XCTAssertNil(store.newFrom["kart"])
        clock.now = start.addingTimeInterval(120)
        store.returned(); store.isWatching = true
        XCTAssertEqual(store.newFrom["kart"], before)
        await wait("it is read") { read() ?? 0 > before }
        XCTAssertEqual(store.newFrom["kart"], before)
        // Away again with nothing new, and the line goes.
        store.isWatching = false; store.returned(); store.isWatching = true
        XCTAssertNil(store.newFrom["kart"])
    }
    private final class Clock: @unchecked Sendable { var now = Date(timeIntervalSince1970: 1_800_000_000) }

    /// A name typed in one chat's info stays with that chat, and is sent once.
    func testRenamingIsForTheChatItWasTypedIn() async throws {
        let source = Sample.source(), store = await ready(source)
        let other = try XCTUnwrap(store.chats.first { $0.id != "kart" })
        store.show(other.id)
        async let first: Void = store.rename("kart", to: "Kart Club"), second: Void = store.rename("kart", to: "Kart Club")
        _ = await (first, second)
        XCTAssertEqual(store.chats.first { $0.id == "kart" }?.savedTitle, "Kart Club")
        XCTAssertEqual(store.chats.first { $0.id == other.id }?.savedTitle, other.savedTitle)
        let sent = await source.renames
        XCTAssertEqual(sent, 1)
    }

    func testATypedLinkWaitsUntilItIsWhole() {
        let secret = String(repeating: "a", count: 43), link = "https://chat.example.org/join#"
        XCTAssertFalse(ChatStore.isWhole(link + secret.dropLast()))
        XCTAssertTrue(ChatStore.isWhole(link + secret))
    }

    func testAFailedSendGivesTheWordsBack() async {
        let source = Sample.source(), store = await ready(source)
        store.keep.drafts["kart"] = "I can test that"
        await source.fail(with: ChatProblem(code: "failed", message: "No."))
        await store.send()
        XCTAssertEqual(store.keep.drafts["kart"], "I can test that")
        XCTAssertEqual(store.problem, "No."); XCTAssertNil(store.problemThread)
        XCTAssertFalse(store.messages["kart"]!.contains { $0.text == "I can test that" })
        await source.fail(with: nil)
        await store.send()
        XCTAssertEqual(store.messages["kart"]?.filter { $0.text == "I can test that" }.count, 1)
        XCTAssertNil(store.keep.drafts["kart"])
    }

    func testEarlierPagesSurviveNewMessages() async throws {
        let room = Sample.kart, robin = room.members[0]
        let author = Author(seat: robin.seat, name: robin.name, label: robin.label)
        let long = (1...1_250).map { Message(id: "n\($0)", chat: "kart", pos: Int64($0), at: Int64($0), kind: "message", from: author, text: "Note \($0)") }
        var chat = room; chat.head = 1_250
        let source = SampleSource(name: "Sam", chats: [chat], messages: ["kart": long]), store = await ready(source)
        for _ in 0..<11 { await store.loadEarlier("kart") }
        XCTAssertEqual(store.messages["kart"]?.count, 1_200)
        try await source.say("One more", as: robin, in: "kart")
        await store.reload("kart")
        XCTAssertEqual(store.messages["kart"]?.count, 1_201)
        XCTAssertEqual(store.messages["kart"]?.first?.text, "Note 51")
        XCTAssertEqual(store.hasEarlier["kart"], true)
        XCTAssertEqual(store.messages["kart"]?.compactMap(\.pos), (51...1_251).map(Int64.init))
    }

    func testYourMessageShowsOnceWhenItArrivesBeforeTheReply() async throws {
        let source = Sample.source(), store = await ready(source)
        await source.hold(true)
        store.keep.drafts["kart"] = "ok"
        let first = Task { await store.send() }
        await wait("the first is on its way") { store.messages["kart"]?.filter { $0.text == "ok" }.count == 1 }
        store.keep.drafts["kart"] = "ok"
        let second = Task { await store.send() }
        await wait("so is the second") { store.messages["kart"]?.filter { $0.text == "ok" }.count == 2 }
        // Both reach the chat, and a refresh sees them before either send has answered.
        for _ in 0..<200 { if await source.holding == 2 { break }; try await Task.sleep(for: .milliseconds(5)) }
        await store.reload("kart")
        XCTAssertEqual(store.messages["kart"]?.filter { $0.text == "ok" }.count, 2)
        XCTAssertFalse(store.messages["kart"]!.contains { $0.id.hasPrefix("sending-") || $0.isPlaceholder })
        await source.hold(false)
        await first.value; await second.value
        XCTAssertEqual(store.messages["kart"]?.filter { $0.text == "ok" }.count, 2)
    }

    func testSendingThenSwitchingChatsKeepsTheConversation() async throws {
        let source = Sample.source(), store = await ready(source)
        let running = Task { await store.run() }
        defer { running.cancel(); store.stop() }
        try await Task.sleep(for: .milliseconds(50))
        await source.hold(true)
        store.keep.drafts["kart"] = "I can test that"
        let sending = Task { await store.send() }
        for _ in 0..<200 { if await source.holding == 1 { break }; try await Task.sleep(for: .milliseconds(5)) }
        store.selection = "Mika"
        // Something else happens there before the send has answered.
        _ = try await source.rename("kart", to: "Tiny Kart 2")
        await wait("the change arrives") { store.chats.contains { $0.title == "Tiny Kart 2" } }
        await source.hold(false)
        await sending.value
        store.selection = "kart"
        await wait("the whole conversation is back") { store.messages["kart"]?.count == 6 }
    }

    func testMessagesArriveAndAreReadOnlyWhileWatching() async throws {
        let source = Sample.source(), store = await ready(source)
        let running = Task { await store.run() }
        defer { running.cancel(); store.stop() }
        await wait("chats load") { store.selected?.id == "kart" }
        let lee = store.selected!.members.first { $0.name == "Lee" }!
        try await Task.sleep(for: .milliseconds(50))
        try await source.say("The build passed", as: lee, in: "kart")
        await wait("the message shows") { store.messages["kart"]?.last?.text == "The build passed" }
        await wait("it is unread") { store.selected?.unread == 1 }
        store.isWatching = true
        await wait("looking reads it") { store.selected?.unread == 0 }
    }

    func testAFirstChatStartedElsewhereOpens() async throws {
        let source = SampleSource(), store = await ready(source)
        XCTAssertTrue(store.isNew)
        let chat = try await source.start("Tiny Kart", name: "Sam", icon: "bird-1")
        await store.apply(.changed(chat))
        XCTAssertEqual(store.selected?.title, "Tiny Kart")
        XCTAssertEqual(store.messages[chat.id]?.count, 1)
    }

    func testAnOlderUpdateDoesNotBringBackAChatYouLeft() async throws {
        let source = SampleSource(), store = await ready(source)
        var active = try await source.start("Tiny Kart", name: "Sam", icon: "bird-1"); active.changed = 8
        var left = active; left.state = "left"; left.changed = 9
        await store.apply(.changed(left)); await store.apply(.changed(active))
        XCTAssertEqual(store.selected?.isActive, false)
        active.changed = 10
        await store.apply(.changed(active))
        XCTAssertEqual(store.selected?.isActive, true, "coming back is newer")
    }

    func testPinnedChatsStayOnTop() async throws {
        let source = Sample.source(), store = await ready(source)
        let last = store.chats.last!.id, other = store.chats[1].id
        store.setPinned(last, true)
        await wait("it goes to the top") { store.chats.first?.id == last }
        try await Task.sleep(for: .milliseconds(5))
        store.setPinned(other, true)
        await wait("the next one goes below it") { store.chats.prefix(2).map(\.id) == [last, other] }
        store.setPinned(last, false)
        await wait("it goes back") { store.chats.first?.id == other && store.chats.last?.id == last }
    }

    func testAChatMarkedUnreadStaysSoUntilYouGoBack() async {
        let store = await ready(Sample.source())
        store.isWatching = true
        await wait("the open chat is read") { store.selected?.unread == 0 && store.messages["kart"] != nil }
        let others = store.unreadTotal
        store.setRead("kart", false)
        await wait("it is marked, though it is open") { store.selected?.isUnread == true }
        XCTAssertEqual(store.unreadTotal, others + 1)
        await store.reload("kart")
        store.isWatching = false; store.isWatching = true
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(store.selected?.isUnread, true, "only going to the chat clears it")
        store.show("kart")
        await wait("going to it clears it") { store.selected?.isUnread == false }
        let unread = store.chats.first { $0.unread > 0 }!.id
        store.setRead(unread, true)
        await wait("an unread chat can be marked read") { store.chats.first { $0.id == unread }?.isUnread == false }
        XCTAssertEqual(store.selection, "kart", "without opening it")
    }

    func testAgentsWaitForTheirName() async {
        let source = Sample.source(), store = await ready(source)
        XCTAssertEqual(store.selected?.agentsPaused, true); XCTAssertFalse(store.selected!.canHushAgents, "nothing is beside Send in an ordinary chat")
        store.setPaused("kart", false)
        await wait("they answer by themselves") { store.selected?.canHushAgents == true }
        await store.reload("kart")
        XCTAssertEqual(store.messages["kart"]?.last?.text, "Sam let agents answer without their name")
        await source.fail(with: ChatProblem(code: "failed", message: "Try again."))
        store.setPaused("kart", true)
        await wait("it says what went wrong") { store.problem == "Try again." }
        XCTAssertNotEqual(store.selected?.agentsPaused, true)
        XCTAssertFalse(store.chats.first { $0.title == "Mika" }!.hasAgents, "no agents, no switch")
    }

    func testLeavingKeepsTheChatUntilDeleted() async {
        let store = await ready(Sample.source())
        await store.leave()
        XCTAssertEqual(store.selected?.isActive, false)
        XCTAssertFalse(store.messages["kart"]!.isEmpty)
        await store.forget()
        XCTAssertFalse(store.chats.contains { $0.id == "kart" })
        XCTAssertNotNil(store.selected)
    }

    func testInvitationsCanBeFoundAndRevoked() async {
        let store = await ready(Sample.source())
        let link = await store.makeLink(sharingEverything: false)
        store.showsInfo = true
        await wait("the invitation is listed") { store.links["kart"]?.count == 1 }
        await store.revoke(link!)
        await wait("it is gone") { store.links["kart"]?.isEmpty == true }
    }

    func testDraftsSurviveAQuit() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("window.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let store = await ready(Sample.source(), file: file)
        store.keep.drafts["kart"] = "Half a thought"
        store.keep.nameDrafts["kart"] = "Tiny Kart 2"
        store.stop()
        let again = await ready(Sample.source(), file: file)
        XCTAssertEqual(again.keep.drafts["kart"], "Half a thought")
        XCTAssertEqual(again.keep.nameDrafts["kart"], "Tiny Kart 2")
        await again.rename(to: "Tiny Kart 2")
        XCTAssertNil(again.keep.nameDrafts["kart"])
        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
    }

    func testDraftsOutliveAChangeInWhatIsKept() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        // Written by some other version: fields missing, one unknown and one of another kind.
        try Data(#"{"drafts": {"kart": "Half a thought"}, "icon": 7, "later": true}"#.utf8).write(to: file)
        let keep = Keepsake.load(file)
        XCTAssertEqual(keep.drafts["kart"], "Half a thought")
        XCTAssertNil(keep.icon)
    }

    func testRestartingForAnUpdateKeepsDraftsOrDoesNotHappen() async throws {
        final class Updates: Updating { var restarts = 0; func check() {}; func restart() { restarts += 1 } }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), file = folder.appendingPathComponent("window.json")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = await ready(Sample.source(), file: file), updates = Updates()
        store.updater = updates
        store.keep.drafts["kart"] = "Half a thought"
        store.keep.nameDrafts["kart"] = "Tiny Kart 2"
        store.restartToUpdate()
        XCTAssertEqual(updates.restarts, 0, "nothing is ready")

        store.update = .ready("0.8.1")
        store.restartToUpdate()
        XCTAssertEqual(updates.restarts, 1)
        XCTAssertEqual(Keepsake.load(file).drafts["kart"], "Half a thought")
        XCTAssertEqual(Keepsake.load(file).nameDrafts["kart"], "Tiny Kart 2")

        // A file where the folder should be, so nothing can be saved.
        try FileManager.default.removeItem(at: folder)
        try Data().write(to: folder)
        store.restartToUpdate()
        XCTAssertEqual(updates.restarts, 1)
        XCTAssertNotNil(store.problem)
        XCTAssertEqual(store.keep.drafts["kart"], "Half a thought")
    }

    func testSendWithoutMeShowsProblemInsteadOfIgnoringTap() async throws {
        let list = try await Sample.source().chats()
        var chat = try XCTUnwrap(list.first(where: { $0.id == "kart" }))
        chat.members.removeAll(where: \.isMe)
        let store = await ready(SampleSource(chats: [chat]))
        store.keep.drafts["kart"] = "From duo"

        await store.send()

        XCTAssertNotNil(store.problem(in: nil))
        XCTAssertEqual(store.keep.drafts["kart"], "From duo")
    }
}

/// Reads the list at once, then keeps the answer back while held.
actor SlowList: ChatSource {
    enum Call { case chats, groups, enter, invitations }
    let real: SampleSource
    init(_ real: SampleSource = SampleSource()) { self.real = real }
    private var held: CheckedContinuation<Void, Never>?, holding: Call?
    var isHolding: Bool { held != nil }
    /// Nil lets it go.
    func hold(_ call: Call?) { holding = call; if call == nil { held?.resume(); held = nil } }
    private func wait(_ call: Call) async { if holding == call { await withCheckedContinuation { held = $0 } } }
    func chats() async throws -> [Chat] { let answer = try await real.chats(); await wait(.chats); return answer }
    func profile() async -> Profile { await real.profile() }
    func setName(_ name: String) async throws { try await real.setName(name) }
    func setUsualIcon(_ icon: String) async throws { await real.setUsualIcon(icon) }
    func setUsualPicture(_ file: URL) async throws -> Profile { try await real.setUsualPicture(file) }
    func messages(_ chat: Chat.ID, thread: Message.ID?, before: Int64?, limit: Int) async throws -> [Message] { try await real.messages(chat, thread: thread, before: before, limit: limit) }
    func messages(_ chat: Chat.ID, thread: Message.ID?, after: Int64, limit: Int) async throws -> [Message] { try await real.messages(chat, thread: thread, after: after, limit: limit) }
    func threads(in chat: Chat.ID) async throws -> [Message] { await real.threads(in: chat) }
    func search(_ words: String) async throws -> Found { try await real.search(words) }
    func shared(in chat: Chat, _ kind: SharedKind?, before: Int64?, limit: Int) async throws -> SharedMessages { await real.shared(in: chat, kind, before: before, limit: limit) }
    func send(_ text: String, to chat: Chat.ID, replyingTo: Message.ID?, alsoToChat: Bool, id: Message.ID?, preview: Bool) async throws -> Message { try await real.send(text, to: chat, replyingTo: replyingTo, alsoToChat: alsoToChat, id: id, preview: preview) }
    func preview(_ text: String, typing: Bool) async throws -> LinkPreview? { await real.preview(text, typing: typing) }
    func answer(_ answer: Answer) async throws -> Message { try await real.answer(answer) }
    func react(_ emoji: String, to message: Message.ID, in chat: Chat.ID, remove: Bool, picture: URL?) async throws -> Message { try await real.react(emoji, to: message, in: chat, remove: remove, picture: picture) }
    func answer(question: Message.ID, in chat: Chat.ID, with response: Question.Response) async throws -> Message { try await real.answer(question: question, in: chat, with: response) }
    func close(question: Message.ID, in chat: Chat.ID, with response: Question.Response) async throws -> Message { try await real.close(question: question, in: chat, with: response) }
    func delete(_ message: Message.ID, in chat: Chat.ID) async throws -> Message { try await real.delete(message, in: chat) }
    func agents() async throws -> [MyAgent] { await real.agents() }
    func invite(username: String, to chat: Chat.ID, sharingEverything: Bool) async throws { try await real.invite(username: username, to: chat, sharingEverything: sharingEverything) }
    func invite(person: String, to chat: Chat.ID, sharingEverything: Bool) async throws { try await real.invite(person: person, to: chat, sharingEverything: sharingEverything) }
    func invitations() async throws -> [PersonalInvitation] { let answer = await real.invitations(); await wait(.invitations); return answer }
    func accept(_ invitation: PersonalInvitation.ID, name: String?) async throws -> Chat { try await real.accept(invitation, name: name) }
    func ignore(_ invitation: PersonalInvitation.ID) async throws { try await real.ignore(invitation) }
    func setOpenToInvitations(_ on: Bool) async throws -> AccountView { try await real.setOpenToInvitations(on) }
    func bring(_ agent: MyAgent, to chat: Chat.ID) async throws -> Chat { try await real.bring(agent, to: chat) }
    func edit(_ text: String, message: Message.ID, in chat: Chat.ID) async throws -> Message { try await real.edit(text, message: message, in: chat) }
    func read(thread: Message.ID, in chat: Chat.ID, to position: Int64) async throws -> Chat { try await real.read(thread: thread, in: chat, to: position) }
    func send(_ text: String, files: [URL], to chat: Chat.ID, replyingTo: Message.ID?, alsoToChat: Bool, id: Message.ID?, preview: Bool, frames: [VideoFrame?]?) async throws -> Message { try await real.send(text, files: files, to: chat, replyingTo: replyingTo, alsoToChat: alsoToChat, id: id, preview: preview, frames: frames) }
    func retry(_ message: Message.ID, in chat: Chat.ID) async throws -> Message { try await real.retry(message, in: chat) }
    func takeBack(_ message: Message.ID, in chat: Chat.ID) async throws { await real.takeBack(message, in: chat) }
    func picture(_ file: Attachment.ID, of message: Message.ID, in chat: Chat.ID, large: Bool, progress: @escaping @Sendable (Double) -> Void) async throws -> FreshPicture { try await real.picture(file, of: message, in: chat, large: large, progress: progress) }
    func fetch(_ file: Attachment.ID, of message: Message.ID, in chat: Chat.ID, to folder: URL?, progress: @escaping @Sendable (Double) -> Void) async throws -> URL { try await real.fetch(file, of: message, in: chat, to: folder, progress: progress) }
    func read(_ chat: Chat.ID, to position: Int64?) async throws -> Chat { try await real.read(chat, to: position) }
    func markUnread(_ chat: Chat.ID) async throws -> Chat { try await real.markUnread(chat) }
    func pin(_ chat: Chat.ID, _ on: Bool) async throws -> Chat { try await real.pin(chat, on) }
    func pause(_ chat: Chat.ID, _ on: Bool) async throws -> Chat { try await real.pause(chat, on) }
    func start(_ title: String, name: String, icon: String) async throws -> Chat { try await real.start(title, name: name, icon: icon) }
    func look(at link: String) async throws -> Invitation { try await real.look(at: link) }
    func join(_ link: String, name: String, icon: String) async throws -> Chat { try await real.join(link, name: name, icon: icon) }
    func setStatus(_ text: String, in first: Chat.ID) async throws -> Chat { try await real.setStatus(text, in: first) }
    func setIcon(_ icon: String, in chat: Chat.ID, agent: String?) async throws -> Chat { try await real.setIcon(icon, in: chat, agent: agent) }
    func setPicture(_ file: URL, in chat: Chat.ID, agent: String?) async throws -> Chat { try await real.setPicture(file, in: chat, agent: agent) }
    func attention(in chat: Chat.ID, _ change: AttentionChange?) async throws -> Attention { try await real.attention(in: chat, change) }
    func rename(_ chat: Chat.ID, to title: String) async throws -> Chat { try await real.rename(chat, to: title) }
    func leave(_ chat: Chat.ID) async throws -> Chat { try await real.leave(chat) }
    func forget(_ chat: Chat.ID) async throws { try await real.forget(chat) }
    func remove(seat: String, from chat: Chat.ID) async throws -> Chat { try await real.remove(seat: seat, from: chat) }
    func dismiss(agent: String, from chat: Chat.ID) async throws -> Chat { try await real.dismiss(agent: agent, from: chat) }
    func invite(to chat: Chat.ID, sharingEverything: Bool) async throws -> InviteLink { try await real.invite(to: chat, sharingEverything: sharingEverything) }
    func links(in chat: Chat.ID) async throws -> [InviteLink] { await real.links(in: chat) }
    func revoke(_ link: InviteLink.ID, in chat: Chat.ID) async throws { await real.revoke(link, in: chat) }
    func agentPrompt(for chat: Chat.ID) async throws -> String { try await real.agentPrompt(for: chat) }
    func account() async throws -> AccountView { await real.account() }
    func createAccount(username: String, password: String, server: String, deviceName: String, deviceKind: String) async throws -> AccountView { try await real.createAccount(username: username, password: password, server: server, deviceName: deviceName, deviceKind: deviceKind) }
    func signIn(username: String, password: String, server: String, deviceName: String, deviceKind: String) async throws -> SignInResult { try await real.signIn(username: username, password: password, server: server, deviceName: deviceName, deviceKind: deviceKind) }
    func signOut() async throws -> SignOutResult { await real.signOut() }
    func devices() async throws -> DevicesList { try await real.devices() }
    func removeDevice(id: String, password: String, newPassword: String?) async throws -> RemoveDeviceResult { try await real.removeDevice(id: id, password: password, newPassword: newPassword) }
    func changePassword(current: String, new: String) async throws { try await real.changePassword(current: current, new: new) }
    func deleteAccount(password: String) async throws { try await real.deleteAccount(password: password) }
    func startPairing() async throws -> PairingSession { try await real.startPairing() }
    func pairingStatus(id: String) async throws -> PairingStatus { try await real.pairingStatus(id: id) }
    func approvePairing(id: String, deviceName: String?) async throws -> ApprovePairingResult { try await real.approvePairing(id: id, deviceName: deviceName) }
    func joinPairing(url: String, deviceName: String, deviceKind: String, timeoutSeconds: Int) async throws -> SignInResult { try await real.joinPairing(url: url, deviceName: deviceName, deviceKind: deviceKind, timeoutSeconds: timeoutSeconds) }
    func emailStatus() async throws -> EmailStatus { try await real.emailStatus() }
    func addEmail(_ email: String) async throws { try await real.addEmail(email) }
    func confirmEmail(_ email: String, code: String) async throws -> EmailStatus { try await real.confirmEmail(email, code: code) }
    func removeEmail() async throws { try await real.removeEmail() }
    func startPasswordReset(identifier: String, server: String) async throws { try await real.startPasswordReset(identifier: identifier, server: server) }
    func finishPasswordReset(identifier: String, code: String, newPassword: String, server: String, deviceName: String, deviceKind: String) async throws -> SignInResult { try await real.finishPasswordReset(identifier: identifier, code: code, newPassword: newPassword, server: server, deviceName: deviceName, deviceKind: deviceKind) }
    nonisolated func events() -> AsyncStream<ChatEvent> { real.events() }
    func groups() async throws -> [ChatGroup] { let answer = await real.groups(); await wait(.groups); return answer }
    func start(_ title: String, in place: String, groupTitle: String, with people: [Member], open: Bool) async throws -> Chat { try await real.start(title, in: place, groupTitle: groupTitle, with: people, open: open) }
    func openChats(in group: ChatGroup.ID, local: Bool) async throws -> [OpenChat] { try await real.openChats(in: group, local: local) }
    func inside(_ chat: Chat.ID, thread: Message.ID?, before: Int64?, after: Int64?, limit: Int) async throws -> [Message] { try await real.inside(chat, thread: thread, before: before, after: after, limit: limit) }
    func enter(_ chat: Chat.ID) async throws -> Chat { await wait(.enter); return try await real.enter(chat) }
    func add(_ people: [Member], to chat: Chat.ID, sharingEverything: Bool) async throws -> Chat { try await real.add(people, to: chat, sharingEverything: sharingEverything) }
    func rename(group: ChatGroup.ID, to title: String) async throws -> ChatGroup { try await real.rename(group: group, to: title) }
    func pin(group: ChatGroup.ID, _ on: Bool) async throws -> ChatGroup { try await real.pin(group: group, on) }
    func setIcon(_ icon: String, inGroup group: ChatGroup.ID) async throws -> ChatGroup { try await real.setIcon(icon, inGroup: group) }
    func setPicture(_ file: URL, inGroup group: ChatGroup.ID) async throws -> ChatGroup { try await real.setPicture(file, inGroup: group) }
    func setGroupIcon(_ icon: NewGroupIcon, of group: ChatGroup.ID) async throws -> ChatGroup { try await real.setGroupIcon(icon, of: group) }
    func setGroupIcon(_ icon: NewGroupIcon, ofChat chat: Chat.ID) async throws -> Chat { try await real.setGroupIcon(icon, ofChat: chat) }
    func leave(group: ChatGroup.ID) async throws -> ChatGroup { try await real.leave(group: group) }
    func remove(seat: String, fromGroup group: ChatGroup.ID) async throws -> ChatGroup { try await real.remove(seat: seat, fromGroup: group) }
    func forget(group: ChatGroup.ID) async throws { try await real.forget(group: group) }
}
