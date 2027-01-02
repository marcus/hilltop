import Foundation

extension SampleSource {
    private func groupIndex(_ id: ChatGroup.ID) throws -> Int {
        guard let i = circles.firstIndex(where: { $0.id == id }) else { throw ChatProblem(code: "no_chat", message: "There is no group by that name.") }
        return i
    }
    private func changed(group i: Int) -> ChatGroup { let now = seen(circles[i]); emit(.group(now)); return now }
    /// With how many more chats you could join.
    private func seen(_ group: ChatGroup) -> ChatGroup {
        var group = group
        let more = elsewhere.count { $0.group == group.id && $0.listed == true && $0.id != group.general }
        group.joinable = more == 0 ? nil : more
        return group
    }
    /// Someone of the group, as they come into one of its chats.
    private func fresh(_ member: Member, readTo: Int64 = 0) -> Member { var m = member; m.readTo = readTo; m.replying = nil; return m }

    public func groups() -> [ChatGroup] { circles.map(seen) }
    public func start(_ title: String, in place: String, groupTitle: String, with people: [Member], open: Bool) throws -> Chat {
        try check()
        if let i = list.firstIndex(where: { $0.id == first(of: place) }), list[i].group == nil {
            let group = ChatGroup(id: ChatGroup.of(list[i].id), title: groupTitle.isEmpty ? list[i].title : groupTitle, state: "active", members: list[i].members.map { fresh($0) }, general: list[i].id, since: list[i].since, icon: list[i].icon)
            circles.append(group)
            list[i].group = group.id; list[i].listed = true; list[i].title = "General"; list[i].automaticTitle = nil; list[i].icon = nil
            emit(.group(group)); _ = changed(i)
        }
        let group = circles[try groupIndex(list.first { $0.id == first(of: place) }?.group ?? place)], me = group.members.first(where: \.isMe)!
        let isDirect = !open && title.isEmpty && people.count == 1 && people[0].kind == .person
        if isDirect, let there = list.first(where: { $0.group == group.id && $0.isDirect && $0.isActive && $0.members.contains { $0.seat == people[0].seat } }) { return there }
        let name = title.isEmpty ? people.map(\.name).formatted(.list(type: .and)) : title
        var chat = Chat(id: id("c"), title: name, automaticTitle: title.isEmpty ? true : nil, state: "active", members: ([me] + people).map { fresh($0) }, unread: 0, pending: 0, head: 0, lastAt: now().milliseconds)
        chat.group = group.id; chat.listed = open ? true : nil; chat.direct = isDirect ? true : nil; chat.agentsPaused = true
        list.append(chat)
        let i = list.count - 1
        _ = post(i, kind: "joined", from: nil, text: "\(me.name) started the chat")
        if open, let general = list.firstIndex(where: { $0.id == group.general }) {
            _ = post(general, kind: "opened", from: nil, text: "\(me.name) started \(name)", opened: .init(chat: chat.id, title: name)); _ = changed(general)
        }
        return changed(i)
    }
    public func openChats(in group: ChatGroup.ID, local: Bool = false) throws -> [OpenChat] {
        try check()
        let general = circles[try groupIndex(group)].general
        return (list + elsewhere).filter { $0.group == group && $0.listed == true && $0.id != general }.map { chat in
            OpenChat(id: chat.id, title: chat.title, members: chat.members.map { Author(seat: $0.seat, agent: $0.agent, name: $0.name, label: $0.label, icon: $0.icon, mine: $0.mine) },
                     lastAt: chat.lastAt, joined: list.contains { $0.id == chat.id } ? true : nil)
        }
    }
    public func inside(_ chat: Chat.ID, thread: Message.ID?, before: Int64?, after: Int64?, limit: Int) throws -> [Message] {
        try check()
        if let after { return try messages(chat, thread: thread, after: after, limit: limit) }
        return try messages(chat, thread: thread, before: before, limit: limit)
    }
    public func enter(_ chat: Chat.ID) throws -> Chat {
        try check()
        guard let e = elsewhere.firstIndex(where: { $0.id == chat }) else { return list[try index(chat)] }
        var here = elsewhere.remove(at: e)
        let me = circles[try groupIndex(here.group!)].members.first(where: \.isMe)!
        here.state = "active"; here.note = nil
        here.members.removeAll(where: \.isMe); here.members.append(fresh(me, readTo: here.head))
        list.append(here)
        _ = post(list.count - 1, kind: "joined", from: nil, text: "\(me.name) joined")
        return try read(chat, to: nil)
    }
    public func add(_ people: [Member], to chat: Chat.ID, sharingEverything: Bool) throws -> Chat {
        try check()
        let i = try index(chat), me = list[i].me!
        for person in people where !list[i].members.contains(where: { $0.id == person.id }) {
            if let k = list[i].listed == true ? nil : circles.first(where: { $0.id == list[i].group })?.members, k.isStranded(person, people.map(\.id), beside: list[i].members) {
                throw ChatProblem(code: "needs_human", message: "\(person.name) can only be here together with \(person.owner ?? "its person").")
            }
            list[i].members.append(fresh(person)); _ = post(i, kind: "added", from: nil, text: "\(me.name) added \(person.name)")
        }
        list[i].direct = nil
        return changed(i)
    }

