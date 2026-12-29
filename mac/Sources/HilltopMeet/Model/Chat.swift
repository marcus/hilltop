import Foundation

// The shapes the command prints with --json. Field names match it, so there is one set of types.

public struct Member: Codable, Identifiable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case person, agent }
    public var seat: String
    /// The agent's name, or nil for the person in this seat.
    public var agent: String?
    public var name: String
    public var label: String
    /// A short name that `IconCatalog` knows how to draw.
    public var icon: String?
    public var kind: Kind
    public var owner: String?
    public var mine: Bool?
    public var state: String
    public var invitedBy: String?
    public var readTo: Int64
    public var canRemove: Bool?
    public var deviceId: String?
    public var deviceName: String?
    /// The same for one person in every group.
    public var contact: String?
    /// An agent that was added, and whose computer hasn’t answered since.
    public var waiting: Bool?
    /// False when it is known that nothing listens for the agent.
    public var listening: Bool?
    /// Where they have said a reply is coming, one for each place.
    public var replying: [Replying]?
    /// They read and write, and bring nobody in, in any chat of the group.
    public var onlyChat: Bool?
    /// You may change that.
    public var canLimit: Bool?

    public var id: String { seat + "/" + (agent ?? "") }
    public var isMe: Bool { mine == true && kind == .person }
    public var isMyAgent: Bool { mine == true && kind == .agent }

    public init(seat: String, agent: String? = nil, name: String, label: String? = nil, icon: String? = nil, kind: Kind, owner: String? = nil,
                mine: Bool = false, state: String = "in", invitedBy: String? = nil, readTo: Int64 = 0, canRemove: Bool = false,
                deviceId: String? = nil, deviceName: String? = nil, replying: [Replying]? = nil) {
        self.seat = seat; self.agent = agent; self.name = name; self.icon = icon; self.kind = kind; self.owner = owner
        self.label = label ?? owner.map { "\(name) (\($0)’s agent)" } ?? name
        self.mine = mine; self.state = state; self.invitedBy = invitedBy; self.readTo = readTo; self.canRemove = canRemove
        self.deviceId = deviceId; self.deviceName = deviceName; self.replying = replying
    }
}

/// A person and their agents, or an agent whose person isn't here.
struct MemberGroup: Identifiable, Equatable {
    let lead: Member
    var agents: [Member] = []
    var id: String { lead.id }
}

public struct Author: Codable, Equatable, Sendable {
    public var seat: String
    public var agent: String?
    public var name: String
    public var label: String
    public var icon: String?
    public var mine: Bool?
    public var id: String { seat + "/" + (agent ?? "") }
    public var isMe: Bool { mine == true && agent == nil }
}

public struct Message: Codable, Identifiable, Equatable, Sendable {
    public struct Ref: Codable, Equatable, Hashable, Sendable {
        public var seat: String
        public var agent: String?
        public var id: String { seat + "/" + (agent ?? "") }
        public init(seat: String, agent: String? = nil) {
            self.seat = seat
            self.agent = agent
        }
    }

    public struct Reply: Codable, Equatable, Sendable {
        public var id: String
        public var from: String?
        public var seat: String?
        public var agent: String?
        public var excerpt: String?
        public var authorID: String? { seat.flatMap { $0.isEmpty ? nil : $0 + "/" + (agent ?? "") } }
        public init(id: String, from: String? = nil, seat: String? = nil, agent: String? = nil, excerpt: String? = nil) {
            self.id = id; self.from = from; self.seat = seat; self.agent = agent; self.excerpt = excerpt
        }
    }

    public var id: String
    public var chat: String
    /// Missing until the server has it.
    public var pos: Int64?
    public var at: Int64
    /// `message`, or something that happened such as `joined`, `left` or `pause`.
    public var kind: String
    public var from: Author?
    public var text: String
    /// A card in place of the words, which say the same.
    public var question: Question?
    /// Another card in place of them.
    public var announcement: Announcement?
    /// Its words have changed since it was sent. These are the latest.
    public var edited: Bool?
    /// Taken back since. It has no words any more, and is here only for its replies.
    public var deleted: Bool?
    public var mentions: [Author]?
    public var replyTo: Reply?
    public var thread: String?
    public var inChat: Bool?
    public var replies: Replies?
    /// The emoji on it, the first put there first.
    public var reactions: [Reaction]?
    /// One of those from here, put on or taken off, is still waiting to be sent.
    public var reactionsPending: Bool?
    public var pending: Bool?
    public var failed: String?
    public var seenBy: [String]?
    public var seenByRefs: [Ref]?
    public var files: [Attachment]?
    /// The page behind its first link that has something to show.
    public var preview: LinkPreview?
    /// What it carries, in words, such as “3 pictures”.
    public var summary: String?
    /// It has @everyone in it.
    public var everyone: Bool?
    /// The chat someone started, for the line in General that says so.
    public var opened: Opened?
    public struct Opened: Codable, Equatable, Sendable { public var chat: Chat.ID, title: String }
    /// True only for an optimistic placeholder shown before the command accepts it. Never decoded from or encoded to JSON.
    var local: Bool?

