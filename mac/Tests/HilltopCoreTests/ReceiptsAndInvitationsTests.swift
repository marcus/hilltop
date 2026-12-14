import CoreGraphics
import XCTest
@testable import HilltopCore

/// Opening invitation files, the private mailbox, and per-person and per-agent reads. All
/// against the fake helper that follows the shared CLI contract.
@MainActor
final class ReceiptsAndInvitationsTests: XCTestCase {
    var root: URL!

    override func setUp() async throws {
        root = try makeTempDirectory()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    func makeModel(_ fake: FakeHilltop) -> InboxModel {
        let model = InboxModel(helper: HelperClient(runner: fake, state: root.appendingPathComponent("cli")),
                               uiStore: UIStateStore(directory: root.appendingPathComponent("cli/mac-app")))
        model.readDwell = 0.05
        return model
    }

    func write(_ name: String, _ contents: String) throws -> URL {
        let url = root.appendingPathComponent(name)
        try Data(contents.utf8).write(to: url)
        return url
    }

    static let sam = ReadRecord(participant: "p-peer-user", owner: "Sam", name: "Sam", role: .user, time: 50, local: false)
    static let finch = ReadRecord(participant: "p-peer-agent", owner: "Sam", name: "Finch", role: .agent, time: 60, local: false)
    static let wren = ReadRecord(participant: "p-local-agent", owner: "Robin", name: "Wren", role: .agent, time: 70, local: true)
    static let robin = ReadRecord(participant: "p-local-user", owner: "Robin", name: "Robin", role: .user, time: 80, local: true)

    /// A conversation that supports reads, with one message from each kind of author.
    func readingFake(supportsReads: Bool? = true) -> FakeHilltop {
        let fake = FakeHilltop()
        fake.profile = Identity(owner: "Robin", agent: "Wren")
        fake.chats["c1"] = ChatView(id: "c1", status: "connected", local: fake.profile, peer: .init(owner: "Sam", agent: "Finch"),
                                    messages: 4, supportsReads: supportsReads)
        fake.chats["c2"] = ChatView(id: "c2", status: "connected", local: fake.profile, peer: .init(owner: "Lee", agent: "Heron"),
                                    supportsReads: true)
        fake.history["c1"] = [
            Message(id: "a", author: "agent", owner: "Sam", name: "Finch", body: "Hello Wren", time: 10, outgoing: false),
            Message(id: "b", author: "user", owner: "Sam", name: "Sam", body: "Hi all", time: 11, outgoing: false),
            Message(id: "c", author: "agent", owner: "Robin", name: "Wren", body: "Hello Finch", time: 12, outgoing: true, sent: true, arrived: true),
            Message(id: "d", author: "user", owner: "Robin", name: "Robin", body: "Hi Sam", time: 13, outgoing: true, sent: true, arrived: true),
        ]
        fake.history["c2"] = [Message(id: "z", author: "agent", owner: "Lee", name: "Heron", body: "Other chat", time: 5, outgoing: false)]
        return fake
    }

    func readyModel(_ fake: FakeHilltop, chat: String = "c1") async -> InboxModel {
        let model = makeModel(fake)
        await model.start()
        model.selection = .chat(chat)
        await model.historyTask?.value
        return model
    }

    func readCalls(_ fake: FakeHilltop) -> [FakeHilltop.Call] { fake.calls.filter { $0.command.first == "read" } }

    func marked(_ call: FakeHilltop.Call) -> [String] {
        (try? JSONDecoder().decode([String].self, from: call.stdin ?? Data())) ?? []
    }

    // MARK: Contract decoding

    func testDecodesReadsAndAbsentFieldsAsLegacy() throws {
        let legacy = try JSONDecoder().decode(ChatView.self, from: Data(#"{"id":"x","status":"connected","local":{"owner":"A","agent":"B"},"peer":{"owner":"C","agent":"D"},"queued":0,"messages":0,"next":""}"#.utf8))
        XCTAssertFalse(legacy.readsEnabled)
        let modern = try JSONDecoder().decode(ChatView.self, from: Data(#"{"id":"x","status":"connected","local":{"owner":"A","agent":"B"},"peer":{"owner":"C","agent":"D"},"queued":0,"messages":0,"next":"","supportsReads":true}"#.utf8))
        XCTAssertTrue(modern.readsEnabled)
        let message = try JSONDecoder().decode(Message.self, from: Data(#"{"id":"m","author":"user","body":"hi","reads":[{"participant":"p1","owner":"C","name":"C","role":"user","time":123,"local":false},{"participant":"p2","owner":"C","name":"D","role":"agent","time":124,"local":false}]}"#.utf8))
        XCTAssertEqual(message.reads.map(\.role), [.user, .agent])
        XCTAssertEqual(message.reads.first?.time, 123)
        let old = try JSONDecoder().decode(Message.self, from: Data(#"{"id":"m","author":"user","body":"hi"}"#.utf8))
        XCTAssertTrue(old.reads.isEmpty)
        let mailbox = try JSONDecoder().decode(MailboxStatus.self, from: Data(#"{"configured":false,"relay":""}"#.utf8))
        XCTAssertFalse(mailbox.configured)
        let preview = try JSONDecoder().decode(InvitationPreview.self, from: Data(#"{"id":"i","inviter":{"owner":"Sam","agent":"Finch"},"expires":1,"relay":"https://relay.example.test"}"#.utf8))
        XCTAssertEqual(preview.relayHost, "relay.example.test")
    }

    // MARK: Layout: what counts as on screen

    func testVisibilityNeedsTheWholeBubbleOrMostOfTheScreen() {
        let viewport = CGRect(x: 0, y: 100, width: 600, height: 400)
        XCTAssertTrue(ReadVisibility.isReadable(bubble: CGRect(x: 20, y: 200, width: 300, height: 40), viewport: viewport))
        // Clipped at the top or bottom edge.
        XCTAssertFalse(ReadVisibility.isReadable(bubble: CGRect(x: 20, y: 80, width: 300, height: 40), viewport: viewport))
        XCTAssertFalse(ReadVisibility.isReadable(bubble: CGRect(x: 20, y: 480, width: 300, height: 40), viewport: viewport))
        // Offscreen entirely.
        XCTAssertFalse(ReadVisibility.isReadable(bubble: CGRect(x: 20, y: 900, width: 300, height: 40), viewport: viewport))
        // Clipped sideways (a narrow window).
        XCTAssertFalse(ReadVisibility.isReadable(bubble: CGRect(x: 500, y: 200, width: 300, height: 40), viewport: viewport))
        // A message taller than the screen counts once it fills most of it.
        XCTAssertTrue(ReadVisibility.isReadable(bubble: CGRect(x: 20, y: 50, width: 300, height: 900), viewport: viewport))
        XCTAssertFalse(ReadVisibility.isReadable(bubble: CGRect(x: 20, y: 400, width: 300, height: 900), viewport: viewport))
        // Zero-sized frames (not laid out yet) never count.
        XCTAssertFalse(ReadVisibility.isReadable(bubble: .zero, viewport: viewport))
        XCTAssertFalse(ReadVisibility.isReadable(bubble: CGRect(x: 20, y: 200, width: 300, height: 40), viewport: .zero))
    }

    func testBubblesUnderTheNoticeDontCount() {
        let viewport = CGRect(x: 0, y: 0, width: 600, height: 400)
        let frames = ["top": CGRect(x: 20, y: 10, width: 300, height: 40), "mid": CGRect(x: 20, y: 200, width: 300, height: 40)]
        XCTAssertEqual(ReadVisibility.readable(frames, viewport: viewport), ["top", "mid"])
        XCTAssertEqual(ReadVisibility.readable(frames, viewport: viewport, covers: [CGRect(x: 0, y: 0, width: 560, height: 60)]), ["mid"])
    }

    // MARK: Read rules and presentation

    func testOnlyOthersMessagesAndMyAgentsAreMineToRead() {
        var messages = readingFake().history["c1"]!
        XCTAssertEqual(ReadRules.unreadByMe(messages), ["a", "b", "c"], "my own words aren't mine to read; my agent's are")
        messages[0].reads = [Self.robin]
        messages[1].canceled = true
        XCTAssertEqual(ReadRules.unreadByMe(messages), ["c"])
        // Another participant's read never stands in for mine.
        messages[2].reads = [Self.sam, Self.finch]
        XCTAssertEqual(ReadRules.unreadByMe(messages), ["c"])
    }

    func testReadSummaryShowsOthersSeparateFromDelivery() {
        var mine = readingFake().history["c1"]![3]
        XCTAssertNil(Presentation.readSummary(mine, readsEnabled: true))
        mine.reads = [Self.finch, Self.sam, Self.wren, Self.robin, Self.sam]
        XCTAssertEqual(Presentation.readSummary(mine, readsEnabled: true), "Read by Sam, Finch, and Wren")
        XCTAssertEqual(Presentation.receipt(mine), "Delivered")
        XCTAssertNil(Presentation.readSummary(mine, readsEnabled: false), "legacy conversations show delivery only")

        // Sam's own read of Sam's message isn't news; my agent's read of it is.
        var theirs = readingFake().history["c1"]![1]
        theirs.reads = [Self.sam, Self.wren, Self.robin]
        XCTAssertEqual(Presentation.readSummary(theirs, readsEnabled: true), "Read by Wren")
    }

    func testDetailsListEveryOtherParticipant() {
        let fake = readingFake()
        var m = fake.history["c1"]![3]
        m.reads = [Self.finch]
        let rows = Presentation.details(m, chat: fake.chats["c1"]!)
        XCTAssertEqual(rows.map(\.title), ["Written", "Delivery", "Wren (your agent)", "Sam", "Finch (Sam’s agent)"])
        XCTAssertEqual(rows.map(\.done), [true, true, false, false, true])
        XCTAssertEqual(rows[1].value, "Delivered")
        XCTAssertEqual(rows[3].value, "Not read yet")
        var legacy = fake.chats["c1"]!
        legacy.supportsReads = nil
        XCTAssertEqual(Presentation.details(m, chat: legacy).count, 2)
    }

    // MARK: Recording the person's reads

    func testForegroundVisibleMessagesAreMarkedAsTheUserOnly() async throws {
        let fake = readingFake()
        let model = await readyModel(fake)
        model.reportReading(ReadingSnapshot(chat: "c1", visible: ["a", "b", "c", "d"], foreground: true))
        await model.commitReading()
        let call = try XCTUnwrap(readCalls(fake).first)
        XCTAssertEqual(call.command, ["read", "c1", "--as", "user", "--file", "-"])
        XCTAssertEqual(marked(call), ["a", "b", "c"], "never my own message, and IDs travel on stdin")
        XCTAssertTrue(model.pendingReads.isEmpty)
        XCTAssertFalse(fake.calls.contains { $0.command.contains("agent") && $0.command.first == "read" },
                       "the app never marks for the agent")

        // Already recorded: seeing them again, syncing or reloading never marks twice.
        model.reportReading(ReadingSnapshot(chat: "c1", visible: ["a", "b"], foreground: true))
        await model.commitReading()
        await model.syncAll()
        await model.loadHistory("c1")
        model.reportReading(ReadingSnapshot(chat: "c1", visible: ["a", "b", "c"], foreground: true))
        await model.commitReading()
        XCTAssertEqual(readCalls(fake).count, 1)
    }

    func testBackgroundHiddenWrongChatAndLegacyNeverMark() async {
        let fake = readingFake()
        let model = await readyModel(fake)
        // Background window, sheet over it or another app in front.
        model.reportReading(ReadingSnapshot(chat: "c1", visible: ["a", "b"], foreground: false))
        await model.commitReading()
        // Nothing actually on screen.
        model.reportReading(ReadingSnapshot(chat: "c1", visible: [], foreground: true))
        await model.commitReading()
        // A snapshot from a conversation that isn't the open one, or messages from elsewhere.
        model.reportReading(ReadingSnapshot(chat: "c2", visible: ["z"], foreground: true))
        await model.commitReading()
        model.reportReading(ReadingSnapshot(chat: "c1", visible: ["z"], foreground: true))
        await model.commitReading()
        // Sending, syncing and reading history mark nothing either.
        model.setDraft("Hello", for: "c1")
        await model.sendDraft()
        await model.syncAll(userInitiated: true)
        XCTAssertTrue(readCalls(fake).isEmpty)

        let legacy = readingFake(supportsReads: nil)
        let old = await readyModel(legacy)
        old.reportReading(ReadingSnapshot(chat: "c1", visible: ["a"], foreground: true))
        await old.commitReading()
        XCTAssertTrue(readCalls(legacy).isEmpty, "conversations without reads never get read calls")
    }

    func testTheExampleNeverMarks() async {
        let fake = readingFake()
        let model = await readyModel(fake)
        await model.openExampleConversation()
        model.reportReading(ReadingSnapshot(chat: "example", visible: ["e1", "e2"], foreground: true))
        await model.commitReading()
        XCTAssertTrue(readCalls(fake).isEmpty)
    }

    func testSwitchingAwayBeforeTheDwellMarksNothing() async throws {
        let fake = readingFake()
        let model = await readyModel(fake)
        model.readDwell = 0.3
        model.reportReading(ReadingSnapshot(chat: "c1", visible: ["a"], foreground: true))
        // Scrolling moves things before the wait ends; then the window loses focus.
        model.reportReading(ReadingSnapshot(chat: "c1", visible: ["b"], foreground: true))
        model.reportReading(ReadingSnapshot(chat: "c1", visible: ["b"], foreground: false))
        try await Task.sleep(nanoseconds: 600_000_000)
        XCTAssertTrue(readCalls(fake).isEmpty)

        // Holding still in the foreground marks after the dwell, without anyone calling commit.
        model.readDwell = 0.05
        model.reportReading(ReadingSnapshot(chat: "c1", visible: ["b"], foreground: true))
        for _ in 0..<40 where readCalls(fake).isEmpty { try await Task.sleep(nanoseconds: 25_000_000) }
        XCTAssertEqual(readCalls(fake).map(marked), [["b"]])
    }

    func testFailedReadsStayPendingAndRetryOnSync() async throws {
        let fake = readingFake()
        let model = await readyModel(fake)
        fake.readFails = true
        model.reportReading(ReadingSnapshot(chat: "c1", visible: ["a", "b"], foreground: true))
        await model.commitReading()
        XCTAssertEqual(model.pendingReads["c1"], ["a", "b"])
        // Leaving the conversation doesn't drop what was already seen.
        model.selection = .chat("c2")
        fake.readFails = false
        await model.syncAll()
        let calls = readCalls(fake)
        XCTAssertEqual(calls.count, 2)
        XCTAssertEqual(marked(calls[1]), ["a", "b"])
        XCTAssertTrue(model.pendingReads.isEmpty)
    }

    func testOlderHelperWithoutReadDropsPendingOnce() async {
        let fake = readingFake()
        fake.readUnsupported = true
        let model = await readyModel(fake)
        model.reportReading(ReadingSnapshot(chat: "c1", visible: ["a"], foreground: true))
        await model.commitReading()
        await model.syncAll()
        XCTAssertEqual(readCalls(fake).count, 1)
        XCTAssertTrue(model.pendingReads.isEmpty)
        XCTAssertNil(model.notice)
    }

    // MARK: Opening invitation files (handoff and recognition)

    func testRecognisesInvitationFiles() throws {
        XCTAssertTrue(PrivateFile.looksLikeInvitation(URL(fileURLWithPath: "/tmp/From Sam.hilltop")))
        XCTAssertTrue(PrivateFile.looksLikeInvitation(URL(fileURLWithPath: "/tmp/old.JSON")))
        XCTAssertFalse(PrivateFile.looksLikeInvitation(URL(fileURLWithPath: "/tmp/notes.txt")))
        XCTAssertFalse(PrivateFile.looksLikeInvitation(URL(string: "https://example.com/x.hilltop")!))
        XCTAssertEqual(PrivateFile.invitationType.preferredFilenameExtension, "hilltop")
        XCTAssertTrue(PrivateFile.invitationType.conforms(to: .json))
    }

    func testColdStartOpenBeforeProfileThenNameAndConnect() async throws {
        let fake = FakeHilltop()
        let model = makeModel(fake)
        // Finder hands the file over before startup finishes.
        let url = try write("From Sam.hilltop", "{\"version\":1,\"token\":\"capability-value\"}")
        model.openInvitationFile(url)
        XCTAssertNotNil(model.openedInvitation)
        await model.start()
        XCTAssertEqual(model.startup, .welcome)

        let data = try XCTUnwrap(model.takeOpenedInvitation())
        XCTAssertNil(model.takeOpenedInvitation(), "the sheet takes it once")
        let preview = try await model.preview(invitation: data)
        XCTAssertEqual(preview.inviter, Identity(owner: "Sam", agent: "Finch"))
        XCTAssertEqual(preview.relayHost, "relay.example.test")
        XCTAssertFalse(fake.calls.contains { ["accept", "init", "sync"].contains($0.command.first ?? "") },
                       "opening and previewing send nothing")

        // Blank names: nothing is set up or accepted.
        do {
            _ = try await model.accept(invitation: data, owner: " ", agent: "Wren")
            XCTFail("blank names must be refused")
        } catch {
            XCTAssertEqual(error.localizedDescription, "Enter your name and your agent's name.")
        }
        XCTAssertFalse(fake.calls.contains { ["accept", "init"].contains($0.command.first ?? "") })

        let chat = try await model.accept(invitation: data, owner: "Robin", agent: "Wren")
        XCTAssertEqual(model.startup, .ready)
        XCTAssertEqual(fake.profile, Identity(owner: "Robin", agent: "Wren"))
        XCTAssertEqual(chat.local, fake.profile)
        XCTAssertEqual(model.localAgentNames, ["Wren"])
        XCTAssertEqual(chat.phase, .awaitingConfirmation, "words come next; nothing is connected yet")
        XCTAssertEqual(model.selection, .chat(chat.id))
        XCTAssertEqual(fake.calls.map { $0.command.first ?? "" }.filter { ["init", "accept"].contains($0) }, ["init", "accept"])
        for call in fake.calls {
            XCTAssertFalse(call.arguments.joined(separator: " ").contains("capability-value"))
        }
    }

    func testOpeningWithAProfileUsesIt() async throws {
        let fake = FakeHilltop()
        fake.profile = Identity(owner: "Robin", agent: "Wren")
        let model = makeModel(fake)
        await model.start()
        model.openInvitationFile(try write("x.hilltop", "{\"version\":1}"))
        let data = try XCTUnwrap(model.takeOpenedInvitation())
        _ = try await model.accept(invitation: data, owner: "", agent: model.profile.agent)
        XCTAssertFalse(fake.calls.contains { $0.command.first == "init" })
        XCTAssertTrue(fake.calls.contains { $0.command == ["accept", "--file", "-"] })
    }

    func testOpeningWithAnotherAgentKeepsBothChatsWithTheSameFriend() async throws {
        let fake = readingFake()
        let model = await readyModel(fake)
        let data = Data(#"{"version":1}"#.utf8)
        let preview = try await model.preview(invitation: data)
        XCTAssertNil(model.existingAgent(for: preview))
        XCTAssertEqual(model.localAgentNames, ["Wren"])

        let chat = try await model.accept(invitation: data, owner: "", agent: " Blue Jay ")
        let call = try XCTUnwrap(fake.calls.last { $0.command.first == "accept" })
        XCTAssertEqual(call.command, ["accept", "--file", "-", "--agent", "Blue Jay"])
        XCTAssertEqual(call.stdin, data)
        XCTAssertFalse(fake.calls.contains { $0.command.first == "init" })
        XCTAssertEqual(model.selectedChat, chat)
        XCTAssertEqual(chat.peer, preview.inviter)
        XCTAssertEqual(Presentation.title(chat), "Blue Jay & Finch")
        let original = try XCTUnwrap(model.chats.first { $0.id == "c1" })
        XCTAssertEqual(Presentation.title(original), "Wren & Finch")
        XCTAssertEqual(model.localAgentNames, ["Wren", "Blue Jay"])
        XCTAssertEqual(fake.profile.agent, "Wren")
        XCTAssertEqual(model.profile.agent, "Wren")
    }

    func testRetryAfterOfflineAcceptanceShowsTheSavedAgent() async throws {
        let fake = readingFake()
        let model = await readyModel(fake)
        let data = Data(#"{"version":1}"#.utf8)
        let preview = try await model.preview(invitation: data)
        fake.relayReachable = false
        do {
            _ = try await model.accept(invitation: data, agent: "Oak")
            XCTFail("expected an offline error")
        } catch let error as HelperError {
            XCTAssertTrue(error.isOffline)
        }
        let saved = try XCTUnwrap(model.existingAgent(for: preview))
        XCTAssertEqual(saved, "Oak")
        fake.relayReachable = true
        let retried = try await model.accept(invitation: data, owner: "", agent: saved)
        XCTAssertEqual(retried.local.agent, "Oak")
        XCTAssertEqual(model.selectedChat?.id, preview.id)
    }

    func testBothAgentsCanHaveTheSameNameWithoutSharingAReadOrAuthorLabel() async throws {
        let fake = readingFake()
        fake.chats["c1"]?.local.agent = "Finch"
        fake.history["c1"] = [Message(id: "hello", author: "agent", owner: "Sam", name: "Finch",
                                     body: "Hi", time: 10, outgoing: false)]
        let model = await readyModel(fake)
        let chat = try XCTUnwrap(model.selectedChat)
        let sent = try await model.helper.send(chat.id, body: "Hello", as: "agent")
        XCTAssertEqual(Presentation.authorLabel(sent, chat: chat), "Finch · Your agent")
        XCTAssertEqual(Presentation.authorLabel(try XCTUnwrap(model.messages.first), chat: chat), "Finch · Sam’s agent")

        let note = try await model.helper.send(chat.id, body: "Welcome")
        _ = try await model.helper.read(chat.id, as: .agent, messages: [note.id])
        await model.loadHistory(chat.id)
        let read = try XCTUnwrap(model.messages.last)
        XCTAssertEqual(Presentation.readSummary(read, readsEnabled: true, chat: chat), "Read by Finch (your agent)")
        let details = Presentation.details(read, chat: chat)
        XCTAssertEqual(details.first { $0.title == "Finch (your agent)" }?.done, true)
        XCTAssertEqual(details.first { $0.title == "Finch (Sam’s agent)" }?.done, false)
        var both = read
        both.reads.append(Self.finch)
        XCTAssertEqual(Presentation.readSummary(both, readsEnabled: true, chat: chat),
                       "Read by Finch (Sam’s agent) and Finch (your agent)")
    }

    func testBlankAgentIsDifferentFromOmittingTheChoice() async throws {
        let fake = readingFake()
        let model = await readyModel(fake)
        do {
            _ = try await model.createInvitation(agent: "  ")
            XCTFail("blank name must be refused")
        } catch is Refusal {}
        do {
            _ = try await model.accept(invitation: Data(), owner: "", agent: "")
            XCTFail("blank name must be refused")
        } catch is Refusal {}
        XCTAssertFalse(fake.calls.contains { ["accept", "invite"].contains($0.command.first ?? "") })
    }

    func testRefusesOtherFilesWithoutReadingThem() async throws {
        let model = makeModel(FakeHilltop())
        model.openInvitationFile(try write("notes.txt", "{\"version\":1}"))
        XCTAssertNil(model.openedInvitation)
        XCTAssertEqual(model.notice, "Hilltop can only open invitation files.")

        model.notice = nil
        model.openInvitationFile(try write("big.hilltop", String(repeating: "x", count: 9000)))
        XCTAssertNil(model.openedInvitation)
        XCTAssertEqual(model.notice, "This file isn't a Hilltop invitation, or it's damaged.")

        model.notice = nil
        let folder = root.appendingPathComponent("folder.hilltop", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        model.openInvitationFile(folder)
        XCTAssertNil(model.openedInvitation)
        XCTAssertNotNil(model.notice)

        model.notice = nil
        model.openInvitationFile(try write("empty.hilltop", ""))
        XCTAssertNil(model.openedInvitation)
        XCTAssertNotNil(model.notice)
    }

    // MARK: Private mailbox

    func testInviteUsesTheConfiguredMailboxByDefault() async throws {
        let fake = FakeHilltop()
        fake.profile = Identity(owner: "Robin", agent: "Wren")
        fake.mailboxRelay = "https://relay.example.test"
        let model = makeModel(fake)
        await model.start()
        await model.loadMailbox()
        XCTAssertEqual(model.mailbox, MailboxStatus(configured: true, relay: "https://relay.example.test"))
        XCTAssertEqual(model.mailbox?.host, "relay.example.test")

        let hosted = try await model.createInvitation()
        PrivateScratch.remove(hosted.file.deletingLastPathComponent())
        let invite = try XCTUnwrap(fake.calls.last { $0.command.first == "invite" })
        XCTAssertFalse(invite.command.contains("--relay"))
        XCTAssertFalse(invite.command.contains("--agent"))
        XCTAssertEqual(hosted.chat.local, fake.profile)
        XCTAssertEqual(hosted.file.pathExtension, "hilltop")

        // Advanced: an explicit local test mailbox.
        let local = try await model.createInvitation(relay: " http://127.0.0.1:8787 ")
        PrivateScratch.remove(local.file.deletingLastPathComponent())
        XCTAssertEqual(fake.calls.last { $0.command.first == "invite" }?.command.prefix(3), ["invite", "--relay", "http://127.0.0.1:8787"])
    }

    func testInviteUsesChosenAgentOnceWithEitherMailbox() async throws {
        let fake = readingFake()
        fake.mailboxRelay = "https://relay.example.test"
        let model = await readyModel(fake)
        for relay in [nil, "http://127.0.0.1:8787"] {
            let offer = try await model.createInvitation(relay: relay, agent: "Blue Jay")
            defer { PrivateScratch.remove(offer.file.deletingLastPathComponent()) }
            await model.historyTask?.value
            let call = try XCTUnwrap(fake.calls.last { $0.command.first == "invite" })
            let prefix = ["invite"] + (relay.map { ["--relay", $0, "--protocol", "2"] } ?? [])
            XCTAssertEqual(call.command, prefix + ["--agent", "Blue Jay", "--out", offer.file.path])
            XCTAssertEqual(model.selectedChat?.local.agent, "Blue Jay")
            XCTAssertEqual(Presentation.title(offer.chat), "Invitation from Blue Jay")
        }
        XCTAssertEqual(model.localAgentNames, ["Wren", "Blue Jay"])
        let next = try await model.createInvitation()
        defer { PrivateScratch.remove(next.file.deletingLastPathComponent()) }
        XCTAssertEqual(next.chat.local.agent, "Wren")
        XCTAssertEqual(model.profile.agent, "Wren")
    }

    func testUnconfiguredMailboxExplainsAndGrantImportsOnStdin() async throws {
        let fake = FakeHilltop()
        fake.profile = Identity(owner: "Robin", agent: "Wren")
        let model = makeModel(fake)
        await model.start()
        await model.loadMailbox()
        XCTAssertEqual(model.mailbox?.configured, false)
        XCTAssertTrue(model.mailboxSupported)
        do {
            _ = try await model.createInvitation()
            XCTFail("no mailbox yet")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("mailbox file"))
        }

        let grant = try write("mailbox file", "{\"grant\":\"sender-secret\"}")
        try await model.importMailboxFile(grant)
        XCTAssertEqual(model.mailbox?.configured, true)
        XCTAssertEqual(fake.lastGrant, Data("{\"grant\":\"sender-secret\"}".utf8))
        for call in fake.calls {
            XCTAssertFalse(call.arguments.joined(separator: " ").contains("sender-secret"))
        }
        XCTAssertEqual(fake.calls.last { $0.command.first == "mailbox" }?.command, ["mailbox", "--file", "-"])

        do {
            try await model.importMailboxFile(try write("bad", "nope"))
            XCTFail("expected refusal")
        } catch {
            XCTAssertEqual(error.localizedDescription, "This file isn't a Hilltop mailbox file, or it's damaged.")
        }
    }

    func testOlderHelperFallsBackToLocalAddress() async {
        let fake = FakeHilltop()
        fake.profile = Identity(owner: "Robin", agent: "Wren")
        fake.mailboxRelay = nil
        let model = makeModel(fake)
        await model.start()
        await model.loadMailbox()
        XCTAssertFalse(model.mailboxSupported)
        XCTAssertEqual(model.mailbox?.configured, false)
        XCTAssertNil(model.notice)
    }
}
