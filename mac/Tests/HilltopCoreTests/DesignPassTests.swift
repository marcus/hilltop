import XCTest
@testable import HilltopCore

@MainActor
final class DesignPassTests: XCTestCase {
    func testLocalNotificationStatusIsAdditiveAndHonestWhenAbsent() throws {
        let legacyJSON = #"{"id":"c","agents":[],"wakeEnabled":true}"#
        let legacy = try JSONDecoder().decode(ConversationInfo.self, from: Data(legacyJSON.utf8))
        XCTAssertNil(legacy.localNotifications)

        let seamJSON = #"{"id":"c","agents":[],"localNotifications":{"mode":"events","detail":"Local bridge ready","lastNotified":1700000000}}"#
        let withSeam = try JSONDecoder().decode(ConversationInfo.self, from: Data(seamJSON.utf8))
        XCTAssertEqual(withSeam.localNotifications?.mode, "events")
        XCTAssertEqual(withSeam.localNotifications?.summary, "Events ready")
        XCTAssertEqual(withSeam.localNotifications?.lastNotified, 1_700_000_000)

        XCTAssertEqual(LocalNotificationStatus(mode: "scheduled").summary, "Scheduled checks")
        XCTAssertEqual(LocalNotificationStatus(mode: "manual").summary, "Manual checks only")
        XCTAssertEqual(LocalNotificationStatus(mode: "unconfigured").summary, "Not set up yet")
        XCTAssertEqual(LocalNotificationStatus(mode: nil, detail: nil).summary, "Managed outside Hilltop")
    }

    func testPendingLocalSetupInstructionsStayChatScopedAndNeverBypassConfirmation() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let model = InboxModel(helper: HelperClient(runner: FakeHilltop(), state: root),
                               uiStore: UIStateStore(directory: root.appendingPathComponent("ui")))
        let pending = ChatView(id: "chat-123", status: "waiting_for_peer",
                               local: Identity(owner: "Robin", agent: "Oak"),
                               peer: Identity(owner: "Sam", agent: "Pine"))
        let text = try XCTUnwrap(model.pendingLocalSetupInstructions(for: pending))
        XCTAssertTrue(text.contains("chat-123"))
        XCTAssertTrue(text.contains("hilltop catch-up chat-123 --sync --json"))
        XCTAssertTrue(text.contains("Never confirm on my behalf"))
        XCTAssertTrue(text.contains("explicit approval"))
        XCTAssertFalse(text.contains("Robin"))
        XCTAssertFalse(text.contains("Sam"))
        XCTAssertFalse(text.contains("#v2."))
        XCTAssertFalse(text.contains("invite"))

