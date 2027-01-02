import Foundation

/// One line of the list, from top to bottom.
enum ChatLine: Identifiable, Equatable {
    /// A chat you pinned, or one a search found, with the group it is in.
    case chat(Chat, of: ChatGroup?)
    /// A group. With `only`, that chat is all there is to it, and has no line of its own.
    case group(ChatGroup, only: Chat?)
    /// A chat under its group.
    case inGroup(Chat, ChatGroup)
    /// How many chats a folded group hides, and how many more there are to join.
    case folded(ChatGroup, Int), joinable(ChatGroup, Int)
    /// The heading over the people you write to, and the chat with one. The group is there where two have the same name.
    case people, person(Chat, of: ChatGroup?)

    var id: String {
        switch self {
        case .group(let group, _): "group/" + group.id
        case .folded(let group, _): "folded/" + group.id
        case .joinable(let group, _): "joinable/" + group.id
        case .people: "people"
        case .chat(let chat, _), .inGroup(let chat, _), .person(let chat, _): chat.id
        }
    }
    /// What it opens, where that is a chat.
    var chat: Chat? {
        switch self {
        case .chat(let chat, _), .inGroup(let chat, _), .person(let chat, _): chat
        case .group(_, let only): only
        case .folded, .joinable, .people: nil
        }
    }
    /// Shows when only the icons do. The other chats of a group are in what its tile opens.
    var isTile: Bool { switch self { case .chat, .group, .person: true; default: false } }
}

extension Chat {
    /// People see one kind of group, with one chat or many. So a chat by itself is one too, once it has a name or three people.
    var isAlone: Bool { group == nil && !isOpen && (automaticTitle != true || members.count { $0.kind == .person } > 2) }
    var asGroup: ChatGroup {
        ChatGroup(id: ChatGroup.of(id), title: title, state: state, note: note, members: members, general: id, pinnedAt: pinnedAt, changed: changed, automaticTitle: automaticTitle, since: since, icon: icon, alone: true)
    }
}
extension ChatGroup {
    /// How the command knows the group that begins with this chat, also before it has another.
    static func of(_ first: Chat.ID) -> ChatGroup.ID { "g" + first }
}

extension ChatStore {
    /// Every group there is: those with chats of their own, and the chats by themselves.
    var allGroups: [ChatGroup] { groups + chats.filter(\.isAlone).map(\.asGroup) }
    func group(_ id: ChatGroup.ID?) -> ChatGroup? { id.flatMap { id in groups.first { $0.id == id } ?? chats.first { $0.isAlone && ChatGroup.of($0.id) == id }?.asGroup } }
    func group(of chat: Chat) -> ChatGroup? { chat.group == nil && chat.isAlone ? chat.asGroup : group(chat.group) }
    /// To stand beside the name of the chat. One that is all of its group has the same name.
    func groupTitle(beside chat: Chat) -> String? { group(of: chat).flatMap { $0.isAlone ? nil : $0.title } }
    /// A preview borrows the group's current reactions, even if the group
    /// changed while the chat was open. It keeps its own membership.
    func chat(_ id: Chat.ID?) -> Chat? {
        guard let id else { return nil }
        if let chat = chats.first(where: { $0.id == id }) { return chat }
        guard var preview = looking, preview.id == id else { return nil }
        if let first = group(preview.group)?.general {
            preview.art = chats.first { $0.id == first }?.art
        }
        return preview
    }

