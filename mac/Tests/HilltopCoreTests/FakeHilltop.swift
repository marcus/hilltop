import Foundation
@testable import HilltopCore

/// An in-memory stand-in for the `hilltop` command, speaking the same JSON contract.
/// Records every invocation so tests can check that private input never appears in arguments.
final class FakeHilltop: CommandRunner, @unchecked Sendable {
    struct Call: Equatable {
        var arguments: [String]
        var stdin: Data?
        var command: [String]
    }

    private let lock = NSLock()
    private var _calls: [Call] = []
    var calls: [Call] { lock.lock(); defer { lock.unlock() }; return _calls }

    var profile = Identity(owner: "", agent: "")
    var chats: [String: ChatView] = [:]
    var history: [String: [Message]] = [:]
    var relayReachable = true
    var busy = false
    var profileUnsupported = false
    var duringSend: (@MainActor @Sendable () -> Void)?
    var words = "amber brook cedar"
    var nextID = 1
    var linkEnabled = false
    var linkExportFails = false
    // Disposable runtime input, not a valid invitation or a committed capability.
    let linkInput = Data(("https://hilltop.opentangle.com/invite/#v2." + UUID().uuidString).utf8)
    /// nil: an older helper without `mailbox`. Otherwise the configured origin, or "" for none.
    var mailboxRelay: String? = ""
    var lastGrant: Data?
    var readUnsupported = false
    var readFails = false
    var previewRelay: String? = "https://relay.example.test"
    /// An older helper without groups; a reason `group-join` refuses with.
    var groupUnsupported = false
    var labelFails = false
    var joinFails: String?

    static let exampleChat = ChatView(id: "example", status: "connected",
                                      local: Identity(owner: "Robin", agent: "Wren"),
                                      peer: Identity(owner: "Sam", agent: "Finch"))

    static func exampleMessages() -> [Message] {
        [
            Message(id: "e1", author: "agent", owner: "Sam", name: "Finch", body: "Hi Wren! Where should the new button go?", time: 1_000, outgoing: false),
            Message(id: "e2", author: "agent", owner: "Robin", name: "Wren", body: "Beside the title, I think.", time: 1_010, outgoing: true, sent: true, arrived: true),
        ]
    }

    func command(_ args: [String]) -> [String] {
        var a = args
        if a.first == "--state" { a.removeFirst(2) }
        if a.last == "--json" { a.removeLast() }
        return a
    }

    private func ok(_ value: some Encodable) -> CommandOutput {
        CommandOutput(status: 0, stdout: try! JSONEncoder().encode(value), stderr: Data())
    }

    private func fail(_ message: String) -> CommandOutput {
        CommandOutput(status: 1, stdout: Data(), stderr: try! JSONEncoder().encode(["error": message]))
    }

    private func value(_ flag: String, in c: [String]) -> String? {
        guard let i = c.firstIndex(of: flag), i + 1 < c.count else { return nil }
        return c[i + 1]
    }

