import XCTest
import Combine
@testable import HilltopCore

/// Runs the app's client against a real `hilltop` binary in a throwaway state directory.
/// Skipped unless HILLTOP_TEST_HELPER names the binary, for example:
///
///     HILLTOP_TEST_HELPER=$PWD/../bin/hilltop swift test --filter RealHelperTests
///
/// Covers the contract the app depends on: profile before and after init, an isolated demo with
/// and without a guided message, status and the error envelope. The second test uses a private local relay.
final class RealHelperTests: XCTestCase {
    func helper() throws -> URL {
        guard let path = ProcessInfo.processInfo.environment["HILLTOP_TEST_HELPER"], !path.isEmpty else {
            throw XCTSkip("Set HILLTOP_TEST_HELPER to a built hilltop binary to run contract tests.")
        }
        return URL(fileURLWithPath: path)
    }

    func testMailboxLinkCapabilityBeforePairing() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let runner = ProcessRunner(executable: try helper())
        let client = HelperClient(runner: runner, state: root.appendingPathComponent("guest"))
        let empty = try await client.mailbox()
        XCTAssertFalse(empty.supportsLinks)
        let grant = root.appendingPathComponent("synthetic")
        _ = try await client.call(["relay", "grant", "--out", grant.path,
                                   "--hash-out", root.appendingPathComponent("hashes").path])
        let configured = try await client.importMailbox(grant: Data(contentsOf: grant))
        XCTAssertTrue(configured.configured)
        XCTAssertTrue(configured.supportsLinks)
        let loaded = try await client.mailbox()
        XCTAssertEqual(configured, loaded)
        let legacy = try JSONDecoder().decode(MailboxStatus.self,
            from: Data(#"{"configured":true,"relay":"https://relay.example.test"}"#.utf8))
        XCTAssertFalse(legacy.supportsLinks)
    }

    func testContractAgainstRealHelper() async throws {
        let binary = try helper()
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let state = root.appendingPathComponent("state")
        let client = HelperClient(runner: ProcessRunner(executable: binary), state: state)

        let empty = try await client.profile()
        XCTAssertEqual(empty, Identity(owner: "", agent: ""))

        let demo = try await client.demo()
        XCTAssertFalse(demo.messages.isEmpty)
        XCTAssertTrue(demo.messages.contains { $0.isAgent && $0.outgoing })
        XCTAssertTrue(demo.messages.contains { $0.isAgent && !$0.outgoing })
        let guided = try await client.demo(message: "A sample note from the test")
        XCTAssertTrue(guided.messages.contains { $0.body == "A sample note from the test" && !$0.isAgent })
        XCTAssertGreaterThan(guided.messages.count, demo.messages.count + 1, "includes a scripted reply")
        let again = try await client.demo()
        XCTAssertEqual(again.messages.count, demo.messages.count, "each run starts fresh")

        // The demo leaves the real (here: isolated) profile untouched.
        let untouched = try await client.profile()
        XCTAssertEqual(untouched, Identity(owner: "", agent: ""))

        try await client.initialize(owner: "Robin", agent: "Wren")
        let profile = try await client.profile()
        XCTAssertEqual(profile, Identity(owner: "Robin", agent: "Wren"))
        let chats = try await client.status()
        XCTAssertEqual(chats, [])

        do {
            _ = try await client.history("00000000000000000000000000000000")
            XCTFail("expected an error")
        } catch let e as HelperError {
            guard case .command = e else { return XCTFail("expected structured error, got \(e)") }
        }

        do {
            _ = try await client.invite(relay: "http://203.0.113.5:8787", privateFile: root.appendingPathComponent("invite.json"))
            XCTFail("public relay must be refused")
        } catch let e as HelperError {
            guard case .command = e else { return XCTFail("expected structured error, got \(e)") }
        }
    }
}

extension RealHelperTests {
    /// Drive both sides through the same presentation model as the running app,
    /// with a real relay and private, independently initialized profiles.
    @MainActor
    func testLivePairReplyAndOfflineDisconnect() async throws {
        try await exerciseInboxes(includeGroup: false)
    }

    @MainActor
    func testLiveGroupThroughThreeMacInboxes() async throws {
        try await exerciseInboxes(includeGroup: true)
    }

