import AppKit
import XCTest
@testable import HilltopCore

@MainActor
final class InvitationLinkTests: XCTestCase {
    func testCopyPasteUsesOnePrivateItemAndPreviewsWithoutAccepting() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let fake = FakeHilltop()
        fake.linkEnabled = true
        let review = InvitationReview()
        XCTAssertNil(InvitationClipboard.paste(from: board))
        try InvitationClipboard.copy(String(decoding: fake.linkInput, as: UTF8.self), to: board)
        XCTAssertEqual(board.pasteboardItems?.count, 1)
        for type in ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType"] {
            XCTAssertTrue(board.types?.contains(.init(type)) == true)
        }
        let data = try XCTUnwrap(InvitationClipboard.paste(from: board))
        XCTAssertTrue(data == fake.linkInput)
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let inbox = InboxModel(helper: HelperClient(runner: fake, state: root),
                               uiStore: UIStateStore(directory: root.appendingPathComponent("ui")))
        inbox.openPastedInvitation(data)
        await review.load(try XCTUnwrap(inbox.takeOpenedInvitation()), using: inbox.helper)
        XCTAssertNil(inbox.takeOpenedInvitation())
        XCTAssertNotNil(review.preview)
        XCTAssertEqual(fake.calls.map { $0.command.first }, ["preview"])
    }

    func testShareAgainAndSaveReuseOneInvitationAndRemoveScratch() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let fake = FakeHilltop()
        fake.profile = Identity(owner: "Robin", agent: "Wren")
        fake.mailboxRelay = "https://relay.example.test"
        fake.linkEnabled = true
        let store = UIStateStore(directory: root.appendingPathComponent("ui"))
        let model = InboxModel(helper: HelperClient(runner: fake, state: root), uiStore: store)
        await model.start()
        let result = try await model.createInvitation(agent: "Oak")
        defer { PrivateScratch.remove(result.file.deletingLastPathComponent()) }
        XCTAssertEqual(result.chat.canCopyLink, true)
        XCTAssertEqual(result.chat.local.agent, "Oak")
        for _ in 0..<2 {
            let copied = try await model.invitationLink(result.chat.id)
            XCTAssertTrue(Data(copied.utf8) == fake.linkInput)
        }
        let saved = try await model.exportInvitation(result.chat.id)
        defer { PrivateScratch.remove(saved.deletingLastPathComponent()) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: saved.path))
        XCTAssertEqual(fake.calls.filter { $0.command.first == "invite" }.count, 1)
        XCTAssertEqual(fake.chats.count, 1)
        let exports = fake.calls.filter { $0.command.first == "invite-file" && $0.command.contains("--link") }
        XCTAssertEqual(exports.count, 2)
        for call in exports {
            XCTAssertEqual(call.command[1], result.chat.id)
            let out = URL(fileURLWithPath: call.command[3])
            XCTAssertFalse(FileManager.default.fileExists(atPath: out.deletingLastPathComponent().path))
        }
        model.flushUIState()
        let persisted = try Data(contentsOf: store.file)
        XCTAssertFalse(String(decoding: persisted, as: UTF8.self).contains("#v2."))
        XCTAssertFalse(fake.calls.contains { $0.arguments.joined().contains("#v2.") })

        fake.linkExportFails = true
        do {
            _ = try await model.invitationLink(result.chat.id)
            XCTFail("expected refusal")
        } catch {}
        let failed = try XCTUnwrap(fake.calls.last)
        let out = URL(fileURLWithPath: failed.command[3])
        XCTAssertFalse(FileManager.default.fileExists(atPath: out.deletingLastPathComponent().path))
        XCTAssertEqual(fake.chats.count, 1)
    }

    func testPasteBeforeSetupPreviewsOnlyThenAcceptsExactInputWithChosenAgent() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let fake = FakeHilltop()
        fake.linkEnabled = true
        let model = InboxModel(helper: HelperClient(runner: fake, state: root),
                               uiStore: UIStateStore(directory: root.appendingPathComponent("ui")))
        await model.start()
        let review = InvitationReview()
        await review.load(fake.linkInput, using: model.helper)
        XCTAssertNotNil(review.preview)
        XCTAssertNil(review.error)
        XCTAssertTrue(fake.profile.isEmpty)
        XCTAssertFalse(fake.calls.contains { ["init", "accept", "sync"].contains($0.command.first ?? "") })
        let input = try XCTUnwrap(review.invitation)
        let chat = try await model.accept(invitation: input, owner: "Robin", agent: "Oak")
        XCTAssertEqual(chat.local.agent, "Oak")
        for command in ["preview", "accept"] {
            let call = try XCTUnwrap(fake.calls.first { $0.command.first == command })
            XCTAssertTrue(call.stdin == fake.linkInput)
            XCTAssertTrue(call.command.contains("--file"))
            XCTAssertFalse(call.arguments.joined().contains("#v2."))
        }
        // Reopening keeps the chosen agent and resumes the same chat.
        XCTAssertEqual(model.existingAgent(for: try XCTUnwrap(review.preview)), "Oak")
        let repeated = try await model.accept(invitation: input, agent: "Wren")
        XCTAssertEqual(repeated.local.agent, "Oak")
        XCTAssertEqual(fake.chats.count, 1)
        review.clear()
        XCTAssertNil(review.invitation)
        XCTAssertNil(review.preview)
    }

    func testLegacyAndLoopbackUseFilesWithoutAdvertisingLinks() async throws {
        let fake = FakeHilltop()
        fake.profile = Identity(owner: "Robin", agent: "Wren")
        fake.linkEnabled = true
        let dir = try PrivateScratch.make()
        defer { PrivateScratch.remove(dir) }
        let client = HelperClient(runner: fake, state: nil)
        let chat = try await client.invite(relay: "http://127.0.0.1:8787", privateFile: dir.appendingPathComponent("invite"))
        XCTAssertNil(chat.canCopyLink)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(chat)) as? [String: Any])
        json.removeValue(forKey: "canCopyLink")
        let legacy = try JSONDecoder().decode(ChatView.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(legacy.canCopyLink)
        json["canCopyLink"] = true
        let hosted = try JSONDecoder().decode(ChatView.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(hosted.canCopyLink, true)
    }

    func testBadReplacementAndOversizedInputRemoveConnectTarget() async throws {
        let fake = FakeHilltop()
        fake.linkEnabled = true
        let helper = HelperClient(runner: fake, state: nil)
        let review = InvitationReview()
        await review.load(fake.linkInput, using: helper)
        XCTAssertNotNil(review.invitation)
        await review.load(Data(UUID().uuidString.utf8), using: helper)
        XCTAssertNil(review.preview)
        XCTAssertNil(review.invitation)
        XCTAssertNotNil(review.error)
        let calls = fake.calls.count
        await review.load(Data(repeating: 0x61, count: 16385), using: helper)
        XCTAssertEqual(fake.calls.count, calls)
        XCTAssertNil(review.invitation)
        review.refuse("Copy an invitation first.")
        XCTAssertNil(review.preview)
    }

    func testLatePreviewCannotReplaceNewerInputOrReappearAfterClose() async throws {
        let runner = HeldPreviewRunner()
        let helper = HelperClient(runner: runner, state: nil)
        let review = InvitationReview()
        let first = Data(UUID().uuidString.utf8)
        let second = Data(UUID().uuidString.utf8)
        let one = Task { await review.load(first, using: helper) }
        await runner.waitFor(first)
        let two = Task { await review.load(second, using: helper) }
        await runner.waitFor(second)
        try await runner.finish(second, id: "second")
        await two.value
        try await runner.finish(first, id: "first")
        await one.value
        XCTAssertEqual(review.preview?.id, "second")
        XCTAssertTrue(review.invitation == second)
        let closing = Task { await review.load(first, using: helper) }
        await runner.waitFor(first)
        review.clear()
        try await runner.finish(first, id: "closed")
        await closing.value
        XCTAssertNil(review.preview)
        XCTAssertNil(review.invitation)
        XCTAssertFalse(review.loading)
    }
}

private actor HeldPreviewRunner: CommandRunner {
    private var pending: [Data: CheckedContinuation<CommandOutput, Error>] = [:]
    private var waiting: [Data: CheckedContinuation<Void, Never>] = [:]

    func run(_ arguments: [String], stdin: Data?) async throws -> CommandOutput {
        guard let stdin else { throw HelperError.unreadableOutput }
        return try await withCheckedThrowingContinuation { continuation in
            pending[stdin] = continuation
            waiting.removeValue(forKey: stdin)?.resume()
        }
    }

    func waitFor(_ data: Data) async {
        if pending[data] != nil { return }
        await withCheckedContinuation { waiting[data] = $0 }
    }

    func finish(_ data: Data, id: String) throws {
        let preview = InvitationPreview(id: id, inviter: Identity(owner: "Sam", agent: "Finch"), expires: 4_000_000_000)
        pending.removeValue(forKey: data)?.resume(returning: CommandOutput(status: 0, stdout: try JSONEncoder().encode(preview), stderr: Data()))
    }
}