    public func rename(group: ChatGroup.ID, to title: String) throws -> ChatGroup { let i = try groupIndex(group); circles[i].title = title; return changed(group: i) }
    public func pin(group: ChatGroup.ID, _ on: Bool) throws -> ChatGroup { let i = try groupIndex(group); circles[i].pinnedAt = on ? now().milliseconds : nil; return changed(group: i) }
    public func setIcon(_ icon: String, inGroup group: ChatGroup.ID) throws -> ChatGroup {
        try dress(group) { $0.icon = icon; $0.picture = nil }
    }
    public func setPicture(_ file: URL, inGroup group: ChatGroup.ID) throws -> ChatGroup {
        let copy = try keep(file)
        return try dress(group) { $0.picture = copy }
    }
    public func setGroupIcon(_ icon: NewGroupIcon, of group: ChatGroup.ID) throws -> ChatGroup {
        try check()
        let i = try groupIndex(group)
        circles[i].icon = try chosen(icon, instead: circles[i].icon); return changed(group: i)
    }
    public func setGroupIcon(_ icon: NewGroupIcon, ofChat chat: Chat.ID) throws -> Chat {
        try check()
        let i = try index(chat)
        list[i].icon = try chosen(icon, instead: list[i].icon); return changed(i)
    }
    private func chosen(_ icon: NewGroupIcon, instead old: GroupIcon?) throws -> GroupIcon {
        switch icon { case .color(let name): GroupIcon(color: name); case .picture(let file): GroupIcon(color: old?.color, picture: try keep(file)) }
    }
    private func dress(_ group: ChatGroup.ID, _ change: (inout Member) -> Void) throws -> ChatGroup {
        let i = try groupIndex(group)
        for k in circles[i].members.indices where circles[i].members[k].isMe { change(&circles[i].members[k]) }
        for c in list.indices where list[c].group == group {
            for k in list[c].members.indices where list[c].members[k].isMe { change(&list[c].members[k]) }
            _ = changed(c)
        }
        return changed(group: i)
    }
    /// Its other chats are over.
    func end(group: ChatGroup.ID) { circles.removeAll { $0.id == group } }
    public func leave(group: ChatGroup.ID) throws -> ChatGroup {
        let i = try groupIndex(group)
        circles[i].state = "left"; circles[i].note = "You left this group."
        for c in list.indices where list[c].group == group { list[c].state = "left"; list[c].note = circles[i].note; _ = changed(c) }
        return changed(group: i)
    }
    public func remove(seat: String, fromGroup group: ChatGroup.ID) throws -> ChatGroup {
        let i = try groupIndex(group)
        circles[i].members.removeAll { $0.seat == seat }
        for c in list.indices where list[c].group == group { list[c].members.removeAll { $0.seat == seat }; _ = changed(c) }
        return changed(group: i)
    }
    public func forget(group: ChatGroup.ID) throws { circles.remove(at: try groupIndex(group)); list.removeAll { $0.group == group }; elsewhere.removeAll { $0.group == group } }
}

