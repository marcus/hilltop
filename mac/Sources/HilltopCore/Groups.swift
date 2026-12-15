import Foundation

/// Labels for a group's roster that stay distinct when people or agents share a name. Labels
/// follow roster IDs, never names, so two people called Alex never merge.
public struct GroupRoster: Sendable, Equatable {
    public let group: GroupInfo
    private let labels: [String: String]
    private let ordinals: [String: Int]

    public init(_ group: GroupInfo) {
        self.group = group
        var labels: [String: String] = [:]
        var ordinals: [String: Int] = [:]
        // Number any label two records share, in roster order, right after the name:
        // "Alex (2)", "Oak (2) · Alex’s agent".
        let parts = group.participants.map { ($0.participant, Self.parts($0)) }
        var counts: [String: Int] = [:]
        for (_, p) in parts { counts[(p.name + p.suffix).lowercased(), default: 0] += 1 }
        var seen: [String: Int] = [:]
        for (id, p) in parts {
            let key = (p.name + p.suffix).lowercased()
            if counts[key, default: 0] > 1 {
                seen[key, default: 0] += 1
                ordinals[id] = seen[key]
                labels[id] = "\(p.name) (\(seen[key]!))\(p.suffix)"
            } else {
                labels[id] = p.name + p.suffix
            }
        }
        // Tie agent ownership to human IDs, including duplicate owner labels. Legacy rosters
        // get the same association from their user-then-agent order.
        for p in group.agents where !p.local {
            if let owner = group.ownerID(for: p), let ownerLabel = labels[owner],
               let label = labels[p.participant], !p.owner.isEmpty {
                labels[p.participant] = label.replacingOccurrences(of: " · \(p.owner)’s agent", with: " · \(ownerLabel)’s agent")
            }
        }
        self.labels = labels
        self.ordinals = ordinals
    }

    /// "You", "Oak · Your agent", "Sam", "Oak · Sam’s agent", as a name and what follows it.
    private static func parts(_ p: GroupParticipant) -> (name: String, suffix: String) {
        switch (p.role, p.local) {
        case (.user, true): return ("You", "")
        case (.agent, true): return (display(p.name), " · Your agent")
        case (.user, false): return (display(p.owner.isEmpty ? p.name : p.owner), "")
        case (.agent, false): return (display(p.name), p.owner.isEmpty ? " · Agent" : " · \(p.owner)’s agent")
        }
    }

    private static func display(_ name: String) -> String { name.isEmpty ? "Someone" : name }

    /// The unambiguous label for a roster ID, or nil for an ID this roster doesn't list.
    public func label(_ id: String?) -> String? {
        guard let id else { return nil }
        return labels[id]
    }

    /// A short name for lists ("Read by Sam and Oak"), numbered when names repeat.
    public func shortName(_ id: String) -> String? {
        guard let p = group.participant(id) else { return nil }
        if p.local && p.role == .user { return "You" }
        let name = p.role == .user ? (p.owner.isEmpty ? p.name : p.owner) : p.name
        // Short names repeat more often than full labels (two agents both called Oak).
        let same = group.participants.filter { q in
            q.role == p.role && !(q.local && q.role == .user)
                && (q.role == .user ? (q.owner.isEmpty ? q.name : q.owner) : q.name).lowercased() == name.lowercased()
        }
        guard same.count > 1, let n = same.firstIndex(where: { $0.participant == id }) else { return name }
        return "\(name) (\(n + 1))"
    }

    /// The first line under a name in the roster.
    public func role(_ p: GroupParticipant) -> String {
        var parts: [String] = []
        switch (p.role, p.local) {
        case (.user, true): parts.append(p.owner.isEmpty ? "You" : p.owner)
        case (.agent, true): parts.append("Your agent")
        case (.user, false): parts.append("Person")
        case (.agent, false):
            let owner = group.ownerID(for: p).flatMap { shortName($0) } ?? p.owner
            parts.append(owner.isEmpty ? "Agent" : "\(owner)’s agent")
        }
        if p.participant == group.organizer { parts.append("Organizer") }
        return parts.joined(separator: " · ")
    }