    /// Pinned chats, then each group with its chats, then the people you write to. All of it keeps its place, whatever is said where.
    var lines: [ChatLine] {
        if isSearching, !keep.sidebarCollapsed { return visibleChats.map { .chat($0, of: group(of: $0)) } }
        let pinned = chats.filter { $0.isPinned && !$0.isAlone }.map { ChatLine.chat($0, of: group(of: $0)) }
        let grouped = orderedGroups.flatMap { group -> [ChatLine] in
            if let only = only(in: group) { return [.group(group, only: only)] }
            let rooms = rooms(in: group).filter { !$0.isPinned }, folded = keep.folded.contains(group.id)
            let shown = folded ? rooms.filter { $0.isUnread || $0.asks != nil || $0.id == selection } : rooms, hidden = rooms.count - shown.count
            let more = folded ? 0 : joinable(in: group)
            return [.group(group, only: nil)] + shown.map { .inGroup($0, group) } + (hidden > 0 ? [.folded(group, hidden)] : []) + (more > 0 ? [.joinable(group, more)] : [])
        }
        // One whose group hasn't come yet is here until it has.
        let people = chats.filter { !$0.isPinned && ($0.isDirect || group(of: $0) == nil) }.sorted(by: Self.byName)
        return pinned + grouped + (people.isEmpty ? [] : [.people]) + people.map { chat in
            .person(chat, of: people.contains { $0.id != chat.id && $0.title.localizedStandardCompare(chat.title) == .orderedSame } ? group(of: chat) : nil)
        }
    }
    private static func byName(_ a: Chat, _ b: Chat) -> Bool {
        let order = a.title.localizedStandardCompare(b.title)
        return order == .orderedSame ? a.id < b.id : order == .orderedAscending
    }
    /// Pinned groups, then the others in the order you came to be in them.
    var orderedGroups: [ChatGroup] {
        allGroups.sorted { a, b in
            if a.isPinned != b.isPinned { return a.isPinned }
            return (a.pinnedAt ?? 0, a.since ?? 0, a.id) < (b.pinnedAt ?? 0, b.since ?? 0, b.id)
        }
    }
    /// General, then those with a name, then direct chats, each by name. One you look inside is among them for as long as you do.
    func chats(in group: ChatGroup) -> [Chat] {
        if group.isAlone { return chats.filter { $0.id == group.general } }
        func rank(_ chat: Chat) -> Int { chat.id == group.general ? 0 : chat.isDirect ? 2 : 1 }
        return (chats + (looking.map { [$0] } ?? [])).filter { $0.group == group.id }.sorted { rank($0) != rank($1) ? rank($0) < rank($1) : Self.byName($0, $1) }
    }
    /// The same without direct chats, which are among the people.
    func rooms(in group: ChatGroup) -> [Chat] { chats(in: group).filter { !$0.isDirect } }
    /// The one chat of a group that has no other, as far as you can see. The group is that chat then.
    func only(in group: ChatGroup) -> Chat? {
        let rooms = rooms(in: group)
        return rooms.count == 1 && (group.joinable ?? 0) == 0 ? rooms[0] : nil
    }
    /// How many chats there are to find besides those in the list. The one you look inside has a line already.
    func joinable(in group: ChatGroup) -> Int { group.isActive ? max(0, (group.joinable ?? 0) - rooms(in: group).count(where: \.isOpen)) : 0 }
    func toggle(_ group: ChatGroup) { if keep.folded.remove(group.id) == nil { keep.folded.insert(group.id) } }

    /// The groups and the chats as they are now, in one step, so that a chat never shows without its heading.
    func refreshGroups() async {
        // What comes in meanwhile is newer than the answer.
        var before: Int, fresh: [ChatGroup], list: [Chat]
        repeat {
            before = edits
            guard let heads = try? await source.groups(), let all = try? await source.chats() else { return }
            fresh = heads; list = all
        } while edits != before
        take(fresh, list)
    }
    func update(_ group: ChatGroup) {
        // Its other chats are over, and the first one is by itself again.
        if group.state == "gone" {
            groups.removeAll { $0.id == group.id }; keep.folded.remove(group.id)
            if groupPage == group.id { groupPage = nil }
            return leaveOff(in: group)
        }
        defer { if let now = self.group(group.id), !now.isActive { leaveOff(in: now) } }
        guard let i = groups.firstIndex(where: { $0.id == group.id }) else { groups.append(group); return }
        // An answer and an event can pass each other.
        if let was = groups[i].changed, let now = group.changed, now < was { return }
        groups[i] = group
    }

    /// Out of it, there is nothing to look inside, find or start. Its first chat says why.
    func leaveOff(in group: ChatGroup) {
        if startingIn == group.id { startingIn = nil }; if browsingIn == group.id { browsingIn = nil }; if adding?.place == group.id { adding = nil }
        if looking?.group == group.id, let first = group.general { selection = first }
    }

