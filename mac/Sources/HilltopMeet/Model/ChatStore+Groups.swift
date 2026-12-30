import Foundation

/// One line of the list of chats, from top to bottom.
enum ChatLine: Identifiable, Equatable {
    /// The heading of a group.
    case group(ChatGroup, isFolded: Bool)
    /// A chat under the heading of its group.
    case inGroup(Chat, ChatGroup)
    /// A chat by itself. A pinned one, or one a search found, can come from a group, which it then names.
    case chat(Chat, of: ChatGroup?)

    /// A chat keeps its own when it moves under a heading, so it goes there instead of coming again.
    var id: String { switch self { case .group(let group, _): "group/" + group.id; case .inGroup(let chat, _), .chat(let chat, _): chat.id } }
    var chat: Chat? { switch self { case .group: nil; case .inGroup(let chat, _), .chat(let chat, _): chat } }
}

extension ChatStore {
    func group(_ id: ChatGroup.ID?) -> ChatGroup? { id.flatMap { id in groups.first { $0.id == id } } }
    func group(of chat: Chat) -> ChatGroup? { group(chat.group) }
    /// Also one you only look inside.
    func chat(_ id: Chat.ID?) -> Chat? { id.flatMap { id in chats.first { $0.id == id } ?? (looking?.id == id ? looking : nil) } }

