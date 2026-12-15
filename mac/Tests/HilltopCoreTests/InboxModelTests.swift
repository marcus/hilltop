import XCTest
@testable import HilltopCore

@MainActor
final class InboxModelTests: XCTestCase {
    var root: URL!

    override func setUp() async throws {
        root = try makeTempDirectory()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    func makeModel(_ fake: FakeHilltop) -> InboxModel {
        InboxModel(helper: HelperClient(runner: fake, state: root.appendingPathComponent("cli")),
                   uiStore: UIStateStore(directory: root.appendingPathComponent("cli/mac-app")))
    }

    func connectedFake() -> FakeHilltop {
        let fake = FakeHilltop()
        fake.profile = Identity(owner: "Robin", agent: "Wren")
        fake.chats["c1"] = ChatView(id: "c1", status: "connected", local: fake.profile, peer: .init(owner: "Sam", agent: "Finch"), messages: 1)
        fake.chats["c2"] = ChatView(id: "c2", status: "disconnected", local: fake.profile, peer: .init(owner: "Lee", agent: "Heron"))
        fake.history["c1"] = [Message(id: "h1", author: "agent", owner: "Sam", name: "Finch", body: "Hello Wren", time: 10, outgoing: false)]
        return fake
    }

    func testFirstLaunchShowsWelcomeAndExampleNeedsNoSetup() async throws {
        let fake = FakeHilltop()
        let model = makeModel(fake)
        await model.start()
        XCTAssertEqual(model.startup, .welcome)
        XCTAssertTrue(model.isolated)

        await model.openExampleConversation()
        XCTAssertEqual(model.selection, .example)
        XCTAssertEqual(model.example?.messages.count, 2)
        XCTAssertFalse(model.exampleReplied)

        model.exampleDraft = model.exampleSuggestion
        await model.sendExampleMessage()
        XCTAssertTrue(model.exampleReplied)
        XCTAssertEqual(model.example?.messages.count, 4)
        XCTAssertEqual(model.example?.messages[2].body, model.exampleSuggestion)
        let demoCall = try XCTUnwrap(fake.calls.last)
        XCTAssertEqual(demoCall.command, ["demo", "--file", "-"])
        XCTAssertEqual(demoCall.stdin, Data(model.exampleSuggestion.utf8))

        // Only one guided message.
        model.exampleDraft = "again"
        await model.sendExampleMessage()
        XCTAssertEqual(fake.calls.filter { $0.command.first == "demo" }.count, 2)

        // The example never reaches real state: no init, no send, nothing persisted.
        model.flushUIState()
        XCTAssertFalse(fake.calls.contains { ["init", "send", "sync"].contains($0.command.first ?? "") })
        XCTAssertNil(model.uiStore.load().selected)
        XCTAssertTrue(model.uiStore.load().drafts.isEmpty)
        XCTAssertTrue(fake.profile.isEmpty)

        model.closeExample()
        XCTAssertNil(model.example)
        XCTAssertNil(model.selection)
    }

    func testOpenExampleOnLaunch() async {
        let model = makeModel(FakeHilltop())
        await model.start(openExample: true)
        XCTAssertEqual(model.selection, .example)
    }

    func testSetUpCreatesProfile() async {
        let fake = FakeHilltop()
        let model = makeModel(fake)
        await model.start()
        let blank = await model.setUp(owner: "  ", agent: "Wren")
        XCTAssertFalse(blank)
        XCTAssertNotNil(model.notice)
        let ok = await model.setUp(owner: "Robin", agent: "Wren")
        XCTAssertTrue(ok)
        XCTAssertEqual(model.startup, .ready)
        XCTAssertEqual(model.profile, Identity(owner: "Robin", agent: "Wren"))
        XCTAssertEqual(fake.calls.first { $0.command.first == "init" }?.command, ["init", "--owner", "Robin", "--agent", "Wren"])
    }

    func testMissingOrOldHelperIsReported() async {
        let missing = InboxModel(helper: HelperClient(runner: ProcessRunner(executable: URL(fileURLWithPath: "/nonexistent/hilltop")), state: root),
                                 uiStore: UIStateStore(directory: root.appendingPathComponent("ui")))
        await missing.start()
        guard case .broken = missing.startup else { return XCTFail("expected broken, got \(missing.startup)") }

        let old = FakeHilltop()
        old.profileUnsupported = true
        let model = makeModel(old)
        await model.start()
        guard case .broken(let message) = model.startup else { return XCTFail("expected broken") }
        XCTAssertTrue(message.contains("Reinstall"))
    }

    func testListSelectHistoryAndReply() async throws {
        let fake = connectedFake()
        let model = makeModel(fake)
        await model.start()
        XCTAssertEqual(model.startup, .ready)
        // Live conversations first.
        XCTAssertEqual(model.chats.map(\.id), ["c1", "c2"])
        XCTAssertEqual(model.selection, .chat("c1"))
        await model.historyTask?.value
        XCTAssertEqual(model.messages.map(\.id), ["h1"])

        model.setDraft("Sounds good to me", for: "c1")
        await model.sendDraft()
        XCTAssertEqual(model.draft(for: "c1"), "")
        let send = try XCTUnwrap(fake.calls.first { $0.command.first == "send" })
        XCTAssertEqual(send.command, ["send", "c1", "--as", "user", "--file", "-"])
        XCTAssertEqual(send.stdin, Data("Sounds good to me".utf8))
        XCTAssertTrue(fake.calls.contains { $0.command == ["sync", "c1"] })
        XCTAssertEqual(model.messages.last?.body, "Sounds good to me")
        XCTAssertEqual(model.messages.last.flatMap(Presentation.receipt), "Delivered")
        XCTAssertEqual(Speaker(model.messages.last!), .me)
    }

    func testCannotSendToDisconnectedOrEmptyDraft() async {
        let fake = connectedFake()
        let model = makeModel(fake)
        await model.start()
        await model.sendDraft()
        model.selection = .chat("c2")
        model.setDraft("hello", for: "c2")
        await model.sendDraft()
        XCTAssertFalse(fake.calls.contains { $0.command.first == "send" })
    }

    func testDraftsAndSelectionSurviveRelaunch() async throws {
        let fake = connectedFake()
        let first = makeModel(fake)
        await first.start()
        first.setDraft("unfinished for c1", for: "c1")
        first.selection = .chat("c2")
        first.setDraft("note on c2", for: "c2")
        first.flushUIState()

        let second = makeModel(fake)
        await second.start()
        XCTAssertEqual(second.selection, .chat("c2"))
        XCTAssertEqual(second.draft(for: "c1"), "unfinished for c1")
        XCTAssertEqual(second.draft(for: "c2"), "note on c2")
        // UI state lives beside, never inside, the service's files.
        let files = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("cli/mac-app").path)
        XCTAssertEqual(files, ["ui.json"])
    }