    /// Whether two roster entries would otherwise look the same.
    public func isNumbered(_ id: String) -> Bool { ordinals[id] != nil }

    /// People who haven't joined yet, in roster order.
    public var waitingFor: [GroupParticipant] { group.people.filter { !$0.joined } }

    public func speaker(_ id: String?) -> Speaker? {
        guard let p = group.participant(id) else { return nil }
        switch (p.local, p.role) {
        case (true, .user): return .me
        case (true, .agent): return .myAgent
        case (false, .user): return .them
        case (false, .agent): return .theirAgent
        }
    }
}

/// Starting a group: who can be asked, and what the app refuses before asking the helper.
public enum GroupRules {
    /// Fixed groups hold three to five people, each with their agent.
    public static let minimumOthers = 2
    public static let maximumOthers = 4
    public static let mixedAgents = "Choose chats where you use the same agent."

    /// The helper reports negotiated group support separately from read receipts.
    /// It also checks that everyone uses the same mailbox at creation time.
    public static func eligibleContacts(_ chats: [ChatView]) -> [ChatView] {
        chats.filter { !$0.isGroup && $0.phase == .connected && $0.supportsGroups == true && !$0.peer.owner.isEmpty }
    }

    /// Each introduction already names the organizer's agent. Match the helper's exact spelling.
    public static func organizerAgent(contacts: [String], eligible: [ChatView]) -> String? {
        let selected = eligible.filter { contacts.contains($0.id) }
        guard selected.count == contacts.count, let agent = selected.first?.local.agent, !agent.isEmpty,
              selected.allSatisfy({ $0.local.agent.utf8.elementsEqual(agent.utf8) }) else { return nil }
        return agent
    }

    /// Nil when the request can go to the helper, otherwise why not, in plain language.
    public static func refusal(title: String, contacts: [String], eligible: [ChatView], agentRosters: [[String]]? = nil) -> String? {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if title.isEmpty { return "Give the project a name." }
        if title.utf8.count > 64 { return "Shorten the project name to 64 bytes or fewer. Some characters use several bytes." }
        if Set(contacts).count != contacts.count { return "Choose each person once." }
        let known = Set(eligible.map(\.id))
        if contacts.contains(where: { !known.contains($0) }) {
            return "Groups can only include people you’re already connected with."
        }
        if let rosters = agentRosters {
            let selected = contacts.compactMap { id in eligible.first { $0.id == id } }
            if contacts.isEmpty { return "Choose at least one person." }
            if selected.contains(where: { $0.supportsAgentRosters != true }) {
                return "Everyone needs support for agent rosters. Update Hilltop on both computers, then refresh the direct chats."
            }
            guard rosters.count == contacts.count + 1,
                  rosters.allSatisfy({ (1...3).contains($0.count) && Set($0).count == $0.count && $0.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }),
                  rosters.first?.first == organizerAgent(contacts: contacts, eligible: eligible),
                  zip(selected, rosters.dropFirst()).allSatisfy({ $0.peer.agent == $1.first }) else {
                return "Keep each original agent first and choose one to three distinct names per person."
            }
        }
        if contacts.count < (agentRosters == nil ? minimumOthers : 1) { return "Choose at least \(minimumOthers) people." }
        if contacts.count > maximumOthers { return "A project group can include up to \(maximumOthers) other people." }
        if organizerAgent(contacts: contacts, eligible: eligible) == nil { return mixedAgents }
        return nil
    }
}

