import Foundation

/// A local person and the one project agent they introduced. Both names are labels the
/// person chose; Hilltop does not verify them as accounts.
public struct Identity: Codable, Equatable, Hashable, Sendable {
    public var owner: String
    public var agent: String

    public init(owner: String, agent: String) {
        self.owner = owner
        self.agent = agent
    }

    public var isEmpty: Bool { owner.isEmpty && agent.isEmpty }
}

/// The CLI conversation view (`status --json`, `sync --json` and the `chat` in `demo --json`).
public struct ChatView: Codable, Equatable, Identifiable, Hashable, Sendable {
    public var id: String
    public var status: String
    public var local: Identity
    public var peer: Identity
    public var queued: Int
    public var messages: Int
    public var next: String
    public var closePending: Bool? = nil
    /// The conversation exchanges per-person and per-agent reads. Absent (older conversations
    /// and older helpers) means no: the app shows delivery only and never marks anything read.
    public var supportsReads: Bool? = nil

    public init(id: String, status: String, local: Identity, peer: Identity, queued: Int = 0, messages: Int = 0,
                next: String = "", supportsReads: Bool? = nil) {
        self.id = id
        self.status = status
        self.local = local
        self.peer = peer
        self.queued = queued
        self.messages = messages
        self.next = next
        self.supportsReads = supportsReads
    }

    public var phase: ChatPhase { ChatPhase(rawValue: status) ?? .unknown }
    public var readsEnabled: Bool { supportsReads == true }
}

/// Conversation lifecycle as the Go service reports it.
public enum ChatPhase: String, Sendable {
    case waitingForPeer = "waiting_for_peer"
    case awaitingConfirmation = "awaiting_confirmation"
    case waitingForConfirmation = "waiting_for_confirmation"
    case connected
    case disconnected
    case unknown

    /// Phases where a sync can still change something.
    public var isLive: Bool { self != .disconnected }
}

/// One message as `history --json` and `send --json` report it.
public struct Message: Codable, Equatable, Identifiable, Hashable, Sendable {
    public var id: String
    public var author: String
    public var owner: String
    public var name: String
    public var body: String
    public var replyTo: String?
    public var time: Int64
    public var outgoing: Bool
    public var sent: Bool
    public var arrived: Bool
    public var canceled: Bool
    /// Who has seen this message, one record per person or agent. Empty on legacy conversations.
    public var reads: [ReadRecord]

    enum CodingKeys: String, CodingKey {
        case id, author, owner, name, body, time, outgoing, sent, arrived, canceled, reads
        case replyTo = "reply_to"
    }

    public init(id: String, author: String, owner: String, name: String, body: String, replyTo: String? = nil,
                time: Int64, outgoing: Bool, sent: Bool = false, arrived: Bool = false, canceled: Bool = false,
                reads: [ReadRecord] = []) {
        self.id = id
        self.author = author
        self.owner = owner
        self.name = name
        self.body = body
        self.replyTo = replyTo
        self.time = time
        self.outgoing = outgoing
        self.sent = sent
        self.arrived = arrived
        self.canceled = canceled
        self.reads = reads
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        author = try c.decode(String.self, forKey: .author)
        owner = try c.decodeIfPresent(String.self, forKey: .owner) ?? ""
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        body = try c.decode(String.self, forKey: .body)
        replyTo = try c.decodeIfPresent(String.self, forKey: .replyTo)
        time = try c.decodeIfPresent(Int64.self, forKey: .time) ?? 0
        outgoing = try c.decodeIfPresent(Bool.self, forKey: .outgoing) ?? false
        sent = try c.decodeIfPresent(Bool.self, forKey: .sent) ?? false
        arrived = try c.decodeIfPresent(Bool.self, forKey: .arrived) ?? false
        canceled = try c.decodeIfPresent(Bool.self, forKey: .canceled) ?? false
        reads = try c.decodeIfPresent([ReadRecord].self, forKey: .reads) ?? []
    }

    public var isAgent: Bool { author == "agent" }
    public var date: Date { Date(timeIntervalSince1970: TimeInterval(time)) }
}

/// One participant's read of one message, as `history --json` reports it. A read means the
/// message appeared on that person's screen, or that agent explicitly marked it read. It does not
/// mean they understood or acted on it.
public struct ReadRecord: Codable, Equatable, Hashable, Sendable {
    public enum Role: String, Codable, Sendable { case user, agent }

    /// Stable within one conversation; includes the endpoint and role. Names alone aren't identity.
    public var participant: String
    public var owner: String
    public var name: String
    public var role: Role
    public var time: Int64
    /// Recorded on this Mac (by this person or this person's agent).
    public var local: Bool

    public init(participant: String, owner: String, name: String, role: Role, time: Int64, local: Bool) {
        self.participant = participant
        self.owner = owner
        self.name = name
        self.role = role
        self.time = time
        self.local = local
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        participant = try c.decode(String.self, forKey: .participant)
        owner = try c.decodeIfPresent(String.self, forKey: .owner) ?? ""
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        role = (try? c.decode(Role.self, forKey: .role)) ?? .user
        time = try c.decodeIfPresent(Int64.self, forKey: .time) ?? 0
        local = try c.decodeIfPresent(Bool.self, forKey: .local) ?? false
    }

    public var date: Date { Date(timeIntervalSince1970: TimeInterval(time)) }
}

/// `mailbox --json`: whether this Mac may start hosted conversations, and where. Never holds
/// the private grant itself.
public struct MailboxStatus: Codable, Equatable, Sendable {
    public var configured: Bool
    public var relay: String

    public init(configured: Bool, relay: String) {
        self.configured = configured
        self.relay = relay
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        configured = try c.decodeIfPresent(Bool.self, forKey: .configured) ?? false
        relay = try c.decodeIfPresent(String.self, forKey: .relay) ?? ""
    }

    /// The host people recognise, without scheme or path.
    public var host: String { URL(string: relay)?.host ?? relay }
}

/// `demo --json`: an isolated example that never touches the real profile.
public struct DemoResult: Codable, Equatable, Sendable {
    public var chat: ChatView
    public var messages: [Message]

    public init(chat: ChatView, messages: [Message]) {
        self.chat = chat
        self.messages = messages
    }
}

/// `preview --json`: what a private invitation says about the inviter, without spending it.
public struct InvitationPreview: Codable, Equatable, Sendable {
    public var id: String
    public var inviter: Identity
    public var expires: Int64
    /// The mailbox origin the invitation uses, without secrets. Absent from older helpers.
    public var relay: String?

    public init(id: String, inviter: Identity, expires: Int64, relay: String? = nil) {
        self.id = id
        self.inviter = inviter
        self.expires = expires
        self.relay = relay
    }

    public var relayHost: String? {
        guard let relay, !relay.isEmpty else { return nil }
        return URL(string: relay)?.host ?? relay
    }

    public var expiryDate: Date { Date(timeIntervalSince1970: TimeInterval(expires)) }
}