    func testOfflineSyncKeepsHistoryAndFlagsIndicator() async {
        let fake = connectedFake()
        let model = makeModel(fake)
        await model.start()
        await model.historyTask?.value
        XCTAssertEqual(model.messages.map(\.id), ["h1"])
        fake.relayReachable = false
        await model.syncAll()
        XCTAssertTrue(model.offline)
        XCTAssertNil(model.notice, "automatic syncs don't interrupt")
        XCTAssertEqual(model.messages.map(\.id), ["h1"])
        // Disconnected conversations are not synced.
        XCTAssertFalse(fake.calls.contains { $0.command == ["sync", "c2"] })

        await model.syncAll(userInitiated: true)
        XCTAssertNotNil(model.notice)

        fake.relayReachable = true
        await model.syncAll()
        XCTAssertFalse(model.offline)
    }

    func testBusyStateIsRetriedQuietly() async {
        let fake = connectedFake()
        let model = makeModel(fake)
        await model.start()
        fake.busy = true
        await model.syncAll()
        XCTAssertNil(model.notice)
        XCTAssertEqual(model.chats.count, 2, "keeps the last good list")
    }

    func testOfflineSendStaysQueued() async {
        let fake = connectedFake()
        let model = makeModel(fake)
        await model.start()
        fake.relayReachable = false
        model.setDraft("later", for: "c1")
        await model.sendDraft()
        XCTAssertTrue(model.offline)
        XCTAssertEqual(model.messages.last?.body, "later")
        XCTAssertEqual(model.messages.last.flatMap(Presentation.receipt), "Waiting to send")
        XCTAssertTrue(model.notice?.contains(model.messages.last!.id) == true)
        XCTAssertTrue(model.notice?.contains("don’t send it again") == true)
    }