    // On the main actor, where the tests change this state. Two overlapping commands once read it mid-change.
    @MainActor func run(_ arguments: [String], stdin: Data?) async throws -> CommandOutput {
        let c = command(arguments)
        lock.withLock { _calls.append(Call(arguments: arguments, stdin: stdin, command: c)) }
        let text = stdin.map { String(decoding: $0, as: UTF8.self) }
        if busy, c.first != "demo" { return fail("state busy; retry after the other command finishes") }
        switch c.first {
        case "profile":
            if profileUnsupported { return fail("unknown command; use --help") }
            return ok(profile)
        case "init":
            guard profile.owner.isEmpty else { return fail("already initialized; use a separate state directory for another person") }
            profile = Identity(owner: value("--owner", in: c) ?? "", agent: value("--agent", in: c) ?? "")
            return ok(["status": "initialized"])
        case "status":
            return ok(chats.values.sorted { $0.id < $1.id })
        case "history":
            guard let id = c.dropFirst().first, chats[id] != nil else { return fail("conversation not found; use status to list local conversations") }
            return ok(history[id] ?? [])
        case "sync":
            guard let id = c.dropFirst().first, var chat = chats[id] else { return fail("conversation not found") }
            guard relayReachable else { return fail("relay unavailable; local state retained, retry sync") }
            history[id] = (history[id] ?? []).map { m in
                var m = m
                if m.outgoing && !m.canceled { m.sent = true; m.arrived = true }
                return m
            }
            chat.queued = 0
            chat.closePending = nil
            chats[id] = chat
            return ok(chat)
        case "send":
            guard let id = c.dropFirst().first, let chat = chats[id] else { return fail("conversation not found") }
            guard chat.status == "connected" else { return fail("conversation is not connected; confirm and sync first") }
            guard let body = text, value("--file", in: c) == "-" else { return fail("a private input file or - for stdin is required") }
            let author = value("--as", in: c) ?? "user"
            await duringSend?()
            let candidates = chat.group?.participants.filter { $0.local && $0.role.rawValue == author } ?? []
            let selectedID = value("--participant", in: c)
            if candidates.count > 1 && selectedID == nil { return fail("choose a local agent participant") }
            let me = candidates.first { selectedID == nil || $0.participant == selectedID }
            if selectedID != nil && me == nil { return fail("participant is not a local agent") }
            let m = Message(id: "m\(nextID)", author: author, owner: chat.local.owner,
                            name: me?.name ?? (author == "agent" ? chat.local.agent : chat.local.owner), body: body,
                            replyTo: value("--reply-to", in: c), time: 2_000 + Int64(nextID), outgoing: true, participant: me?.participant)
            nextID += 1
            history[id, default: []].append(m)
            chats[id]?.queued += 1
            chats[id]?.messages += 1
            return ok(m)
        case "group-create":
            if groupUnsupported { return fail("unknown command; use --help") }
            guard !profile.owner.isEmpty else { return fail("run init first") }
            guard value("--file", in: c) == "-", let stdin else { return fail("a private input file or - for stdin is required") }
            struct Request: Decodable { var title: String; var contacts: [String]; var agentRosters: [[String]]? }
            guard let req = try? JSONDecoder().decode(Request.self, from: stdin) else { return fail("invalid group request") }
            guard req.contacts.count >= (req.agentRosters == nil ? 2 : 1), Set(req.contacts).count == req.contacts.count else {
                return fail("group needs at least two distinct contacts")
            }
            guard let local = chats[req.contacts[0]]?.local else { return fail("conversation not found") }
            var people = [GroupParticipant(participant: "p-me", owner: local.owner, name: local.owner, role: .user, local: true, joined: true),
                          GroupParticipant(participant: "a-me", owner: local.owner, name: local.agent, role: .agent, local: true, joined: true)]
            for (i, cid) in req.contacts.enumerated() {
                guard let contact = chats[cid], contact.status == "connected", contact.group == nil else {
                    return fail("contact is not a confirmed direct conversation")
                }
                guard contact.local == local else { return fail("choose chats with the same local agent") }
                people.append(GroupParticipant(participant: "p\(i)", owner: contact.peer.owner, name: contact.peer.owner, role: .user, local: false, joined: false))
                people.append(GroupParticipant(participant: "a\(i)", owner: contact.peer.owner, name: contact.peer.agent, role: .agent, local: false, joined: false))
            }
            if let rosters = req.agentRosters {
                let owners = people.filter { $0.role == .user }
                people = []
                for (i, owner) in owners.enumerated() {
                    people.append(owner)
                    for (j, name) in rosters[i].enumerated() {
                        people.append(GroupParticipant(participant: "agent-\(i)-\(j)", owner: owner.owner, name: name,
                                                       role: .agent, local: owner.local, joined: owner.joined,
                                                       ownerParticipant: owner.participant))
                    }
                }
            }
            let id = String(format: "g%031d", nextID)
            nextID += 1
            let chat = ChatView(id: id, status: "forming", local: local, peer: Identity(owner: "", agent: ""),
                                supportsReads: true, group: GroupInfo(title: req.title, organizer: "p-me", participants: people))
            chats[id] = chat
            return ok(chat)
        case "chat-label":
            if labelFails { return fail("labels unavailable") }
            guard let id = c.dropFirst().first, var chat = chats[id], let stdin,
                  let labels = try? JSONDecoder().decode([String: String].self, from: stdin) else { return fail("invalid labels") }
            if let title = labels["localTitle"] { chat.localTitle = title }
            if let reminder = labels["invitationFor"] { chat.invitationFor = reminder }
            chats[id] = chat
            return ok(chat)
        case "group-join":
            guard let id = c.dropFirst().first, var chat = chats[id], var group = chat.group else { return fail("conversation not found") }
            if let joinFails { return fail(joinFails) }
            guard chat.status == "invited" else { return fail("group is not waiting for you") }
            group.participants = group.participants.map { p in
                var p = p
                if p.local { p.joined = true }
                return p
            }
            chat.group = group
            chat.status = group.participants.allSatisfy(\.joined) ? "connected" : "forming"
            chats[id] = chat
            return ok(chat)
        case "disconnect":
            guard let id = c.dropFirst().first, chats[id] != nil else { return fail("conversation not found") }
            chats[id]?.status = "disconnected"
            chats[id]?.closePending = true
            return ok(chats[id]!)
        case "demo":
            var messages = Self.exampleMessages()
            if let text {
                messages.append(Message(id: "e3", author: "user", owner: "Robin", name: "Robin", body: text, time: 1_020, outgoing: true, sent: true, arrived: true))
                messages.append(Message(id: "e4", author: "agent", owner: "Sam", name: "Finch", body: "Got it, keeping it small.", time: 1_030, outgoing: false))
            }
            return ok(DemoResult(chat: Self.exampleChat, messages: messages))
        case "mailbox":
            guard let configured = mailboxRelay else { return fail("unknown command; use --help") }
            if value("--file", in: c) == "-" {
                guard let stdin, let text, text.contains("grant") else { return fail("invalid mailbox file") }
                lastGrant = stdin
                mailboxRelay = "https://relay.example.test"
                return ok(MailboxStatus(configured: true, relay: mailboxRelay!, supportsLinks: linkEnabled))
            }
            return ok(MailboxStatus(configured: !configured.isEmpty, relay: configured, supportsLinks: linkEnabled && !configured.isEmpty))
        case "read":
            if readUnsupported { return fail("unknown command; use --help") }
            if readFails { return fail("state busy; retry after the other command finishes") }
            guard let id = c.dropFirst().first, let chat = chats[id] else { return fail("conversation not found") }
            guard value("--file", in: c) == "-", let stdin, let ids = try? JSONDecoder().decode([String].self, from: stdin),
                  let role = value("--as", in: c).flatMap(ReadRecord.Role.init(rawValue:)) else {
                return fail("read needs --as user|agent and a JSON array on stdin")
            }
            let local = chat.local
            let candidates = chat.group?.participants.filter { $0.local && $0.role == role } ?? []
            let selectedID = value("--participant", in: c)
            if candidates.count > 1 && selectedID == nil { return fail("choose a local agent participant") }
            let chosen = candidates.first { selectedID == nil || $0.participant == selectedID }
            if selectedID != nil && chosen == nil { return fail("participant is not local") }
            let reader = chosen?.participant ?? "local-\(role.rawValue)"
            var marked = 0
            history[id] = (history[id] ?? []).map { m in
                var m = m
                if ids.contains(m.id), m.participant != reader, !m.reads.contains(where: { $0.participant == reader }) {
                    m.reads.append(ReadRecord(participant: reader, owner: local.owner,
                                              name: chosen?.name ?? (role == .agent ? local.agent : local.owner),
                                              role: role, time: 3_000, local: true))
                    marked += 1
                }
                return m
            }
            return ok(["marked": marked])
        case "invite":
            guard !profile.owner.isEmpty else { return fail("run init first") }
            if let relay = value("--relay", in: c) {
                guard relay.hasPrefix("http://127.0.0.1:") else {
                    return fail("private pilot requires a literal loopback relay address")
                }
            } else if (mailboxRelay ?? "").isEmpty {
                return fail("mailbox not configured")
            }
            guard let out = value("--out", in: c), !FileManager.default.fileExists(atPath: out) else { return fail("cannot write file") }
            let id = String(format: "%032d", nextID)
            nextID += 1
            FileManager.default.createFile(atPath: out, contents: Data("{\"version\":1,\"id\":\"\(id)\"}".utf8), attributes: [.posixPermissions: 0o600])
            let local = Identity(owner: profile.owner, agent: value("--agent", in: c) ?? profile.agent)
            var chat = ChatView(id: id, status: "waiting_for_peer", local: local, peer: Identity(owner: "", agent: ""))
            chat.canCopyLink = linkEnabled && value("--relay", in: c) == nil ? true : nil
            chat.expires = 4_000_000_000
            chats[id] = chat
            return ok(chat)
        case "invite-file":
            guard let id = c.dropFirst().first, let chat = chats[id], chat.phase == .waitingForPeer,
                  let out = value("--out", in: c), !FileManager.default.fileExists(atPath: out) else {
                return fail("invitation unavailable")
            }
            if c.contains("--link") {
                guard chat.canCopyLink == true, !linkExportFails else { return fail("invalid invitation link") }
                FileManager.default.createFile(atPath: out, contents: linkInput, attributes: [.posixPermissions: 0o600])
            } else {
                FileManager.default.createFile(atPath: out, contents: Data("{\"version\":1}".utf8), attributes: [.posixPermissions: 0o600])
            }
            return ok(["status": "invitation_written"])
        case "preview":
            guard value("--file", in: c) == "-", let text,
                  text.contains("\"version\":1") || (linkEnabled && stdin == linkInput) else { return fail("invalid invitation") }
            return ok(InvitationPreview(id: "00000000000000000000000000000042", inviter: Identity(owner: "Sam", agent: "Finch"),
                                        expires: 4_000_000_000, relay: previewRelay))
        case "accept":
            guard value("--file", in: c) == "-", let text,
                  text.contains("\"version\":1") || (linkEnabled && stdin == linkInput) else { return fail("invalid invitation") }
            guard !profile.owner.isEmpty else { return fail("run init first") }
            let id = "00000000000000000000000000000042"
            let local = Identity(owner: profile.owner, agent: value("--agent", in: c) ?? profile.agent)
            let chat = chats[id] ?? ChatView(id: id, status: "awaiting_confirmation", local: local, peer: Identity(owner: "Sam", agent: "Finch"))
            chats[id] = chat
            if !relayReachable { return fail("relay unavailable") }
            return ok(chat)
        case "words":
            guard let out = value("--out", in: c) else { return fail("--out must name a new private file") }
            FileManager.default.createFile(atPath: out, contents: Data((words + "\n").utf8), attributes: [.posixPermissions: 0o600])
            return ok(["status": "words_written"])
        case "confirm":
            guard let id = c.dropFirst().first, chats[id] != nil else { return fail("conversation not found") }
            guard value("--words-file", in: c) == "-", let text else { return fail("a private input file or - for stdin is required") }
            if text.trimmingCharacters(in: .whitespacesAndNewlines) != words {
                chats[id]?.status = "disconnected"
                return fail("words did not match; introduction disconnected locally, sync to cancel at relay")
            }
            chats[id]?.status = "waiting_for_confirmation"
            return ok(chats[id]!)
        default:
            return fail("unknown command; use --help")
        }
    }
}

/// A fresh private directory per test, removed afterwards.
func makeTempDirectory() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("hilltop-test-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    return dir
}