    enum CodingKeys: String, CodingKey {
        case id, chat, pos, at, kind, from, text, question, announcement, edited, deleted, mentions, replyTo, thread, inChat, replies, reactions, reactionsPending, pending, failed, seenBy, seenByRefs, files, preview, summary, everyone, opened
    }

    public var date: Date { Date(milliseconds: at) }
    /// What stands beside the name: the time, and whether it was edited since.
    var when: [String] { [ChatTime.clock(date)] + (edited == true ? ["Edited"] : []) }
    public var isTalk: Bool { kind == "message" }
    /// In place of the words of a deleted one, which only stays where it has replies.
    static let gone = "Message deleted"
    /// On screen while the command takes it.
    var isPlaceholder: Bool { local == true || id.hasPrefix(Self.placeholder) }
    static let placeholder = "sending-"

    /// A 16-byte lowercase hex message ID matching the Go client's format.
    static func makeID() -> String {
        (0..<16).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
    }
}

public struct Invitation: Codable, Equatable, Sendable {
    public var title: String
    public var text: String?
    public var inviter: String
    public var inviterIcon: String?
    public var iconsTaken: [String]?
    public var inviterSeat: String?
    public var chat: String
    public var ownDevice: Bool?
    public var person: String?

    /// The inviter's icon. Someone who started from a command line may have none yet, and gets the one the chat will show.
    var face: String {
        if let icon = inviterIcon, !icon.isEmpty { return icon }
        return IconCatalog.standIn(for: .person, id: (inviterSeat ?? chat) + "/", taken: iconsTaken ?? [])
    }
}

/// What notifies you in one chat. The command applies it, by the same rules that wake an agent.
public struct Attention: Codable, Equatable, Sendable {
    public var mode: String
    public var snoozeUntil: Int64?

    /// In the order the menu offers them. `threads`, which adds what agents say to each other in yours, can be set from the command line.
    static let choices = ["everything", "people", "mentions", "nothing"]
    static func name(_ mode: String) -> String {
        switch mode {
        case "everything": "Everything"
        case "people": "People and Mentions"
        case "threads": "Threads and Mentions"
        case "mentions": "Mentions and Replies"
        default: "Nothing"
        }
    }
    func snoozed(at now: Date) -> Date? { snoozeUntil.map(Date.init(milliseconds:)).flatMap { $0 > now ? $0 : nil } }
}

/// Messages to tell someone about, from one chat.
public struct Wake: Codable, Equatable, Sendable {
    public var title: String
    public var reason: String
    public var messages: [Message]
    /// Where that was, when it was in a thread.
    public var thread: Message.ID?
}

public struct InviteLink: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var url: String?
    public var history: String
    public var state: String
    public var expires: Int64?
    public var madeBy: String?
    public var mine: Bool?
    public var pending: Bool?
    public var forAgent: String?
    /// Whom it was sent to, when that was by username.
    public var forUsername: String?
    /// Whoever comes by it can only chat.
    public var onlyChat: Bool?

    public var isDeviceLink: Bool { history == "seat" }

    public var audienceLabel: String {
        if isDeviceLink { return "For another device" }
        if let forUsername, !forUsername.isEmpty { return "For @\(forUsername)" }
        return (forAgent ?? "").isEmpty ? "For a friend" : "For an agent"
    }

    public func detail(now: Date) -> String {
        let from = mine == true ? "From you" : "From \(madeBy ?? "someone")"
        let only = onlyChat == true ? " · " + Member.onlyChats : ""
        guard let expires, expires > 0 else { return from + only }
        let date = Date(milliseconds: expires)
        let when = isDeviceLink ? ChatTime.until(date, now: now) : date.formatted(.dateTime.month(.abbreviated).day())
        return "\(from), until \(when)\(only)"
    }
}

public struct Profile: Codable, Equatable, Sendable {
    public var name: String
    /// Your usual icon, once you've chosen one.
    public var icon: String?
    public var server: String
}

