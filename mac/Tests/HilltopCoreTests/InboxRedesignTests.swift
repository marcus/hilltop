import XCTest
@testable import HilltopCore

@MainActor
final class InboxRedesignTests: XCTestCase {
    var root: URL!
    override func setUp() async throws { root = try makeTempDirectory() }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: root) }

    func model(_ fake: FakeHilltop) -> InboxModel {
        InboxModel(helper: HelperClient(runner: fake, state: root.appendingPathComponent("cli")),
                   uiStore: UIStateStore(directory: root.appendingPathComponent("ui")))
    }
    func contacts() -> FakeHilltop {
        let fake = FakeHilltop()
        fake.profile = Identity(owner: "Robin", agent: "Oak")
        for (id, agent) in [("b", "Pine"), ("c", "Ivy")] {
            var chat = ChatView(id: id, status: "connected", local: fake.profile,
                                peer: Identity(owner: "Alex", agent: agent), supportsReads: true, supportsGroups: true)
            chat.supportsAgentRosters = true
            fake.chats[id] = chat
        }
        return fake
    }

    func testNewMetadataIsOptionalAndInboxSearchDoesNotNeedPreviews() throws {
        let old = Data(#"{"id":"old","status":"connected","local":{"owner":"Robin","agent":"Oak"},"peer":{"owner":"Alex","agent":"Pine"},"queued":0,"messages":0,"next":""}"#.utf8)
        let legacy = try JSONDecoder().decode(ChatView.self, from: old)
        XCTAssertNil(legacy.supportsAgentRosters)
        XCTAssertNil(legacy.unreadCount)
        var chat = legacy
        chat.peer.owner = chat.local.owner
        XCTAssertEqual(Presentation.subtitle(chat), "Robin on both sides")
        chat.localTitle = "Photo book"
        XCTAssertEqual(Presentation.title(chat), "Photo book")
        XCTAssertEqual(InboxPresentation.search([chat], query: "PINE"), [chat])
        XCTAssertEqual(InboxPresentation.search([chat], query: "photo"), [chat])
        chat.status = "awaiting_confirmation"
        chat.invitationFor = "Garden guest"
        XCTAssertEqual(Presentation.title(chat), "For Garden guest")
        XCTAssertEqual(InboxPresentation.section(chat), .invitations)
        XCTAssertEqual(InboxPresentation.search([chat], query: "garden").count, 1)
        chat.status = "disconnected"
        XCTAssertEqual(InboxPresentation.section(chat), .closed)
    }

    func testInvitationDisclosurePersistsAndOlderInboxesStartExpanded() throws {
        let state = try JSONDecoder().decode(UIState.self, from: Data(#"{"version":2}"#.utf8))
        XCTAssertTrue(state.invitationsExpanded)
        let inbox = model(contacts())
        inbox.invitationsExpanded = false
        inbox.flushUIState()
        let reopened = model(contacts())
        XCTAssertFalse(reopened.invitationsExpanded)
        reopened.invitationsExpanded = true
        reopened.flushUIState()
        XCTAssertTrue(model(contacts()).invitationsExpanded)
    }

    func testLabelsTravelOnStdinAndFailedReminderNeverRecreatesInvitation() async throws {
        let fake = contacts()
        fake.mailboxRelay = "https://relay.example.test"
        let inbox = model(fake)
        await inbox.start()
        try await inbox.labelChat("b", title: "Photo book", reminder: "Garden guest")
        let call = try XCTUnwrap(fake.calls.last { $0.command.first == "chat-label" })
        XCTAssertEqual(call.command, ["chat-label", "b", "--file", "-"])
        XCTAssertFalse(call.arguments.joined().contains("Photo book"))
        XCTAssertEqual(try JSONDecoder().decode([String: String].self, from: XCTUnwrap(call.stdin)),
                       ["localTitle": "Photo book", "invitationFor": "Garden guest"])
        _ = try await inbox.helper.chatLabel("b", localTitle: "")
        XCTAssertEqual(fake.chats["b"]?.invitationFor, "Garden guest", "omitted fields stay unchanged")
        inbox.setField("Another guest", .invitationFor)
        fake.labelFails = true
        let created = try await inbox.createInvitation(invitationFor: "Another guest")
        defer { PrivateScratch.remove(created.file.deletingLastPathComponent()) }
        XCTAssertEqual(fake.calls.filter { $0.command.first == "invite" }.count, 1)
        XCTAssertEqual(inbox.selection, .chat(created.chat.id))
        XCTAssertNotNil(inbox.notice)
        inbox.flushUIState()
        let reopened = model(fake)
        await reopened.start()
        XCTAssertTrue(reopened.field(.invitationFor).isEmpty)
        XCTAssertEqual(reopened.field(.labelFor, scope: created.chat.id), "Another guest")
        let exported = try await inbox.exportInvitation(created.chat.id)
        PrivateScratch.remove(exported.deletingLastPathComponent())
        XCTAssertEqual(fake.calls.filter { $0.command.first == "invite" }.count, 1)
    }

    func testDraftQuoteSafeFormsAndReadingPositionSurviveRestart() async throws {
        let fake = contacts()
        fake.history["b"] = [Message(id: "quoted", author: "agent", owner: "Alex", name: "Pine", body: "Synthetic question", time: 1, outgoing: false)]
        let first = model(fake)
        await first.start()
        first.selection = .chat("b")
        await first.historyTask?.value
        first.setDraft("An unfinished answer", for: "b")
        first.setReply("quoted", for: "b")
        first.setReadingAnchor("quoted", for: "b")
        first.setField("Draft group title", .groupTitle)
        first.setField("Guest reminder", .invitationFor)
        first.setRosterDraft(["Elm", "Maple"], for: "organizer")
        first.setGroupContacts(["b", "c"])
        first.flushUIState()
        let again = model(fake)
        await again.start()
        await again.historyTask?.value
        XCTAssertEqual(again.draft(for: "b"), "An unfinished answer")
        XCTAssertEqual(again.replyTarget(for: "b"), "quoted")
        XCTAssertEqual(again.readingAnchor(for: "b"), "quoted")
        XCTAssertEqual(again.field(.groupTitle), "Draft group title")
        XCTAssertEqual(again.rosterDraft(for: "organizer"), ["Elm", "Maple"])
        XCTAssertEqual(again.chosenGroupContacts, ["b", "c"])
        XCTAssertFalse(fake.calls.contains { ["send", "read"].contains($0.command.first ?? "") }, "restoring does not send or mark")
        await again.sendDraft()
        let send = try XCTUnwrap(fake.calls.last { $0.command.first == "send" })
        XCTAssertEqual(send.command, ["send", "b", "--as", "user", "--file", "-", "--reply-to", "quoted"])
        XCTAssertEqual(String(data: try XCTUnwrap(send.stdin), encoding: .utf8), "An unfinished answer")
        XCTAssertNil(again.replyTarget(for: "b"))
        XCTAssertEqual(again.draft(for: "b"), "")
        XCTAssertEqual(fake.history["b"]?.last?.replyTo, "quoted")
    }

    func testQuitAndUpdateSaveCheckIncludesUnsentFormsAndQuotes() throws {
        let path = root.appendingPathComponent("blocked")
        XCTAssertTrue(FileManager.default.createFile(atPath: path.path, contents: Data()))
        let inbox = InboxModel(helper: HelperClient(runner: contacts(), state: root),
                               uiStore: UIStateStore(directory: path))
        inbox.setField("Unfinished project", .groupTitle)
        inbox.setReply("quoted", for: "b")
        inbox.flushUIState()
        XCTAssertFalse(inbox.uiStateIsSaved, "quit and update must not discard unsaved non-composer text")
        try FileManager.default.removeItem(at: path)
        inbox.flushUIState()
        XCTAssertTrue(inbox.uiStateIsSaved)
    }

    func testOnlySafeFormKeysLoadAndVersionOneDraftsStillLoad() throws {
        let data = Data(#"{"version":1,"drafts":{"b":"Keep me"},"fields":{"invitationInput":"discard","words":"discard","groupTitle:":"Safe title"}}"#.utf8)
        let state = try JSONDecoder().decode(UIState.self, from: data)
        XCTAssertEqual(state.drafts["b"], "Keep me")
        XCTAssertEqual(state.fields, ["groupTitle:": "Safe title"])
        XCTAssertTrue(state.replies.isEmpty)
        XCTAssertTrue(state.readingAnchors.isEmpty)
    }

    func testTwoOwnerAndNineAgentRequestsKeepAnchorsAndNegotiateSupport() async throws {
        let fake = contacts()
        let inbox = model(fake)
        await inbox.start()
        let rosters = [["Oak", "Elm", "Maple"], ["Pine", "Ash", "Larch"], ["Ivy", "Hazel", "Alder"]]
        inbox.setField("Photo book", .groupTitle)
        inbox.setGroupContacts(["b","c"])
        inbox.setRosterDraft(["Elm", "Maple"], for: "organizer")
        let chat = try await inbox.createGroup(title: "Photo book", contacts: ["b", "c"], agentRosters: rosters)
        XCTAssertTrue(inbox.chosenGroupContacts.isEmpty)
        XCTAssertTrue(inbox.field(.groupTitle).isEmpty)
        XCTAssertEqual(inbox.rosterDraft(for: "organizer"), ["", ""])
        XCTAssertEqual(chat.group?.people.count, 3)
        XCTAssertEqual(chat.group?.agents.count, 9)
        XCTAssertEqual(chat.group?.participants.count, 12)
        let call = try XCTUnwrap(fake.calls.last { $0.command.first == "group-create" })
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(call.stdin)) as? [String: Any])
        XCTAssertEqual(json["agentRosters"] as? [[String]], rosters)
        XCTAssertFalse(call.arguments.joined().contains("Photo book"))
        let pair = try await inbox.createGroup(title: "Pair", contacts: ["b"], agentRosters: Array(rosters.prefix(2)))
        XCTAssertEqual(pair.group?.people.count, 2)
        XCTAssertEqual(pair.group?.agents.count, 6)
        var unsupported = inbox.groupContacts
        unsupported[0].supportsAgentRosters = nil
        XCTAssertNotNil(GroupRules.refusal(title: "Photo book", contacts: ["b", "c"], eligible: unsupported, agentRosters: rosters))
        var wrong = rosters
        wrong[1][0] = "Changed anchor"
        XCTAssertNotNil(GroupRules.refusal(title: "Photo book", contacts: ["b", "c"], eligible: inbox.groupContacts, agentRosters: wrong))
        _ = try await inbox.createGroup(title: "Legacy", contacts: ["b", "c"])
        let legacy = try XCTUnwrap(fake.calls.last { $0.command.first == "group-create" })
        let legacyJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(legacy.stdin)) as? [String: Any])
        XCTAssertNil(legacyJSON["agentRosters"])
    }

    func testParticipantIDsKeepLocalAgentsAndDuplicateOwnersIndependent() async throws {
        let fake = contacts()
        let inbox = model(fake)
        await inbox.start()
        var chat = try await inbox.createGroup(title: "Photo book", contacts: ["b", "c"],
                                               agentRosters: [["Oak", "Elm", "Maple"], ["Pine", "Ash", "Larch"], ["Ivy", "Hazel", "Alder"]])
        chat.status = "connected"
        fake.chats[chat.id] = chat
        let group = try XCTUnwrap(chat.group)
        XCTAssertNotEqual(GroupRoster(group).label("p0"), GroupRoster(group).label("p1"))
        for owner in group.people {
            XCTAssertEqual(group.members(of: owner).count, 4)
        }
        let agents = group.agents.filter(\.local)
        let a = try await inbox.helper.send(chat.id, body: "From the first local role", as: "agent", participant: agents[0].id)
        let b = try await inbox.helper.send(chat.id, body: "From the second local role", as: "agent", participant: agents[1].id)
        XCTAssertNotEqual(a.participant, b.participant)
        XCTAssertEqual(a.name, "Oak")
        XCTAssertEqual(b.name, "Elm")
        try await inbox.helper.read(chat.id, as: .agent, messages: [a.id], participant: agents[1].id)
        try await inbox.helper.read(chat.id, as: .agent, messages: [a.id], participant: agents[2].id)
        XCTAssertEqual(fake.history[chat.id]?.first?.reads.map(\.participant), [agents[1].id, agents[2].id])
        XCTAssertTrue(ReadRules.unreadByMe(fake.history[chat.id] ?? []).contains(a.id), "agents do not clear the human's unread")
        let details = Presentation.details(fake.history[chat.id]![0], chat: chat)
        XCTAssertEqual(details.count, 14, "written + 2 device receipts + 11 independent reads")
        XCTAssertNil(inbox.setupInstructions(for: chat))
        XCTAssertNil(inbox.setupInstructions(for: chat, participant: group.agents.first { !$0.local }?.id))
        for agent in agents {
            let setup = try XCTUnwrap(inbox.setupInstructions(for: chat, participant: agent.id))
            XCTAssertTrue(setup.contains("catch-up " + chat.id + " --participant " + agent.id + " --sync --json"))
            XCTAssertTrue(setup.contains("reply MESSAGE_ID --chat " + chat.id + " --participant " + agent.id + " --file - --sync --json"))
            for other in agents where other.id != agent.id {
                XCTAssertFalse(setup.contains("--participant " + other.id + " "))
            }
            XCTAssertFalse(setup.contains("Robin"))
            XCTAssertFalse(setup.contains("Alex"))
            XCTAssertFalse(setup.contains("invite"))
        }
    }

    func testDetailOverlaysBlockReadsAndGeometryRestartsDwell() async throws {
        let fake = contacts()
        let message = Message(id: "visible", author: "agent", owner: "Alex", name: "Pine", body: "Synthetic note", time: 1, outgoing: false)
        fake.history["b"] = [message]
        let inbox = model(fake)
        await inbox.start()
        inbox.selection = .chat("b")
        await inbox.historyTask?.value
        let frame = CGRect(x: 0, y: 20, width: 300, height: 40)
        let first = ReadingSnapshot(chat: "b", visible: [message.id], foreground: true, geometry: [message.id: frame])
        let moved = ReadingSnapshot(chat: "b", visible: [message.id], foreground: true,
                                    geometry: [message.id: frame.offsetBy(dx: 0, dy: 1)])
        XCTAssertNotEqual(first, moved, "even a one-point scroll restarts the same-ID snapshot")
        let overlay = UUID()
        inbox.setReadingOverlay(overlay, visible: true)
        inbox.reportReading(first)
        await inbox.commitReading()
        XCTAssertFalse(fake.calls.contains { $0.command.first == "read" })
        inbox.setReadingOverlay(overlay, visible: false)
        inbox.reportReading(moved)
        await inbox.commitReading()
        XCTAssertEqual(fake.calls.filter { $0.command.first == "read" }.count, 1)
    }

    func testRecentActivitySortsChatsWithoutAgentReadsChangingHumanUnread() async {
        let fake = contacts()
        fake.chats["b"]?.lastActivity = 100
        fake.chats["c"]?.lastActivity = 200
        fake.chats["b"]?.unreadCount = 1
        fake.chats["c"]?.unreadCount = 4
        let inbox = model(fake)
        await inbox.start()
        XCTAssertEqual(inbox.chats.map(\.id), ["c", "b"])
        XCTAssertEqual(inbox.chats.first?.unreadCount, 4)
        XCTAssertEqual(inbox.selection, .chat("c"))
    }

    func testOpeningUsesFirstHumanUnreadAndKeepsSavedReadingPosition() {
        let me = ReadRecord(participant: "human", owner: "Robin", name: "Robin", role: .user, time: 1, local: true)
        let agent = ReadRecord(participant: "agent", owner: "Robin", name: "Oak", role: .agent, time: 1, local: true)
        let messages = [
            Message(id: "seen", author: "agent", owner: "Alex", name: "Pine", body: "Seen", time: 1, outgoing: false, reads: [me]),
            Message(id: "own-agent", author: "agent", owner: "Robin", name: "Oak", body: "Unread for human", time: 2, outgoing: true, reads: [agent]),
            Message(id: "new", author: "user", owner: "Alex", name: "Alex", body: "New", time: 3, outgoing: false)
        ]
        XCTAssertEqual(InboxPresentation.initialTarget(messages: messages, saved: nil), "own-agent")
        XCTAssertEqual(InboxPresentation.initialTarget(messages: messages, saved: "seen"), "seen")
        XCTAssertEqual(InboxPresentation.initialTarget(messages: messages, saved: "deleted"), "own-agent")
    }
}