    // MARK: Something new

    /// A new chat in the group you're in, or were in last. Someone without one starts a group.
    public func beginStarting() { if let group = usualGroup { beginStarting(in: group.id) } else { beginGroup() } }
    func beginStarting(in group: ChatGroup.ID) { cover { startingIn = group } }
    /// The first screen of all is for that already.
    public func beginGroup() { guard !isNew else { return }; cover { starting = true }; Task { await refreshAgents() } }
    /// Adding people and agents to a group, or to one of its chats.
    func add(to place: String, agents: Bool = false) {
        // Where one sheet lies on another already, as with a group's page on an iPhone, it stays under this.
        if restsOnList, showsInfo || groupPage != nil { problem = nil; adding = Adding(place: place, agents: agents) } else { cover { adding = Adding(place: place, agents: agents) } }
        Task { await refreshAgents() }
    }
    /// Everyone in a group is in some of its chats. To add someone there is to add them to the group.
    func add(to chat: Chat, agents: Bool = false) { add(to: isWhole(chat) ? group(of: chat)?.id ?? chat.id : chat.id, agents: agents) }
    private func cover(_ open: () -> Void) {
        problem = nil
        // An iPhone shows one sheet at a time.
        if restsOnList { showsInfo = false }
        move(open)
    }
    var usualGroup: ChatGroup? { [selected.flatMap(group(of:))?.id, keep.lastGroup].lazy.compactMap { self.group($0) }.first(where: \.isActive) ?? orderedGroups.first(where: \.isActive) }

    /// Why you can't write here any more. Everyone in the group is in its first chat, so that ends with the group.
    func ending(of chat: Chat) -> String { (group(of: chat).flatMap { $0.isActive ? nil : $0.note } ?? chat.note) ?? "You’re no longer in this chat." }
    /// The first chat of a group you're in. You leave the group, not this.
    func isGeneral(_ chat: Chat) -> Bool { group(of: chat).map { $0.isActive && $0.general == chat.id } ?? false }
    /// Anyone in the group can find it and join.
    func isListed(_ chat: Chat) -> Bool { chat.listed == true || isGeneral(chat) }
    /// Everyone to pick from for a chat in this group.
    func others(in group: ChatGroup.ID) -> [Member] { self.group(group)?.others ?? [] }
    func startChat(in id: ChatGroup.ID) async {
        guard let new = keep.newChats[id], let group = group(id), new.isReady, !isStarting, group.automaticTitle != true || !new.group.trimmed.isEmpty else { return }
        isStarting = true; problem = nil
        defer { isStarting = false }
        do {
            let chat = try await source.start(new.title.trimmed, in: id, groupTitle: group.automaticTitle == true ? new.group.trimmed : "",
                                              with: new.isPicked ? new.people.compactMap { id in group.members.first { $0.id == id } } : [], open: !new.isPicked)
            keep.newChats[id] = nil
            // The chat it began with is under its group from now on, together with this one.
            await refreshGroups()
            enter(chat)
        } catch { problem = ChatProblem.of(error).message }
    }
    /// Starts a group and asks everyone in. It is there also when someone couldn't be asked, and then its page says why.
    func startGroup() async {
        let new = keep.newGroup, title = new.title.trimmed
        guard !title.isEmpty, !isStarting else { return }
        isStarting = true; problem = nil
        defer { isStarting = false }
        do {
            let chat = try await source.start(title, name: profile.name.isEmpty ? keep.name : profile.name, icon: usualIcon())
            update(chat)
            // Someone may have gone since they were picked.
            let known = Set(known.map(\.id))
            let came = await bring(Coming(people: new.people.filter(known.contains), agents: agents.filter { new.agents.contains($0.id) }, username: isSignedIn ? new.username : ""), to: chat.id, sharingEverything: false)
            keep.newGroup = NewGroup()
            enter(self.chat(chat.id) ?? chat)
            if let why = came.problem { showInfo(ofGroup: ChatGroup.of(chat.id)); problem = why }
        } catch { problem = ChatProblem.of(error).message }
    }

