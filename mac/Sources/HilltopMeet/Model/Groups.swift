import Foundation

/// What someone chose for a group in place of the usual letters on its usual color.
public struct GroupIcon: Codable, Equatable, Sendable {
    /// By name, one of `Theme.tileNames`.
    public var color: String?
    /// Where the picture is, or nothing in it while it is on its way.
    public var picture: String?
}

/// What someone chooses for a group. A picture is a file made for this.
public enum NewGroupIcon: Equatable, Sendable {
    case color(String), picture(URL)
    var words: [String] { switch self { case .color(let name): ["--group", "--color=" + name]; case .picture(let file): ["--group", "--picture=" + file.path] } }
}

/// People and agents who can see each other and start chats together. Called this because SwiftUI has a `Group` of its own.
public struct ChatGroup: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    /// `active`, or why it is over, as with a chat.
    public var state: String
    public var note: String?
    /// Everyone in the group, longest-standing first.
    public var members: [Member]
    /// The chat it began as.
    public var general: Chat.ID?
    public var pinnedAt: Int64?
    public var changed: Int64?
    /// Nobody named it, so its title is the names of those in it.
    public var automaticTitle: Bool?
    /// When you came to be in it, for its place in the list.
    public var since: Int64?
    /// How many more of its chats you could join.
    public var joinable: Int?
    public var icon: GroupIcon?
    /// It is one chat by itself, which is all the command knows of. What you do to it is done to that chat.
    var alone: Bool?

    public var isActive: Bool { state == "active" }
    public var isPinned: Bool { pinnedAt != nil }
    var isAlone: Bool { alone == true }
    var savedTitle: String { automaticTitle == true ? "" : title }
    /// A group is kept the way a chat is, with everyone in it. This is that chat, for all that shows people.
    var room: Chat { Chat(id: id, title: title, automaticTitle: automaticTitle, state: state, note: note, members: members, unread: 0, pending: 0, head: 0, group: id, since: since) }
    /// “4 people, 2 agents”
    var counted: String { members.counted }
    /// Who can be picked for a chat.
    var others: [Member] { members.filter { !$0.isMe }.peopleFirst }
}

/// One of a group's open chats, whether you're in it or not.
public struct OpenChat: Codable, Identifiable, Equatable, Sendable {
    public var id: Chat.ID
    public var title: String
    public var members: [Author]?
    public var lastAt: Int64?
    public var joined: Bool?

    /// As it is for someone who looks inside without being in it.
    func chat(in group: ChatGroup) -> Chat {
        let here = members ?? []
        return Chat(id: id, title: title, state: Chat.open, members: here.map { a in
            group.members.first { $0.id == a.id } ?? Member(seat: a.seat, agent: a.agent, name: a.name, label: a.label, icon: a.icon, kind: a.agent == nil ? .person : .agent)
        }, unread: 0, pending: 0, head: 0, lastAt: lastAt, group: group.id, listed: true)
    }
}

/// What a new chat in a group is going to be, kept until it is started.
struct NewChat: Codable, Equatable, Sendable {
    var title = ""
    /// By `Member.id`, in the order they were picked.
    var people: [Member.ID] = []
    /// It is only for them. Otherwise everyone in the group can find it.
    var picks: Bool?
    /// A group nobody has named gets its name along with its second chat.
    var group = ""

    var isPicked: Bool { picks == true }
    var isReady: Bool { !title.trimmed.isEmpty && (!isPicked || !people.isEmpty) }
    /// Someone's agent can only be in a chat for a few together with its person, so it goes when they do.
    func settled(among all: [Member]) -> NewChat {
        guard isPicked else { return self }
        var new = self
        let gone = Set(all.stranded(people).map(\.id))
        new.people.removeAll { gone.contains($0) }
        return new
    }
    var isEmpty: Bool { self == NewChat() }
}

/// The same for a new group: its name, and who is asked.
struct NewGroup: Codable, Equatable, Sendable {
    var title = ""
    /// People by their contact, and your own agents by their ID.
    var people: [String] = [], agents: [MyAgent.ID] = []
    var username = ""
}

/// Someone you share a chat with, as they are in the newest of them.
struct Known: Identifiable, Equatable {
    let member: Member, room: Chat
    var id: String { member.contact ?? member.id }
}

extension String { var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) } }

extension [Member] {
    /// “4 people, 2 agents”
    var counted: String {
        let agents = count { $0.kind == .agent }, people = count { $0.kind == .person }
        return people == 1 ? "1 person" + Self.and(agents) : "\(people) people" + Self.and(agents)
    }
    private static func and(_ agents: Int) -> String { agents == 0 ? "" : agents == 1 ? ", 1 agent" : ", \(agents) agents" }
}