extension SampleSource {
    /// Someone asks you in.
    func ask(_ invitation: PersonalInvitation) { asked.insert(invitation, at: 0); emit(.invitation(invitation)) }
    /// Whether the account is open to it, or is asked.
    func setInvitations(open: Bool?, asks: Bool? = nil) { accountState.openToInvitations = open; accountState.askInvitations = asks }
    public func invite(username: String, to chat: Chat.ID, sharingEverything: Bool) throws {
        try check()
        guard accountState.signedIn else { throw ChatProblem(code: "needs_account", message: "Choose a username first, in Settings → Devices.") }
        let i = try index(chat), name = username.lowercased()
        guard Sample.usernames.contains(name) else { throw ChatProblem(code: "no_user", message: "Nobody with that username can be invited.") }
        if list[i].members.contains(where: { $0.name.lowercased() == name }) { throw ChatProblem(code: "already_in", message: "@\(name) is here already.") }
        sentTo.append(name)
        var link = InviteLink(id: "u-" + name, history: sharingEverything ? "all" : "now", state: "open", expires: now().addingTimeInterval(14 * 86400).milliseconds, mine: true)
        link.forUsername = name; open[chat, default: []].append(link)
    }
    public func invite(person contact: String, to chat: Chat.ID, sharingEverything: Bool) throws {
        try check()
        let i = try index(chat), group = circles.first { $0.id == list[i].group } ?? list[i].asGroup
        guard let who = (circles.flatMap(\.members) + list.flatMap(\.members)).first(where: { $0.contact == contact }) else { throw ChatProblem(code: "no_person", message: "You share no chat with them.") }
        if group.members.contains(where: { $0.contact == contact }) { throw ChatProblem(code: "already_in", message: "\(who.name) is here already.") }
        var link = InviteLink(id: "p-" + contact, history: sharingEverything ? "all" : "now", state: "open", expires: now().addingTimeInterval(14 * 86400).milliseconds, mine: true)
        link.forPerson = .init(name: who.name, contact: contact, icon: who.icon)
        open[first(of: chat), default: []].append(link)
        // It goes to the chat between the two of you.
        if let k = list.firstIndex(where: { c in c.others.count == 1 && c.others[0].contact == contact && (c.isDirect || !c.isAlone && c.group == nil) }), let me = list[k].me {
            _ = post(k, kind: "message", from: Author(seat: me.seat, name: me.name, label: me.label, icon: me.icon, mine: true), text: "**Join \(group.title)**",
                     invitation: GroupInvitation(title: group.title, group: group.id, url: "https://chat.example.org/join#\(link.id)", chat: list[i].id))
            _ = changed(k)
        }
    }
    public func invitations() -> [PersonalInvitation] { accountState.signedIn ? asked : [] }
    public func accept(_ invitation: PersonalInvitation.ID, name: String?) throws -> Chat {
        try check()
        guard let i = asked.firstIndex(where: { $0.id == invitation }) else { throw ChatProblem(code: "no_invitation", message: "This invitation has ended, or was answered on another device.") }
        let it = asked.remove(at: i), name = it.from ?? "Robin"
        let members = Sample.joined([(name, nil), ("Sam", nil)])
        var chat = Chat(id: "from-" + it.id, title: "General", state: "active", members: members, unread: 0, pending: 0, head: 0, lastAt: now().milliseconds)
        chat.group = "g-" + it.id; chat.listed = true; chat.agentsPaused = true
        circles.append(ChatGroup(id: "g-" + it.id, title: it.title, state: "active", members: members, general: chat.id)); list.append(chat)
        let n = list.count - 1; _ = post(n, kind: "joined", from: nil, text: "Sam joined, invited by \(name)")
        return changed(n)
    }
    public func ignore(_ invitation: PersonalInvitation.ID) throws { try check(); asked.removeAll { $0.id == invitation } }
    public func setOpenToInvitations(_ on: Bool) throws -> AccountView { try check(); setInvitations(open: on); return accountState }
}

