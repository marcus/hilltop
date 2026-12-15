import CoreGraphics
import Foundation

/// When a message counts as seen by the person at this Mac. The view reports geometry and window
/// state; the rules live here so they can be tested without a screen.
public enum ReadVisibility {
    /// A bubble is readable when it is wholly on screen, or, for a message taller than the
    /// visible area, when it fills most of it. A sliver at an edge or a clipped bubble is not.
    public static func isReadable(bubble: CGRect, viewport: CGRect) -> Bool {
        guard !bubble.isEmpty, !viewport.isEmpty else { return false }
        let shown = bubble.intersection(viewport)
        guard !shown.isNull, !shown.isEmpty else { return false }
        let tolerance: CGFloat = 2
        guard shown.width >= min(bubble.width, viewport.width) - tolerance else { return false }
        if bubble.height <= viewport.height {
            return shown.height >= bubble.height - tolerance
        }
        return shown.height >= viewport.height * 0.6
    }

    /// The IDs whose bubbles are readable now. A bubble partly under something floating above the
    /// list, such as a notice, doesn't count.
    public static func readable(_ frames: [String: CGRect], viewport: CGRect, covers: [CGRect] = []) -> Set<String> {
        Set(frames.compactMap { id, frame in
            guard isReadable(bubble: frame, viewport: viewport) else { return nil }
            if covers.contains(where: { !$0.isEmpty && $0.intersects(frame) }) { return nil }
            return id
        })
    }
}

/// What the conversation window can see right now. `foreground` folds together everything the
/// window knows: Hilltop is the active app, this window is key and unobscured, no sheet or dialog
/// covers it, and it shows this conversation.
public struct ReadingSnapshot: Equatable, Sendable {
    public var chat: String
    public var visible: Set<String>
    public var foreground: Bool
    /// Frames make even a small movement restart the dwell, while the same IDs remain visible.
    public var geometry: [String: CGRect]

    public init(chat: String, visible: Set<String>, foreground: Bool, geometry: [String: CGRect] = [:]) {
        self.chat = chat
        self.visible = visible
        self.foreground = foreground
        self.geometry = geometry
    }
}

public enum ReadRules {
    /// Messages the person at this Mac could still mark read: anything another person or any
    /// agent wrote (including their own agent), not canceled, not already read by them here.
    public static func unreadByMe(_ messages: [Message]) -> Set<String> {
        Set(messages.compactMap { m in
            if m.canceled || Speaker(m) == .me { return nil }
            if m.reads.contains(where: { $0.local && $0.role == .user }) { return nil }
            return m.id
        })
    }

    /// Reads worth showing on a message: everyone but its author, and not the person looking
    /// (they know what they've seen). Ordered people first, then agents, then by time.
    public static func shownReaders(_ message: Message) -> [ReadRecord] {
        let authorRole: ReadRecord.Role = message.isAgent ? .agent : .user
        return message.reads
            .filter { r in
                // In a group the author is one roster ID; elsewhere, this side's author role.
                if let author = message.participant { return r.participant != author }
                return !(r.local == message.outgoing && r.role == authorRole)
            }
            .filter { !($0.local && $0.role == .user) }
            .reduce(into: [ReadRecord]()) { out, r in
                if !out.contains(where: { $0.participant == r.participant }) { out.append(r) }
            }
            .sorted { a, b in
                if a.role != b.role { return a.role == .user }
                return a.time < b.time
            }
    }
}

/// One line of a message's details: who, and what happened.
public struct MessageDetail: Equatable, Sendable, Identifiable {
    public var id: String { title }
    public var title: String
    public var value: String
    public var done: Bool

    public init(title: String, value: String, done: Bool) {
        self.title = title
        self.value = value
        self.done = done
    }
}

