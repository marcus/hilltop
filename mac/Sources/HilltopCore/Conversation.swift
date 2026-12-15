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
    public var sent: Bool?
    public var arrived: Bool?
    public var canceled: Bool?
    public var checkedBy: [String]?
    public var readBy: [String]?
    public var delivery: String {
        if canceled == true { return sent == true ? "Canceled · delivery unknown" : "Canceled before sending" }
        if arrived == true { return "Arrived on the other computer" }
        if sent == true { return "Sent · waiting for arrival evidence" }
        return "Saved here · waiting to send"
    }
}

/// Only observed facts from `conversation-info`. Missing evidence stays unknown.
public struct ConversationInfo: Codable, Equatable, Sendable {
    public var id: String
    public var agents: [ConversationAgent]
    public var wakeEnabled: Bool?
    public var wakePending: Bool?
    public var lastWakeAccepted: Int64?
    public var agreement: ConversationAgreement?
    public var test: ConnectionTest?
    public var canPropose: Bool?
}

/// A projection of the same chronological history, not another inbox or read boundary.
public struct ReplyExchange: Equatable, Sendable {
    public let rootID: String
    public let messages: [Message]
    public var original: Message? { messages.first { $0.id == rootID } }
    public var replyCount: Int { messages.filter { $0.id != rootID }.count }

    public init(focusing id: String, in history: [Message]) {
        let byID = Dictionary(history.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var current = id, visited: Set<String> = []
        while visited.insert(current).inserted, let parent = byID[current]?.replyTo {
            if visited.contains(parent) { break }
            current = parent
        }
        rootID = current
        var included: Set<String> = [current]
        // An out-of-order parent can arrive after its child. Fixed-point traversal also bounds cycles.
        var changed = true
        while changed {
            changed = false
            for message in history where !included.contains(message.id) {
                if let parent = message.replyTo, included.contains(parent) {
                    included.insert(message.id)
                    changed = true
                }
            }
        }
        messages = history.filter { included.contains($0.id) }
    }

    public static func count(replyingTo id: String, in history: [Message]) -> Int {
        history.filter { $0.replyTo == id && $0.id != id }.count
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
