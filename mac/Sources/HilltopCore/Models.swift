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

    public init(id: String, status: String, local: Identity, peer: Identity, queued: Int = 0, messages: Int = 0, next: String = "") {
        self.id = id
        self.status = status
        self.local = local
        self.peer = peer
        self.queued = queued
        self.messages = messages
        self.next = next
    }

    public var phase: ChatPhase { ChatPhase(rawValue: status) ?? .unknown }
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

    enum CodingKeys: String, CodingKey {
        case id, author, owner, name, body, time, outgoing, sent, arrived, canceled
        case replyTo = "reply_to"
    }

    public init(id: String, author: String, owner: String, name: String, body: String, replyTo: String? = nil,
                time: Int64, outgoing: Bool, sent: Bool = false, arrived: Bool = false, canceled: Bool = false) {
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
    }

    public var isAgent: Bool { author == "agent" }
    public var date: Date { Date(timeIntervalSince1970: TimeInterval(time)) }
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

    public init(id: String, inviter: Identity, expires: Int64) {
        self.id = id
        self.inviter = inviter
        self.expires = expires
    }

    public var expiryDate: Date { Date(timeIntervalSince1970: TimeInterval(expires)) }
}