    func testDisconnectWhileOfflineRetriesAfterRestart() async {
        let fake = connectedFake()
        let model = makeModel(fake)
        await model.start()
        await model.historyTask?.value
        fake.relayReachable = false
        await model.disconnect("c1")
        XCTAssertTrue(model.chats.first { $0.id == "c1" }?.closePending == true)
        fake.relayReachable = true
        let reopened = makeModel(fake)
        await reopened.start()
        await reopened.syncAll()
        XCTAssertEqual(fake.calls.filter { $0.command == ["sync", "c1"] }.count, 2)
        XCTAssertNil(reopened.chats.first { $0.id == "c1" }?.closePending)
        await reopened.syncAll()
        XCTAssertEqual(fake.calls.filter { $0.command == ["sync", "c1"] }.count, 2)
    }

    func testNewDraftSurvivesCompletionOfEarlierSend() async {
        let fake = connectedFake()
        let model = makeModel(fake)
        await model.start()
        await model.historyTask?.value
        model.setDraft("first", for: "c1")
        fake.duringSend = { [weak model] in model?.setDraft("next", for: "c1") }
        await model.sendDraft()
        XCTAssertEqual(model.draft(for: "c1"), "next")
        XCTAssertEqual(model.messages.last?.body, "first")
    }

    func testCLISetupAppearsInOpenWelcomeWindow() async {
        let fake = FakeHilltop()
        let model = makeModel(fake)
        await model.start()
        fake.profile = Identity(owner: "Sam", agent: "Pine")
        await model.syncAll()
        XCTAssertEqual(model.startup, .ready)
        XCTAssertEqual(model.profile, fake.profile)
    }

    func testDisconnect() async {
        let fake = connectedFake()
        let model = makeModel(fake)
        await model.start()
        await model.disconnect("c1")
        XCTAssertEqual(model.chats.first { $0.id == "c1" }?.phase, .disconnected)
        XCTAssertTrue(fake.calls.contains { $0.command == ["disconnect", "c1"] })
    }

    func testInviterFlowWritesPrivateFile() async throws {
        let fake = FakeHilltop()
        fake.profile = Identity(owner: "Robin", agent: "Wren")
        let model = makeModel(fake)
        await model.start()
        do {
            _ = try await model.createInvitation(relay: "https://example.com")
            XCTFail("public mailbox must be refused")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("private mailbox"))
        }
        let result = try await model.createInvitation(relay: " http://127.0.0.1:8787 ")
        XCTAssertEqual(result.chat.phase, .waitingForPeer)
        XCTAssertEqual(model.selection, .chat(result.chat.id))
        XCTAssertEqual((try FileManager.default.attributesOfItem(atPath: result.file.path)[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        let dest = root.appendingPathComponent("saved-invitation.json")
        try PrivateFileExport.move(result.file, to: dest)
        PrivateScratch.remove(result.file.deletingLastPathComponent())
        XCTAssertTrue(FileManager.default.fileExists(atPath: dest.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: result.file.deletingLastPathComponent().path))
    }

    func testAcceptorFlowPreviewAcceptWordsConfirm() async throws {
        let fake = FakeHilltop()
        fake.profile = Identity(owner: "Robin", agent: "Wren")
        let model = makeModel(fake)
        await model.start()
        let invitation = Data("{\"version\":1}".utf8)
        let preview = try await model.preview(invitation: invitation)
        XCTAssertEqual(preview.inviter.agent, "Finch")
        XCTAssertTrue(model.chats.isEmpty, "preview doesn't spend or create anything")
        let chat = try await model.accept(invitation: invitation)
        XCTAssertEqual(chat.phase, .awaitingConfirmation)
        XCTAssertEqual(model.selection, .chat(chat.id))
        let words = try await model.words(for: chat.id)
        XCTAssertEqual(Presentation.displayWords(words), "amber · brook · cedar")
        try await model.confirmMatch(chat.id, words: words)
        XCTAssertEqual(model.chats.first?.phase, .waitingForConfirmation)
    }

    func testMismatchedWordsCancel() async throws {
        let fake = FakeHilltop()
        fake.profile = Identity(owner: "Robin", agent: "Wren")
        let model = makeModel(fake)
        await model.start()
        let chat = try await model.accept(invitation: Data("{\"version\":1}".utf8))
        do {
            try await model.confirmMatch(chat.id, words: "wrong words here")
            XCTFail("expected mismatch")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("didn't match"))
        }
    }

    func testBadInvitationIsExplained() async {
        let fake = FakeHilltop()
        fake.profile = Identity(owner: "Robin", agent: "Wren")
        let model = makeModel(fake)
        await model.start()
        do {
            _ = try await model.preview(invitation: Data("hello".utf8))
            XCTFail("expected failure")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("isn't a Hilltop invitation"))
        }
    }
}
