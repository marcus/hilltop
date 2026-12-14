import XCTest
@testable import HilltopCore

/// Project groups against the shared CLI contract: decoding the plan's JSON, the start, join and
/// end journeys through the model, and labels that stay distinct when names repeat.
@MainActor
final class GroupTests: XCTestCase {
    var root: URL!

    override func setUp() async throws { root = try makeTempDirectory() }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: root) }

    func makeModel(_ fake: FakeHilltop) -> InboxModel {
        InboxModel(helper: HelperClient(runner: fake, state: root.appendingPathComponent("cli")),
                   uiStore: UIStateStore(directory: root.appendingPathComponent("cli/mac-app")))
    }

    /// Robin is connected with Sam and Lee (current protocol), with Kim on an old chat, and has a
    /// pending introduction with nobody yet.
    func contactsFake() -> FakeHilltop {
        let fake = FakeHilltop()
        fake.profile = Identity(owner: "Robin", agent: "Wren")
        fake.chats["c-sam"] = ChatView(id: "c-sam", status: "connected", local: fake.profile, peer: .init(owner: "Sam", agent: "Finch"), supportsReads: true, supportsGroups: true)
        fake.chats["c-lee"] = ChatView(id: "c-lee", status: "connected", local: fake.profile, peer: .init(owner: "Lee", agent: "Heron"), supportsReads: true, supportsGroups: true)
        fake.chats["c-kim"] = ChatView(id: "c-kim", status: "connected", local: fake.profile, peer: .init(owner: "Kim", agent: "Lark"))
        fake.chats["c-new"] = ChatView(id: "c-new", status: "waiting_for_peer", local: fake.profile, peer: .init(owner: "", agent: ""), supportsReads: true, supportsGroups: true)
        fake.history["c-sam"] = [Message(id: "private1", author: "user", owner: "Sam", name: "Sam", body: "Private note", time: 5, outgoing: false)]
        return fake
    }

    // Two people called Alex, each with an agent called Oak, plus Robin (here) and Wren.
    static let twinRoster = GroupInfo(title: "Garden", organizer: "u1", participants: [
        GroupParticipant(participant: "u1", owner: "Alex", name: "Alex", role: .user, local: false, joined: true),
        GroupParticipant(participant: "g1", owner: "Alex", name: "Oak", role: .agent, local: false, joined: true),
        GroupParticipant(participant: "u2", owner: "Alex", name: "Alex", role: .user, local: false, joined: false),
        GroupParticipant(participant: "g2", owner: "Alex", name: "Oak", role: .agent, local: false, joined: false),
        GroupParticipant(participant: "me", owner: "Robin", name: "Robin", role: .user, local: true, joined: false),
        GroupParticipant(participant: "mine", owner: "Robin", name: "Wren", role: .agent, local: true, joined: false),
    ])

    // MARK: Contract

    func testDecodesThePlanGroupViewAndMessage() throws {
        let view = #"""
        {"id":"g1","status":"invited","local":{"owner":"Robin","agent":"Wren"},"peer":{"owner":"","agent":""},
         "queued":0,"messages":0,"next":"join or decline","supportsReads":true,"closePending":false,
         "group":{"title":"Project name","organizer":"p1","participants":[
           {"participant":"p1","owner":"Alex","name":"Alex","role":"user","local":false,"joined":true},
           {"participant":"p2","owner":"Alex","name":"Oak","role":"agent","local":false,"joined":true},
           {"participant":"p3","owner":"Robin","name":"Robin","role":"user","local":true,"joined":false},
           {"participant":"p4","owner":"Robin","name":"Wren","role":"agent","local":true,"joined":false}]}}
        """#
        let chat = try JSONDecoder().decode(ChatView.self, from: Data(view.utf8))
        XCTAssertEqual(chat.phase, .invited)
        XCTAssertTrue(chat.isGroup)
        XCTAssertEqual(chat.group?.title, "Project name")
        XCTAssertEqual(chat.group?.organizerRecord?.owner, "Alex")
        XCTAssertFalse(chat.group?.isOrganizer ?? true)
        XCTAssertEqual(chat.group?.participants.map(\.role), [.user, .agent, .user, .agent])
        XCTAssertEqual(chat.group?.otherPeople.map(\.participant), ["p1"])

        let message = #"""
        {"id":"m1","author":"agent","owner":"Alex","name":"Oak","body":"Hi","time":10,"outgoing":false,
         "participant":"p2","deliveredTo":["p3"],
         "reads":[{"participant":"p3","owner":"Robin","name":"Robin","role":"user","time":11,"local":true}]}
        """#
        let m = try JSONDecoder().decode(Message.self, from: Data(message.utf8))
        XCTAssertEqual(m.participant, "p2")
        XCTAssertEqual(m.deliveredTo, ["p3"])

        // Direct chats and older messages decode unchanged, and an empty receipt list is omitted.
        let direct = try JSONDecoder().decode(Message.self, from: Data(#"{"id":"d","author":"user","body":"x"}"#.utf8))
        XCTAssertNil(direct.participant)
        XCTAssertEqual(direct.deliveredTo, [])
        let encoded = String(decoding: try JSONEncoder().encode(direct), as: UTF8.self)
        XCTAssertFalse(encoded.contains("deliveredTo"))
        XCTAssertFalse(encoded.contains("participant"))
    }

    func testUnknownRoleOrStatusKeepsTheInboxReadable() throws {
        let json = #"[{"id":"g","status":"regrouping","local":{"owner":"R","agent":"W"},"peer":{"owner":"","agent":""},"queued":0,"messages":0,"next":"","group":{"title":"T","organizer":"x","participants":[{"participant":"x","role":"observer"}]}}]"#
        let chats = try JSONDecoder().decode([ChatView].self, from: Data(json.utf8))
        XCTAssertEqual(chats.first?.phase, .unknown)
        XCTAssertEqual(chats.first?.group?.participants.first?.role, .user)
    }

    // MARK: Starting

    func testOnlyConnectedCurrentDirectChatsCanBeInvited() async {
        let fake = contactsFake()
        fake.chats["reads-only"] = ChatView(id: "reads-only", status: "connected", local: fake.profile, peer: .init(owner: "Remy", agent: "River"), supportsReads: true)
        let model = makeModel(fake)
        await model.start()
        XCTAssertEqual(model.groupContacts.map(\.id).sorted(), ["c-lee", "c-sam"])
    }

    func testRefusesBeforeAskingTheHelper() async {
        let fake = contactsFake()
        let model = makeModel(fake)
        await model.start()
        for (title, contacts) in [(String(repeating: "é", count: 33), ["c-sam", "c-lee"]), ("  ", ["c-sam", "c-lee"]), ("Garden", ["c-sam"]), ("Garden", ["c-sam", "c-sam"]),
                                  ("Garden", ["c-sam", "c-kim"]), ("Garden", ["c-sam", "c-new"])] {
            do {
                try await model.createGroup(title: title, contacts: contacts)
                XCTFail("expected a refusal for \(title) \(contacts)")
            } catch {
                XCTAssertTrue(error is Refusal, "\(error)")
            }
        }
        XCTAssertFalse(fake.calls.contains { $0.command.first == "group-create" })
        let five = (1...5).map { "x\($0)" }
        XCTAssertNotNil(GroupRules.refusal(title: "T", contacts: five,
                                           eligible: five.map { ChatView(id: $0, status: "connected", local: .init(owner: "a", agent: "b"), peer: .init(owner: $0, agent: "c"), supportsReads: true, supportsGroups: true) }))
    }

    func testStartingSendsTitleAndContactsOnStdinThenSyncsAndOpensTheGroup() async throws {
        let fake = contactsFake()
        let model = makeModel(fake)
        await model.start()
        let group = try await model.createGroup(title: "  Garden plan ", contacts: ["c-sam", "c-lee"])

        let call = try XCTUnwrap(fake.calls.first { $0.command.first == "group-create" })
        XCTAssertEqual(call.command, ["group-create", "--file", "-"])
        XCTAssertFalse(call.arguments.contains { $0.contains("Garden") || $0.contains("c-sam") })
        struct Request: Decodable, Equatable { var title: String; var contacts: [String] }
        XCTAssertEqual(try JSONDecoder().decode(Request.self, from: try XCTUnwrap(call.stdin)),
                       Request(title: "Garden plan", contacts: ["c-sam", "c-lee"]))

        // The group and both introducing chats sync so the invitations go out.
        let synced = fake.calls.filter { $0.command.first == "sync" }.map { $0.command[1] }
        XCTAssertEqual(Set(synced), [group.id, "c-sam", "c-lee"])
        XCTAssertEqual(model.selection, .chat(group.id))
        let shown = try XCTUnwrap(model.selectedChat)
        XCTAssertEqual(shown.phase, .forming)
        XCTAssertTrue(shown.group?.isOrganizer ?? false)
        XCTAssertEqual(Presentation.title(shown), "Garden plan")
        XCTAssertEqual(Presentation.groupPhaseLabel(shown), "Waiting for 2 to join")

        // The group starts empty: nothing from the private chat with Sam is in it.
        XCTAssertEqual(model.messages, [])
        XCTAssertEqual(fake.history[group.id] ?? [], [])
        // A group can't be used to introduce people to another group.
        XCTAssertFalse(model.groupContacts.contains { $0.id == group.id })
    }

    func testGroupUsesCommonAgentOfSelectedChatsAndRefusesMixedAgentsLocally() async throws {
        let fake = contactsFake()
        let oak = Identity(owner: "Robin", agent: "Oak")
        fake.chats["c-lee"]?.local = oak
        fake.chats["c-sam-oak"] = ChatView(id: "c-sam-oak", status: "connected", local: oak,
                                          peer: .init(owner: "Sam", agent: "Finch"), supportsGroups: true)
        let model = makeModel(fake)
        await model.start()
        await model.historyTask?.value
        let mixed = ["c-sam", "c-lee"]
        XCTAssertNil(GroupRules.organizerAgent(contacts: mixed, eligible: model.groupContacts))
        do {
            try await model.createGroup(title: "Garden", contacts: mixed)
            XCTFail("expected mixed local agents to be refused")
        } catch let error as Refusal {
            XCTAssertTrue(error.message.contains("same agent"))
        }
        XCTAssertFalse(fake.calls.contains { $0.command.first == "group-create" })

        let matching = ["c-sam-oak", "c-lee"]
        XCTAssertEqual(GroupRules.organizerAgent(contacts: matching, eligible: model.groupContacts), "Oak")
        let group = try await model.createGroup(title: "Garden", contacts: matching)
        await model.historyTask?.value
        XCTAssertEqual(model.selectedChat?.local, oak)
        XCTAssertEqual(model.profile.agent, "Wren")
        let roster = GroupRoster(try XCTUnwrap(group.group))
        let mine = try XCTUnwrap(roster.group.agents.first(where: \.local))
        XCTAssertEqual(roster.label(mine.id), "Oak · Your agent")

        // Simulate everyone joining before any messages are exchanged.
        var connected = group
        connected.status = "connected"
        connected.group?.participants = roster.group.participants.map { member in
            var member = member
            member.joined = true
            return member
        }
        fake.chats[group.id] = connected
        await model.refreshList()
        let sent = try await model.helper.send(group.id, body: "Hello", as: "agent")
        XCTAssertEqual(Presentation.authorLabel(sent, chat: model.selectedChat), "Oak · Your agent")
        let person = try await model.helper.send(group.id, body: "Welcome")
        _ = try await model.helper.read(group.id, as: .agent, messages: [person.id])
        await model.loadHistory(group.id)
        let read = try XCTUnwrap(model.messages.last)
        XCTAssertEqual(read.reads.first?.participant, mine.id)
        XCTAssertEqual(Presentation.readSummary(read, readsEnabled: true, chat: model.selectedChat), "Read by Oak")
    }

    func testOlderHelperExplainsInsteadOfFailingSilently() async {
        let fake = contactsFake()
        fake.groupUnsupported = true
        let model = makeModel(fake)
        await model.start()
        do {
            try await model.createGroup(title: "Garden", contacts: ["c-sam", "c-lee"])
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error.localizedDescription, "This copy of the hilltop helper is too old for the app. Reinstall Hilltop.")
        }
    }

    // MARK: Joining and ending

    func invitedFake() -> FakeHilltop {
        let fake = contactsFake()
        fake.chats["g-in"] = ChatView(id: "g-in", status: "invited", local: fake.profile, peer: .init(owner: "", agent: ""),
                                      supportsReads: true, group: Self.twinRoster)
        return fake
    }

    func testInvitationIsListedFirstWithItsOrganizerAndHasNoComposer() async throws {
        let model = makeModel(invitedFake())
        await model.start()
        let first = try XCTUnwrap(model.chats.first)
        XCTAssertEqual(first.id, "g-in")
        XCTAssertEqual(Presentation.groupPhaseLabel(first), "Invitation from Alex (1)")
        // Nothing can be sent before joining.
        model.selection = .chat("g-in")
        model.setDraft("hello", for: "g-in")
        await model.sendDraft()
        XCTAssertFalse(invitedFakeSent(model))
    }

    private func invitedFakeSent(_ model: InboxModel) -> Bool {
        (model.helper.runner as? FakeHilltop)?.calls.contains { $0.command.first == "send" } ?? false
    }

    func testJoiningRecordsConsentThenSyncsTheGroupAndDirectChats() async throws {
        let fake = invitedFake()
        let model = makeModel(fake)
        await model.start()
        model.selection = .chat("g-in")
        await model.joinGroup("g-in")
        let join = try XCTUnwrap(fake.calls.firstIndex { $0.command == ["group-join", "g-in"] })
        let syncs = fake.calls.enumerated().filter { $0.element.command.first == "sync" && $0.offset > join }.map { $0.element.command[1] }
        XCTAssertFalse(model.changingMembership)
        XCTAssertEqual(syncs.first, "g-in")
        XCTAssertEqual(Set(syncs), ["g-in", "c-sam", "c-lee", "c-kim"])
        XCTAssertEqual(model.selectedChat?.phase, .forming)
        XCTAssertEqual(model.selectedChat?.group?.participants.filter(\.local).allSatisfy(\.joined), true)
        XCTAssertNil(model.notice)
    }

    func testAFailedJoinSaysWhyAndLeavesTheInvitation() async {
        let fake = invitedFake()
        fake.joinFails = "relay unavailable; local state retained, retry sync"
        let model = makeModel(fake)
        await model.start()
        await model.joinGroup("g-in")
        XCTAssertEqual(model.chats.first { $0.id == "g-in" }?.phase, .invited)
        XCTAssertNotNil(model.notice)
    }

    func testDecliningUsesDisconnectAndLeavesPrivateChatsAlone() async {
        let fake = invitedFake()
        let model = makeModel(fake)
        await model.start()
        await model.declineGroup("g-in")
        XCTAssertTrue(fake.calls.contains { $0.command == ["disconnect", "g-in"] })
        XCTAssertFalse(fake.calls.contains { $0.command.first == "disconnect" && $0.command[1] != "g-in" })
        XCTAssertEqual(model.chats.first { $0.id == "g-in" }?.phase, .disconnected)
        XCTAssertEqual(model.chats.first { $0.id == "c-sam" }?.phase, .connected)
    }

    // MARK: Who said and read what

    func testSameNamesStayDistinctEverywhere() {
        let roster = GroupRoster(Self.twinRoster)
        XCTAssertEqual(roster.label("u1"), "Alex (1)")
        XCTAssertEqual(roster.label("u2"), "Alex (2)")
        XCTAssertEqual(roster.label("g1"), "Oak (1) · Alex’s agent")
        XCTAssertEqual(roster.label("g2"), "Oak (2) · Alex’s agent")
        XCTAssertEqual(roster.label("me"), "You")
        XCTAssertEqual(roster.label("mine"), "Wren · Your agent")
        XCTAssertEqual(roster.shortName("g2"), "Oak (2)")
        XCTAssertEqual(roster.role(Self.twinRoster.participants[0]), "Person · Organizer")
        XCTAssertEqual(roster.waitingFor.map(\.participant), ["u2", "me"])
        XCTAssertNil(roster.label("stranger"))
        let chat = ChatView(id: "g", status: "connected", local: .init(owner: "Robin", agent: "Wren"), peer: .init(owner: "", agent: ""), group: Self.twinRoster)
        XCTAssertTrue(Presentation.subtitle(chat).hasPrefix("You, Alex (1)"))
        XCTAssertTrue(Presentation.subtitle(chat).hasSuffix("with 3 agents"))

        // A person here and an agent elsewhere with the same name never collide either.
        let mixed = GroupRoster(GroupInfo(title: "", organizer: "a", participants: [
            GroupParticipant(participant: "a", owner: "Oak", name: "Oak", role: .user, local: false, joined: true),
            GroupParticipant(participant: "b", owner: "Sam", name: "Oak", role: .agent, local: false, joined: true),
        ]))
        XCTAssertNotEqual(mixed.label("a"), mixed.label("b"))
    }

    func testRunsSplitByParticipantEvenWithIdenticalNames() {
        let chat = ChatView(id: "g", status: "connected", local: .init(owner: "Robin", agent: "Wren"), peer: .init(owner: "", agent: ""),
                            supportsReads: true, group: Self.twinRoster)
        let a = Message(id: "1", author: "user", owner: "Alex", name: "Alex", body: "one", time: 10, outgoing: false, participant: "u1")
        let b = Message(id: "2", author: "user", owner: "Alex", name: "Alex", body: "two", time: 20, outgoing: false, participant: "u2")
        let c = Message(id: "3", author: "user", owner: "Alex", name: "Alex", body: "three", time: 30, outgoing: false, participant: "u2")
        XCTAssertEqual(Presentation.groups([a, b, c]).map { $0.map(\.id) }, [["1"], ["2", "3"]])
        XCTAssertEqual(Presentation.authorLabel(a, chat: chat), "Alex (1)")
        XCTAssertEqual(Presentation.authorLabel(b, chat: chat), "Alex (2)")
        // Without a group the old labels still apply.
        XCTAssertEqual(Presentation.authorLabel(a), "Alex")
    }

    func testDeliveryCountsEachOtherMacAndNeverReads() {
        let chat = ChatView(id: "g", status: "connected", local: .init(owner: "Robin", agent: "Wren"), peer: .init(owner: "", agent: ""),
                            supportsReads: true, group: Self.twinRoster)
        var m = Message(id: "1", author: "user", owner: "Robin", name: "Robin", body: "hi", time: 10, outgoing: true, sent: true, participant: "me")
        XCTAssertEqual(Presentation.receipt(m, chat: chat), "Sent")
        m.deliveredTo = ["u1"]
        XCTAssertEqual(Presentation.receipt(m, chat: chat), "Delivered to 1 of 2")
        XCTAssertNil(Presentation.readSummary(m, readsEnabled: true, chat: chat))
        m.deliveredTo = ["u1", "u2"]
        XCTAssertEqual(Presentation.receipt(m, chat: chat), "Delivered")
        m.deliveredTo = []
        m.arrived = true
        XCTAssertEqual(Presentation.receipt(m, chat: chat), "Delivered")

        let rows = Presentation.details(m, chat: chat)
        XCTAssertEqual(rows.filter { $0.title.hasPrefix("Delivery") }.map(\.title), ["Delivery · Alex (1)", "Delivery · Alex (2)"])
        // One read row per other roster entry, not the author, including my own agent.
        XCTAssertEqual(rows.filter { !$0.title.hasPrefix("Delivery") && $0.title != "Written" }.map(\.title),
                       ["Alex (1)", "Oak (1) · Alex’s agent", "Alex (2)", "Oak (2) · Alex’s agent", "Wren · Your agent"])
        XCTAssertTrue(rows.filter { $0.title.hasPrefix("Alex") }.allSatisfy { !$0.done })
    }

    func testReadsNameEachParticipantAndSummarize() {
        let chat = ChatView(id: "g", status: "connected", local: .init(owner: "Robin", agent: "Wren"), peer: .init(owner: "", agent: ""),
                            supportsReads: true, group: Self.twinRoster)
        func read(_ id: String, _ name: String, _ role: ReadRecord.Role, local: Bool = false) -> ReadRecord {
            ReadRecord(participant: id, owner: "Alex", name: name, role: role, time: 50, local: local)
        }
        var m = Message(id: "1", author: "agent", owner: "Alex", name: "Oak", body: "hi", time: 10, outgoing: false,
                        reads: [read("g1", "Oak", .agent), read("u2", "Alex", .user), read("g2", "Oak", .agent)], participant: "g1")
        // The author's own record is never shown as a read; same names stay numbered.
        XCTAssertEqual(Presentation.readSummary(m, readsEnabled: true, chat: chat), "Read by Alex (2) and Oak (2)")
        m.reads += [read("u1", "Alex", .user), read("mine", "Wren", .agent, local: true), read("me", "Robin", .user, local: true)]
        XCTAssertEqual(Presentation.readSummary(m, readsEnabled: true, chat: chat), "Read by everyone")
        // A read from someone the roster doesn't list yet still shows under its own name.
        m.reads.append(ReadRecord(participant: "late", owner: "Kim", name: "Kim", role: .user, time: 60, local: false))
        XCTAssertTrue(Presentation.details(m, chat: chat).contains { $0.title == "Kim" && $0.done })
    }

    func testGroupReadsAreMarkedAsThisPersonOnly() async throws {
        let fake = contactsFake()
        var roster = Self.twinRoster
        roster.participants = roster.participants.map { var p = $0; p.joined = true; return p }
        fake.chats["g"] = ChatView(id: "g", status: "connected", local: fake.profile, peer: .init(owner: "", agent: ""), supportsReads: true, group: roster)
        fake.history["g"] = [
            Message(id: "x", author: "user", owner: "Alex", name: "Alex", body: "from Alex 1", time: 10, outgoing: false, participant: "u1"),
            Message(id: "y", author: "agent", owner: "Alex", name: "Oak", body: "from Oak 2", time: 20, outgoing: false, participant: "g2"),
            Message(id: "z", author: "user", owner: "Robin", name: "Robin", body: "mine", time: 30, outgoing: true, participant: "me"),
        ]
        let model = makeModel(fake)
        await model.start()
        model.selection = .chat("g")
        await model.historyTask?.value
        model.reportReading(ReadingSnapshot(chat: "g", visible: ["x", "y", "z"], foreground: true))
        await model.commitReading()
        let call = try XCTUnwrap(fake.calls.first { $0.command.first == "read" })
        XCTAssertEqual(call.command, ["read", "g", "--as", "user", "--file", "-"])
        XCTAssertEqual(try JSONDecoder().decode([String].self, from: try XCTUnwrap(call.stdin)).sorted(), ["x", "y"])
    }

    func testSendingInAGroupWorksOnceConnected() async throws {
        let fake = contactsFake()
        fake.chats["g"] = ChatView(id: "g", status: "connected", local: fake.profile, peer: .init(owner: "", agent: ""), supportsReads: true, group: Self.twinRoster)
        let model = makeModel(fake)
        await model.start()
        model.selection = .chat("g")
        await model.historyTask?.value
        model.setDraft("Hello everyone", for: "g")
        await model.sendDraft()
        let sent = try XCTUnwrap(fake.calls.first { $0.command.first == "send" })
        XCTAssertEqual(sent.command, ["send", "g", "--as", "user", "--file", "-"])
        XCTAssertEqual(model.messages.last?.participant, "me")
        XCTAssertEqual(Presentation.authorLabel(try XCTUnwrap(model.messages.last), chat: try XCTUnwrap(model.selectedChat)), "You")
    }

    func testDirectChatsKeepTheirTitlesAndLabels() {
        let direct = ChatView(id: "d", status: "connected", local: .init(owner: "Robin", agent: "Wren"), peer: .init(owner: "Sam", agent: "Finch"), supportsReads: true, supportsGroups: true)
        XCTAssertEqual(Presentation.title(direct), "Wren & Finch")
        XCTAssertEqual(Presentation.subtitle(direct), "You and Sam are here too")
        let m = Message(id: "1", author: "user", owner: "Robin", name: "Robin", body: "hi", time: 10, outgoing: true, sent: true, arrived: true)
        XCTAssertEqual(Presentation.receipt(m, chat: direct), "Delivered")
    }
}
