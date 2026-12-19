import Foundation

/// A made-up place to chat, held in memory. Renders and tests use it. Sam is the reader.
public actor SampleSource: ChatSource {
    public var me: Profile
    var list: [Chat]
    var talk: [Chat.ID: [Message]]
    var open: [Chat.ID: [InviteLink]] = [:]
    var invitations: [String: Invitation] = [:]
    /// While set, everything that needs the server fails with this.
    var failure: ChatProblem?
    private var listeners: [UUID: AsyncStream<ChatEvent>.Continuation] = [:]
    private var next = 1000
    private let now: @Sendable () -> Date

    /// Why the chats can't be opened at all.
    private let shut: ChatProblem?

    public init(name: String = "", chats: [Chat] = [], messages: [Chat.ID: [Message]] = [:], shut: ChatProblem? = nil, now: @escaping @Sendable () -> Date = { Date() }) {
        self.shut = shut; self.now = now; me = Profile(name: name, server: "https://chat.example.org"); list = chats; talk = messages
    }

    /// Keeps sends from answering, though they have arrived, like a slow connection.
    func hold(_ on: Bool) { if on { held = [] } else { held?.forEach { $0.resume() }; held = nil } }
    var holding: Int { held?.count ?? 0 }
    private var held: [CheckedContinuation<Void, Never>]?
    /// Pictures and files that can be fetched, by ID. One listed in `never` stays on its way.
    var shelf: [Attachment.ID: URL] = [:]
    var never: Set<Attachment.ID> = []
    private(set) var fetched: [Attachment.ID] = []
    public func put(_ url: URL, as id: Attachment.ID) { shelf[id] = url }
    public func stall(_ id: Attachment.ID) { never.insert(id) }

    func fail(with problem: ChatProblem?) { failure = problem }
    public func offer(_ invitation: Invitation, link: String) { invitations[link] = invitation }

    private var attention: [Chat.ID: Attention] = [:]
    public func attention(in chat: Chat.ID, _ change: AttentionChange?) throws -> Attention {
        let i = try index(chat)
        var a = attention[chat] ?? Attention(mode: list[i].members.count > 4 ? "people" : "everything")
        switch change {
        case .mode(let mode): a.mode = mode
        case .snooze(let until): a.snoozeUntil = until.milliseconds
        case .unsnooze: a.snoozeUntil = nil
        case nil: break
        }
        attention[chat] = a
        return a
    }
    func wake(_ text: String, as member: Member, in chat: Chat.ID) throws {
        let i = try index(chat)
        try say(text, as: member, in: chat)
        emit(.wake(chat, Wake(title: list[i].title, reason: "message", messages: [talk[chat]!.last!])))
    }

    private func id(_ prefix: String) -> String { next += 1; return "\(prefix)\(next)" }
    private func index(_ chat: Chat.ID) throws -> Int {
        guard let i = list.firstIndex(where: { $0.id == chat }) else { throw ChatProblem(code: "no_chat", message: "There is no chat by that name.") }
        return i
    }
    private func check() throws { if let failure { throw failure } }
    private func emit(_ event: ChatEvent) { listeners.values.forEach { $0.yield(event) } }
    private func changed(_ i: Int) -> Chat { emit(.changed(list[i])); return list[i] }

    private func post(_ i: Int, kind: String, from: Author?, text: String, replyTo: Message.Reply? = nil, files: [Attachment]? = nil) -> Message {
        list[i].head += 1; list[i].lastAt = now().milliseconds
        let m = Message(id: id("m"), chat: list[i].id, pos: list[i].head, at: list[i].lastAt!, kind: kind, from: from, text: text, replyTo: replyTo, files: files, summary: files.flatMap(Message.summary))
        talk[list[i].id, default: []].append(m)
        if m.isTalk { list[i].last = m }
        emit(.message(m))
        return m
    }

    /// Someone else joins or speaks, for tests.
    func arrive(_ member: Member, in chat: Chat.ID) throws {
        let i = try index(chat)
        list[i].members.append(member)
        _ = post(i, kind: "joined", from: nil, text: "\(member.label) joined")
        _ = changed(i)
    }
    func say(_ text: String, as member: Member, in chat: Chat.ID) throws {
        let i = try index(chat)
        _ = post(i, kind: "message", from: Author(seat: member.seat, agent: member.agent, name: member.name, label: member.label, icon: member.icon), text: text)
        list[i].unread += 1
        _ = changed(i)
    }

    public func profile() -> Profile { me }
    public func setName(_ name: String) throws {
        if name.contains("@") { throw ChatProblem(code: "bad_name", message: "A name is 1 to 80 characters, without @ or hidden characters.") }
        me.name = name
        for i in list.indices where list[i].isActive {
            for k in list[i].members.indices where list[i].members[k].isMe { list[i].members[k].name = name; list[i].members[k].label = name }
            _ = changed(i)
        }
    }
    public func setUsualIcon(_ icon: String) {
        me.icon = icon
        for i in list.indices where list[i].isActive && !list[i].members.contains(where: { $0.icon == icon }) {
            for k in list[i].members.indices where list[i].members[k].isMe { list[i].members[k].icon = icon }
            _ = changed(i)
        }
    }
    public func chats() throws -> [Chat] { if let shut { throw shut }; return list }
    public func messages(_ chat: Chat.ID, before: Int64?, limit: Int) -> [Message] {
        Array((talk[chat] ?? []).filter { before == nil || ($0.pos ?? .max) < before! }.suffix(limit))
    }
    public func send(_ text: String, to chat: Chat.ID, replyingTo: Message.ID?) async throws -> Message {
        try check()
        let i = try index(chat), m = list[i].me!
        let quoted = talk[chat]?.first { $0.id == replyingTo }.map { Message.Reply(id: $0.id, from: $0.from?.label, excerpt: $0.text) }
        let sent = post(i, kind: "message", from: Author(seat: m.seat, name: m.name, label: m.label, icon: m.icon, mine: true), text: text, replyTo: quoted)
        _ = changed(i)
        if held != nil { await withCheckedContinuation { held?.append($0) } }
        return sent
    }
    public func send(_ text: String, files: [URL], to chat: Chat.ID, replyingTo: Message.ID?) async throws -> Message {
        try check()
        let i = try index(chat), m = list[i].me!
        var carried: [Attachment] = []
        for url in files {
            // Keeps its own copy, like the command.
            let file = try WaitingRoom.take(.file(url), into: FileManager.default.temporaryDirectory.appendingPathComponent("Hilltop sample"))
            var a = file.attachment; a.id = id("f")
            let kept = WaitingRoom.place(file, in: FileManager.default.temporaryDirectory.appendingPathComponent("Hilltop sample"))
            a.path = kept.path; shelf[a.id] = kept; carried.append(a)
        }
        let sent = post(i, kind: "message", from: Author(seat: m.seat, name: m.name, label: m.label, icon: m.icon, mine: true), text: text, files: carried)
        _ = changed(i)
        if held != nil { await withCheckedContinuation { held?.append($0) } }
        return sent
    }
    public func retry(_ message: Message.ID, in chat: Chat.ID) throws -> Message {
        try check()
        guard let k = talk[chat]?.firstIndex(where: { $0.id == message }) else { throw ChatProblem(code: "no_message", message: "No message here has that ID.") }
        talk[chat]![k].failed = nil; talk[chat]![k].pending = true
        return talk[chat]![k]
    }
    public func takeBack(_ message: Message.ID, in chat: Chat.ID) { talk[chat]?.removeAll { $0.id == message } }
    public func picture(_ file: Attachment.ID, of message: Message.ID, in chat: Chat.ID, large: Bool, progress: @escaping @Sendable (Double) -> Void) async throws -> FreshPicture {
        let url = try await get(file, message, progress)
        return FreshPicture(path: url.path, width: 0, height: 0, original: url.path)
    }
    public func fetch(_ file: Attachment.ID, of message: Message.ID, in chat: Chat.ID, to folder: URL?, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let url = try await get(file, message, progress)
        guard let folder else { return url }
        let copy = folder.appendingPathComponent(url.lastPathComponent)
        try FileManager.default.copyItem(at: url, to: copy)
        return copy
    }
    private func get(_ file: Attachment.ID, _ message: Message.ID, _ progress: @Sendable (Double) -> Void) async throws -> URL {
        try check()
        fetched.append(file)
        if never.contains(file) { progress(0.4); try await Task.sleep(for: .seconds(3600)) }
        guard let url = shelf[file] else {
            let from = talk.values.joined().first { $0.id == message }?.from?.name ?? "them"
            throw ChatProblem(code: "file_gone", message: "Ask \(from) to send it again.")
        }
        return url
    }
    public func read(_ chat: Chat.ID, to position: Int64?) throws -> Chat {
        let i = try index(chat), to = position ?? list[i].head
        for k in list[i].members.indices where list[i].members[k].isMe {
            if position == nil || list[i].members[k].readTo < to { list[i].markedUnread = nil }
            list[i].members[k].readTo = to
        }
        list[i].unread = 0
        return changed(i)
    }
    public func markUnread(_ chat: Chat.ID) throws -> Chat { let i = try index(chat); list[i].markedUnread = true; return changed(i) }
    public func pin(_ chat: Chat.ID, _ on: Bool) throws -> Chat {
        let i = try index(chat)
        list[i].pinnedAt = on ? list[i].pinnedAt ?? Date().milliseconds : nil
        return changed(i)
    }
    public func pause(_ chat: Chat.ID, _ on: Bool) throws -> Chat {
        try check()
        let i = try index(chat), m = list[i].me!
        guard (list[i].agentsPaused == true) != on else { return list[i] }
        list[i].agentsPaused = on ? true : nil
        _ = post(i, kind: "pause", from: Author(seat: m.seat, name: m.name, label: m.label, icon: m.icon, mine: true), text: "\(m.label) \(on ? "paused" : "resumed") agents")
        return changed(i)
    }
    public func start(_ title: String, name: String, icon: String) throws -> Chat {
        try check()
        let chat = Chat(id: id("c"), title: title.isEmpty ? "New chat" : title, automaticTitle: title.isEmpty, state: "active", members: [Member(seat: id("s"), name: name, icon: icon, kind: .person, mine: true)],
                        unread: 0, pending: 0, head: 0, lastAt: Date().milliseconds)
        list.append(chat)
        _ = post(list.count - 1, kind: "joined", from: nil, text: "\(name) started the chat")
        return changed(list.count - 1)
    }
    public func look(at link: String) throws -> Invitation {
        try check()
        guard let found = invitations[link] else { throw ChatProblem(code: "link_unknown", message: "This link does not work. Ask for a new one.") }
        return found
    }
    public func join(_ link: String, name: String, icon: String) throws -> Chat {
        let invitation = try look(at: link)
        if !list.contains(where: { $0.id == invitation.chat }) {
            list.append(Chat(id: invitation.chat, title: invitation.title.isEmpty ? invitation.inviter : invitation.title, automaticTitle: invitation.title.isEmpty, state: "active",
                             members: [Member(seat: "host", name: invitation.inviter, icon: invitation.inviterIcon, kind: .person)], unread: 0, pending: 0, head: 1))
        }
        let i = try index(invitation.chat)
        list[i].members.append(Member(seat: id("s"), name: name, icon: icon, kind: .person, mine: true, invitedBy: invitation.inviter))
        invitations[link] = nil
        _ = post(i, kind: "joined", from: nil, text: "\(name) joined, invited by \(invitation.inviter)")
        return changed(i)
    }
    public func setIcon(_ icon: String, in chat: Chat.ID, agent: String?) throws -> Chat {
        let i = try index(chat)
        for k in list[i].members.indices where list[i].members[k].mine == true && list[i].members[k].agent == agent { list[i].members[k].icon = icon }
        return changed(i)
    }
    private(set) var renames = 0
    public func rename(_ chat: Chat.ID, to title: String) throws -> Chat {
        renames += 1
        let i = try index(chat)
        list[i].title = title; list[i].automaticTitle = false
        return changed(i)
    }
    public func leave(_ chat: Chat.ID) throws -> Chat {
        let i = try index(chat)
        list[i].state = "left"; list[i].note = "You left this chat."
        return changed(i)
    }
    public func forget(_ chat: Chat.ID) throws { list.remove(at: try index(chat)); talk[chat] = nil }
    public func remove(seat: String, from chat: Chat.ID) throws -> Chat {
        let i = try index(chat)
        list[i].members.removeAll { $0.seat == seat }
        return changed(i)
    }
    public func dismiss(agent: String, from chat: Chat.ID) throws -> Chat {
        let i = try index(chat)
        list[i].members.removeAll { $0.isMyAgent && $0.name == agent }
        return changed(i)
    }
    public func invite(to chat: Chat.ID, sharingEverything: Bool) throws -> InviteLink {
        try check()
        let key = id("l")
        let link = InviteLink(id: key, url: "https://chat.example.org/join#\(key)", history: sharingEverything ? "all" : "now", state: "open",
                              expires: Date().milliseconds + 14 * 86_400_000, madeBy: me.name, mine: true)
        open[chat, default: []].append(link)
        return link
    }
    public func links(in chat: Chat.ID) -> [InviteLink] { open[chat] ?? [] }
    public func revoke(_ link: InviteLink.ID, in chat: Chat.ID) { open[chat]?.removeAll { $0.id == link } }
    public func agentPrompt(for chat: Chat.ID, onAnotherComputer: Bool) throws -> String {
        "You are invited to the Hilltop chat “\(list[try index(chat)].title)”."
    }

    public nonisolated func events() -> AsyncStream<ChatEvent> {
        let key = UUID()
        return AsyncStream { stream in
            Task { await self.listen(key, stream) }
            stream.onTermination = { _ in Task { await self.unlisten(key) } }
        }
    }
    private func listen(_ key: UUID, _ stream: AsyncStream<ChatEvent>.Continuation) { listeners[key] = stream; stream.yield(.ready) }
    private func unlisten(_ key: UUID) { listeners[key] = nil }
}