    // MARK: People

    /// Everyone you share a chat with, by name. Each is there once, as in the newest chat with them.
    var known: [Known] {
        let rooms = (groups.map(\.room) + chats.filter { $0.group == nil }).filter(\.isActive).sorted { ($0.since ?? 0) < ($1.since ?? 0) }
        let own = Set(rooms.compactMap(\.me?.contact))
        var out: [String: Known] = [:]
        for room in rooms { for m in room.members where m.kind == .person && !m.isMe { if let id = m.contact, !own.contains(id) { out[id] = Known(member: m, room: room) } } }
        return out.values.sorted { let order = $0.member.name.localizedStandardCompare($1.member.name); return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending }
    }
    /// Whom to add: members of the group, people from elsewhere by their contact, your own agents, and someone by username.
    struct Coming { var members: [Member] = [], people: [String] = [], agents: [MyAgent] = [], username = "" }
    /// Who came or was asked, whether anyone was asked, and why someone else wasn't.
    struct Came { var done: Set<String> = [], asked = false, problem: String? }
    /// Members of the group are in at once. Anyone else is asked, and comes when they like.
    func bring(_ coming: Coming, to chat: Chat.ID, sharingEverything: Bool) async -> Came {
        var came = Came()
        if !coming.members.isEmpty { if await add(coming.members, sharingEverything: sharingEverything, to: chat) { came.done.formUnion(coming.members.map(\.id)) } else { came.problem = problem } }
        for agent in coming.agents { if await bring(agent, to: chat) { came.done.insert(agent.id) } else { came.problem = came.problem ?? problem } }
        for person in coming.people {
            do { try await source.invite(person: person, to: chat, sharingEverything: sharingEverything); came.done.insert(person); came.asked = true } catch { came.problem = came.problem ?? ChatProblem.of(error).message }
        }
        let username = Self.username(coming.username)
        if !username.isEmpty {
            do { try await source.invite(username: username, to: chat, sharingEverything: sharingEverything); came.done.insert(username); came.asked = true } catch { came.problem = came.problem ?? ChatProblem.of(error).message }
        }
        if !coming.agents.isEmpty { await refreshGroups() }
        problem = nil
        if came.asked { refreshLinks(for: self.chat(chat).flatMap(group(of:))?.id ?? chat) }
        return came
    }
    /// Opens the chat with one person, wherever it is, or starts it here.
    func message(_ member: Member, in group: ChatGroup.ID) async {
        if let there = chats.first(where: { c in c.isActive && c.others.count == 1 && (c.isDirect || c.group == nil && !c.isAlone) && c.others[0].kind == .person && c.others[0].contact == member.contact && member.contact != nil }) { return show(there.id) }
        problem = nil
        do {
            let chat = try await source.start("", in: group, groupTitle: "", with: [member], open: false)
            await refreshGroups()
            enter(chat)
        } catch { problem = ChatProblem.of(error).message }
    }
    /// A group's own chat has the invitations of the group.
    private func linksPlace(_ chat: Chat) -> String { isWhole(chat) ? group(of: chat)?.id ?? chat.id : chat.id }
    func refreshInvited(to chat: Chat) { refreshLinks(for: linksPlace(chat)) }
    /// Those who were asked in and haven't come yet.
    func invited(to chat: Chat) -> [String] { (links[linksPlace(chat)] ?? []).compactMap(\.sentTo).reduce(into: []) { if !$0.contains($1) { $0.append($1) } } }
    /// Something to share with someone new. The messages themselves are here only once you have been there.
    func hasTalk(in id: Chat.ID) -> Bool { chat(id)?.last != nil }
    /// Those of its group who aren't in this chat yet, people first.
    func missing(from chat: Chat) -> [Member] { (group(of: chat)?.others ?? []).filter { m in !chat.members.contains { $0.id == m.id } } }
    /// Puts people and agents of the group in a chat, which is the open one unless you say.
    func add(_ people: [Member], sharingEverything: Bool, to id: Chat.ID? = nil) async -> Bool {
        guard let chat = chat(id ?? selection), chat.isActive, !people.isEmpty else { return false }
        problem = nil
        do { update(try await source.add(people, to: chat.id, sharingEverything: sharingEverything)); return true } catch { problem = ChatProblem.of(error).message; return false }
    }

