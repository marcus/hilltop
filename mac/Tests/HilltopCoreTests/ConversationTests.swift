import XCTest
@testable import HilltopCore

final class ConversationContractTests: XCTestCase {
    static let infoJSON = #"{"id":"c","agents":[{"participant":"a","name":"Oak","owner":"Robin","ownerParticipant":"p","local":true,"mention":"@Oak","lastCheck":123}],"wakeEnabled":true,"wakePending":false,"agreement":{"id":"proposal","author":"Robin","purpose":"Plan the garden","replies":"Answer when mentioned","accepted":1,"owners":2,"acceptedLocally":true},"test":{"id":"test","sent":true,"arrived":false,"checkedBy":["a"]}}"#

    func testAdditiveEvidenceAndOldHistoryDecode() throws {
        let info = try JSONDecoder().decode(ConversationInfo.self, from: Data(Self.infoJSON.utf8))
        XCTAssertEqual(info.agents[0].mention, "@Oak")
        XCTAssertNil(info.agents[0].lastRead)
        XCTAssertEqual(info.agreement?.summary, "Proposed · 1 of 2 people agreed")
        XCTAssertEqual(info.test?.delivery, "Sent · waiting for arrival evidence")
        XCTAssertNil(info.test?.readBy)
        let old = try JSONDecoder().decode(Message.self, from: Data(#"{"id":"old","author":"agent","body":"Hello"}"#.utf8))
        XCTAssertTrue(old.mentions.isEmpty)
        XCTAssertNil(old.agreement)
        var extended = old
        extended.mentions = ["a"]
        extended.agreement = AgreementText(purpose: "Plan the garden", approval: "Ask before editing")
        extended.acceptsAgreement = "earlier"
        extended.connectionTest = true
        XCTAssertEqual(try JSONDecoder().decode(Message.self, from: JSONEncoder().encode(extended)), extended)
        let malformed = try JSONDecoder().decode(Message.self, from: Data(#"{"id":"m","author":"user","body":"Still readable","mentions":42,"agreement":false}"#.utf8))
        XCTAssertEqual(malformed.body, "Still readable")
        XCTAssertTrue(malformed.mentions.isEmpty)
    }

    func testCLIContractKeepsTextOnStdinAndMutationsSeparateFromSync() async throws {
        let runner = ConversationStub()
        let helper = HelperClient(runner: runner, state: URL(fileURLWithPath: "/tmp/synthetic-state"))
        _ = try await helper.conversationInfo("c")
        let text = AgreementText(purpose: "A fictional garden", approval: "Ask first")
        _ = try await helper.proposeAgreement("c", text: text)
        _ = try await helper.acceptAgreement("c", proposal: "proposal")
        _ = try await helper.testConnection("c")
        let calls = await runner.calls
        XCTAssertEqual(calls.map(\.command), [["conversation-info", "c"], ["agreement", "c", "--file", "-"],
                                               ["agreement", "c", "--accept", "proposal"], ["test-connection", "c"]])
        XCTAssertEqual(try JSONDecoder().decode(AgreementText.self, from: XCTUnwrap(calls[1].stdin)), text)
        XCTAssertFalse(calls.flatMap(\.arguments).contains("A fictional garden"))
        XCTAssertFalse(calls.flatMap(\.command).contains("sync"))
    }

    func testNestedDistantMissingAndCyclicReplyProjectionKeepsChronology() {
        func m(_ id: String, _ parent: String? = nil) -> Message {
            Message(id: id, author: "agent", owner: "Robin", name: "Oak", body: "Synthetic", replyTo: parent, time: 1, outgoing: false)
        }
        let history = [m("root"), m("unrelated"), m("one", "root"), m("two", "root"), m("nested", "one")]
        let exchange = ReplyExchange(focusing: "nested", in: history)
        XCTAssertEqual(exchange.rootID, "root")
        XCTAssertEqual(exchange.messages.map(\.id), ["root", "one", "two", "nested"])
        let index = ReplyIndex(history)
        XCTAssertEqual(exchange.messages.filter { $0.replyTo == "root" }.count, 2)
        XCTAssertEqual(index.replyCount(for: "root"), exchange.replyCount)
        XCTAssertEqual(index.replyCount(for: "root"), 3)
        XCTAssertEqual(index.replyCount(for: "one"), 0)
        XCTAssertTrue(index.showParent(for: "one"))
        XCTAssertFalse(index.showParent(for: "two"))
        XCTAssertTrue(index.showParent(for: "nested"))
        XCTAssertFalse(ReplyIndex([m("root"), m("one", "root")]).showParent(for: "one"))
        let missing = ReplyExchange(focusing: "child", in: [m("child", "absent"), m("grandchild", "child")])
        XCTAssertNil(missing.original)
        XCTAssertEqual(missing.messages.map(\.id), ["child", "grandchild"])
        XCTAssertEqual(ReplyExchange(focusing: "nested", in: history.reversed()).messages.map(\.id), ["nested", "two", "one", "root"])
        XCTAssertEqual(ReplyExchange(focusing: "a", in: [m("a", "b"), m("b", "a")]).messages.count, 2)
    }

    func testMentionPickerPreservesTextAndCoreTokens() {
        XCTAssertNil(MentionCompletion.query(in: "name@example.test"))
        XCTAssertNil(MentionCompletion.query(in: "https://example.test/@Oak"))
        XCTAssertEqual(MentionCompletion.query(in: "Ask (@Pi"), "Pi")
        XCTAssertEqual(MentionCompletion.inserting("@Pine-2", into: "@Oak please ask @Pi"), "@Oak please ask @Pine-2 ")
        XCTAssertEqual(MentionCompletion.inserting("@agents", into: "A draft."), "A draft. @agents ")
    }
}

private actor ConversationStub: CommandRunner {
    struct Call { var command: [String]; var arguments: [String]; var stdin: Data? }
    var calls: [Call] = []
    var syncFails = false
    init(syncFails: Bool = false) { self.syncFails = syncFails }
    func run(_ arguments: [String], stdin: Data?) async throws -> CommandOutput {
        var command = arguments
        if command.first == "--state" { command.removeFirst(2) }
        if command.last == "--json" { command.removeLast() }
        calls.append(Call(command: command, arguments: arguments, stdin: stdin))
        func ok(_ value: some Encodable) throws -> CommandOutput {
            CommandOutput(status: 0, stdout: try JSONEncoder().encode(value), stderr: Data())
        }
        let chat = ChatView(id: "c", status: "connected", local: Identity(owner: "Robin", agent: "Oak"),
                            peer: Identity(owner: "Sam", agent: "Pine"), supportsReads: true)
        switch command.first {
        case "profile": return try ok(chat.local)
        case "status": return try ok([chat])
        case "history": return try ok([Message]())
        case "conversation-info": return CommandOutput(status: 0, stdout: Data(ConversationContractTests.infoJSON.utf8), stderr: Data())
        case "sync":
            if syncFails { return CommandOutput(status: 1, stdout: Data(), stderr: Data(#"{"error":"relay unavailable"}"#.utf8)) }
            return try ok(chat)
        default: return try ok(Message(id: "queued-once", author: "user", owner: "Robin", name: "Robin", body: "Synthetic", time: 1, outgoing: true))
        }
    }
}

@MainActor
final class ConversationActionTests: XCTestCase {
    func testQueuedTestSyncFailureHasDurableRetryAndNoDuplicateOrReads() async throws {
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let runner = ConversationStub(syncFails: true)
        let model = InboxModel(helper: HelperClient(runner: runner, state: directory), uiStore: UIStateStore(directory: directory.appendingPathComponent("ui")))
        await model.start()
        await model.selectChat("c")
        model.setDraft("Still composing @Oak", for: "c")
        model.setReply("earlier", for: "c")
        let queued = await model.testConnection("c")
        XCTAssertTrue(queued)
        XCTAssertTrue(model.notice?.contains("queued-once") == true)
        XCTAssertTrue(model.notice?.contains("don’t send it again") == true)
        XCTAssertEqual(model.draft(for: "c"), "Still composing @Oak")
        XCTAssertEqual(model.replyTarget(for: "c"), "earlier")
        XCTAssertTrue(model.conversationActions.isEmpty)
        let calls = await runner.calls
        XCTAssertEqual(calls.filter { $0.command.first == "test-connection" }.count, 1)
        XCTAssertFalse(calls.contains { $0.command.first == "read" })
        model.setField("Ask before editing files", .agreementApproval, scope: "c")
        model.flushUIState()
        XCTAssertEqual(model.uiStore.load().fields["agreementApproval:c"], "Ask before editing files")
    }

    func testSetupPromptIsPortableAndStopsForHumanVerification() async throws {
        let prompt = InboxModel.guestSetupPrompt
        XCTAssertTrue(prompt.contains("https://hilltop.opentangle.com/invite/"))
        XCTAssertTrue(prompt.contains("guest-setup --json again"))
        XCTAssertTrue(prompt.contains("independent three-word comparison"))
        XCTAssertTrue(prompt.contains("Never confirm on their behalf"))
        XCTAssertFalse(prompt.contains("--state"))
        XCTAssertFalse(prompt.contains("#v2."))
        XCTAssertFalse(prompt.contains("/Users/"))
    }

    func testFocusedReadsOnlyAcknowledgeVisibleMessagesAndPreserveDraftAndQuote() async throws {
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fake = FakeHilltop()
        fake.profile = Identity(owner: "Robin", agent: "Oak")
        fake.chats["c"] = ChatView(id: "c", status: "connected", local: fake.profile,
                                   peer: Identity(owner: "Sam", agent: "Pine"), supportsReads: true)
        fake.history["c"] = [
            Message(id: "root", author: "agent", owner: "Sam", name: "Pine", body: "Original", time: 1, outgoing: false),
            Message(id: "outside", author: "agent", owner: "Sam", name: "Pine", body: "Outside", time: 2, outgoing: false),
            Message(id: "reply", author: "agent", owner: "Robin", name: "Oak", body: "Reply", replyTo: "root", time: 3, outgoing: true)
        ]
        let model = InboxModel(helper: HelperClient(runner: fake, state: directory), uiStore: UIStateStore(directory: directory.appendingPathComponent("ui")))
        await model.start()
        await model.selectChat("c")
        model.setDraft("An unfinished note", for: "c")
        model.setReply("outside", for: "c")
        model.setReadingAnchor("outside", for: "c")
        // Root exists in the projection but is scrolled offscreen. The hidden main transcript
        // contributes no snapshot; only the visible reply contributes a dwell.
        XCTAssertEqual(ReplyExchange(focusing: "reply", in: model.messages).messages.map(\.id), ["root", "reply"])
        model.reportReading(ReadingSnapshot(chat: "c", visible: ["reply"], foreground: true))
        await model.commitReading()
        model.stopReading()
        let reads = fake.calls.filter { $0.command.first == "read" }
        XCTAssertEqual(reads.count, 1)
        XCTAssertEqual(try JSONDecoder().decode([String].self, from: XCTUnwrap(reads.first?.stdin)), ["reply"])
        XCTAssertTrue(fake.history["c"]![0].reads.isEmpty)
        XCTAssertTrue(fake.history["c"]![1].reads.isEmpty)
        XCTAssertEqual(model.readingAnchor(for: "c"), "outside")
        XCTAssertEqual(model.replyTarget(for: "c"), "outside")
        XCTAssertEqual(model.draft(for: "c"), "An unfinished note")
        // A focused send must respect a deliberately chosen target outside the exchange.
        await model.sendDraft(replyFallback: "root")
        XCTAssertEqual(fake.history["c"]?.last?.replyTo, "outside")
        model.flushUIState()
    }

    func testOlderHelperShowsReasonAndOrdinaryMessagesStillSendOriginalText() async throws {
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fake = FakeHilltop()
        fake.profile = Identity(owner: "Robin", agent: "Oak")
        fake.chats["c"] = ChatView(id: "c", status: "connected", local: fake.profile, peer: Identity(owner: "Sam", agent: "Pine"))
        let model = InboxModel(helper: HelperClient(runner: fake, state: directory), uiStore: UIStateStore(directory: directory.appendingPathComponent("ui")))
        await model.start()
        await model.selectChat("c")
        XCTAssertTrue(model.conversationInfoProblems["c"]?.contains("predates") == true)
        model.setDraft("@Oak and @agents, a synthetic note.", for: "c")
        await model.sendDraft(replyFallback: "parent")
        let call = try XCTUnwrap(fake.calls.first { $0.command.first == "send" })
        XCTAssertEqual(String(decoding: try XCTUnwrap(call.stdin), as: UTF8.self), "@Oak and @agents, a synthetic note.")
        XCTAssertTrue(call.command.contains("parent"))
    }
}
