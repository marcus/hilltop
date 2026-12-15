import Foundation

/// Text written by a person. A shared expectation never grants tool or account authority.
public struct AgreementText: Codable, Equatable, Hashable, Sendable {
    public var purpose: String
    public var initiation: String?
    public var replies: String?
    public var suggestions: String?
    public var approval: String?

    public init(purpose: String, initiation: String? = nil, replies: String? = nil,
                suggestions: String? = nil, approval: String? = nil) {
        self.purpose = purpose
        self.initiation = initiation
        self.replies = replies
        self.suggestions = suggestions
        self.approval = approval
    }
    public var rows: [(String, String)] {
        [("Purpose", purpose), ("Starting an exchange", initiation), ("Replies", replies),
         ("Suggestions", suggestions), ("Ask before acting", approval)].compactMap { title, value in
            guard let value, !value.isEmpty else { return nil }
            return (title, value)
        }
    }
}

public struct ConversationAgent: Codable, Equatable, Sendable, Identifiable {
    public var participant: String
    public var name: String
    public var owner: String
    public var ownerParticipant: String
    public var local: Bool
    public var mention: String
    public var lastCheck: Int64?
    public var lastRead: Int64?
    public var lastReadMessage: String?
    public var id: String { participant }
}

public struct ConversationAgreement: Codable, Equatable, Sendable {
    public var id: String
    public var author: String
    public var purpose: String
    public var initiation: String?
    public var replies: String?
    public var suggestions: String?
    public var approval: String?
    public var accepted: Int?
    public var owners: Int?
    public var acceptedLocally: Bool?
    public var text: AgreementText {
        AgreementText(purpose: purpose, initiation: initiation, replies: replies, suggestions: suggestions, approval: approval)
    }
    public var summary: String {
        guard let accepted, let owners, owners > 0 else { return "Acceptance unknown" }
        return accepted >= owners ? "Agreed by all \(owners) people" : "Proposed · \(accepted) of \(owners) people agreed"
    }
}

public struct ConnectionTest: Codable, Equatable, Sendable {
    public var id: String
    public var outgoing: Bool?
    public var sent: Bool?
    public var arrived: Bool?
    public var canceled: Bool?
    public var checkedBy: [String]?
    public var readBy: [String]?
    public var delivery: String {
        if canceled == true { return sent == true ? "Canceled · delivery unknown" : "Canceled before sending" }
        if arrived == true { return outgoing == false ? "Received on this Mac" : "Arrived on the other computer" }
        if sent == true { return "Sent · waiting for arrival evidence" }
        return "Saved here · waiting to send"
    }
}

/// Optional seam for local notification readiness reported by the shared CLI during integration.
/// Absent from older or external-bridge setups; never invented by the Mac app.
public struct LocalNotificationStatus: Codable, Equatable, Sendable {
    /// Expected values when provided: "events", "scheduled", "manual", "unconfigured".
    public var mode: String?
    /// Plain-language detail from the shared CLI (never secrets or provider credentials).
    public var detail: String?
    /// Last Unix timestamp a local notification was accepted, if observed.
    public var lastNotified: Int64?

    public init(mode: String? = nil, detail: String? = nil, lastNotified: Int64? = nil) {
        self.mode = mode
        self.detail = detail
        self.lastNotified = lastNotified
    }

    public var summary: String {
        switch mode?.lowercased() {
        case "events": return "Events ready"
        case "scheduled": return "Scheduled checks"
        case "manual": return "Manual checks only"
        case "unconfigured": return "Not set up yet"
        default:
            if let detail, !detail.isEmpty { return detail }
            return "Managed outside Hilltop"
        }
    }
}

/// Only observed facts from `conversation-info`. Missing evidence stays unknown.
public struct ConversationInfo: Codable, Equatable, Sendable {
    public var id: String
    public var agents: [ConversationAgent]
    public var wakeEnabled: Bool?
    public var wakePending: Bool?
    public var lastWakeAccepted: Int64?
    public var localNotifications: LocalNotificationStatus?
    public var agreement: ConversationAgreement?
    public var test: ConnectionTest?
    public var canPropose: Bool?
}

/// One root and one reply count per exchange. Keep the transcript in
/// arrival order, even when a group receives a child before its parent.
public struct ReplyIndex: Sendable {
    public let byID: [String: Message]
    private var roots: [String: String] = [:]
    private var counts: [String: Int] = [:]
    private var needsLink: Set<String> = []

    public init(_ messages: [Message]) {
        byID = Dictionary(messages.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var previous: Message?
        for message in messages {
            if let parent = message.replyTo, previous?.id != parent,
               previous?.replyTo != parent || byID[parent] == nil {
                needsLink.insert(message.id)
            }
            previous = message
            var current = message.id
            var path: Set<String> = []
            while roots[current] == nil, path.insert(current).inserted,
                  let parent = byID[current]?.replyTo {
                current = parent
            }
            let root = roots[current] ?? current
            for id in path { roots[id] = root }
            if message.id != root { counts[root, default: 0] += 1 }
        }
    }

    public func root(of id: String) -> String { roots[id] ?? id }
    public func replyCount(for id: String) -> Int { counts[id] ?? 0 }
    public func showParent(for id: String) -> Bool { needsLink.contains(id) }
}

/// A projection of the same chronological history, with no separate read state.
public struct ReplyExchange: Equatable, Sendable {
    public let rootID: String
    public let messages: [Message]
    public var original: Message? { messages.first { $0.id == rootID } }
    public var replyCount: Int { messages.filter { $0.id != rootID }.count }

    public init(focusing id: String, in history: [Message]) {
        let index = ReplyIndex(history)
        let root = index.root(of: id)
        rootID = root
        messages = history.filter { index.root(of: $0.id) == root }
    }
}

/// Completion inserts only tokens supplied by the core. It never resolves or routes a mention.
public enum MentionCompletion {
    public static func query(in text: String) -> String? {
        guard let at = text.lastIndex(of: "@") else { return nil }
        if at != text.startIndex {
            let previous = text[text.index(before: at)]
            guard previous.isWhitespace || "([{".contains(previous) else { return nil }
        }
        let suffix = text[text.index(after: at)...]
        guard !suffix.contains(where: { $0.isWhitespace || "/:.,!?)]}".contains($0) }) else { return nil }
        return String(suffix)
    }
    public static func inserting(_ token: String, into text: String) -> String {
        if query(in: text) != nil, let at = text.lastIndex(of: "@") { return String(text[..<at]) + token + " " }
        return text + (text.isEmpty || text.last?.isWhitespace == true ? "" : " ") + token + " "
    }
}