    // MARK: Open chats

    func browse(_ group: ChatGroup.ID) { cover { browsingIn = group } }
    func refreshOpenChats(_ group: ChatGroup.ID) async {
        guard let now = self.group(group), now.isActive, !now.isAlone else { return }
        do { openChats[group] = try await source.openChats(in: group, local: false) } catch { if browsingIn == group || groupPage == group || showsGroup { problem = ChatProblem.of(error).message } }
    }
    /// All chats of a group that you can open or join, General first.
    func listed(in group: ChatGroup) -> [GroupRoom] {
        let mine = rooms(in: group).filter { !$0.isOpen && ($0.isActive || !group.isActive) }, others = (openChats[group.id] ?? []).filter { open in !mine.contains { $0.id == open.id } }
        return mine.map { GroupRoom(id: $0.id, title: group.isAlone ? "General" : $0.title, isListed: isListed($0), who: isGeneral($0) ? "Everyone" : group.names(of: $0.members.map { ($0.id, $0.name, $0.isMe) })) }
            + others.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
                .map { GroupRoom(id: $0.id, title: $0.title, isListed: true, who: group.names(of: ($0.members ?? []).map { ($0.id, $0.name, $0.isMe) }), open: $0) }
    }
    /// Goes to one you're in, and looks inside another.
    func visit(_ open: OpenChat, in group: ChatGroup) {
        if chats.contains(where: { $0.id == open.id && $0.isActive }) { return show(open.id) }
        look(inside: open.chat(in: group))
    }
    /// From the line that says someone started it.
    func visit(_ opened: Message.Opened, from chat: Chat.ID) {
        let group = self.chat(chat).flatMap(group(of:))
        if let mine = chats.first(where: { $0.id == opened.chat }), mine.isActive || group?.isActive != true { return show(opened.chat) }
        guard let group else { return }
        look(inside: OpenChat(id: opened.chat, title: opened.title).chat(in: group))
        // Who is in it, and what it is called now.
        Task {
            await refreshOpenChats(group.id)
            guard looking?.id == opened.chat, let now = openChats[group.id]?.first(where: { $0.id == opened.chat }) else { return }
            looking = now.chat(in: group)
        }
    }
    private func look(inside chat: Chat) {
        guard chats.contains(where: { $0.id == chat.id }) else { looking = chat; return show(chat.id) }
        Task { if await lookAgain(at: chat) { looking = chat; show(chat.id) } }
    }
    /// Joins one from the group's page, and goes there.
    func join(_ open: OpenChat) async -> Bool {
        problem = nil
        do {
            let chat = try await source.enter(open.id)
            if looking?.id == open.id { looking = nil }
            update(chat); await refreshGroups()
            show(chat.id)
            return true
        } catch { problem = whyNotInside(error); return false }
    }
    /// Joins the open chat you look inside.
    @discardableResult func joinOpen() async -> Bool {
        guard let chat = looking, chat.id == selection else { return false }
        problem = nil
        do { update(try await source.enter(chat.id)); await reload(chat.id); await refreshGroups(); return true } catch { if selection == chat.id { problem = whyNotInside(error) }; return false }
    }
    /// The line that says someone started a chat stays when everyone has left that.
    func whyNotInside(_ error: any Error) -> String {
        let problem = ChatProblem.of(error)
        return ["no_chat", "not_open"].contains(problem.code) ? "This chat has ended." : problem.message
    }

    // MARK: The group itself