        var connected = pending
        connected.status = "connected"
        XCTAssertNil(model.pendingLocalSetupInstructions(for: connected))
        var disconnected = pending
        disconnected.status = "disconnected"
        XCTAssertNil(model.pendingLocalSetupInstructions(for: disconnected))
    }

    func testComparisonOnlyOpensOnceForAnExplicitLocalRequest() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let model = InboxModel(helper: HelperClient(runner: FakeHilltop(), state: root),
                               uiStore: UIStateStore(directory: root.appendingPathComponent("ui")))
        let chat = ChatView(id: "guest", status: "awaiting_confirmation", local: FakeHilltop.exampleChat.local,
                            peer: FakeHilltop.exampleChat.peer)
        model.selection = .chat(chat.id)
        XCTAssertFalse(model.takeComparison(for: chat.id))
        model.requestComparison(for: chat)
        XCTAssertFalse(model.takeComparison(for: "other"))
        XCTAssertTrue(model.takeComparison(for: chat.id))
        XCTAssertFalse(model.takeComparison(for: chat.id))
        model.requestComparison(for: chat)
        model.selection = .example
        model.selection = .chat(chat.id)
        XCTAssertFalse(model.takeComparison(for: chat.id))
    }

    func testInvitationExpiryChecksOnlyPendingDirectChats() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        var chat = ChatView(id: "c", status: "waiting_for_peer",
                            local: Identity(owner: "Robin", agent: "Oak"),
                            peer: Identity(owner: "", agent: ""))
        chat.expires = 1_699_999_999
        XCTAssertTrue(chat.isInvitationExpired(at: now))
        chat.expires = 1_700_000_001
        XCTAssertFalse(chat.isInvitationExpired(at: now))
        chat.expires = 1_699_999_999
        chat.status = "connected"
        XCTAssertFalse(chat.isInvitationExpired(at: now))
    }

    func testStatusMessageIDsRetainLatestReadReceiptWhenFollowedBySentMessage() {
        let chat = ChatView(id: "c", status: "connected",
                            local: Identity(owner: "Robin", agent: "Oak"),
                            peer: Identity(owner: "Sam", agent: "Pine"),
                            supportsReads: true)
        let finch = ReadRecord(participant: "peer-agent", owner: "Sam", name: "Pine", role: .agent, time: 100, local: false)
        let messages = [
            Message(id: "m1", author: "user", owner: "Robin", name: "Robin", body: "First", time: 10, outgoing: true, sent: true, arrived: true, reads: [finch]),
            Message(id: "m2", author: "user", owner: "Robin", name: "Robin", body: "Second", time: 20, outgoing: true, sent: true, arrived: true, reads: [finch]),
            Message(id: "m3", author: "user", owner: "Robin", name: "Robin", body: "Canceled", time: 30, outgoing: true, canceled: true),
            Message(id: "m4", author: "user", owner: "Robin", name: "Robin", body: "Latest", time: 40, outgoing: true, sent: true)
        ]
        let ids = Presentation.statusMessageIDs(messages, chat: chat)
        XCTAssertTrue(ids.contains("m2"), "latest read message stays visible")
        XCTAssertFalse(ids.contains("m1"), "earlier read message stays condensed")
        XCTAssertTrue(ids.contains("m3"), "canceled message stays visible")
        XCTAssertTrue(ids.contains("m4"), "latest message stays visible")
    }

    func testTimeDividerAndGroupDetailsUseNonMacWording() {
        let a = Message(id: "a", author: "user", owner: "Robin", name: "Robin", body: "Hi", time: 1_000, outgoing: true)
        let b = Message(id: "b", author: "user", owner: "Robin", name: "Robin", body: "Soon", time: 2_000, outgoing: true)
        let c = Message(id: "c", author: "user", owner: "Robin", name: "Robin", body: "Later", time: 4_000, outgoing: true)
        XCTAssertFalse(Presentation.shouldShowTimeDivider(previous: nil, current: a))
        XCTAssertFalse(Presentation.shouldShowTimeDivider(previous: a, current: b))
        XCTAssertTrue(Presentation.shouldShowTimeDivider(previous: b, current: c))

        let group = GroupInfo(title: "Garden", organizer: "u1", participants: [
            GroupParticipant(participant: "u1", owner: "Alex", name: "Alex", role: .user, local: false, joined: true),
            GroupParticipant(participant: "g1", owner: "Alex", name: "Pine", role: .agent, local: false, joined: true, ownerParticipant: "u1"),
            GroupParticipant(participant: "me", owner: "Robin", name: "Robin", role: .user, local: true, joined: true),
            GroupParticipant(participant: "mine", owner: "Robin", name: "Oak", role: .agent, local: true, joined: true, ownerParticipant: "me"),
        ])
        let chat = ChatView(id: "g", status: "connected", local: Identity(owner: "Robin", agent: "Oak"),
                            peer: Identity(owner: "", agent: ""), supportsReads: true, group: group)
        let read = ReadRecord(participant: "g1", owner: "Alex", name: "Pine", role: .agent, time: 1_050, local: false)
        let m = Message(id: "m1", author: "user", owner: "Robin", name: "Robin", body: "Hello", time: 1_000, outgoing: true, sent: true, reads: [read], participant: "me", deliveredTo: ["u1"])
        let rows = Presentation.details(m, chat: chat)
        XCTAssertEqual(rows.first { $0.title == "Delivery · Alex" }?.value, "Arrived on their computer")
        XCTAssertEqual(Presentation.messageDetailsSummary(m, chat: chat), "Delivered to 1 of 1 · Read by 1 of 3")
    }
}