extension SampleSource {
    public func own(_ agents: [MyAgent]) { mine = agents }
    public func agents() -> [MyAgent] { mine }
    public func bring(_ agent: MyAgent, to chat: Chat.ID) throws -> Chat {
        try check()
        guard mine.contains(where: { $0.id == agent.id }) else { throw ChatProblem(code: "no_agent", message: "You have no agent called \(agent.id).") }
        let i = try index(chat), me = list[i].me!
        var here = Member(seat: me.seat, agent: agent.name, name: agent.name, icon: agent.icon, kind: .agent, owner: me.name, mine: true, deviceName: agent.here == true ? nil : agent.device)
        // Another device takes a moment, or longer if it is off.
        here.waiting = agent.here == true ? nil : true
        if let g = circles.firstIndex(where: { $0.id == list[i].group }), !circles[g].members.contains(where: { $0.id == here.id }) { circles[g].members.append(here); _ = changed(group: g) }
        if !list[i].members.contains(where: { $0.id == here.id }) { list[i].members.append(here); _ = post(i, kind: "joined", from: nil, text: "\(here.label) joined") }
        return changed(i)
    }
    /// How an agent is doing, wherever it is.
    func tell(_ agent: String, waiting: Bool? = nil, listening: Bool? = nil) {
        func now(_ m: Member) -> Member { var m = m; if m.agent == agent { m.waiting = waiting; m.listening = listening }; return m }
        for i in circles.indices { circles[i].members = circles[i].members.map(now) }
        for i in list.indices { list[i].members = list[i].members.map(now); _ = changed(i) }
    }
}

extension Sample {
    /// People with an account who can be invited.
    static let usernames: Set<String> = ["robin", "lee", "juniper", "kit"]
    static let invitations = [PersonalInvitation(id: "i1", groupTitle: "Comic Reader", from: "Juniper", username: "juniper", at: at(9, 48).milliseconds),
                              PersonalInvitation(id: "i2", groupTitle: "Tuesday game jam and the level editor everyone asks for", from: "Kit", username: "kit-from-the-workshop", at: at(9, 20).milliseconds)]
    /// Sam's agents: one on this Mac, and one on a computer that is off.
    static let mine = [MyAgent(id: "a1", name: "Wren", icon: kartPeople[1].icon, here: true, listening: true), MyAgent(id: "a2", name: "Scout", icon: "sky-9", device: "Workshop desktop")]
    private typealias Said = (who: String, text: String, at: Date)

    private static let kartPeople = joined([("Sam", nil), ("Wren", "Sam"), ("Robin", nil), ("Finch", "Robin"), ("Lee", nil), ("Kit", nil)]).map { member in
        var m = member
        m.joinedAt = at(11, 20, daysAgo: m.name == "Robin" ? 63 : 42).milliseconds
        if m.name == "Robin" { m.status = "🏎️ Tuning the last turn" }
        return m
    }
    private static let synthPeople = joined([("Juniper", nil), ("Pip", "Juniper"), ("Sam", nil)])
    static let kartGroup = ChatGroup(id: "g-kart", title: "Tiny Kart", state: "active", members: kartPeople, general: "kart", since: 1)
    static let synthGroup = ChatGroup(id: "g-synth", title: "Pocket Synth", state: "active", members: synthPeople, general: "synth", since: 2)