public struct Chat: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var automaticTitle: Bool?
    var savedTitle: String { automaticTitle == true ? "" : title }
    /// `active`, or why it is over: `left`, `removed`, `gone` or `lost`.
    public var state: String
    public var note: String?
    /// Those in the chat now, longest-standing first.
    public var members: [Member]
    public var last: Message?
    /// A question that waits for you, until you answer it. Reading it isn't enough.
    public var asks: Asks?
    /// The last line in the list as VoiceOver says it. A question that waits for you stays there until it is gone.
    var line: String { asks.map { "Asks you: \($0.title)" } ?? preview }
    /// In the chat, and in threads you're part of.
    public var unread: Int
    /// How many threads some of those are in.
    public var unreadThreads: Int?
    public var pending: Int
    public var head: Int64
    public var lastAt: Int64?
    public var offline: Bool?
    /// Yours alone. Nobody else in the chat can tell.
    public var markedUnread: Bool?
    public var pinnedAt: Int64?
    /// Goes up whenever the chat changes.
    public var changed: Int64?
    /// For everyone in the chat: agents wait for their name. A new chat begins that way.
    public var agentsPaused: Bool?
    /// Opened on another device with a link of its own, without an account.
    public var onOtherDevice: Bool?
    public var server: String?
    /// The group it is in.
    public var group: ChatGroup.ID?
    /// Open: anyone in the group can find it, read it and join. Without this, a chat in a group is unlisted.
    public var listed: Bool?
    /// Two people, and no name of its own.
    public var direct: Bool?
    /// You can only chat here.
    public var onlyChat: Bool?
    /// You can let someone in to only chat. Missing where the chat's server doesn't know of it.
    public var canLimit: Bool?

    /// The `state` of an open chat you look inside without being in it.
    static let open = "open"
    var isOpen: Bool { state == Self.open }
    /// Writing in an open chat joins it.
    var canWrite: Bool { isActive || isOpen }
    var isDirect: Bool { direct == true }

    public var isPinned: Bool { pinnedAt != nil }
    public var isUnread: Bool { isActive && (unread > 0 || markedUnread == true) }

    public var isActive: Bool { state == "active" }
    /// People and agents can come here through you, and chats start beside this one.
    var canBring: Bool { isActive && onlyChat != true }
    /// Without what changes with every message, for a row that shows none of it.
    var still: Chat {
        var chat = self
        chat.last = nil; chat.asks = nil; chat.unread = 0; chat.unreadThreads = nil; chat.pending = 0; chat.head = 0; chat.lastAt = nil; chat.changed = nil; chat.markedUnread = nil
        for i in members.indices { chat.members[i].readTo = 0; chat.members[i].replying = nil }
        return chat
    }
    public var me: Member? { members.first(where: \.isMe) }
    var others: [Member] { members.filter { !$0.isMe } }
    /// Whom @ can be followed by. With more than one other person, that is also all of them at once.
    var mentionable: [Member] { others.filter { $0.kind == .person }.count > 1 ? others + [.everyone] : others }
    /// Who @everyone is for. It wakes no agent.
    var everyone: String { "all \(members.filter { $0.kind == .person }.count) people" }
    /// You first, then everyone in the order they joined.
    var roster: [Member] { members.filter(\.isMe) + others }
    /// Each person with their agents, then any agents whose person isn't here.
    var groupedRoster: [MemberGroup] {
        let people = roster.filter { $0.kind == .person }
        var agents: [Member.ID: [Member]] = [:], alone: [MemberGroup] = []
        for var agent in roster where agent.kind == .agent {
            if let person = members.human(of: agent) {
                // On its person's computer it shares their place, and their row says this for both.
                if agent.seat == person.seat { agent.onlyChat = nil }
                agents[person.id, default: []].append(agent)
            } else { alone.append(MemberGroup(lead: agent)) }
        }
        return people.map { MemberGroup(lead: $0, agents: agents[$0.id] ?? []) } + alone
    }
    /// Those who need a row where everyone else is just an icon, which can’t say which agent won’t answer, or who can only chat.
    var apart: [Member] { groupedRoster.flatMap { [$0.lead] + $0.agents }.filter { $0.absence != nil || $0.onlyChat == true } }
    /// Members to show for this chat in a list. Your own icon stands in until someone joins.
    var faces: [Member] { others.isEmpty ? members : others }
    /// Whether they wait for their name is a choice once there are some, for whoever can do more than chat.
    var canPauseAgents: Bool { canBring && members.contains { $0.kind == .agent } }
    /// Beside Send where they answer by themselves, to have them wait.
    var canHushAgents: Bool { canPauseAgents && agentsPaused != true }
    var isJustYou: Bool { isActive && others.isEmpty }
    var lastActivity: Date { Date(milliseconds: lastAt ?? 0) }

    /// Everyone's icon. A member whose app didn't choose one gets the same stand-in on every computer.
    var icons: [Member.ID: String] {
        var out: [Member.ID: String] = [:]
        for m in members { if let icon = m.icon, !icon.isEmpty { out[m.id] = icon } }
        for m in members where out[m.id] == nil { out[m.id] = IconCatalog.standIn(for: m.kind, id: m.id, taken: Array(out.values)) }
        return out
    }

    /// One line for the sidebar.
    var preview: String {
        if !isActive { return note ?? "" }
        guard let last else { return others.isEmpty ? "Just you so far" : "No messages yet" }
        let line = last.gist
        guard let from = last.from else { return line }
        if from.isMe { return "You: \(line)" }
        return others.count > 1 ? "\(from.name): \(line)" : line
    }

    /// Everyone who would go if this member were removed. A person and their agents on one computer share a place.
    func leavingWith(_ member: Member) -> [Member] { members.filter { $0.seat == member.seat } }

    /// Who else has seen this message, matching by seat/agent ref when present and falling back to labels for older helpers.
    public func seenBy(for message: Message) -> [Member]? {
        if let refs = message.seenByRefs {
            let ids = Set(refs.map(\.id))
            return others.filter { ids.contains($0.id) }
        }
        if let seen = message.seenBy {
            return others.filter { seen.contains($0.label) }
        }
        return nil
    }

    /// Names for the Seen by tooltip and VoiceOver label, qualifying agents when two members share a name.
    public func seenByList(for readers: [Member]) -> String {
        let counts = Dictionary(grouping: members, by: \.name).mapValues(\.count)
        return readers.map { m in
            if m.kind == .agent, (counts[m.name] ?? 0) > 1 { return m.label }
            return m.name
        }.formatted(.list(type: .and))
    }

    /// Display name for the author of a quoted reply, preferring seat/agent ID so two people with the same name are never confused.
    public func replyAuthorName(for quoted: Message.Reply) -> String? {
        if let id = quoted.authorID {
            if let who = members.first(where: { $0.id == id }) {
                return who.isMe ? "You" : who.name
            }
            return quoted.from
        }
        guard let label = quoted.from else { return nil }
        if let who = members.first(where: { $0.label == label }) {
            return who.isMe ? "You" : who.name
        }
        return label
    }
}