    /// Its page. A Mac has it beside a chat of the group, and an iPhone over whatever is there.
    func showInfo(ofGroup id: ChatGroup.ID) {
        guard let group = group(id) else { return }
        problem = nil
        if restsOnList { return cover { groupPage = id } }
        if selected.flatMap(self.group(of:))?.id != id { guard let first = group.general.flatMap(chat) ?? chats(in: group).first else { return }; show(first.id) }
        showsInfo = true; fromChatInfo = false; showsGroup = true
    }
    /// What its page shows besides those in it.
    func refresh(group id: ChatGroup.ID) { refreshLinks(for: id); Task { await refreshOpenChats(id) } }
    func rename(group id: ChatGroup.ID, to title: String) async {
        guard let group = group(id), title != group.savedTitle, !title.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        if group.isAlone { await rename(group.general, to: title) } else { await change(id) { try await self.source.rename(group: id, to: title) } }
        if self.group(id)?.title == title { keep.nameDrafts[id] = nil }
    }
    /// A chat by itself is all there is to its group, so what happens to one happens to the other.
    private func alone(_ id: ChatGroup.ID) -> Chat.ID? { group(id).flatMap { $0.isAlone ? $0.general : nil } }
    func setPinned(group id: ChatGroup.ID, _ on: Bool) { if let chat = alone(id) { return setPinned(chat, on) }; Task { await change(id) { try await self.source.pin(group: id, on) } } }
    func setIcon(_ icon: String, inGroup id: ChatGroup.ID) async { if let chat = alone(id) { return await setIcon(icon, in: chat) }; keep.icon = icon; await change(id) { try await self.source.setIcon(icon, inGroup: id) } }
    func setPicture(_ file: URL, inGroup id: ChatGroup.ID) async {
        if let chat = alone(id) { return await setPicture(file, in: chat) }
        await change(id) { try await self.source.setPicture(file, inGroup: id) }
        try? FileManager.default.removeItem(at: file)
    }
    /// The group's own icon, for everyone in it.
    func setGroupIcon(_ icon: NewGroupIcon, of id: ChatGroup.ID) async {
        if let chat = alone(id) { await setGroupIcon(icon, ofChat: chat) } else { await change(id) { try await self.source.setGroupIcon(icon, of: id) } }
        if case .picture(let file) = icon { try? FileManager.default.removeItem(at: file) }
    }
    func remove(_ member: Member, fromGroup id: ChatGroup.ID) async {
        if let chat = alone(id) { return await remove(member, from: chat) }
        guard member.isMyAgent, let general = group(id)?.general else { return await change(id) { try await self.source.remove(seat: member.seat, fromGroup: id) } }
        // An agent of yours goes from all its chats together with the first one, and you stay.
        problem = nil
        do { update(try await source.dismiss(agent: member.agent ?? member.name, from: general)); await refreshGroups() } catch { problem = ChatProblem.of(error).message }
    }
    /// Leaves it with every chat in it.
    func leave(group id: ChatGroup.ID) async { showsInfo = false; groupPage = nil; if let chat = alone(id) { return await leave(chat) }; await change(id) { try await self.source.leave(group: id) } }
    /// Deletes a group you're no longer in, and what this device has of its chats.
    func forget(group id: ChatGroup.ID) async {
        guard let group = group(id), !group.isActive else { return }
        if let chat = alone(id) { return await forget(chat) }
        do {
            try await source.forget(group: id)
            let gone = chats(in: group).map(\.id)
            groups.removeAll { $0.id == id }; keep.newChats[id] = nil; keep.nameDrafts[id] = nil; keep.folded.remove(id)
            removeChats(gone)
        } catch { problem = ChatProblem.of(error).message }
    }
    private func change(_ id: ChatGroup.ID, _ act: () async throws -> ChatGroup) async {
        problem = nil
        do { update(try await act()); await refreshGroups() } catch { problem = ChatProblem.of(error).message }
    }
}

/// One of a group's chats on its page: yours, or one you can join.
struct GroupRoom: Identifiable, Equatable {
    let id: Chat.ID, title: String, isListed: Bool, who: String
    /// While you aren't in it.
    var open: OpenChat?
}
extension ChatGroup {
    /// Who is in one of its chats, with you first.
    func names(of here: [(id: Member.ID, name: String, isMe: Bool)]) -> String {
        if !here.isEmpty, members.allSatisfy({ m in here.contains { $0.id == m.id } }) { return "Everyone" }
        return (here.filter(\.isMe).map { _ in "You" } + here.filter { !$0.isMe }.map(\.name)).formatted(.list(type: .and))
    }
}