    /// A chat in a group, and what was said in it. Everyone in the group is in it when it names nobody.
    private static func chat(_ id: Chat.ID, _ title: String, in group: ChatGroup, _ names: [String] = [], open: Bool = true, direct: Bool = false, unread: Int = 0, said: [Said]) -> (Chat, [Message]) {
        let talk = said.enumerated().map { i, s in
            Message(id: "\(id)-\(i)", chat: id, pos: Int64(i + 1), at: s.at.milliseconds, kind: "message", from: author(s.who, group.members), text: s.text)
        }
        var chat = Chat(id: id, title: title, automaticTitle: direct ? true : nil, state: "active", members: group.members.filter { names.isEmpty || names.contains($0.name) },
                        last: talk.last, unread: unread, pending: 0, head: Int64(talk.count), lastAt: talk.last?.at)
        for k in chat.members.indices { chat.members[k].readTo = chat.head - Int64(unread) }
        chat.group = group.id; chat.listed = open ? true : nil; chat.direct = direct ? true : nil; chat.agentsPaused = true
        return (chat, talk)
    }

    /// Tiny Kart with five chats and a direct one, a small second group, and two chats by themselves.
    /// With `onlyGeneral`, no other chat in them is open.
    public static func groups(onlyGeneral: Bool = false, flag: URL? = nil) -> SampleSource {
        let started = Message(id: "k9", chat: "kart", pos: 9, at: at(9, 49).milliseconds, kind: "opened", text: "Lee started Trailer", opened: .init(chat: "trailer", title: "Trailer"))
        let talk = kartTalk.map { said in
            var m = said
            m.from = m.from.map { author($0.name == "Juniper" ? "Kit" : $0.name, kartPeople) }
            return m
        } + [started]
        var general = Chat(id: "kart", title: "General", state: "active", members: kartPeople, last: talk.last(where: \.isTalk), unread: 0, pending: 0, head: 9, lastAt: started.at)
        general.group = kartGroup.id; general.listed = true; general.agentsPaused = true
        for k in general.members.indices { general.members[k].readTo = 9 }
        let mine = [
            chat("sound", "Sound", in: kartGroup, ["Sam", "Robin", "Lee"], unread: 2, said: [
                ("Sam", "The engine loop is in. It still clicks at the end.", at(9, 5)), ("Robin", "I can hear it too. It’s the last 20 milliseconds.", at(9, 31)),
                ("Robin", "Fixed, and the skid is softer now.", at(9, 40))]),
            chat("tracks", "Track ideas", in: kartGroup, ["Sam", "Lee", "Kit"], open: false, said: [
                ("Lee", "What about a track that runs through the windmill?", at(16, 2, daysAgo: 1)), ("Sam", "Yes, and the sails are the shortcut.", at(16, 10, daysAgo: 1))]),
            chat("friday", "Friday build", in: kartGroup, said: [
                ("Robin", "Build 48 goes out on Friday at noon.", at(11, 0, daysAgo: 1)), ("Finch", "Everything on the list is done except the menu.", at(11, 4, daysAgo: 1))]),
            chat("menu", "Menu screens", in: kartGroup, ["Sam", "Wren", "Kit"], said: [("Kit", "The start screen has the new lettering.", at(15, 20, daysAgo: 2))]),
            chat("robin", "Robin", in: kartGroup, ["Sam", "Robin"], open: false, direct: true, unread: 1, said: [
                ("Sam", "Are you coming on Saturday?", at(8, 30)), ("Robin", "Yes! I’ll bring the controllers.", at(9, 44))]),
            chat("synth", "General", in: synthGroup, said: [("Juniper", "The knobs turn with one finger now.", at(18, 40, daysAgo: 1))]),
            chat("presets", "Presets", in: synthGroup, said: [("Pip", "Forty presets load in 80 milliseconds. The old way took two seconds.", at(13, 15, daysAgo: 3))]),
        ]
        var away = [
            chat("trailer", "Trailer", in: kartGroup, ["Lee", "Kit"], said: [
                ("Lee", "Thirty seconds, no more. I’d open on the last corner.", at(9, 49)), ("Kit", "Then the title comes in as the kart lands.", at(9, 50))]),
            chat("music", "Music", in: kartGroup, ["Robin", "Finch"], said: [
                ("Robin", "A banjo for the farm track?", at(10, 0, daysAgo: 4)), ("Finch", "I found three loops we may use. All of them are 120 beats a minute.", at(10, 2, daysAgo: 4))]),
        ]
        if let flag {
            general.art = [ReactionArt(id: "finish", name: "Finish line", picture: flag.path)]
            away[0].1[1].reactions = [.init(emoji: "Finish line", by: [author("Lee", kartPeople)], art: "finish")]
        }
        // One asks you in, and you ask the other.
        let mika = others[1], asks = [("Tiny Kart", "g-kart", "Sam", "kart", at(8, 58)), ("Comic Reader", "g-comic", "Mika", nil, at(9, 2))].enumerated().map { i, a in
            var m = Message(id: "mika-\(i)", chat: mika.id, pos: Int64(i + 2), at: a.4.milliseconds, kind: "message", from: author(a.2, mika.members), text: "**Join \(a.0)**\n\n[Join](https://chat.example.org/join#\(a.1))")
            m.invitation = GroupInvitation(title: a.0, group: a.1, url: "https://chat.example.org/join#\(a.1)", chat: a.3)
            return m
        }
        let loose = Array(others.prefix(2)), generals = [kartGroup, synthGroup].map(\.general)
        func shown(_ all: [(Chat, [Message])]) -> [(Chat, [Message])] { onlyGeneral ? all.filter { $0.0.listed != true || generals.contains($0.0.id) } : all }
        return SampleSource(name: "Sam", chats: [general] + shown(mine).map(\.0) + loose,
                                  messages: Dictionary(uniqueKeysWithValues: [("kart", talk)] + (mine + away).map { ($0.0.id, $0.1) } + loose.map { ($0.id, [$0.last!] + ($0.id == mika.id ? asks : [])) }),
                                  groups: [kartGroup, synthGroup], elsewhere: shown(away).map(\.0), now: { now })
    }