/// Fictional people and agents for renders.
public enum Sample {
    public static let now = at(9, 50)

    private static func at(_ hour: Int, _ minute: Int, daysAgo: Int = 0) -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 18 - daysAgo, hour: hour, minute: minute))!
    }

    /// Members in the order they joined. Each gets an icon the way the app gives one.
    private static func joined(_ people: [(name: String, owner: String?)]) -> [Member] {
        people.reduce(into: []) { room, next in
            let kind: Member.Kind = next.owner == nil ? .person : .agent, mine = next.name == "Sam" || next.owner == "Sam"
            let icon = IconCatalog.pick(for: kind, id: next.name, usual: next.owner == nil ? usual(next.name) : nil, taken: room.compactMap(\.icon))
            room.append(Member(seat: next.owner ?? next.name, agent: next.owner == nil ? nil : next.name, name: next.name, icon: icon, kind: kind,
                               owner: next.owner, mine: mine, invitedBy: next.name == "Robin" ? nil : "Robin", readTo: 6, canRemove: false))
        }
    }
    private static func usual(_ name: String) -> String { IconCatalog.pick(for: .person, id: name, taken: []) }

    static let room = joined([("Robin", nil), ("Finch", "Robin"), ("Sam", nil), ("Wren", "Sam"), ("Lee", nil), ("Juniper", "Lee")])

    private static func author(_ name: String, _ members: [Member]) -> Author {
        let m = members.first { $0.name == name }!
        return Author(seat: m.seat, agent: m.agent, name: m.name, label: m.label, icon: m.icon, mine: m.mine)
    }

    private static func message(_ n: Int64, _ from: String, _ time: Date, _ text: String, reply: (String, String, String)? = nil, seen: [String]? = nil) -> Message {
        Message(id: "k\(n)", chat: "kart", pos: n, at: time.milliseconds, kind: "message", from: author(from, room), text: text,
                replyTo: reply.map { .init(id: $0.0, from: $0.1, excerpt: $0.2) }, seenBy: seen)
    }

    static let kartTalk: [Message] = [
        message(1, "Robin", at(9, 38), "The kart slides wide on the last corner. Can we fix that before Friday’s build?"),
        message(2, "Wren", at(9, 41), """
            Here’s the tuning in the current build.
            ```
            kart = {
                "top_speed": 28,
                "drift_grip": 0.55,
            }
            ```
            """),
        message(3, "Lee", at(9, 44), "I can widen the corner in Blender tonight.",
                reply: ("k1", "Robin", "The kart slides wide on the last corner. Can we fix that before Friday’s build?")),
        message(4, "Finch", at(9, 46), """
            I replayed 200 laps against each idea. At full speed the kart needs 9\u{a0}m to turn and the corner gives it 7\u{a0}m, which is why braking late never works.

            1. **Slow the kart down.** Simple, but the long straight feels dull.
            2. **Raise the drift grip to 0.7.** Same speed and 94% clean laps. It needs new skid marks.
            3. **Widen the corner.** Easier for new players, though we lose the shortcut.

            I’d go with the second. We can still change our minds about the corner after Friday.
            """),
        message(5, "Juniper", at(9, 47), "Agreed. Build 48 passed with 0.7, and it holds 60 frames a second."),
        message(6, "Sam", at(9, 49), "Second one it is. @Wren, can you update the tuning?", seen: ["Robin", "Wren (Sam's agent)", "Finch (Robin's agent)"]),
    ]
    static let kart = Chat(id: "kart", title: "Tiny Kart", state: "active", members: room, last: kartTalk.last, unread: 0, pending: 0, head: 6, lastAt: at(9, 49).milliseconds)
    static let editor = Chat(id: "editor", title: "New chat", automaticTitle: true, state: "active", members: joined([("Sam", nil)]), unread: 0, pending: 0, head: 1, lastAt: at(9, 50).milliseconds)

    private static func simple(_ title: String, _ others: [(String, String?)], _ from: String, _ text: String, _ time: Date, unread: Int = 0) -> Chat {
        let members = joined(others.map { (name: $0.0, owner: $0.1) } + [("Sam", nil)])
        let last = Message(id: title, chat: title, pos: 1, at: time.milliseconds, kind: "message", from: author(from, members), text: text)
        return Chat(id: title, title: title, state: "active", members: members, last: last, unread: unread, pending: 0, head: 1, lastAt: time.milliseconds)
    }
    static let others: [Chat] = [
        simple("Sketchpad app", [("Noor", nil), ("Sorrel", "Noor")], "Noor", "Undo works across layers now. Can you try it?", at(9, 12), unread: 2),
        simple("Mika", [("Mika", nil)], "Mika", "I pushed the new title screen.", at(8, 55)),
        simple("Maps API", [("Alex", nil), ("Atlas", "Alex")], "Atlas", "Both sides agree on the route format. All 32 checks pass.", at(17, 20, daysAgo: 1), unread: 1),
        simple("Robot arm model", [("Iris", nil), ("Tove", nil)], "Iris", "Should the gripper have two fingers or three?", at(14, 5, daysAgo: 1)),
        simple("Sprite sheets", [("Pixel", "Sam")], "Pixel", "All 64 sprites are packed into one sheet.", at(11, 0, daysAgo: 2)),
        simple("Synth plugin", [("Tove", nil), ("Comet", "Tove")], "Tove", "The filter sweep sounds right at last.", at(19, 30, daysAgo: 3)),
    ]

    public static func source(fresh: Bool = false) -> SampleSource {
        SampleSource(name: "Sam", chats: (fresh ? [editor] : []) + [kart] + others,
                     messages: Dictionary(uniqueKeysWithValues: [("kart", kartTalk)] + others.map { ($0.id, [$0.last!]) }), now: { now })
    }
    public static let link = "https://chat.example.org/join#sample"
    public static let invitation = Invitation(title: "Tiny Kart", text: "Robin invited you to Tiny Kart", inviter: "Robin", inviterIcon: room[0].icon, iconsTaken: room.compactMap(\.icon).filter { $0 != room[2].icon }, chat: "new-kart")
}