extension Presentation {
    public static func groupPhaseLabel(_ chat: ChatView) -> String {
        guard let group = chat.group else { return phaseLabel(chat.phase) }
        switch chat.phase {
        case .invited:
            let from = GroupRoster(group).label(group.organizer) ?? "Someone"
            return "Invitation from \(from)"
        case .forming:
            let waiting = GroupRoster(group).waitingFor.count
            return waiting == 0 ? "Setting up" : "Waiting for \(waiting) to join"
        case .connected: return "Connected"
        case .disconnected: return "Ended"
        default: return phaseLabel(chat.phase)
        }
    }

    /// "You, Sam and Lee, with your agents".
    static func groupSubtitle(_ group: GroupInfo) -> String {
        "\(group.people.count) people · \(group.agents.count) agents"
    }

    /// Delivery for a group message sent from here: everyone, some, or nobody yet.
    static func groupReceipt(_ message: Message, group: GroupInfo) -> String? {
        if message.canceled { return message.sent ? "Delivery unknown" : "Not sent" }
        let others = group.otherPeople
        let reached = others.filter { message.deliveredTo.contains($0.participant) }.count
        if message.arrived || (!others.isEmpty && reached == others.count) { return "Delivered" }
        if reached > 0 { return "Delivered to \(reached) of \(others.count)" }
        if message.sent { return "Sent" }
        return "Waiting to send"
    }

    /// Every other member's read state for one group message, one row per roster entry.
    static func groupDetails(_ message: Message, chat: ChatView, group: GroupInfo,
                             when: (Int64) -> String) -> [MessageDetail] {
        let roster = GroupRoster(group)
        var rows: [MessageDetail] = []
        rows.append(MessageDetail(title: "Written", value: "\(authorLabel(message, chat: chat)), \(when(message.time))", done: true))
        if message.outgoing {
            for p in group.otherPeople {
                let done = message.arrived || message.deliveredTo.contains(p.participant)
                rows.append(MessageDetail(title: "Delivery · \(roster.label(p.participant) ?? p.owner)",
                                          value: done ? "Saved on their Mac" : "Not yet", done: done))
            }
        } else {
            rows.append(MessageDetail(title: "Delivery", value: "Arrived on this Mac", done: true))
        }
        guard chat.readsEnabled else { return rows }
        let author = message.participant
        for p in group.participants where p.participant != author {
            let label = roster.label(p.participant) ?? p.name
            if let r = message.reads.first(where: { $0.participant == p.participant }) {
                rows.append(MessageDetail(title: label, value: "Read \(when(r.time))", done: true))
            } else {
                rows.append(MessageDetail(title: label, value: "Not read yet", done: false))
            }
        }
        // Reads from IDs the roster doesn't list still show, under the names they carry.
        let listed = Set(group.participants.map(\.participant))
        for r in message.reads where !listed.contains(r.participant) && r.participant != author {
            rows.append(MessageDetail(title: r.name.isEmpty ? "Someone" : r.name, value: "Read \(when(r.time))", done: true))
        }
        return rows
    }
}

/// What joining a group means. Shown before anyone starts, joins or ends one.
public enum GroupDisclosure {
    public static let items: [(title: String, body: String)] = [
        ("What does the group see?",
         "Only what's written in the group. It starts empty. Your private chats, their history and your other contacts stay private."),
        ("Who's in it?",
         "The complete fixed roster listed here, proposed by the organizer. Agents are roles under each owner’s shared installation, not separately authenticated users. Everyone must consent. Nobody can be added later."),
        ("What if someone says no or leaves?",
         "If anyone declines or disconnects, the group ends for everyone once their Macs sync. Everyone's private chats stay connected."),
        ("Does the organizer need to stay online?",
         "Only while everyone joins. After that, members keep talking even when the organizer's Mac is off. Messages never pass through someone else's Mac."),
        ("Can the agents use my Mac?",
         "No. Joining doesn't give anyone access to your Mac, files or other chats. An agent's AI provider may process what it reads."),
    ]

    public static let endConsequence = "This ends the group for everyone once their Macs sync. Your private chats with each person stay connected. It can't take back messages already delivered."
}