    /// Pinned chats, then the groups, then chats without one. Groups and what is in them keep their places, whatever is said where.
    var lines: [ChatLine] {
        // One whose group hasn't come yet shows by itself until it has.
        if isSearching, !keep.sidebarCollapsed { return visibleChats.map { .chat($0, of: group(of: $0)) } }
        let loose = chats.filter { !$0.isPinned && group(of: $0) == nil }
        return chats.filter(\.isPinned).map { .chat($0, of: group(of: $0)) }
            + orderedGroups.flatMap { group -> [ChatLine] in
                let folded = keep.folded.contains(group.id)
                return [.group(group, isFolded: folded)] + chats(in: group).filter { !$0.isPinned && (!folded || $0.isUnread || $0.asks != nil || $0.id == selection) }.map { .inGroup($0, group) }
            }
            + loose.map { .chat($0, of: nil) }
    }
    var orderedGroups: [ChatGroup] { groups.filter(\.isPinned).sorted { ($0.pinnedAt ?? 0, $0.id) < ($1.pinnedAt ?? 0, $1.id) } + groups.filter { !$0.isPinned } }
    /// General, then those with a name, then direct chats, each by name. One you look inside is among them for as long as you do.
    func chats(in group: ChatGroup) -> [Chat] {
        func rank(_ chat: Chat) -> Int { chat.id == group.general ? 0 : chat.isDirect ? 2 : 1 }
        return (chats + (looking.map { [$0] } ?? [])).filter { $0.group == group.id }.sorted {
            rank($0) != rank($1) ? rank($0) < rank($1) : $0.title != $1.title ? $0.title.localizedStandardCompare($1.title) == .orderedAscending : $0.id < $1.id
        }
    }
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
        if startingIn == group.id { startingIn = nil }; if browsingIn == group.id { browsingIn = nil }
        if looking?.group == group.id, let first = group.general { selection = first }
    }

    // MARK: A new chat in it

    /// Asks for a name and people, in a group or in the chat that becomes one.
    func beginStarting(in place: String) {
        problem = nil; adding = nil
        // An iPhone shows one sheet at a time.
        if restsOnList { showsInfo = false }
        move { startingIn = place }
    }
    /// The group you're in, or were in last.
    var usualGroup: ChatGroup? { [selected?.group, keep.lastGroup].lazy.compactMap { self.group($0) }.first(where: \.isActive) ?? orderedGroups.first(where: \.isActive) }

    /// Why you can't write here any more. Everyone in the group is in its first chat, so that ends with the group.
    func ending(of chat: Chat) -> String { (group(of: chat).flatMap { $0.isActive ? nil : $0.note } ?? chat.note) ?? "You’re no longer in this chat." }
    /// The first chat of a group you're in. You leave the group, not this.
    func isGeneral(_ chat: Chat) -> Bool { group(of: chat).map { $0.isActive && $0.general == chat.id } ?? false }
    /// A chat by itself with others in it can have another beside it.
    func canAddChat(to chat: Chat) -> Bool { chat.isActive && chat.group == nil && !chat.isJustYou }
    /// It becomes a group, and has no name to give it.
    func needsGroupName(_ place: String) -> Bool { chat(place).map { $0.group == nil && $0.automaticTitle == true } ?? false }
    /// Everyone to pick from where the new chat goes.
    func others(in place: String) -> [Member] { everyone(in: place).filter { !$0.isMe }.peopleFirst }
    func everyone(in place: String) -> [Member] { group(place)?.members ?? chat(place)?.members ?? [] }
    func startChat(in place: String) async {
        guard let new = keep.newChats[place], new.isReady(among: everyone(in: place)), !isStarting, !needsGroupName(place) || new.isGroupNamed, group(place) != nil || chat(place) != nil else { return }
        isStarting = true; problem = nil
        defer { isStarting = false }
        let all = everyone(in: place)
        do {
            let chat = try await source.start(new.title.trimmingCharacters(in: .whitespacesAndNewlines), in: place, groupTitle: new.group.trimmingCharacters(in: .whitespacesAndNewlines),
                                              with: new.people.compactMap { id in all.first { $0.id == id } }, open: new.isOpen(among: all))
            keep.newChats[place] = nil
            // The chat it began with is under a heading from now on, together with this one.
            await refreshGroups()
            enter(chat)
        } catch { problem = ChatProblem.of(error).message }
    }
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

    func browse(_ group: ChatGroup.ID) { problem = nil; adding = nil; if restsOnList { showsInfo = false }; move { browsingIn = group }; Task { await refreshOpenChats(group) } }
    func refreshOpenChats(_ group: ChatGroup.ID) async {
        do { openChats[group] = try await source.openChats(in: group); if browsingIn == group { problem = nil } } catch { if browsingIn == group { problem = ChatProblem.of(error).message } }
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
    /// Joins the open chat you look inside.
    @discardableResult func joinOpen() async -> Bool {
        guard let chat = looking, chat.id == selection else { return false }
        problem = nil
        do { update(try await source.enter(chat.id)); await reload(chat.id); return true } catch { if selection == chat.id { problem = whyNotInside(error) }; return false }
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
        if restsOnList, !showsInfo { move { groupPage = id }; refreshLinks(for: id); return }
        if selected?.group != id { guard let first = group.general.flatMap(chat) ?? chats(in: group).first else { return }; show(first.id) }
        adding = nil; showsInfo = true; showsGroup = true; refreshLinks(for: id)
    }
    func rename(group id: ChatGroup.ID, to title: String) async {
        guard let group = group(id), title != group.title, !title.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        await change(id) { try await self.source.rename(group: id, to: title) }
        if self.group(id)?.title == title { keep.nameDrafts[id] = nil }
    }
    func setPinned(group id: ChatGroup.ID, _ on: Bool) { Task { await change(id) { try await self.source.pin(group: id, on) } } }
    func setIcon(_ icon: String, inGroup id: ChatGroup.ID) async { keep.icon = icon; await change(id) { try await self.source.setIcon(icon, inGroup: id) } }
    func setPicture(_ file: URL, inGroup id: ChatGroup.ID) async {
        await change(id) { try await self.source.setPicture(file, inGroup: id) }
        try? FileManager.default.removeItem(at: file)
    }
    func remove(_ member: Member, fromGroup id: ChatGroup.ID) async {
        guard member.isMyAgent, let general = group(id)?.general else { return await change(id) { try await self.source.remove(seat: member.seat, fromGroup: id) } }
        // An agent of yours goes from all its chats together with the first one, and you stay.
        problem = nil
        do { update(try await source.dismiss(agent: member.agent ?? member.name, from: general)); await refreshGroups() } catch { problem = ChatProblem.of(error).message }
    }
    /// Leaves it with every chat in it.
    func leave(group id: ChatGroup.ID) async { showsInfo = false; groupPage = nil; await change(id) { try await self.source.leave(group: id) } }
    /// Deletes a group you're no longer in, and what this device has of its chats.
    func forget(group id: ChatGroup.ID) async {
        guard let group = group(id), !group.isActive else { return }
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