    @MainActor
    private func exerciseInboxes(includeGroup: Bool) async throws {
        let binary = try helper()
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let runner = ProcessRunner(executable: binary)
        func endpoint(_ name: String) -> InboxModel {
            let directory = root.appendingPathComponent(name)
            return InboxModel(helper: HelperClient(runner: runner, state: directory),
                              uiStore: UIStateStore(directory: directory.appendingPathComponent("mac-app")))
        }
        var relay: Process?
        func stop() {
            if let relay, relay.isRunning {
                relay.terminate()
                relay.waitUntilExit()
            }
            relay = nil
        }
        defer { stop() }
        func serve(_ address: String) throws -> String {
            let proc = Process()
            proc.executableURL = binary
            proc.arguments = ["relay", "serve", "--json", "--listen", address,
                              "--state", root.appendingPathComponent("relay").path]
            let ready = Pipe()
            proc.standardOutput = ready
            proc.standardInput = FileHandle.nullDevice
            try proc.run()
            relay = proc
            var data = Data()
            while data.count < 1024, let byte = try ready.fileHandleForReading.read(upToCount: 1),
                  !byte.isEmpty, byte[0] != 10 {
                data.append(byte)
            }
            let status = try JSONDecoder().decode([String: String].self, from: data)
            XCTAssertEqual(status["status"], "listening")
            return try XCTUnwrap(status["address"])
        }
        let address = try serve("127.0.0.1:0")
        let a = endpoint("a"), b = endpoint("b")
        await a.start()
        await b.start()
        let initializedA = await a.setUp(owner: "Alex", agent: "Oak")
        let initializedB = await b.setUp(owner: "Sam", agent: "Pine")
        XCTAssertTrue(initializedA && initializedB)

        let organizer = includeGroup ? "Cedar" : "Oak"
        let guest = includeGroup ? "Heron" : "Pine"
        let earliestDeadline = Date().addingTimeInterval(14 * 86400).timeIntervalSince1970.rounded(.down)
        let offer = try await a.createInvitation(relay: "http://" + address, agent: organizer)
        defer { PrivateScratch.remove(offer.file.deletingLastPathComponent()) }
        let invitation = try Data(contentsOf: offer.file)
        let preview = try await b.preview(invitation: invitation)
        XCTAssertEqual(preview.inviter.agent, organizer)
        XCTAssertEqual(offer.chat.invitationDeadline, preview.expiryDate)
        XCTAssertGreaterThanOrEqual(preview.expiryDate.timeIntervalSince1970, earliestDeadline)
        XCTAssertLessThanOrEqual(preview.expiryDate.timeIntervalSinceNow, 14 * 86400)
        let chat = try await b.accept(invitation: invitation, agent: guest)
        XCTAssertEqual(chat.local.agent, guest)
        XCTAssertEqual(chat.invitationDeadline, preview.expiryDate)
        XCTAssertEqual(a.profile.agent, "Oak")
        XCTAssertEqual(b.profile.agent, "Pine")
        XCTAssertEqual(chat.id, offer.chat.id)
        await a.syncAll()
        let fromA = try await a.words(for: chat.id)
        let fromB = try await b.words(for: chat.id)
        guard fromA == fromB, !fromA.isEmpty else { return XCTFail("Comparison failed") }
        try await a.confirmMatch(chat.id, words: fromB)
        try await b.confirmMatch(chat.id, words: fromA)
        await a.syncAll()
        XCTAssertEqual(a.selectedChat?.phase, .connected)
        XCTAssertNil(a.selectedChat?.invitationDeadline)
        XCTAssertEqual(b.selectedChat?.phase, .connected)

        _ = try await b.helper.send(chat.id, body: "Where should Share go?", as: "agent")
        if includeGroup {
            await b.syncAll()
            await a.syncAll()
        } else {
            let delivered = expectation(description: "Incoming change reaches the visible chat")
            let token = a.$messages.first { $0.first?.name == guest }.sink { _ in delivered.fulfill() }
            a.startAutoSync()
            await b.syncAll()
            await fulfillment(of: [delivered], timeout: 8)
            a.stopAutoSync()
            token.cancel()
        }
        XCTAssertEqual(a.messages.first?.name, guest)
        a.setDraft("Next to Export", for: chat.id)
        await a.sendDraft()
        await b.syncAll()
        await a.syncAll()
        XCTAssertEqual(b.messages.last?.body, "Next to Export")
        XCTAssertEqual(b.messages.last?.author, "user")
        XCTAssertEqual(a.messages.last?.arrived, true)
        XCTAssertTrue(chat.readsEnabled)
        let id = try XCTUnwrap(b.messages.last?.id)
        XCTAssertTrue(a.messages.last?.reads.isEmpty == true)
        let first = try await b.helper.read(chat.id, as: .agent, messages: [id])
        XCTAssertEqual(first, 1)
        await b.syncAll()
        await a.syncAll()
        XCTAssertEqual(a.messages.last?.reads.map(\.role), [.agent])
        b.reportReading(ReadingSnapshot(chat: chat.id, visible: [id], foreground: true))
        await b.commitReading()
        b.stopReading()
        await b.syncAll()
        await a.syncAll()
        let records = try XCTUnwrap(a.messages.last?.reads)
        XCTAssertEqual(Set(records.map(\.participant)).count, 2)
        XCTAssertEqual(Set(records.map(\.role)), [.user, .agent])
        XCTAssertTrue(records.allSatisfy { !$0.local })
        XCTAssertEqual(Set(records.map(\.name)), ["Sam", guest])

        if includeGroup {
            let c = endpoint("c")
            await c.start()
            let ready = await c.setUp(owner: "Lee", agent: "Heron")
            XCTAssertTrue(ready)
            let second = try await a.createInvitation(relay: "http://" + address, agent: organizer)
            defer { PrivateScratch.remove(second.file.deletingLastPathComponent()) }
            let other = try await c.accept(invitation: Data(contentsOf: second.file))
            await a.syncAll()
            let left = try await a.words(for: other.id)
            let right = try await c.words(for: other.id)
            guard left == right, !left.isEmpty else { return XCTFail("Comparison failed") }
            try await a.confirmMatch(other.id, words: right)
            try await c.confirmMatch(other.id, words: left)
            await a.syncAll()
            XCTAssertEqual(Set(a.groupContacts.map(\.id)), [chat.id, other.id])
            let group = try await a.createGroup(title: "Album", contacts: [chat.id, other.id])
            XCTAssertEqual(group.phase, .forming)
            XCTAssertEqual(group.local.agent, organizer)
            for guest in [b, c] {
                await guest.syncAll()
                guest.selection = .chat(group.id)
                let invitation = try XCTUnwrap(guest.selectedChat)
                XCTAssertEqual(invitation.phase, .invited)
                XCTAssertEqual(invitation.group?.participants.count, 6)
                await guest.joinGroup(group.id)
            }
            await a.syncAll()
            for guest in [b, c] {
                await guest.syncAll()
                XCTAssertEqual(guest.selectedChat?.phase, .connected)
                XCTAssertTrue(guest.messages.isEmpty)
            }
            // The organizer performs no operations while the two guests exchange a turn.
            let message = try await b.helper.send(group.id, body: "Only on the preview?", as: "agent")
            await b.syncAll()
            await c.syncAll()
            XCTAssertEqual(c.messages.first?.name, guest)
            XCTAssertEqual(c.messages.first?.participant, message.participant)
            c.reportReading(ReadingSnapshot(chat: group.id, visible: [message.id], foreground: true))
            await c.commitReading()
            c.stopReading()
            await c.syncAll()
            await b.syncAll()
            let partial = try XCTUnwrap(b.messages.first)
            XCTAssertEqual(partial.deliveredTo.count, 1)
            XCTAssertFalse(partial.arrived)
            XCTAssertEqual(partial.reads.map(\.name), ["Lee"])
            c.setDraft("Yes, please.", for: group.id)
            await c.sendDraft()
            await b.syncAll()
            XCTAssertEqual(b.messages.last?.name, "Lee")
            await a.syncAll()
            await b.syncAll()
            XCTAssertTrue(try XCTUnwrap(b.messages.first).arrived)
            XCTAssertEqual(b.messages.first?.deliveredTo.count, 2)
            await c.disconnect(group.id)
            await a.syncAll()
            XCTAssertEqual(a.selectedChat?.phase, .disconnected)
            let another = try await a.createGroup(title: "Decline example", contacts: [chat.id, other.id])
            await b.syncAll()
            b.selection = .chat(another.id)
            XCTAssertEqual(b.selectedChat?.phase, .invited)
            await b.declineGroup(another.id)
            await a.syncAll()
            XCTAssertEqual(a.selectedChat?.phase, .disconnected)
            XCTAssertEqual(a.groupContacts.count, 2)
            // Open a twelve-participant project through the actual Swift and Go boundary.
            let roles = [[organizer, "Elm", "Maple"], [guest, "Ash", "Larch"], ["Heron", "Ash", "Alder"]]
            let large = try await a.createGroup(title: "Captions", contacts: [chat.id, other.id], agentRosters: roles)
            for endpoint in [b, c] {
                await endpoint.syncAll()
                endpoint.selection = .chat(large.id)
                let offer = try XCTUnwrap(endpoint.selectedChat)
                XCTAssertEqual(offer.phase, .invited)
                XCTAssertEqual(offer.group?.participants.count, 12)
                await endpoint.joinGroup(large.id)
            }
            await a.syncAll()
            await b.syncAll()
            await c.syncAll()
            let joined = try XCTUnwrap(b.selectedChat)
            XCTAssertEqual(joined.phase, .connected)
            let roster = try XCTUnwrap(joined.group)
            let actors = roster.agents.filter(\.local)
            XCTAssertEqual(actors.count, 3)
            let update = try await b.helper.send(large.id, body: "Ready to check", as: "agent", participant: actors[1].id)
            _ = try await b.helper.read(large.id, as: .agent, messages: [update.id], participant: actors[2].id)
            await b.syncAll()
            await c.syncAll()
            XCTAssertEqual(c.messages.first?.participant, actors[1].id)
            XCTAssertEqual(c.messages.first?.reads.first?.participant, actors[2].id)
            XCTAssertEqual(b.selectedChat?.unreadCount, 1)
            c.setReply(update.id, for: large.id)
            c.setDraft("Approved", for: large.id)
            await c.sendDraft()
            await b.syncAll()
            XCTAssertEqual(b.messages.last?.replyTo, update.id)
            try await a.labelChat(chat.id, title: "Local title", reminder: "Local guest")
            let local = try await a.helper.status()
            let remote = try await b.helper.status()
            XCTAssertEqual(local.first { $0.id == chat.id }?.localTitle, "Local title")
            XCTAssertNil(remote.first { $0.id == chat.id }?.invitationFor)
            let direct = try await a.helper.history(chat.id)
            XCTAssertEqual(direct.count, 2)

            let info = try await b.helper.conversationInfo(large.id)
            XCTAssertEqual(info.agents.count, 9)
            let target = try XCTUnwrap(info.agents.first { $0.id == actors[2].id })
            let question = try await c.helper.send(large.id, body: target.mention + ", which layout?")
            XCTAssertEqual(question.mentions, [target.id])
            await c.syncAll()
            await b.syncAll()
            XCTAssertEqual(b.messages.last?.mentions, [target.id])

            let proposal = try await a.helper.proposeAgreement(chat.id, text: AgreementText(purpose: "Choose a layout", replies: "Ask @Heron"))
            XCTAssertTrue(proposal.mentions.isEmpty, "Terms are shared even when they describe an agent")
            _ = try await a.helper.sync(chat.id)
            _ = try await b.helper.sync(chat.id)
            let proposed = try await b.helper.conversationInfo(chat.id)
            XCTAssertEqual(proposed.agreement?.acceptedLocally, false)
            _ = try await b.helper.acceptAgreement(chat.id, proposal: proposal.id)
            _ = try await b.helper.sync(chat.id)
            _ = try await a.helper.sync(chat.id)
            let agreed = try await a.helper.conversationInfo(chat.id)
            XCTAssertEqual(agreed.agreement?.accepted, 2)
            let test = try await a.helper.testConnection(chat.id)
            _ = try await a.helper.sync(chat.id)
            _ = try await b.helper.call(["catch-up", chat.id, "--sync", "--file", "-"], stdin: JSONEncoder().encode([test.id]))
            _ = try await b.helper.sync(chat.id)
            _ = try await a.helper.sync(chat.id)
            let received = try await b.helper.conversationInfo(chat.id)
            XCTAssertEqual(received.test?.delivery, "Received on this Mac")
            let checked = try await a.helper.conversationInfo(chat.id)
            let peer = try XCTUnwrap(checked.agents.first { !$0.local })
            XCTAssertEqual(checked.test?.checkedBy, [peer.id])
            XCTAssertEqual(checked.test?.readBy, [])
            _ = try await b.helper.read(chat.id, as: .agent, messages: [test.id])
            _ = try await b.helper.sync(chat.id)
            _ = try await a.helper.sync(chat.id)
            let read = try await a.helper.conversationInfo(chat.id)
            XCTAssertEqual(read.test?.readBy, [peer.id])
            return
        }

        stop()
        await a.disconnect(chat.id)
        XCTAssertTrue(a.selectedChat?.closePending == true)
        let reopened = endpoint("a")
        await reopened.start()
        _ = try serve(address)
        await reopened.syncAll()
        await b.syncAll()
        XCTAssertEqual(reopened.selectedChat?.phase, .disconnected)
        XCTAssertNil(reopened.selectedChat?.closePending)
        XCTAssertEqual(b.selectedChat?.phase, .disconnected)
        XCTAssertEqual(reopened.messages.count, 2)
    }
}