extension Message {
    /// What reads as a name after @ in it.
    func names(in chat: Chat) -> [String] { Array(Set((mentions ?? []).map(\.name) + chat.members.map(\.name) + (everyone == true || isPlaceholder ? [Member.everyone.name] : []))) }
}

extension Member {
    static let everyone = Member(seat: "everyone", name: "everyone", kind: .person)
    var isEveryone: Bool { id == Self.everyone.id }

    /// “your agent” or “Robin’s agent”
    var ownership: String? {
        guard kind == .agent else { return nil }
        return isMyAgent ? "your agent" : owner.map { "\($0)’s agent" } ?? "agent"
    }

    /// It stays on one line, as the others do.
    static let onlyChats = "Can\u{a0}only\u{a0}chat"

    /// The line under a name in Chat Info. An agent listed under its person doesn't repeat whose it is.
    func detail(nested: Bool = false) -> String? {
        let only = onlyChat == true ? Self.onlyChats : nil
        let parts = kind == .person
            ? [isMe ? "You" : nil, invitedBy.map { "Invited by \($0)" }, only]
            : [nested ? "Agent" : isMyAgent ? "Your agent" : owner.map { "\($0)’s agent" } ?? "Agent", deviceName, only, absence]
        let shown = parts.compactMap { $0 }.filter { !$0.isEmpty }
        return shown.isEmpty ? nil : shown.joined(separator: " · ")
    }

    /// Spoken on its own, so it always says whose agent it is.
    var spoken: String { [name, detail()].compactMap { $0 }.joined(separator: ", ") }
}

extension Date {
    init(milliseconds: Int64) { self.init(timeIntervalSince1970: Double(milliseconds) / 1000) }
    var milliseconds: Int64 { Int64(timeIntervalSince1970 * 1000) }
}

enum ChatTime {
    static func clock(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    /// The time today, then “Yesterday”, the weekday, and the date.
    static func brief(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        switch days(from: date, to: now, calendar) {
        case ...0: return clock(date)
        case 1: return "Yesterday"
        case 2...6: return date.formatted(.dateTime.weekday(.wide))
        default: return date.formatted(.dateTime.month(.abbreviated).day())
        }
    }

    /// When something ends: the time, with the day if that isn't today.
    static func until(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        calendar.isDate(date, inSameDayAs: now) ? clock(date) : date.formatted(.dateTime.weekday(.wide).hour().minute())
    }

    /// For the line between days.
    static func day(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        switch days(from: date, to: now, calendar) {
        case ...0: return "Today"
        case 1: return "Yesterday"
        default: return date.formatted(.dateTime.weekday(.wide).month(.wide).day())
        }
    }

    private static func days(from: Date, to: Date, _ calendar: Calendar) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: from), to: calendar.startOfDay(for: to)).day ?? 0
    }
}
