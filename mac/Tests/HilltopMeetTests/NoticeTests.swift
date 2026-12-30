import AVFAudio
import XCTest
@testable import HilltopMeet

@MainActor private final class Recorder: Notifying {
    var shown: [Notice] = [], cleared: [Chat.ID] = [], deleted: [Message.ID] = [], asked = 0
    func ask() { asked += 1 }
    func show(_ notice: Notice) { shown.append(notice) }
    func clear(_ chat: Chat.ID) { cleared.append(chat) }
    func deleted(_ message: Message.ID, in chat: Chat.ID) { deleted.append(message) }
}

@MainActor final class NoticeTests: XCTestCase {
    private func wait(_ what: String, until done: () -> Bool) async {
        for _ in 0..<300 where !done() { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(done(), what)
    }
    private let robin = Member(seat: "r", name: "Robin", kind: .person)

    func testANoticeComesUnlessYouAreLookingAtTheChat() async throws {
        let source = SampleSource(name: "Sam"), seen = Recorder(), store = ChatStore(source: source)
        store.notifier = seen
        await store.run()
        defer { store.stop() }
        store.keep.name = "Sam"
        for title in ["Tiny Kart", "Level editor"] { store.keep.newGroup = NewGroup(title: title); await store.startGroup() }
        let kart = try XCTUnwrap(store.chats.first { $0.title == "Tiny Kart" }).id, editor = try XCTUnwrap(store.selection)
        XCTAssertNotEqual(kart, editor)
        try await source.arrive(robin, in: kart)

        // In the background, the open chat counts too.
        store.show(kart)
        try await source.wake("The **track editor** is in.", as: robin, in: kart)
        await wait("it shows") { seen.shown.count == 1 }
        XCTAssertEqual(seen.shown.first, Notice(kart, Wake(title: "Tiny Kart", reason: "message", messages: [store.messages[kart]!.last!])))
        XCTAssertEqual(seen.shown.first?.title, "Tiny Kart")
        XCTAssertEqual(seen.shown.first?.text, "Robin: The track editor is in.")

        // Coming back to it takes it away, and what arrives now is already on screen.
        XCTAssertFalse(seen.cleared.contains(kart) && store.isWatching)
        store.isWatching = true
        XCTAssertEqual(seen.cleared.last, kart)
        await store.apply(.wake(kart, Wake(title: "Tiny Kart", reason: "message", messages: store.messages[kart]!)))
        XCTAssertEqual(seen.shown.count, 1)
        // In front with another chat open, it does show.
        store.show(editor)
        try await source.wake("Still there?", as: robin, in: kart)
        await wait("the next shows") { seen.shown.count == 2 }
        XCTAssertEqual(seen.shown.last?.text, "Robin: Still there?")

        // Closing a screen that covered the chat counts as seeing it again.
        store.beginGroup()
        let before = seen.cleared.count
        store.starting = false
        XCTAssertEqual(seen.cleared.count, before + 1)

        // Its notification opens it, from wherever you are.
        store.beginGroup()
        store.open(notified: kart)
        XCTAssertEqual(store.selection, kart); XCTAssertFalse(store.starting)
        XCTAssertEqual(seen.cleared.last, kart)
        store.open(notified: "gone")
        XCTAssertEqual(store.selection, kart)
    }

    func testReadOnAnotherDeviceClearsOnChangeAndReload() async throws {
        let source = Sample.source(), store = ChatStore(source: source), seen = Recorder()
        store.restsOnList = true
        await store.load()
        store.notifier = seen
        try await source.say("The corner is in.", as: robin, in: "kart")
        let earlier = try await source.read("kart", to: Sample.kart.head)
        await store.apply(.changed(earlier))
        XCTAssertTrue(store.shouldNotify("kart"), "an earlier read must leave the new arrival unread")
        await store.load()
        XCTAssertFalse(seen.cleared.contains("kart"))
        let messages = try await source.messages("kart", thread: nil, before: nil, limit: 1)
        let wake = ChatEvent.wake("kart", Wake(title: "Tiny Kart", reason: "message", messages: messages))
        await store.apply(wake)
        XCTAssertEqual(seen.shown.count, 1)
        let read = try await source.read("kart", to: nil)
        await store.apply(.changed(read))
        XCTAssertEqual(seen.cleared.last, "kart")
        await store.apply(wake)
        XCTAssertEqual(seen.shown.count, 1, "a late wake must not bring the notification back")

        seen.cleared.removeAll()
        await store.load()
        XCTAssertTrue(seen.cleared.contains("kart"), "a read while disconnected")
        XCTAssertFalse(seen.cleared.contains("Sketchpad app"), "another chat is still unread")
    }

    func testDeletedWordsLeaveTheNotificationAndTheSearch() async throws {
        let source = Sample.source(), store = ChatStore(source: source), seen = Recorder()
        store.restsOnList = true
        await store.load(); store.notifier = seen
        for words in ["The curb is wrong.", "The corner is in."] { try await source.say(words, as: robin, in: "kart") }
        let two = try await source.messages("kart", thread: nil, before: nil, limit: 2)
        await store.apply(.changed(try await source.chats().first { $0.id == "kart" }!))
        XCTAssertEqual(Notice("kart", Wake(title: "Tiny Kart", reason: "message", messages: two))?.messages, two.map(\.id))
        store.found = try await source.search("curb")
        XCTAssertTrue(store.found?.messages.contains { $0.id == two[0].id } == true)
        // This run of Hilltop has shown nothing. An earlier one or a push may have.
        await store.apply(.reacted(two[0].withoutWords))
        XCTAssertEqual(seen.deleted, [two[0].id]); XCTAssertEqual(seen.cleared, [], "the others in the chat stay")
        XCTAssertFalse(store.found?.messages.contains { $0.id == two[0].id } == true)
    }

    func testLocalReadsClearFromTheListChatAndThread() async throws {
        let source = Sample.source(), store = ChatStore(source: source), seen = Recorder()
        await store.load()
        store.isWatching = true
        store.notifier = seen
        store.setRead("Sketchpad app", true)
        XCTAssertEqual(seen.cleared, ["Sketchpad app"])

        store.scrolled(toBottom: false, in: "kart")
        try await source.say("Play a round?", as: robin, in: "kart")
        await store.load()
        XCTAssertFalse(seen.cleared.contains("kart"))
        store.scrolled(toBottom: true, in: "kart")
        XCTAssertEqual(seen.cleared.last, "kart")
        await wait("the chat is read") { store.selected?.isUnread == false }

        seen.cleared.removeAll()
        try await source.say("One more lap", as: robin, in: "kart", replyingTo: "k1")
        store.openThread("k1")
        await wait("reading replies clears the chat notification") { seen.cleared.contains("kart") }
    }

    func testTapBeforeLaunchOpensTheThreadAndAChatTapLeavesIt() async {
        let store = ChatStore(source: Sample.source())
        store.restsOnList = true
        store.open(notified: "kart", thread: "k1")
        await store.load()
        XCTAssertEqual(store.selection, "kart")
        XCTAssertEqual(store.thread, "k1")
        store.open(notified: "kart")
        XCTAssertNil(store.thread)
    }

    func testSavedSoundsAndOlderPreferences() throws {
        var keep = Keepsake()
        XCTAssertEqual(keep.notificationSound, .system)
        for json in [#"{"drafts":{"kart":"Half"}}"#, #"{"notificationSound":"future","drafts":{"kart":"Half"}}"#] {
            let decoded = try JSONDecoder().decode(Keepsake.self, from: Data(json.utf8))
            XCTAssertEqual(decoded.notificationSound, .system)
            XCTAssertEqual(decoded.drafts["kart"], "Half")
        }
        for sound in NotificationSound.allCases {
            keep.notificationSound = sound
            let saved = try JSONEncoder().encode(keep)
            XCTAssertEqual(try JSONDecoder().decode(Keepsake.self, from: saved).notificationSound, sound)
            XCTAssertEqual(sound.sound == nil, sound == .none)
            #if DEBUG
            if sound != .system && sound != .none {
                let player = try AVAudioPlayer(contentsOf: XCTUnwrap(sound.previewURL))
                XCTAssertGreaterThan(player.duration, 0)
            }
            #endif
        }
    }

    func testPermissionIsAskedForOnceSomeoneCouldAnswer() async throws {
        let source = SampleSource(name: "Sam"), seen = Recorder(), store = ChatStore(source: source)
        store.notifier = seen
        await store.load()
        store.keep.name = "Sam"; store.keep.newGroup = NewGroup(title: "Tiny Kart")
        await store.startGroup()
        let chat = try XCTUnwrap(store.selection)
        store.keep.drafts[chat] = "Notes to myself"
        await store.send()
        XCTAssertEqual(seen.asked, 0, "nobody is here to answer")
        try await source.arrive(robin, in: chat)
        await store.load()
        store.keep.drafts[chat] = "Hello"
        await store.send()
        XCTAssertEqual(seen.asked, 1)
    }

    func testSeveralMessagesMakeOneShortNotice() throws {
        func said(_ n: Int) -> Message {
            Message(id: "m\(n)", chat: "k", at: 0, kind: "message", from: Author(seat: "r", name: "Robin", label: "Robin"), text: "line \(n)")
        }
        XCTAssertNil(Notice("k", Wake(title: "Tiny Kart", reason: "message", messages: [])))
        let notice = try XCTUnwrap(Notice("k", Wake(title: "Tiny Kart", reason: "message", messages: (1...5).map(said))))
        XCTAssertEqual(notice.text, "2 earlier\nRobin: line 3\nRobin: line 4\nRobin: line 5")
    }

    func testChoicesAndSnoozes() async throws {
        let store = ChatStore(source: Sample.source())
        store.now = { Sample.now }
        await store.load()
        let chat = try XCTUnwrap(store.selection)
        store.showsInfo = true
        await wait("the choice loads") { store.attention[chat]?.mode == "people" }
        store.changeAttention(.mode("mentions"))
        await wait("it changes") { store.attention[chat]?.mode == "mentions" }
        let until = InfoPanel.tomorrow(after: Sample.now)
        XCTAssertEqual(Calendar.current.component(.hour, from: until), 9)
        XCTAssertFalse(Calendar.current.isDate(until, inSameDayAs: Sample.now))
        store.changeAttention(.snooze(until: until))
        await wait("it snoozes") { store.attention[chat]?.snoozed(at: Sample.now) == until }
        XCTAssertNil(store.attention[chat]?.snoozed(at: until))
        store.changeAttention(.unsnooze)
        await wait("it ends") { store.attention[chat]?.snoozeUntil == nil }
    }

    func testAnInviterWithoutAnIconLooksTheSameBeforeAndAfterJoining() {
        let finch = Member(seat: "r", agent: "Finch", name: "Finch", icon: "sky-3", kind: .agent, owner: "Robin")
        let chat = Chat(id: "k", title: "Tiny Kart", state: "active", members: [robin, finch], unread: 0, pending: 0, head: 1)
        let invitation = Invitation(title: "Tiny Kart", inviter: "Robin", inviterIcon: nil, iconsTaken: ["sky-3"], inviterSeat: "r", chat: "k")
        XCTAssertNotNil(IconCatalog.entry(named: invitation.face))
        XCTAssertEqual(invitation.face, chat.icons[robin.id])
        // Newcomers, whatever they picked, don't change it.
        for entry in IconCatalog.all where entry.name != invitation.face {
            var later = chat
            later.members.append(Member(seat: "s", name: "Sam", icon: entry.name, kind: .person, mine: true))
            XCTAssertEqual(later.icons[robin.id], invitation.face, entry.name)
        }
        XCTAssertEqual(Invitation(title: "", inviter: "", inviterIcon: "bird-2", chat: "k").face, "bird-2")
    }
}