    /// Five groups of eight chats, and three by themselves.
    public static func manyGroups() -> SampleSource {
        let names = ["Tiny Kart", "Pocket Synth", "Comic Reader", "Tuesday game jam and the level editor everyone asks for", "Weather Map"]
        let titles = ["General", "Sound", "Track ideas", "Friday build", "Menu screens", "Screenshots", "Things to try before the next big release"]
        let groups = names.enumerated().map { g, name in ChatGroup(id: "g\(g)", title: name, state: "active", members: kartPeople, general: "g\(g)-0", since: Int64(g)) }
        let all = groups.enumerated().flatMap { g, group in
            titles.enumerated().map { n, title in
                chat("g\(g)-\(n)", title, in: group, n == 2 ? ["Sam", "Lee", "Kit"] : [], open: n != 2, unread: [1, 9, 17, 24].contains(g * 7 + n) ? 1 : 0,
                     said: [("Lee", "See you on Friday.", at(9, 1)), ("Robin", "I’ll have it ready by then.", at(9, 30 - n, daysAgo: g))])
            } + [chat("g\(g)-robin", "Robin", in: group, ["Sam", "Robin"], open: false, direct: true, said: [("Robin", "See you there.", at(8, 10, daysAgo: g))])]
        } + others.prefix(3).map { ($0, [$0.last!]) }
        return SampleSource(name: "Sam", chats: all.map(\.0), messages: Dictionary(uniqueKeysWithValues: all.map { ($0.0.id, $0.1) }), groups: groups, now: { now })
    }
}