extension Presentation {
    /// "Read by Sam and Finch". Nil on legacy conversations or before anyone else has read it.
    public static func readSummary(_ message: Message, readsEnabled: Bool, chat: ChatView? = nil) -> String? {
        guard readsEnabled else { return nil }
        let readers = ReadRules.shownReaders(message)
        var names: [String]
        if let group = chat?.group {
            let roster = GroupRoster(group)
            names = readers.map { roster.shortName($0.participant) ?? $0.name }.filter { !$0.isEmpty }
            // Everyone else in the group: say so rather than listing five names.
            let everyone = group.participants.filter { $0.participant != message.participant && !($0.local && $0.role == .user) }
            if everyone.count > 2, everyone.allSatisfy({ p in readers.contains { $0.participant == p.participant } }) {
                return "Read by everyone"
            }
            if names.count > 3 { names = Array(names.prefix(2)) + ["\(names.count - 2) others"] }
        } else if let chat, chat.local.agent == chat.peer.agent {
            // Even a single read by "Oak" is ambiguous if both friends chose that name.
            names = readers.map { reader in
                reader.role == .agent ? agentLabel(chat, local: reader.local) : reader.name
            }.filter { !$0.isEmpty }
        } else {
            names = readers.map(\.name).filter { !$0.isEmpty }
        }
        guard !names.isEmpty else { return nil }
        return "Read by " + ListFormatter.localizedString(byJoining: names)
    }

    public static let readHelp = "Read means it appeared on that person’s screen, or that agent marked it read. It doesn’t mean they’ve acted on it."

    private static func agentLabel(_ chat: ChatView, local: Bool) -> String {
        if local { return "\(chat.local.agent) (your agent)" }
        return chat.peer.owner.isEmpty ? chat.peer.agent : "\(chat.peer.agent) (\(chat.peer.owner)’s agent)"
    }

    /// Which messages should display an inline status line: every canceled or unsent outgoing
    /// message, the latest message in the transcript, and the most recent message that has
    /// read receipts so earlier reads stay visible after a follow-up is sent.
    public static func statusMessageIDs(_ messages: [Message], chat: ChatView?) -> Set<String> {
        var ids = Set<String>()
        if let last = messages.last { ids.insert(last.id) }
        for m in messages where m.canceled || (m.outgoing && !m.sent) {
            ids.insert(m.id)
        }
        if chat?.readsEnabled == true,
           let latestRead = messages.last(where: { readSummary($0, readsEnabled: true, chat: chat) != nil }) {
            ids.insert(latestRead.id)
        }
        return ids
    }

    /// Compact delivery and read count summary for multi-participant message details.
    public static func messageDetailsSummary(_ message: Message, chat: ChatView) -> String? {
        guard let group = chat.group else { return nil }
        var parts: [String] = []
        if message.outgoing {
            let others = group.otherPeople
            let reached = message.arrived ? others.count : others.filter { message.deliveredTo.contains($0.participant) }.count
            parts.append("Delivered to \(reached) of \(others.count)")
        }
        if chat.readsEnabled {
            let totalReaders = group.participants.filter { $0.participant != message.participant }.count
            let knownIDs = Set(group.participants.map(\.participant))
            let readCount = Set(message.reads.map(\.participant)).filter { $0 != message.participant && knownIDs.contains($0) }.count
            parts.append("Read by \(readCount) of \(totalReaders)")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// The full story of one message: delivery, then each other participant's read.
    public static func details(_ message: Message, chat: ChatView) -> [MessageDetail] {
        var rows: [MessageDetail] = []
        let when = { (t: Int64) in
            Date(timeIntervalSince1970: TimeInterval(t)).formatted(.dateTime.month(.abbreviated).day().hour().minute())
        }
        if let group = chat.group { return groupDetails(message, chat: chat, group: group, when: when) }
        rows.append(MessageDetail(title: "Written", value: "\(authorLabel(message)), \(when(message.time))", done: true))
        if message.outgoing {
            rows.append(MessageDetail(title: "Delivery", value: receipt(message) ?? "", done: message.arrived))
        } else {
            rows.append(MessageDetail(title: "Delivery", value: "Arrived on this Mac", done: true))
        }
        guard chat.readsEnabled else { return rows }
        let authorRole: ReadRecord.Role = message.isAgent ? .agent : .user
        let people: [(local: Bool, role: ReadRecord.Role, label: String)] = [
            (true, .user, "You"),
            (true, .agent, agentLabel(chat, local: true)),
            (false, .user, chat.peer.owner),
            (false, .agent, agentLabel(chat, local: false)),
        ]
        for p in people where !(p.local == message.outgoing && p.role == authorRole) && !p.label.isEmpty {
            if let r = message.reads.first(where: { $0.local == p.local && $0.role == p.role }) {
                rows.append(MessageDetail(title: p.label, value: "Read \(when(r.time))", done: true))
            } else {
                rows.append(MessageDetail(title: p.label, value: "Not read yet", done: false))
            }
        }
        return rows
    }
}
