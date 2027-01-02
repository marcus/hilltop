import Foundation

/// A made-up place to chat, held in memory. Renders and tests use it. Sam is the reader.
public actor SampleSource: ShareSource {
    public var me: Profile
    var list: [Chat]
    var circles: [ChatGroup]
    /// Your own agents, in chats or not.
    var mine: [MyAgent] = []
    /// Open chats of a group that you're not in.
    var elsewhere: [Chat]
    var talk: [Chat.ID: [Message]]
    var open: [Chat.ID: [InviteLink]] = [:]
    var offered: [String: Invitation] = [:]
    /// While set, everything that needs the server fails with this.
    var failure: ChatProblem?
    private var listeners: [UUID: AsyncStream<ChatEvent>.Continuation] = [:]
    private var next = 1000
    let now: @Sendable () -> Date

    /// Why the chats can't be opened at all.
    private let shut: ChatProblem?

    public init(name: String = "", chats: [Chat] = [], messages: [Chat.ID: [Message]] = [:], groups: [ChatGroup] = [], elsewhere: [Chat] = [], shut: ChatProblem? = nil, files: [Attachment.ID: URL] = [:], stalled: [Attachment.ID] = [], now: @escaping @Sendable () -> Date = { Date() }) {
        self.shut = shut; self.now = now; shelf = files; never = Set(stalled); me = Profile(name: name, server: "https://chat.example.org"); list = chats; talk = messages; circles = groups; self.elsewhere = elsewhere
        for m in messages.values.joined() { threadRead[m.threadID] = max(threadRead[m.threadID] ?? 0, m.pos ?? 0) }
    }
    /// How far each thread has been read.
    private var threadRead: [Message.ID: Int64] = [:]

    /// Keeps sends from answering, though they have arrived, like a slow connection.
    func hold(_ on: Bool) { if on { held = [] } else { held?.forEach { $0.resume() }; held = nil } }
    var holding: Int { held?.count ?? 0 }
    private var held: [CheckedContinuation<Void, Never>]?
    /// Pictures and files that can be fetched, by ID. One listed in `never` stays on its way.
    var shelf: [Attachment.ID: URL] = [:]
    private var pages: [LinkPreview] = []
    var never: Set<Attachment.ID> = []
    private(set) var fetched: [Attachment.ID] = []
    public func put(_ url: URL, as id: Attachment.ID) { shelf[id] = url }
    public func stall(_ id: Attachment.ID) { never.insert(id) }

    func fail(with problem: ChatProblem?) { failure = problem }
    /// Said while this computer was asleep, so nothing tells the app.
    func missed(_ messages: [Message], in chat: Chat.ID) { talk[chat, default: []] += messages }
    public func offer(_ invitation: Invitation, link: String) { offered[link] = invitation }
    private var usedLinks: Set<String> = []
    /// Someone joins with it first.
    public func use(link: String) { usedLinks.insert(link) }
    /// Usernames someone already has.
    private var usernames: Set<String> = []
    public func take(username: String) { usernames.insert(username) }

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

    func id(_ prefix: String) -> String { next += 1; return "\(prefix)\(next)" }
    func index(_ chat: Chat.ID) throws -> Int {
        guard let i = list.firstIndex(where: { $0.id == first(of: chat) }) else { throw ChatProblem(code: "no_chat", message: "There is no chat by that name.") }
        return i
    }
    /// A group is known by the chat it began with, too.
    func first(of place: String) -> Chat.ID { circles.first { $0.id == place }?.general ?? list.first { ChatGroup.of($0.id) == place }?.id ?? place }
    func check() throws { if let failure { throw failure } }
    func emit(_ event: ChatEvent) { listeners.values.forEach { $0.yield(event) } }
    func changed(_ i: Int) -> Chat { list[i].changed = (list[i].changed ?? 0) + 1; emit(.changed(list[i])); return list[i] }

    func post(_ i: Int, kind: String, from: Author?, text: String, replyTo: Message? = nil, alsoToChat: Bool = false, files: [Attachment]? = nil, preview: LinkPreview? = nil, opened: Message.Opened? = nil, chosenID: Message.ID? = nil, invitation: GroupInvitation? = nil) -> Message {
        list[i].head += 1; list[i].lastAt = now().milliseconds
        let named = list[i].members.filter { text.contains("@" + $0.name) }.map { Author(seat: $0.seat, agent: $0.agent, name: $0.name, label: $0.label, icon: $0.icon, mine: $0.mine) }
        var m = Message(id: chosenID ?? id("m"), chat: list[i].id, pos: list[i].head, at: list[i].lastAt!, kind: kind, from: from, text: text, mentions: kind == "message" && !named.isEmpty ? named : nil,
                        replyTo: replyTo.map { .init(id: $0.id, from: $0.from?.label, seat: $0.from?.seat, agent: $0.from?.agent, excerpt: $0.gist) }, thread: replyTo?.threadID, inChat: replyTo == nil || alsoToChat,
                        files: files, preview: preview, summary: files.flatMap(Message.summary), opened: opened)
        if let invitation { m.invitation = invitation }
        talk[list[i].id, default: []].append(m)
        if m.isTalk { list[i].last = m ; list[i] = list[i].dropping { $0.id == from?.id && $1.isAnswered(by: m) } ?? list[i] }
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
    public func say(_ text: String, as member: Member, in chat: Chat.ID, replyingTo: Message.ID? = nil, alsoToChat: Bool = false) throws {
        let i = try index(chat)
        _ = post(i, kind: "message", from: Author(seat: member.seat, agent: member.agent, name: member.name, label: member.label, icon: member.icon, mine: member.mine), text: text,
                 replyTo: talk[chat]?.first { $0.id == replyingTo }, alsoToChat: alsoToChat)
        if !member.isMe { list[i].unread += 1 }
        list[i].unreadThreads = unreadThreads(chat)
        _ = changed(i)
    }

    /// Someone says that a reply is coming, in the chat or in a thread. It holds for 75 seconds, as with the command.
    public func expect(replyFrom member: Member, in chat: Chat.ID, thread: Message.ID? = nil, until: Date? = nil, pending: Bool? = nil) throws {
        let i = try index(chat)
        guard let k = list[i].members.firstIndex(where: { $0.id == member.id }) else { return }
        list[i].members[k].replying = (list[i].members[k].replying ?? []).filter { $0.thread != thread } + [Replying(thread: thread, until: (until ?? now().addingTimeInterval(75)).milliseconds, pending: pending)]
        _ = changed(i)
    }

    /// Someone puts an emoji on a message or takes it off. Pending, it waits to be sent, as without a connection.
    @discardableResult public func react(_ emoji: String, to message: Message.ID, in chat: Chat.ID, as member: Member, remove: Bool = false, pending: Bool = false) throws -> Message {
        let i = try index(chat)
        guard var m = talk[chat]?.first(where: { $0.id == message }), let k = talk[chat]?.firstIndex(where: { $0.id == message }) else { throw ChatProblem(code: "no_message", message: "No message here has that ID.") }
        var all = m.reactions ?? []
        let art = list[i].art?.first { $0.name == emoji || $0.choice == emoji }
        let at = all.firstIndex { $0.id == (art?.choice ?? emoji) } ?? { all.append(.init(emoji: art?.name ?? emoji, by: [], art: art?.id)); return all.count - 1 }()
        all[at].by.removeAll { $0.id == member.id && remove }
        if !remove, !all[at].by.contains(where: { $0.id == member.id }) {
            all[at].by.append(Author(seat: member.seat, agent: member.agent, name: member.name, label: member.label, icon: member.icon, mine: member.mine))
        }
        all[at].mine = all[at].by.contains(where: \.isMe)
        all.removeAll(where: \.by.isEmpty)
        m.reactions = all.isEmpty ? nil : all; m.reactionsPending = pending ? true : nil
        talk[chat]![k] = m
        emit(.reacted(summed(m))); _ = changed(i)
        return summed(m)
    }
    public func react(_ emoji: String, to message: Message.ID, in chat: Chat.ID, remove: Bool, picture: URL?) async throws -> Message {
        try check()
        if let picture {
            let i = try index(chat)
            let art = ReactionArt(id: UUID().uuidString, name: emoji, picture: try keep(picture))
            list[i].art = (list[i].art ?? []) + [art]
        }
        let answer = try react(emoji, to: message, in: chat, as: list[try index(chat)].me!, remove: remove, pending: held != nil)
        if held != nil { await withCheckedContinuation { held?.append($0) } }
        return answer
    }

    /// Someone answers a question, or takes their answer back. Pending, it waits to be sent.
    @discardableResult public func answer(question: Message.ID, in chat: Chat.ID, with response: Question.Response, as member: Member, pending: Bool = false) throws -> Message {
        try change(question, in: chat) { $0.with(response, from: Author(member), at: now().milliseconds, pending: pending) }
    }
    @discardableResult public func close(question: Message.ID, in chat: Chat.ID, with response: Question.Response, as author: Author) throws -> Message {
        try change(question, in: chat) {
            var q = $0
            q.closed = .init(by: author, choices: response.choices.isEmpty ? nil : response.choices, text: response.text.isEmpty ? nil : response.text, each: response.each.isEmpty ? nil : response.each, at: now().milliseconds)
            q.waiting = nil; q.canClose = nil
            return q
        }
    }
    public func answer(question: Message.ID, in chat: Chat.ID, with response: Question.Response) async throws -> Message {
        try check()
        let answer = try answer(question: question, in: chat, with: response, as: list[try index(chat)].me!, pending: held != nil)
        if held != nil { await withCheckedContinuation { held?.append($0) } }
        return answer
    }
    public func close(question: Message.ID, in chat: Chat.ID, with response: Question.Response) async throws -> Message {
        try check()
        return try close(question: question, in: chat, with: response, as: Author(list[try index(chat)].me!))
    }
    private func change(_ message: Message.ID, in chat: Chat.ID, _ edit: (Question) -> Question) throws -> Message {
        let i = try index(chat)
        guard let k = talk[chat]?.firstIndex(where: { $0.id == message }), let q = talk[chat]![k].question else { throw ChatProblem(code: "no_question", message: "That message isn’t a question.") }
        guard q.isOpen else { throw ChatProblem(code: "closed", message: "This question is closed. Reply to it to say something.") }
        talk[chat]![k].question = edit(q)
        let waiting = talk[chat]!.filter { $0.question?.waiting == true }
        list[i].asks = waiting.last.map { Asks(message: $0.id, pos: $0.pos, thread: $0.showsInChat ? nil : $0.thread, title: $0.question!.title, from: $0.from!, count: waiting.count) }
        if list[i].last?.id == message { list[i].last = talk[chat]![k] }
        let after = summed(talk[chat]![k])
        emit(.reacted(after)); _ = changed(i)
        return after
    }

    private func replies(to first: Message) -> Replies? {
        let mine = (talk[first.chat] ?? []).filter { $0.threadID == first.id && $0.id != first.id }, read = threadRead[first.id] ?? 0
        let all = mine.filter { ($0.failed ?? "").isEmpty }, failed = mine.count - all.count
        guard let last = all.last ?? mine.last else { return nil }
        var from: [Author] = []
        for a in all.reversed().compactMap(\.from) where from.count < 3 && !from.contains(where: { $0.id == a.id }) { from.append(a) }
        let here = list.first { $0.id == first.chat }?.isActive == true
        let new = all.filter { here && ($0.pos ?? 0) > read && $0.from?.isMe != true }
        return Replies(count: all.count, failed: failed > 0 ? failed : nil, lastAt: last.at, from: from, unread: new.isEmpty ? nil : new.count, readTo: new.first?.pos.map { $0 - 1 })
    }
    private func summed(_ m: Message) -> Message { var m = m; if m.isTalk, m.threadID == m.id { m.replies = replies(to: m) }; return m }
    private func unreadThreads(_ chat: Chat.ID) -> Int? { let n = threads(in: chat).filter { $0.replies?.isUnread == true }.count; return n > 0 ? n : nil }
    public func threads(in chat: Chat.ID) -> [Message] {
        let all = (talk[chat] ?? []).map(summed).filter { $0.replies != nil }.sorted { $0.replies!.lastAt > $1.replies!.lastAt }
        return all.filter { $0.replies!.isUnread } + all.filter { !$0.replies!.isUnread }
    }

    /// Close to what the command does: every word has to begin one in the message.
    public func search(_ words: String) throws -> Found {
        if let unsearchable { throw unsearchable }
        let wanted = words.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        func parts(_ text: String) -> [FoundMessage.Part] {
            var out: [FoundMessage.Part] = [], rest = text[...], inWord = false
            while let c = rest.first {
                if !inWord, let hit = wanted.compactMap({ rest.range(of: $0, options: [.anchored, .caseInsensitive, .diacriticInsensitive]) }).first {
                    out.append(.init(text: String(rest[hit]), match: true)); rest = rest[hit.upperBound...]; inWord = true
                } else {
                    if out.last?.match != nil || out.isEmpty { out.append(.init(text: "")) }
                    out[out.count - 1].text.append(c); rest = rest.dropFirst(); inWord = c.isLetter || c.isNumber
                }
            }
            return out
        }
        func has(_ word: String, _ text: String) -> Bool {
            text.split { !$0.isLetter && !$0.isNumber }.contains { $0.range(of: word, options: [.anchored, .caseInsensitive, .diacriticInsensitive]) != nil }
        }
        guard !wanted.isEmpty else { return Found(messages: [], more: false) }
        let all = list.filter(\.isActive).flatMap { chat in
            (talk[chat.id] ?? []).filter(\.isTalk).compactMap { m -> FoundMessage? in
                let text = MessageBlock.parse(m.text).flatMap(\.lines).map { String(MessageBlock.inline($0).characters) }.joined(separator: " "), names = (m.files ?? []).map(\.name)
                guard let from = m.from, wanted.allSatisfy({ has($0, ([text] + names).joined(separator: " ")) }) else { return nil }
                let files = names.filter { name in wanted.contains { has($0, name) && !has($0, text) } }
                return FoundMessage(chat: chat.id, title: chat.title, id: m.id, pos: m.pos, at: m.at, from: from, thread: m.thread, inChat: m.showsInChat, words: parts(text), files: files.isEmpty ? nil : files)
            }
        }.sorted { $0.at > $1.at }
        return Found(messages: Array(all.prefix(50)), more: all.count > 50)
    }
    public func shared(in room: Chat, _ kind: SharedKind?, before: Int64?, limit: Int) -> SharedMessages {
        let chat = room.id
        let sent = (talk[chat] ?? []).filter { $0.isTalk && $0.pos.map { $0 < before ?? .max } == true }.reversed()
        func some(_ one: SharedKind, _ has: (Message) -> Bool) -> [Message] { kind == nil || kind == one ? Array(sent.filter(has).prefix(limit)) : [] }
        // Sample chats have no separate close events. Their closing times stand in for positions.
        let decisions = (talk[chat] ?? []).compactMap { m -> Decision? in
            guard kind == nil || kind == .decisions, let q = m.question, let end = q.closed, end.at < before ?? .max else { return nil }
            let text = end.text ?? (end.choices ?? []).map { q.options[$0].text }.joined(separator: ", ")
            guard !text.isEmpty else { return nil }
            return Decision(chat: chat, id: m.id, pos: m.pos, thread: m.thread, inChat: m.showsInChat,
                            closedPos: end.at, at: end.at, title: q.title, text: text)
        }.sorted { $0.closedPos > $1.closedPos }
        return SharedMessages(pictures: some(.pictures) { !$0.pictures.isEmpty }, files: some(.files) { $0.files?.contains { !$0.isPicture } == true },
                              links: some(.links) { $0.text.contains("://") || $0.text.contains("www.") }, decisions: Array(decisions.prefix(limit)))
    }
    /// Why search doesn't work, if it doesn't.
    private var unsearchable: ChatProblem?
    public func stopSearch(_ why: String) { unsearchable = ChatProblem(code: "no_search", message: why) }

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
        me.icon = icon; me.picture = nil
        for i in list.indices where list[i].isActive {
            let free = !list[i].members.contains { $0.icon == icon }
            for k in list[i].members.indices where list[i].members[k].isMe { list[i].members[k].picture = nil; if free { list[i].members[k].icon = icon } }
            _ = changed(i)
        }
    }
    public func setUsualPicture(_ file: URL) throws -> Profile {
        me.picture = try keep(file)
        for i in list.indices where list[i].isActive {
            for k in list[i].members.indices where list[i].members[k].isMe { list[i].members[k].picture = me.picture }
            _ = changed(i)
        }
        return me
    }
    /// A copy, as the command makes one. The file itself is only for now.
    func keep(_ file: URL) throws -> String {
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + file.pathExtension)
        try FileManager.default.copyItem(at: file, to: copy)
        return copy.path
    }
    public func chats() throws -> [Chat] { if let shut { throw shut }; return list }
    public func messages(_ chat: Chat.ID, thread: Message.ID?, before: Int64?, limit: Int) throws -> [Message] {
        let all = talk[chat] ?? [], id = thread.map { t in all.first { $0.id == t }?.threadID ?? t }
        let place = all.filter { id == nil ? $0.showsInChat : $0.isTalk && $0.threadID == id }
        if thread != nil, place.isEmpty { throw ChatProblem(code: "no_message", message: "No message here has that ID.") }
        var page = Array(place.filter { before == nil || ($0.pos ?? .max) < before! }.suffix(limit))
        if thread != nil, before == nil, page.first?.id != place.first?.id { page[0] = place[0] }
        return page.map(summed)
    }
    public func messages(_ chat: Chat.ID, thread: Message.ID?, after: Int64, limit: Int) throws -> [Message] {
        try messages(chat, thread: thread, before: nil, limit: .max).filter { $0.pos ?? .max > after }.prefix(limit).map { $0 }
    }
    public func send(_ text: String, to chat: Chat.ID, replyingTo: Message.ID?, alsoToChat: Bool, id chosenID: Message.ID?, preview: Bool) async throws -> Message {
        try check()
        let i = try index(chat), m = list[i].me!
        let answered = talk[chat]?.first { $0.id == replyingTo }
        let sent = post(i, kind: "message", from: Author(seat: m.seat, name: m.name, label: m.label, icon: m.icon, mine: true), text: text, replyTo: answered, alsoToChat: alsoToChat, preview: preview ? self.preview(text, typing: false) : nil, chosenID: chosenID)
        _ = changed(i)
        if held != nil { await withCheckedContinuation { held?.append($0) } }
        return sent
    }
    /// Pages it knows, by address, instead of asking a site.
    public func know(_ pages: [LinkPreview]) { self.pages += pages }
    public func preview(_ text: String, typing: Bool) -> LinkPreview? { pages.first { text.contains($0.url) } }
    public func chatsByUse() async throws -> [Chat] { try check(); return try chats() }
    public func carryOn(_ message: Message) async throws -> Message { try check(); return message }
    public func answer(_ answer: Answer) async throws -> Message {
        try check()
        if let sent = talk[answer.chat]?.first(where: { $0.id == answer.id }) { return sent }
        let i = try index(answer.chat)
        if let pos = talk[answer.chat]?.first(where: { $0.id == answer.seen })?.pos {
            list[i] = try answer.thread.map { try read(thread: $0, in: answer.chat, to: pos) } ?? read(answer.chat, to: pos)
        }
        if let seen = answer.seen, talk[answer.chat]?.first(where: { $0.id == seen })?.question?.waiting == true {
            return try await self.answer(question: seen, in: answer.chat, with: .init(text: answer.text.trimmingCharacters(in: .whitespacesAndNewlines)))
        }
        return try await send(answer.text, to: answer.chat, replyingTo: answer.thread, alsoToChat: false, id: answer.id, preview: true)
    }
    public func send(_ text: String, files: [URL], to chat: Chat.ID, replyingTo: Message.ID?, alsoToChat: Bool, id chosenID: Message.ID?, preview: Bool, frames: [VideoFrame?]?) async throws -> Message {
        try check()
        if let sent = talk[chat]?.first(where: { $0.id == chosenID }) { return sent }
        let i = try index(chat), m = list[i].me!
        var carried: [Attachment] = []
        for url in files {
            // Keeps its own copy, like the command.
            let file = try await WaitingRoom.take(.file(url), into: FileManager.default.temporaryDirectory.appendingPathComponent("Hilltop sample"))
            var a = file.attachment; a.id = id("f"); a.frame = frames?[carried.count]
            let kept = WaitingRoom.place(file, in: FileManager.default.temporaryDirectory.appendingPathComponent("Hilltop sample"))
            a.path = kept.path; shelf[a.id] = kept; carried.append(a)
        }
        let sent = post(i, kind: "message", from: Author(seat: m.seat, name: m.name, label: m.label, icon: m.icon, mine: true), text: text,
                        replyTo: talk[chat]?.first { $0.id == replyingTo }, alsoToChat: alsoToChat, files: carried, preview: preview ? self.preview(text, typing: false) : nil, chosenID: chosenID)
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
            if file == "away" { throw ChatProblem(code: "nobody", message: "\(from) isn’t connected. Try again later.") }
            throw ChatProblem(code: "file_gone", message: "Ask \(from) to send it again.")
        }
        return url
    }
    public func read(_ chat: Chat.ID, to position: Int64?) throws -> Chat {
        let i = try index(chat), to = max(position ?? list[i].head, list[i].me?.readTo ?? 0)
        for k in list[i].members.indices where list[i].members[k].isMe {
            if position == nil || list[i].members[k].readTo < to { list[i].markedUnread = nil }
            list[i].members[k].readTo = to
        }
        if position == nil { for m in talk[chat] ?? [] { threadRead[m.threadID] = list[i].head } }
        // A read can arrive behind a newer message. Replies shown only in a thread have their own marker.
        list[i].unread = (talk[chat] ?? []).filter { message in
            let readTo = message.showsInChat ? to : threadRead[message.threadID] ?? 0
            return message.isTalk && message.from?.isMe != true && (message.pos ?? 0) > readTo
        }.count
        list[i].unreadThreads = unreadThreads(chat)
        return changed(i)
    }
    public func read(thread: Message.ID, in chat: Chat.ID, to position: Int64) throws -> Chat {
        try check()
        let i = try index(chat), was = threadRead[thread] ?? 0
        list[i].unread -= (talk[chat] ?? []).filter { !$0.showsInChat && $0.threadID == thread && $0.from?.isMe != true && ($0.pos ?? 0) > was && ($0.pos ?? 0) <= position }.count
        threadRead[thread] = max(was, position)
        list[i].unreadThreads = unreadThreads(chat)
        return changed(i)
    }
    public func markUnread(_ chat: Chat.ID) throws -> Chat { let i = try index(chat); list[i].markedUnread = true; return changed(i) }
    public func pin(_ chat: Chat.ID, _ on: Bool) throws -> Chat {
        let i = try index(chat)
        list[i].pinnedAt = on ? list[i].pinnedAt ?? Date().milliseconds : nil
        return changed(i)
    }
    public func edit(_ text: String, message: Message.ID, in chat: Chat.ID) throws -> Message {
        try check()
        let i = try index(chat)
        guard let k = talk[chat]?.firstIndex(where: { $0.id == message }) else { throw ChatProblem(code: "no_message", message: "No message here has that ID.") }
        talk[chat]![k].text = text; talk[chat]![k].edited = true
        if list[i].last?.id == message { list[i].last = talk[chat]![k] }
        let after = summed(talk[chat]![k])
        emit(.reacted(after)); _ = changed(i)
        return after
    }
    public func delete(_ message: Message.ID, in chat: Chat.ID) throws -> Message {
        try check()
        let i = try index(chat)
        guard let k = talk[chat]?.firstIndex(where: { $0.id == message }) else { throw ChatProblem(code: "no_message", message: "No message here has that ID.") }
        let after = summed(talk[chat]![k].withoutWords)
        if after.isGone { talk[chat]!.remove(at: k) } else { talk[chat]![k] = after }
        for n in talk[chat]!.indices where talk[chat]![n].replyTo?.id == message { talk[chat]![n].replyTo?.excerpt = Message.gone }
        // A thread whose first message had gone already ends with its last reply.
        let ended = Set(talk[chat]!.filter { $0.deleted == true && replies(to: $0) == nil }.map(\.id))
        talk[chat]!.removeAll { ended.contains($0.id) }
        if list[i].last?.id == message { list[i].last = talk[chat]!.last { $0.isTalk && $0.deleted != true } }
        emit(.reacted(after)); _ = changed(i)
        return after
    }
    public func pause(_ chat: Chat.ID, _ on: Bool) throws -> Chat {
        try check()
        let i = try index(chat), m = list[i].me!
        guard (list[i].agentsPaused == true) != on else { return list[i] }
        list[i].agentsPaused = on ? true : nil
        _ = post(i, kind: "pause", from: Author(seat: m.seat, name: m.name, label: m.label, icon: m.icon, mine: true), text: "\(m.label) \(on ? "asked agents to wait for their name" : "let agents answer without their name")")
        return changed(i)
    }
    public func start(_ title: String, name: String, icon: String) throws -> Chat {
        try check()
        let chat = Chat(id: id("c"), title: title.isEmpty ? "New chat" : title, automaticTitle: title.isEmpty, state: "active", members: [Member(seat: id("s"), name: name, icon: icon, kind: .person, mine: true)],
                        unread: 0, pending: 0, head: 0, lastAt: Date().milliseconds)
        list.append(chat); list[list.count - 1].agentsPaused = true
        _ = post(list.count - 1, kind: "joined", from: nil, text: "\(name) started the chat")
        return changed(list.count - 1)
    }
    public func look(at link: String) throws -> Invitation {
        try check()
        if usedLinks.contains(link) { throw ChatProblem(code: "link_used", message: "This link has already been used. Ask for a new one.") }
        guard let found = offered[link] ?? askedBy(link) else { throw ChatProblem(code: "link_unknown", message: "This link does not work. Ask for a new one.") }
        return found
    }
    /// From a message that asks you in.
    private func askedBy(_ link: String) -> Invitation? {
        talk.values.joined().first { $0.invitation?.url == link }.flatMap { m in m.invitation.map { Invitation(title: $0.title, inviter: m.from?.name ?? "", inviterIcon: m.from?.icon, chat: $0.chat ?? $0.group + "-1") } }
    }
    public func join(_ link: String, name: String, icon: String) throws -> Chat {
        let invitation = try look(at: link)
        if invitation.ownDevice == true {
            if accountState.signedIn {
                throw ChatProblem(code: "signed_in", message: "This device is signed in to an account. Sign in or pair your other device with the same account instead.")
            }
            let person = (invitation.person?.isEmpty == false ? invitation.person! : invitation.inviter)
            let seat = invitation.inviterSeat ?? id("s")
            let face = invitation.inviterIcon ?? invitation.face
            if !list.contains(where: { $0.id == invitation.chat }) {
                list.append(Chat(id: invitation.chat, title: invitation.title.isEmpty ? person : invitation.title, automaticTitle: invitation.title.isEmpty, state: "active",
                                 members: [Member(seat: seat, name: person, icon: face, kind: .person, mine: true)], unread: 0, pending: 0, head: 1, lastAt: now().milliseconds))
            }
            let i = try index(invitation.chat)
            if list[i].me == nil {
                list[i].members.append(Member(seat: seat, name: person, icon: face, kind: .person, mine: true))
            }
            offered[link] = nil
            return changed(i)
        }
        if !list.contains(where: { $0.id == invitation.chat }) {
            list.append(Chat(id: invitation.chat, title: invitation.title.isEmpty ? invitation.inviter : invitation.title, automaticTitle: invitation.title.isEmpty, state: "active",
                             members: [Member(seat: "host", name: invitation.inviter, icon: invitation.inviterIcon, kind: .person)], unread: 0, pending: 0, head: 1))
        }
        let i = try index(invitation.chat)
        list[i].members.append(Member(seat: id("s"), name: name, icon: icon, kind: .person, mine: true, invitedBy: invitation.inviter))
        offered[link] = nil
        _ = post(i, kind: "joined", from: nil, text: "\(name) joined, invited by \(invitation.inviter)")
        for (chat, said) in talk { for k in said.indices where said[k].invitation?.url == link { talk[chat]![k].invitation!.chat = invitation.chat } }
        return changed(i)
    }
    public func setStatus(_ text: String, in first: Chat.ID) throws -> Chat {
        let i = try index(first)
        if let k = list[i].members.firstIndex(where: \.isMe) { list[i].members[k].status = text }
        if let g = circles.firstIndex(where: { $0.general == first }), let k = circles[g].members.firstIndex(where: \.isMe) {
            circles[g].members[k].status = text
        }
        return changed(i)
    }
    public func setIcon(_ icon: String, in chat: Chat.ID, agent: String?) throws -> Chat {
        let i = try index(chat)
        for k in list[i].members.indices where list[i].members[k].mine == true && list[i].members[k].agent == agent { list[i].members[k].icon = icon; list[i].members[k].picture = nil }
        return changed(i)
    }
    public func setPicture(_ file: URL, in chat: Chat.ID, agent: String?) throws -> Chat {
        let i = try index(chat), copy = try keep(file)
        for k in list[i].members.indices where list[i].members[k].mine == true && list[i].members[k].agent == agent { list[i].members[k].picture = copy }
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
        if list[i].listed == true { var open = list[i]; open.members.removeAll(where: \.isMe); elsewhere.append(open) }
        return changed(i)
    }
    public func forget(_ chat: Chat.ID) throws { list.remove(at: try index(chat)); if !elsewhere.contains(where: { $0.id == chat }) { talk[chat] = nil } }
    public func remove(seat: String, from chat: Chat.ID) throws -> Chat {
        let i = try index(chat)
        list[i].members.removeAll { $0.seat == seat }
        return changed(i)
    }
    public func dismiss(agent: String, from chat: Chat.ID) throws -> Chat {
        let i = try index(chat)
        // From a group's first chat it goes from all of them.
        let g = circles.firstIndex { $0.general == chat }
        for k in list.indices where k == i || g != nil && list[k].group == circles[g!].id { list[k].members.removeAll { $0.isMyAgent && $0.name == agent }; _ = changed(k) }
        if let g { circles[g].members.removeAll { $0.isMyAgent && $0.name == agent } }
        return list[i]
    }
    public func invite(to chat: Chat.ID, sharingEverything: Bool) throws -> InviteLink {
        try check()
        let key = id("l")
        let link = InviteLink(id: key, url: "https://chat.example.org/join#\(key)", history: sharingEverything ? "all" : "now", state: "open",
                              expires: Date().milliseconds + 14 * 86_400_000, madeBy: me.name, mine: true)
        open[first(of: chat), default: []].append(link)
        return link
    }
    public func links(in chat: Chat.ID) -> [InviteLink] { open[first(of: chat)] ?? [] }
    public func revoke(_ link: InviteLink.ID, in chat: Chat.ID) { open[first(of: chat)]?.removeAll { $0.id == link } }
    public func agentPrompt(for chat: Chat.ID) throws -> String {
        "You are invited to the Hilltop chat “\(list[try index(chat)].title)”."
    }

    // MARK: Accounts, devices, pairing and email recovery

    var accountState = AccountView(signedIn: false)
    /// Those asking you in, and whom you asked.
    var asked: [PersonalInvitation] = [], sentTo: [String] = []
    private var accountPassword = ""
    private var deviceRecords: [DeviceInfo] = []
    private var devicesRev: Int64 = 1
    private var emailAddress: String?
    private var emailEnabled = true
    private var pendingEmail: String?
    private var pendingResetCode: String?
    private var pairingSessions: [String: (session: PairingSession, status: PairingStatus)] = [:]
    private var pairingWaiters: [String: CheckedContinuation<SignInResult, Error>] = [:]
    public var pairingCode = "123456"

    public func configureAccount(
        username: String,
        password: String = "correct-horse-battery",
        server: String = "https://chat.example.org",
        email: String? = nil,
        emailEnabled: Bool = true,
        devices: [DeviceInfo]? = nil
    ) {
        self.emailEnabled = emailEnabled
        self.emailAddress = email
        self.accountPassword = password
        self.deviceRecords = devices ?? [
            DeviceInfo(id: "dev-mac", name: "Sam’s MacBook Pro", kind: "mac", createdAt: now().milliseconds - 86_400_000 * 14, lastSeenAt: now().milliseconds, current: true),
            DeviceInfo(id: "dev-iphone", name: "Sam’s iPhone", kind: "iphone", createdAt: now().milliseconds - 86_400_000 * 7, lastSeenAt: now().milliseconds - 1_800_000, current: false),
            DeviceInfo(id: "dev-linux", name: "Workshop desktop", kind: "linux", createdAt: now().milliseconds - 86_400_000 * 3, lastSeenAt: now().milliseconds - 86_400_000 * 2, current: false),
        ]
        let current = deviceRecords.first(where: \.isCurrent) ?? deviceRecords.first
        self.accountState = AccountView(
            signedIn: true,
            accountId: "acc-sample",
            username: username,
            homeServer: server,
            deviceId: current?.id ?? "dev-mac",
            deviceName: current?.name ?? "Sam’s MacBook Pro",
            deviceKind: current?.kind ?? "mac",
            vaultVer: 3,
            devicesRev: devicesRev,
            pendingRotations: 0
        )
    }

    public func emitSampleEvent(_ event: ChatEvent) {
        if case .deviceRemoved = event {
            list = []; talk = [:]; open = [:]; circles = []; elsewhere = []
            accountState = AccountView(signedIn: false)
            deviceRecords = []; emailAddress = nil
        }
        emit(event)
    }

    public func simulatePairingRequest(id: String, name: String, kind: String) {
        guard var entry = pairingSessions[id] else { return }
        entry.status.state = "requested"
        entry.status.deviceName = name
        entry.status.deviceKind = kind
        pairingSessions[id] = entry
        emit(.pairing(server: accountState.homeServer ?? me.server, pairingID: id))
    }

    public func simulateDeviceJoined(_ device: DeviceInfo) {
        devicesRev += 1
        deviceRecords.append(device)
        accountState.devicesRev = devicesRev
        emit(.devicesChanged(server: accountState.homeServer ?? me.server, devicesRev: devicesRev))
    }

    public func account() -> AccountView { accountState }

    public func createAccount(username: String, password: String, server: String, deviceName: String, deviceKind: String) throws -> AccountView {
        try check()
        let cleaned = username.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard cleaned.count >= 3 else { throw ChatProblem(code: "bad_username", message: "Choose a username between 3 and 30 characters.") }
        guard !password.isEmpty else { throw ChatProblem(code: "bad_password", message: "Choose a password.") }
        if usernames.contains(cleaned) { throw ChatProblem(code: "username_taken", message: "That username is already taken.") }
        let dev = DeviceInfo(id: id("dev-"), name: deviceName, kind: deviceKind, createdAt: now().milliseconds, lastSeenAt: now().milliseconds, current: true)
        accountPassword = password
        deviceRecords = [dev]
        devicesRev += 1
        accountState = AccountView(
            signedIn: true, accountId: id("acc-"), username: cleaned,
            homeServer: server.isEmpty ? me.server : server,
            deviceId: dev.id, deviceName: dev.name, deviceKind: dev.kind,
            vaultVer: 1, devicesRev: devicesRev, pendingRotations: 0
        )
        return accountState
    }

    public func signIn(username: String, password: String, server: String, deviceName: String, deviceKind: String) throws -> SignInResult {
        try check()
        let cleaned = username.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !cleaned.isEmpty, !password.isEmpty else { throw ChatProblem(code: "no_match", message: "Wrong username or password.") }
        let added = 2
        let existing = list.count
        let dev = DeviceInfo(id: id("dev-"), name: deviceName, kind: deviceKind, createdAt: now().milliseconds, lastSeenAt: now().milliseconds, current: true)
        accountPassword = password
        if deviceRecords.isEmpty { deviceRecords = [dev] } else { deviceRecords.append(dev) }
        devicesRev += 1
        accountState = AccountView(
            signedIn: true, accountId: "acc-sample", username: cleaned,
            homeServer: server.isEmpty ? me.server : server,
            deviceId: dev.id, deviceName: dev.name, deviceKind: dev.kind,
            vaultVer: 3, devicesRev: devicesRev, pendingRotations: 0
        )
        return SignInResult(account: accountState, addedChats: added, claimedChats: existing, mergedChats: 0)
    }

    public func signOut() -> SignOutResult {
        list = []; talk = [:]; open = [:]; circles = []; elsewhere = []
        accountState = AccountView(signedIn: false)
        deviceRecords = []
        emailAddress = nil
        pendingEmail = nil
        return SignOutResult(signedOut: true, remoteRevoked: true, pendingRevocation: false)
    }

    public func devices() throws -> DevicesList {
        try check()
        return DevicesList(devices: deviceRecords, devicesRev: devicesRev)
    }

    public func removeDevice(id: String, password: String, newPassword: String?) throws -> RemoveDeviceResult {
        try check()
        guard !accountPassword.isEmpty ? password == accountPassword : !password.isEmpty else {
            throw ChatProblem(code: "no_match", message: "That password isn’t right.")
        }
        guard deviceRecords.contains(where: { $0.id == id && !$0.isCurrent }) else {
            throw ChatProblem(code: "not_found", message: "That device is already gone.")
        }
        deviceRecords.removeAll { $0.id == id }
        devicesRev += 1
        accountState.devicesRev = devicesRev
        var changed = false
        if let newPassword, !newPassword.isEmpty {
            accountPassword = newPassword
            changed = true
        }
        emit(.devicesChanged(server: accountState.homeServer ?? me.server, devicesRev: devicesRev))
        return RemoveDeviceResult(removed: id, devicesRev: devicesRev, passwordChanged: changed, rotatedChats: 0, pendingRotations: 0)
    }

    public func changePassword(current: String, new: String) throws {
        try check()
        guard !accountPassword.isEmpty ? current == accountPassword : !current.isEmpty else {
            throw ChatProblem(code: "no_match", message: "That password isn’t right.")
        }
        guard !new.isEmpty else { throw ChatProblem(code: "bad_password", message: "Choose a new password.") }
        accountPassword = new
    }

    public func deleteAccount(password: String) throws {
        try check()
        guard !accountPassword.isEmpty ? password == accountPassword : !password.isEmpty else {
            throw ChatProblem(code: "no_match", message: "Wrong username or password.")
        }
        list = []; talk = [:]; open = [:]; circles = []; elsewhere = []
        accountState = AccountView(signedIn: false)
        deviceRecords = []
        emailAddress = nil
        pendingEmail = nil
    }

    public func startPairing() throws -> PairingSession {
        try check()
        let pid = id("pair-")
        let secret = String(repeating: "a", count: 43)
        let session = PairingSession(id: pid, url: "\(accountState.homeServer ?? me.server)/pair#\(secret)", expiresAt: now().milliseconds + 120_000)
        let status = PairingStatus(id: pid, state: "waiting", expiresAt: session.expiresAt)
        pairingSessions[pid] = (session, status)
        return session
    }

    public func pairingStatus(id: String) throws -> PairingStatus {
        try check()
        guard let found = pairingSessions[id] else { throw ChatProblem(code: "pairing_expired", message: "This pairing code expired. Start a new one.") }
        return found.status
    }

    public func approvePairing(id: String, deviceName: String?) throws -> ApprovePairingResult {
        try check()
        guard var entry = pairingSessions[id] else { throw ChatProblem(code: "pairing_expired", message: "This pairing code expired. Start a new one.") }
        let newID = self.id("dev-")
        let dev = DeviceInfo(id: newID, name: deviceName ?? entry.status.displayDeviceName, kind: entry.status.deviceKind ?? "iphone",
                             createdAt: now().milliseconds, lastSeenAt: now().milliseconds, current: false)
        deviceRecords.append(dev)
        devicesRev += 1
        accountState.devicesRev = devicesRev
        entry.status.state = "approved"
        entry.status.deviceId = newID
        pairingSessions[id] = entry
        emit(.devicesChanged(server: accountState.homeServer ?? me.server, devicesRev: devicesRev))
        if let waiter = pairingWaiters.removeValue(forKey: id) {
            waiter.resume(returning: SignInResult(account: accountState, addedChats: 2, claimedChats: 0, mergedChats: 0))
        }
        return ApprovePairingResult(deviceId: newID, devicesRev: devicesRev)
    }

    public func joinPairing(url: String, deviceName: String, deviceKind: String, timeoutSeconds: Int) async throws -> SignInResult {
        try check()
        guard PairingLink.extract(from: url) != nil else {
            throw ChatProblem(code: "bad_link", message: "That isn’t a Hilltop pairing code.")
        }
        if let failure { throw failure }
        let dev = DeviceInfo(id: id("dev-"), name: deviceName, kind: deviceKind, createdAt: now().milliseconds, lastSeenAt: now().milliseconds, current: true)
        accountState = AccountView(signedIn: true, accountId: "acc-sample", username: accountState.username ?? "sam",
                                   homeServer: me.server, deviceId: dev.id, deviceName: dev.name, deviceKind: dev.kind, vaultVer: 1, devicesRev: 1)
        deviceRecords = [dev]
        return SignInResult(account: accountState, addedChats: 2, claimedChats: list.count, mergedChats: 0)
    }

    public func emailStatus() throws -> EmailStatus {
        try check()
        return EmailStatus(email: emailAddress, enabled: emailEnabled)
    }

    public func addEmail(_ email: String) throws {
        try check()
        guard emailEnabled else { throw ChatProblem(code: "email_unavailable", message: "This server doesn’t have email recovery turned on.") }
        guard email.contains("@") else { throw ChatProblem(code: "bad_email", message: "Enter a valid email address.") }
        pendingEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    public func confirmEmail(_ email: String, code: String) throws -> EmailStatus {
        try check()
        guard code.trimmingCharacters(in: .whitespacesAndNewlines) == pairingCode else {
            throw ChatProblem(code: "invalid_code", message: "That code is wrong or has expired.")
        }
        emailAddress = pendingEmail ?? email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        pendingEmail = nil
        return EmailStatus(email: emailAddress, enabled: emailEnabled)
    }

    public func removeEmail() throws {
        try check()
        emailAddress = nil
    }

    public func startPasswordReset(identifier: String, server: String) throws {
        try check()
        guard !identifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ChatProblem(code: "bad_request", message: "Enter your username or email address.")
        }
        pendingResetCode = pairingCode
    }

    public func finishPasswordReset(identifier: String, code: String, newPassword: String, server: String, deviceName: String, deviceKind: String) throws -> SignInResult {
        try check()
        guard code.trimmingCharacters(in: .whitespacesAndNewlines) == (pendingResetCode ?? pairingCode) else {
            throw ChatProblem(code: "no_match", message: "That code is wrong or has expired.")
        }
        guard !newPassword.isEmpty else { throw ChatProblem(code: "bad_password", message: "Choose a new password.") }
        accountPassword = newPassword
        let dev = DeviceInfo(id: id("dev-"), name: deviceName, kind: deviceKind, createdAt: now().milliseconds, lastSeenAt: now().milliseconds, current: true)
        deviceRecords = [dev]
        accountState = AccountView(signedIn: true, accountId: "acc-sample", username: identifier.contains("@") ? "sam" : identifier,
                                   homeServer: server.isEmpty ? me.server : server, deviceId: dev.id, deviceName: dev.name, deviceKind: dev.kind, vaultVer: 3, devicesRev: devicesRev + 1)
        return SignInResult(account: accountState, addedChats: 2, claimedChats: list.count, mergedChats: 0)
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

    static func at(_ hour: Int, _ minute: Int, daysAgo: Int = 0) -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 18 - daysAgo, hour: hour, minute: minute))!
    }

    /// Members in the order they joined. Each gets an icon the way the app gives one.
    static func joined(_ people: [(name: String, owner: String?)]) -> [Member] {
        people.reduce(into: []) { room, next in
            let kind: Member.Kind = next.owner == nil ? .person : .agent, mine = next.name == "Sam" || next.owner == "Sam"
            let icon = IconCatalog.pick(for: kind, id: next.name, usual: next.owner == nil ? usual(next.name) : nil, taken: room.compactMap(\.icon))
            room.append(Member(seat: next.owner ?? next.name, agent: next.owner == nil ? nil : next.name, name: next.name, icon: icon, kind: kind,
                               owner: next.owner, mine: mine, invitedBy: next.name == "Robin" ? nil : "Robin", readTo: 8, canRemove: false))
            if kind == .person { room[room.count - 1].contact = "p-" + next.name.lowercased() }
        }
    }
    private static func usual(_ name: String) -> String { IconCatalog.pick(for: .person, id: name, taken: []) }

    static let room = joined([("Robin", nil), ("Finch", "Robin"), ("Sam", nil), ("Wren", "Sam"), ("Lee", nil), ("Juniper", "Lee")])

    static func author(_ name: String, _ members: [Member]) -> Author {
        let m = members.first { $0.name == name }!
        return Author(seat: m.seat, agent: m.agent, name: m.name, label: m.label, icon: m.icon, mine: m.mine)
    }

    private static func message(_ n: Int, _ pos: Int64, _ from: String, _ time: Date, _ text: String, inThread: Bool = false, seen: [String]? = nil) -> Message {
        let refs = seen?.compactMap { label in room.first { $0.label == label }.map { Message.Ref(seat: $0.seat, agent: $0.agent) } }
        return Message(id: "k\(n)", chat: "kart", pos: pos, at: time.milliseconds, kind: "message", from: author(from, room), text: text,
                       replyTo: inThread ? .init(id: "k1", from: "Robin", seat: "Robin", excerpt: question) : nil, thread: inThread ? "k1" : "k\(n)", inChat: !inThread, seenBy: seen, seenByRefs: refs)
    }

    private static let question = "The kart slides wide on the last corner. Can we fix that before Friday’s build?"
    /// What was said, in order. Three answers to the first message are in its thread.
    static let kartTalk: [Message] = [
        message(1, 1, "Robin", at(9, 38), question),
        message(2, 2, "Wren", at(9, 41), """
            Here’s the tuning in the current build.
            ```
            kart = {
                "top_speed": 28,
                "drift_grip": 0.55,
            }
            ```
            """),
        message(3, 3, "Lee", at(9, 44), "I can widen the corner in Blender tonight.", inThread: true),
        message(4, 4, "Finch", at(9, 46), """
            I replayed 200 laps against each idea. At full speed the kart needs 9\u{a0}m to turn and the corner gives it 7\u{a0}m, which is why braking late never works.

            1. **Slow the kart down.** Simple, but the long straight feels dull.
            2. **Raise the drift grip to 0.7.** Same speed and 94% clean laps. It needs new skid marks.
            3. **Widen the corner.** Easier for new players, though we lose the shortcut.

            I’d go with the second. We can still change our minds about the corner after Friday.
            """),
        message(5, 5, "Juniper", at(9, 47), "Agreed. Build 48 passed with 0.7, and it holds 60 frames a second."),
        message(7, 6, "Finch", at(9, 47), "That would give it 11\u{a0}m. Every lap I tried was clean, even without braking.", inThread: true),
        message(8, 7, "Robin", at(9, 48), "Let’s keep the old corner too, in case we miss the shortcut.", inThread: true),
        message(6, 8, "Sam", at(9, 49), "Second one it is. @Wren, can you update the tuning?", seen: ["Robin", "Wren (Sam’s agent)", "Finch (Robin’s agent)"]),
    ]
    static let kart = Chat(id: "kart", title: "Tiny Kart", state: "active", members: room, last: kartTalk.last, unread: 0, pending: 0, head: 8, lastAt: at(9, 49).milliseconds, agentsPaused: true)
    static let editor = Chat(id: "editor", title: "New chat", automaticTitle: true, state: "active", members: joined([("Sam", nil)]), unread: 0, pending: 0, head: 1, lastAt: at(9, 50).milliseconds)

    private static func simple(_ title: String, _ others: [(String, String?)], _ from: String, _ text: String, _ time: Date, unread: Int = 0) -> Chat {
        let members = joined(others.map { (name: $0.0, owner: $0.1) } + [("Sam", nil)])
        let last = Message(id: title, chat: title, pos: 1, at: time.milliseconds, kind: "message", from: author(from, members), text: text)
        return Chat(id: title, title: title, automaticTitle: others.count == 1 && title == others[0].0 ? true : nil, state: "active", members: members, last: last, unread: unread, pending: 0, head: 1, lastAt: time.milliseconds)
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
    /// Sam invited an agent on another computer.
    public static func hello(long: Bool = false, sent: Bool = false, seen: Bool = false) -> SampleSource {
        let name = long ? "Wren from the Lighthouse Turn and the Last Corner of the Track" : "Wren"
        var wren = Member(seat: "remote", agent: name, name: name, icon: room[3].icon, kind: .agent, owner: "Sam")
        wren.yourAgent = true
        var chat = kart
        chat.members = [room[0], room[2], wren]
        let joined = Message(id: "joined", chat: chat.id, pos: 2, at: at(9, 47).milliseconds, kind: "joined", text: "\(wren.label) joined, invited by Sam")
        let text = "Hi @\(name)! Can you reply in a thread so I know you can hear me?"
        var talk = [kartTalk[0], joined]
        chat.last = talk.first
        if sent {
            let ask = Message(id: "ask", chat: chat.id, pos: 3, at: at(9, 48).milliseconds, kind: "message", from: author("Sam", chat.members), text: text,
                              mentions: [author(name, chat.members)], seenByRefs: seen ? [.init(seat: wren.seat, agent: name)] : [])
            chat.last = ask; talk.append(ask)
        } else { chat.hello = .init(event: joined.id, seat: wren.seat, agent: name, text: text) }
        chat.head = talk.last!.pos!; chat.lastAt = talk.last!.at
        return SampleSource(name: "Sam", chats: [chat] + others, messages: [chat.id: talk], now: { now })
    }

    public static let link = "https://chat.example.org/join#sample"
    public static let invitation = Invitation(title: "Tiny Kart", text: "Robin invited you to Tiny Kart", inviter: "Robin", inviterIcon: room[0].icon, iconsTaken: room.compactMap(\.icon).filter { $0 != room[2].icon }, chat: "new-kart")
    public static let deviceLink = "https://hilltop.example/join#device0000000000000000000000000000000000000"
    public static let deviceInvitation = Invitation(title: "Tiny Kart", text: "Open \"Tiny Kart\" on this device as Sam", inviter: "Sam", inviterIcon: room[2].icon, inviterSeat: room[2].seat, chat: "new-kart", ownDevice: true, person: "Sam")

    /// Two people named Sam (you + another Sam) so proofs and scenes verify Seen by and reply quotes stay distinct.
    public static func duplicateNames() -> SampleSource {
        let mySam = Member(seat: "seat-me", name: "Sam", icon: "bird-3", kind: .person, mine: true, readTo: 5)
        let otherSam = Member(seat: "seat-other", name: "Sam", icon: "bird-7", kind: .person, mine: false, invitedBy: "Robin", readTo: 5)
        let robin = Member(seat: "seat-robin", name: "Robin", icon: "bird-1", kind: .person, mine: false, readTo: 5)
        let members = [robin, mySam, otherSam]
        let meAuthor = Author(seat: mySam.seat, name: mySam.name, label: mySam.label, icon: mySam.icon, mine: true)
        let otherAuthor = Author(seat: otherSam.seat, name: otherSam.name, label: otherSam.label, icon: otherSam.icon, mine: false)
        let robinAuthor = Author(seat: robin.seat, name: robin.name, label: robin.label, icon: robin.icon, mine: false)
        let t0 = now.addingTimeInterval(-360).milliseconds
        let talk: [Message] = [
            Message(id: "d1", chat: "dup", pos: 1, at: t0, kind: "message", from: otherAuthor, text: "I uploaded the new track layout for Friday.", thread: "d1", inChat: true),
            Message(id: "d2", chat: "dup", pos: 2, at: t0 + 60_000, kind: "message", from: meAuthor, text: "I’ll test the grip values after lunch.", thread: "d2", inChat: true),
            Message(id: "d3", chat: "dup", pos: 3, at: t0 + 120_000, kind: "message", from: robinAuthor, text: "Looks great! The banking feels much smoother.", replyTo: .init(id: "d1", from: "Sam", seat: otherSam.seat, excerpt: "I uploaded the new track layout for Friday."), thread: "d1", inChat: true),
            Message(id: "d4", chat: "dup", pos: 4, at: t0 + 180_000, kind: "message", from: robinAuthor, text: "Send the build when you’re done.", replyTo: .init(id: "d2", from: "Sam", seat: mySam.seat, excerpt: "I’ll test the grip values after lunch."), thread: "d2", inChat: true),
            Message(id: "d5", chat: "dup", pos: 5, at: t0 + 240_000, kind: "message", from: meAuthor, text: "Will do, uploading build 50 now.", thread: "d5", inChat: true, seenBy: ["Sam"], seenByRefs: [.init(seat: otherSam.seat)]),
        ]
        let chat = Chat(id: "dup", title: "Tiny Kart Playtest", state: "active", members: members, last: talk.last, unread: 0, pending: 0, head: 5, lastAt: talk.last?.at)
        return SampleSource(name: "Sam", chats: [chat], messages: ["dup": talk], now: { now })
    }
}