/// What a group can do. A chat's own commands take a group where they mean the same.
public protocol GroupSource: Sendable {
    /// In the order you came to be in them.
    func groups() async throws -> [ChatGroup]
    /// Starts a chat in a group. In a chat outside any group, that chat becomes one first, and `groupTitle` names it if it has no name.
    /// One person and no title is the direct chat with them, which may be there already.
    func start(_ title: String, in place: String, groupTitle: String, with people: [Member], open: Bool) async throws -> Chat
    func openChats(in group: ChatGroup.ID, local: Bool) async throws -> [OpenChat]
    /// What was said in an open chat you aren't in. It comes from the server each time, and nobody is told.
    func inside(_ chat: Chat.ID, thread: Message.ID?, before: Int64?, after: Int64?, limit: Int) async throws -> [Message]
    func enter(_ chat: Chat.ID) async throws -> Chat
    /// Puts members of the group in a chat, at once. They don't have to be there for it.
    func add(_ people: [Member], to chat: Chat.ID, sharingEverything: Bool) async throws -> Chat

    func rename(group: ChatGroup.ID, to title: String) async throws -> ChatGroup
    func pin(group: ChatGroup.ID, _ on: Bool) async throws -> ChatGroup
    func setIcon(_ icon: String, inGroup group: ChatGroup.ID) async throws -> ChatGroup
    func setPicture(_ file: URL, inGroup group: ChatGroup.ID) async throws -> ChatGroup
    /// For everyone in it.
    func setGroupIcon(_ icon: NewGroupIcon, of group: ChatGroup.ID) async throws -> ChatGroup
    /// The same for a chat that is all of its group.
    func setGroupIcon(_ icon: NewGroupIcon, ofChat chat: Chat.ID) async throws -> Chat
    /// Leaves all its chats too.
    func leave(group: ChatGroup.ID) async throws -> ChatGroup
    func remove(seat: String, fromGroup group: ChatGroup.ID) async throws -> ChatGroup
    func forget(group: ChatGroup.ID) async throws
}

extension CommandSource {
    public func groups() async throws -> [ChatGroup] { let found: [ChatGroup] = try await run(["groups", "--local"]); return found.map(\.printable) }
    public func start(_ title: String, in place: String, groupTitle: String, with people: [Member], open: Bool) async throws -> Chat {
        let chat: Chat = try await run(["start", "--in", place] + (groupTitle.isEmpty ? [] : ["--group-title=" + groupTitle]) + (open ? [] : ["--unlisted"])
            + people.flatMap { ["--with", $0.address] } + (title.isEmpty ? [] : ["--", title]))
        return chat.printable
    }
    public func openChats(in group: ChatGroup.ID, local: Bool) async throws -> [OpenChat] { let found: [OpenChat] = try await run(["browse", group] + (local ? ["--local"] : [])); return found.map(\.printable) }
    public func inside(_ chat: Chat.ID, thread: Message.ID?, before: Int64?, after: Int64?, limit: Int) async throws -> [Message] {
        var args = ["messages", chat, "--limit", "\(limit)"]
        if let thread { args += ["--thread", thread] }
        if let before { args += ["--before", "\(before)"] }
        if let after { args += ["--after", "\(after)"] }
        let found: [Message] = try await run(args)
        return found.map(\.printable)
    }
    public func enter(_ chat: Chat.ID) async throws -> Chat { let now: Chat = try await run(["enter", chat]); return now.printable }
    public func add(_ people: [Member], to chat: Chat.ID, sharingEverything: Bool) async throws -> Chat {
        let now: Chat = try await run(["add", chat] + people.map(\.address) + ["--history", sharingEverything ? "all" : "now"])
        return now.printable
    }
    public func rename(group: ChatGroup.ID, to title: String) async throws -> ChatGroup { try await after(["rename", group, "--", title]) }
    public func pin(group: ChatGroup.ID, _ on: Bool) async throws -> ChatGroup { try await after([on ? "pin" : "unpin", group]) }
    public func setIcon(_ icon: String, inGroup group: ChatGroup.ID) async throws -> ChatGroup { try await after(["icon", group, icon]) }
    public func setPicture(_ file: URL, inGroup group: ChatGroup.ID) async throws -> ChatGroup { try await after(["icon", group, "--picture=" + file.path]) }
    public func setGroupIcon(_ icon: NewGroupIcon, of group: ChatGroup.ID) async throws -> ChatGroup { try await after(["icon", group] + icon.words) }
    public func setGroupIcon(_ icon: NewGroupIcon, ofChat chat: Chat.ID) async throws -> Chat { let now: Chat = try await run(["icon", chat] + icon.words); return now.printable }
    public func leave(group: ChatGroup.ID) async throws -> ChatGroup { try await after(["leave", group]) }
    public func remove(seat: String, fromGroup group: ChatGroup.ID) async throws -> ChatGroup { try await after(["remove", group, seat]) }
    public func forget(group: ChatGroup.ID) async throws { struct Done: Decodable {}; let _: Done = try await run(["forget", group]) }
    private func after(_ arguments: [String]) async throws -> ChatGroup { let group: ChatGroup = try await run(arguments); return group.printable }
}

extension ChatGroup {
    var printable: ChatGroup {
        var g = self
        g.title = title.printable(); g.note = note?.printable(); g.members = members.map(\.printable)
        return g
    }
}
extension OpenChat {
    var printable: OpenChat { var c = self; c.title = title.printable(); c.members = members?.map(\.printable); return c }
}
