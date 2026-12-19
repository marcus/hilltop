import Foundation
import Observation

/// Everything the views read and change.
@MainActor @Observable
public final class ChatStore {
    public enum Phase: Equatable { case loading, ready, failed(String) }
    public enum AddPopover: Equatable { case both, invite, agent }

    /// Opening a link, from the moment it arrives until you're in.
    public struct Joining: Equatable {
        public var link: String
        public var invitation: Invitation?
        public var icon = ""
        public var busy = false
        public var problem: String?
    }

    public private(set) var phase = Phase.loading
    public private(set) var chats: [Chat] = [] { didSet { edits += 1 } }
    public private(set) var messages: [Chat.ID: [Message]] = [:]
    public private(set) var hasEarlier: [Chat.ID: Bool] = [:]
    /// Where the line above new messages goes, fixed when the chat is opened.
    public private(set) var newFrom: [Chat.ID: Int64] = [:]
    public private(set) var links: [Chat.ID: [InviteLink]] = [:]
    public private(set) var attention: [Chat.ID: Attention] = [:]
    /// Nil where there are no notifications, as in a build from source.
    public var permission: NoticePermission?
    /// Your name and usual icon, as the command keeps them.
    public private(set) var profile = Profile(name: "", server: "")
    public private(set) var offlineServers: Set<String> = []
    public var selection: Chat.ID? { didSet { if selection != oldValue { opened(); looked() } } }
    public var search = ""
    /// An iPhone rests on its list, with no chat open. A Mac always has one open beside it.
    public var restsOnList = false
    public var keep: Keepsake { didSet { if keep != oldValue { scheduleSave() } } }
    public var joining: Joining? { didSet { if joining == nil { looked() } } }
    /// Moving through the list with the arrow keys, which keeps the keyboard there instead of in the message box.
    public var browsing = false
    /// Naming a new chat.
    public var starting = false { didSet { if !starting { looked() } } }
    public private(set) var isStarting = false
    public var showsInfo = false { didSet { if showsInfo { refreshLinks(); refreshAttention() } } }
    public var adding: AddPopover?
    /// A request from a reply to show the message it answers.
    var original: Message.ID?
    /// The last thing that went wrong, shown until the next action.
    public var problem: String?
    /// The window is in front, so what is on screen is being read.
    public var isWatching = false { didSet { if isWatching { markRead(); looked() } } }
    /// Choosing files to send.
    public var attaching = false
    /// A picture seen up close, over everything else.
    public var viewing: Viewing? { didSet { if viewing == nil { looked() } } }
    public let files: FileShelf
    /// Fixed in renders so that they repeat.
    public var now: () -> Date = Date.init

    /// Shows notifications. Nil in tests and renders.
    @ObservationIgnored public var notifier: (any Notifying)?
    @ObservationIgnored public weak var updater: (any Updating)?
    public var update = AppUpdate.off

    let source: ChatSource
    private let file: URL?
    /// Holds copies of files waiting to be sent.
    let room: URL
    private var listening: Task<Void, Never>?
    private var saving: Task<Void, Never>?
    private var reloading: Set<Chat.ID> = []
    private var reloadAgain: Set<Chat.ID> = []
    private var atBottom = true
    /// Counts changes to `chats`, to notice one made while waiting for the list.
    @ObservationIgnored private var edits = 0
    private var iconsAsked: Set<String> = []
    /// For each message on its way out, the messages that were already here.
    private var known: [Message.ID: Set<Message.ID>] = [:]
    // Only live arrivals get a timestamp. Keep it across the handoff from
    // a local placeholder to the command's answer, never across chat switches.
    @ObservationIgnored private(set) var arrival: (id: Message.ID, at: ContinuousClock.Instant)?
    @ObservationIgnored private var lastDelivery: ContinuousClock.Instant?
    static let page = 100

    public init(source: ChatSource, file: URL? = nil) {
        self.source = source; self.file = file; files = FileShelf(source: source)
        room = (file?.deletingLastPathComponent() ?? FileManager.default.temporaryDirectory.appendingPathComponent("Hilltop-" + UUID().uuidString)).appendingPathComponent("waiting")
        keep = Keepsake.load(file)
        for (chat, list) in keep.files { keep.files[chat] = list.filter { FileManager.default.fileExists(atPath: place($0).path) } }
        files.tidying = FileShelf.tidy(room, keeping: Set(keep.files.values.joined().map(\.id)))
    }

    public var selected: Chat? { chats.first { $0.id == selection } }
    public var unreadTotal: Int { chats.filter(\.isActive).reduce(0) { $0 + max($1.unread, $1.markedUnread == true ? 1 : 0) } }
    public var isOffline: Bool { !offlineServers.isEmpty }
    var visibleChats: [Chat] {
        let q = search.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? chats : chats.filter { c in
            c.title.localizedCaseInsensitiveContains(q) || c.members.contains { $0.name.localizedCaseInsensitiveContains(q) }
        }
    }
    /// Nothing here yet, so the window greets instead of showing an empty list.
    var isNew: Bool { phase == .ready && chats.isEmpty }

    // MARK: Loading and listening

    public func run() async {
        wanted = true; cameBack = now()
        // You've seen what was below the line from last time.
        if let id = selection { newFrom[id] = nil }
        await load()
        // You can leave the app while the list is on its way.
        guard wanted else { return }
        listening?.cancel()
        listening = Task { [weak self, source] in
            var pause = 1.0
            while !Task.isCancelled {
                for await event in source.events() {
                    pause = 1
                    guard let self, !Task.isCancelled else { return }
                    await self.apply(event)
                }
                try? await Task.sleep(for: .seconds(pause))
                pause = min(pause * 2, 30)
            }
        }
    }

    /// When listening was last asked for. What was said before then was missed.
    @ObservationIgnored private var cameBack = Date.distantPast
    /// Listening was asked for and not called off since.
    @ObservationIgnored private var wanted = false
    public func stop() { wanted = false; listening?.cancel(); listening = nil; saveNow() }

    public func load() async {
        do {
            meet(try await source.profile())
            // You can start or join while the list is on its way. An answer from before that would lose the new chat.
            var before: Int, list: [Chat]
            repeat { before = edits; list = try await source.chats() } while edits != before
            chats = sorted(list)
            phase = .ready
            if selected == nil { selection = chats.contains { $0.id == keep.selection } ? keep.selection : restsOnList ? nil : chats.first?.id }
            giveIcons()
            if let id = selection { await reload(id) }
        } catch { if phase != .ready { phase = .failed(ChatProblem.of(error).message) } }
    }

    func apply(_ event: ChatEvent) async {
        switch event {
        case .ready: await load()
        case .message(let m):
            insert(m)
        case .changed(let chat):
            update(chat)
            if chat.id == selection { await reload(chat.id) } else { messages[chat.id] = nil }
        case .wake(let id, let wake):
            if isLooking(at: id) { return }
            if let notice = Notice(id, wake) { notifier?.show(notice) }
        case .connection(let server, let online):
            if online { offlineServers.remove(server); files.tryAgain() } else { offlineServers.insert(server) }
        case .progress(let progress): files.sent(progress)
        }
    }

    /// Pinned chats hold their places at the top. The rest go by what happened last.
    private func sorted(_ list: [Chat]) -> [Chat] {
        list.filter(\.isPinned).sorted { ($0.pinnedAt ?? 0, $0.id) < ($1.pinnedAt ?? 0, $1.id) }
            + list.filter { !$0.isPinned }.sorted { ($0.lastAt ?? 0, $0.id) > ($1.lastAt ?? 0, $1.id) }
    }

    /// An answer and an event can pass each other. The older one would bring back a chat you just left.
    private func isOlder(_ chat: Chat) -> Bool {
        guard let shown = chats.first(where: { $0.id == chat.id })?.changed, let changed = chat.changed else { return false }
        return changed < shown
    }

    /// Takes your name and icon from the command, which may have changed them while the app was closed or beside it.
    private func meet(_ fresh: Profile) {
        // A name being typed to join or start with stays as it is.
        let first = phase != .ready, changed = fresh.name != profile.name && joining == nil && !starting
        if !fresh.name.isEmpty, first || changed || keep.name.isEmpty { keep.name = fresh.name }
        profile = fresh
    }
    func refreshProfile() async { if let fresh = try? await source.profile() { meet(fresh) } }

    private func update(_ chat: Chat) {
        if isOlder(chat) { return }
        // Your own name or icon changed, perhaps from a command line.
        if let me = chat.me, let was = chats.first(where: { $0.id == chat.id })?.me, (me.name, me.icon) != (was.name, was.icon) { Task { await refreshProfile() } }
        chats = sorted(chats.filter { $0.id != chat.id } + [chat])
        // The first chat can come from a command line while the window is still greeting you.
        if selection == nil, !restsOnList { selection = chat.id }
        giveIcons()
        if showsInfo, chat.id == selection { refreshLinks(); refreshAttention() }
        if chat.id == selection { markMissed(); markRead() }
    }

    /// What was said while nobody was listening starts below a line, also in the chat that was open all along.
    /// It can come with the list or one by one after you're back, so what counts is when it was said.
    /// The first one puts the line there, and it stays while the rest arrive and are read.
    private func markMissed() {
        guard let chat = selected, chat.isActive, newFrom[chat.id] == nil, chat.unread > 0, let me = chat.me,
              let first = messages[chat.id]?.first(where: { ($0.pos ?? 0) > me.readTo && $0.isTalk && $0.from?.isMe != true }), first.date < cameBack else { return }
        newFrom[chat.id] = me.readTo
    }

    private func received(_ m: Message) {
        guard selection == m.chat, atBottom, !starting, joining == nil else { return }
        let time = ContinuousClock.now
        defer { lastDelivery = time }
        // Don't replay a burst of messages while catching up.
        if m.from?.isMe != true, let lastDelivery, lastDelivery.duration(to: time) < .milliseconds(200) { return }
        arrival = (m.id, time)
    }

    func remove(_ m: Message) { messages[m.chat]?.removeAll { $0.id == m.id } }
    func insert(_ m: Message) {
        files.arrived(m)
        // A chat that isn't loaded is read whole when it is opened.
        guard var list = messages[m.chat] else { return }
        if let i = list.firstIndex(where: { $0.id == m.id }) {
            list[i] = m
        } else {
            if m.from?.isMe != true { received(m) }
            // Streamed entries normally arrive in order. Only sort if a
            // pending message or an older entry could change that order.
            if let pos = m.pos, let last = list.last?.pos, pos > last {
                messages[m.chat]?.append(m)
                return
            }
            list.append(m)
        }
        messages[m.chat] = Self.ordered(list)
        settle(m.chat)
    }

    /// Takes away each placeholder whose message has arrived, whichever way it came.
    private func settle(_ id: Chat.ID) {
        guard !known.isEmpty else { return }
        for place in messages[id] ?? [] where place.isPlaceholder {
            guard let before = known[place.id], let real = messages[id]?.first(where: {
                !$0.isPlaceholder && !before.contains($0.id) && $0.from?.isMe == true && $0.text == place.text && $0.files?.map(\.size) == place.files?.map(\.size)
            }) else { continue }
            files.carry(place, to: real)
            messages[id]?.removeAll { $0.id == place.id }
            if arrival?.id == place.id { arrival?.id = real.id }
            known[place.id] = nil
            // One message answers for one placeholder, so saying the same thing twice shows twice.
            for other in known.keys { known[other]?.insert(real.id) }
        }
    }

    /// In the chat's order, then what is still waiting to go.
    static func ordered(_ list: [Message]) -> [Message] {
        list.enumerated().sorted { a, b in
            let x = a.element.pos ?? .max, y = b.element.pos ?? .max
            return x == y ? (a.element.at, a.offset) < (b.element.at, b.offset) : x < y
        }.map(\.element)
    }

    /// Fetches what is on screen. Overlapping requests for one chat become one more afterwards.
    func reload(_ id: Chat.ID) async {
        guard !reloading.contains(id) else { reloadAgain.insert(id); return }
        reloading.insert(id)
        repeat {
            reloadAgain.remove(id)
            if let fresh = try? await source.messages(id, before: nil, limit: Self.page) {
                let now = messages[id] ?? [], first = fresh.compactMap(\.pos).min() ?? 0
                // Earlier pages stay, as long as they still meet the newest one.
                let meets = now.contains { ($0.pos ?? -1) >= first }
                let earlier = fresh.count >= Self.page && meets ? now.filter { ($0.pos ?? .max) < first } : []
                // Words on their way out stay until the command knows about them.
                messages[id] = earlier + fresh + now.filter(\.isPlaceholder)
                if earlier.isEmpty { hasEarlier[id] = fresh.count >= Self.page }
                settle(id)
            }
        } while reloadAgain.contains(id)
        reloading.remove(id)
        if id == selection { markMissed(); markRead() }
    }

    /// When following a reply, gather the intervening pages before changing
    /// the transcript so it only has to lay out and scroll once.
    func loadEarlier(_ id: Chat.ID, through target: Message.ID? = nil) async {
        guard var first = messages[id]?.first(where: { $0.pos != nil })?.pos else { return }
        if let target, messages[id]?.contains(where: { $0.id == target }) == true { return }
        var pages: [[Message]] = []
        let limit = target == nil ? Self.page : 1000
        repeat {
            guard let page = try? await source.messages(id, before: first, limit: limit),
                  !Task.isCancelled, id == selection else { return }
            pages.append(page)
            guard let target, page.count == limit, !page.contains(where: { $0.id == target }),
                  let next = page.first?.pos, next < first else { break }
            first = next
        } while true
        let known = Set((messages[id] ?? []).map(\.id))
        messages[id] = pages.reversed().joined().filter { !known.contains($0.id) } + (messages[id] ?? [])
        hasEarlier[id] = pages.last?.count == limit
    }

    private func opened() {
        problem = nil; adding = nil; original = nil; viewing = nil; atBottom = true
        arrival = nil; lastDelivery = nil
        guard let id = selection else { if restsOnList { keep.selection = nil }; return }
        starting = false
        keep.selection = id
        if let chat = selected, let me = chat.me, chat.unread > 0 { newFrom[id] = me.readTo } else { newFrom[id] = nil }
        if showsInfo { refreshLinks(); refreshAttention() }
        if messages[id] == nil { Task { await reload(id) } } else { markRead() }
    }

    /// Opens a chat from its notification.
    public func open(notified id: Chat.ID) { if chats.contains(where: { $0.id == id }) { show(id) } }
    func show(_ id: Chat.ID) { joining = nil; starting = false; browsing = false; selection = id; unmark(id) }

    /// Opens the chat above or below in the list.
    public func step(_ by: Int, browsing: Bool = false) {
        self.browsing = browsing
        let list = visibleChats
        guard !list.isEmpty else { return }
        let i = list.firstIndex { $0.id == selection } ?? (by > 0 ? -1 : list.count)
        selection = list[min(max(i + by, 0), list.count - 1)].id
        if let selection { unmark(selection) }
    }

    // MARK: Reading

    /// Reading something is enough to mark it read: the window is in front and scrolled to the newest message.
    func scrolled(toBottom: Bool) { atBottom = toBottom; if toBottom { markRead() } }

    public func isLooking(at id: Chat.ID) -> Bool { isWatching && selection == id && joining == nil && !starting }
    /// Seeing the chat answers its notification.
    private func looked() { if let id = selection, isLooking(at: id) { notifier?.clear(id) } }

    /// The latest reading on its way. A mark made now waits for it, or it would be taken away again.
    @ObservationIgnored private var reading: Task<Void, Never>?
    private func markRead() {
        guard isWatching, atBottom, joining == nil, !starting, let chat = selected, chat.isActive, let me = chat.me, messages[chat.id] != nil,
              chat.head > me.readTo else { return }
        reading = Task { if let after = try? await source.read(chat.id, to: chat.head) { merge(after) } }
    }

    /// Going to a chat answers the reminder to come back to it. A chat marked while it is open keeps its mark until then.
    private func unmark(_ id: Chat.ID) { if let chat = chats.first(where: { $0.id == id }), chat.markedUnread == true { setRead(id, true) } }

    func setRead(_ id: Chat.ID, _ read: Bool) {
        guard let chat = chats.first(where: { $0.id == id }), chat.isActive else { return }
        if read { notifier?.clear(id) }
        change { [source, reading] in
            if read { return try await source.read(id, to: nil) }
            await reading?.value
            return try await source.markUnread(id)
        }
    }

    func setPinned(_ id: Chat.ID, _ on: Bool) { change { [source] in try await source.pin(id, on) } }

    /// For everyone in the chat.
    public func setPaused(_ id: Chat.ID, _ on: Bool) { change { [source] in try await source.pause(id, on) } }

    private func change(_ work: @escaping @Sendable () async throws -> Chat) {
        problem = nil
        Task { do { merge(try await work()) } catch { problem = ChatProblem.of(error).message } }
    }

    /// Takes a reply from the command without letting an older answer undo a newer event.
    private func merge(_ chat: Chat) {
        if isOlder(chat) { return }
        if let old = chats.first(where: { $0.id == chat.id }), old.head > chat.head, old.isActive { return }
        chats = sorted(chats.filter { $0.id != chat.id } + [chat])
    }

    // MARK: Talking

    public func send() async {
        guard let chat = selected, chat.isActive, let me = chat.me else { return }
        // A picture pasted a moment ago goes with the words.
        await files.copying[chat.id]?.value
        let text = keep.drafts[chat.id] ?? "", reply = keep.replies[chat.id], carried = waiting(in: chat.id)
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !carried.isEmpty else { return }
        problem = nil
        // On screen at once. The command may be waiting on a slow connection.
        let quoted = reply.flatMap { id in messages[chat.id]?.first { $0.id == id } }
        let placeholder = Message(id: Message.placeholder + UUID().uuidString, chat: chat.id, at: now().milliseconds, kind: "message",
                                  from: Author(seat: me.seat, name: me.name, label: me.label, icon: me.icon, mine: true), text: text.printable(lines: true),
                                  replyTo: quoted.map { .init(id: $0.id, from: $0.from?.label, excerpt: $0.gist) }, pending: true,
                                  files: carried.isEmpty ? nil : carried.map(\.attachment), summary: Message.summary(carried.map(\.attachment)))
        known[placeholder.id] = Set((messages[chat.id] ?? []).map(\.id))
        received(placeholder)
        messages[chat.id, default: []].append(placeholder)
        keep.drafts[chat.id] = nil; keep.replies[chat.id] = nil; keep.files[chat.id] = nil
        newFrom[chat.id] = nil
        do {
            let sent = carried.isEmpty ? try await source.send(text, to: chat.id, replyingTo: reply)
                : try await source.send(text, files: carried.map(place), to: chat.id, replyingTo: reply)
            files.carry(placeholder, to: sent); drop(carried)
            messages[chat.id]?.removeAll { $0.id == placeholder.id }
            if known.removeValue(forKey: placeholder.id) != nil { for other in known.keys { known[other]?.insert(sent.id) } }
            if arrival?.id == placeholder.id { arrival?.id = sent.id }
            insert(sent)
            // You're now waiting for an answer, so this is when being told about one makes sense. macOS asks only once.
            if !chat.isJustYou { notifier?.ask() }
        } catch {
            // Give the words and files back, before anything added since.
            messages[chat.id]?.removeAll { $0.id == placeholder.id }
            known[placeholder.id] = nil
            keep.drafts[chat.id] = [text, keep.drafts[chat.id] ?? ""].filter { !$0.isEmpty }.joined(separator: "\n")
            keep.replies[chat.id] = keep.replies[chat.id] ?? reply
            if !carried.isEmpty { keep.files[chat.id] = carried + waiting(in: chat.id) }
            problem = ChatProblem.of(error).message
        }
    }

    public func reply(to id: Message.ID?) { browsing = false; if let chat = selection { keep.replies[chat] = id } }

    /// Answers the newest message, then the one before it each time it is asked again.
    public func replyToPrevious() {
        guard let chat = selected, chat.isActive else { return }
        let talk = (messages[chat.id] ?? []).filter { $0.isTalk && $0.pos != nil }
        let i = talk.firstIndex { $0.id == keep.replies[chat.id] } ?? talk.count
        if i > 0 { browsing = false; keep.replies[chat.id] = talk[i - 1].id }
    }

    // MARK: Starting and joining

    /// The one you chose for every chat, or the last you chose for any. Someone who started from a command line has one in their chats.
    var knownIcon: String? {
        [profile.icon, keep.icon].compactMap { $0 }.first { !$0.isEmpty } ?? chats.lazy.filter(\.isActive).compactMap(\.me?.icon).first { !$0.isEmpty }
    }
    /// The icon you usually have, chosen once.
    func usualIcon() -> String {
        if let knownIcon { return knownIcon }
        let icon = IconCatalog.pick(for: .person, id: UUID().uuidString, taken: [])
        keep.icon = icon
        return icon
    }

    public func beginStarting() { joining = nil; starting = true; problem = nil }

    public func start() async {
        let title = keep.newTitle.trimmingCharacters(in: .whitespacesAndNewlines), name = keep.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !isStarting else { return }
        isStarting = true; problem = nil
        defer { isStarting = false }
        do {
            try await introduce(name)
            let chat = try await source.start(title, name: name, icon: usualIcon())
            keep.newTitle = ""
            enter(chat)
        } catch { problem = ChatProblem.of(error).message }
    }

    /// Finds the link in what was sent, which may have words around it. The web page can also wrap one in the app's own scheme. Anything else is ignored.
    public nonisolated static func link(in text: String) -> String? {
        guard let found = text.range(of: ##"https?://[^\s<>"#?]*/join#[A-Za-z0-9_-]+"##, options: .regularExpression) else { return nil }
        return String(text[found])
    }

    private static let badLink = "That isn’t a Hilltop link. Copy the whole link and try again."

    /// Every link ends in 32 random bytes, which is 43 characters. Fewer means it is still being typed.
    nonisolated static func isWhole(_ text: String) -> Bool { link(in: text).flatMap(URL.init(string:))?.fragment.map { $0.count >= 43 } ?? false }

    public func open(link: String) async {
        guard let link = Self.link(in: link) else {
            joining = Joining(link: "", problem: Self.badLink)
            return
        }
        starting = false; problem = nil
        joining = Joining(link: link, busy: true)
        do {
            let invitation = try await source.look(at: link)
            guard joining?.link == link else { return }
            if chats.contains(where: { $0.id == invitation.chat && $0.isActive }) { joining = nil; selection = invitation.chat; return }
            joining = Joining(link: link, invitation: invitation,
                              icon: IconCatalog.pick(for: .person, id: link, usual: usualIcon(), taken: (invitation.iconsTaken ?? []) + [invitation.face]))
        } catch {
            guard joining?.link == link else { return }
            let problem = ChatProblem.of(error)
            joining = Joining(link: link, problem: problem.code == "bad_link" ? Self.badLink : problem.message)
        }
    }

    public func join() async {
        guard var j = joining, j.invitation != nil, !j.busy else { return }
        let name = keep.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        j.busy = true; j.problem = nil; joining = j
        do {
            try await introduce(name)
            var chat = try await source.join(j.link, name: name, icon: j.icon)
            // The invitation may be days old. Go by who is here now.
            let taken = chat.others.compactMap(\.icon)
            if taken.contains(j.icon) {
                let free = IconCatalog.pick(for: .person, id: chat.me?.id ?? name, taken: taken)
                chat = (try? await source.setIcon(free, in: chat.id, agent: nil)) ?? chat
            }
            enter(chat)
        } catch {
            j.busy = false; j.problem = ChatProblem.of(error).message; joining = j
        }
    }

    /// The first name you give is yours everywhere. Once you're in a chat, another one is only for the chat you give it to.
    private func introduce(_ name: String) async throws {
        guard profile.name.isEmpty || !chats.contains(where: \.isActive) else { return }
        try await source.setName(name)
        profile.name = name
    }

    private func enter(_ chat: Chat) {
        update(chat)
        if !profile.name.isEmpty { keep.name = profile.name }
        joining = nil; starting = false; browsing = false; search = ""
        selection = chat.id
    }

    /// Agents join from a command line, which has no pictures to choose from. Yours get one here.
    private func giveIcons() {
        for chat in chats where chat.isActive {
            for m in chat.members where m.mine == true && (m.icon ?? "").isEmpty && iconsAsked.insert(chat.id + m.id).inserted {
                let icon = chat.icons[m.id]!
                Task { if let after = try? await source.setIcon(icon, in: chat.id, agent: m.agent) { merge(after) } }
            }
        }
    }

    // MARK: Notifications

    private func refreshAttention() { if selected?.isActive == true { changeAttention(nil) } }
    func changeAttention(_ change: AttentionChange?) {
        guard let id = selection else { return }
        Task {
            do { attention[id] = try await source.attention(in: id, change) } catch { if change != nil { problem = ChatProblem.of(error).message } }
        }
        // Choosing to be told about something is another good moment to ask.
        if case .mode(let mode) = change, mode != "nothing" { notifier?.ask() }
    }

    // MARK: You

    /// What is wrong with the name you're changing to.
    private(set) var nameProblem: String?
    /// You typed in the name just now. One left over from before you quit waits for you, and isn't used until you say so.
    @ObservationIgnored private var namedNow = false
    public func draftMyName(_ name: String?) {
        let draft = name == profile.name ? nil : name
        guard draft != keep.myName else { return }
        keep.myName = draft; namedNow = draft != nil; nameProblem = nil
    }

    /// Changes your name in every chat.
    public func useMyName() async {
        guard let draft = keep.myName else { return }
        namedNow = false
        let name = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        // You may have typed on while it was saved.
        func done() { if keep.myName == draft { keep.myName = nil } }
        guard !name.isEmpty, name != profile.name else { return done() }
        do { try await source.setName(name) } catch {
            if keep.myName == draft { nameProblem = ChatProblem.of(error).message }
            return
        }
        profile.name = name; keep.name = name; done()
        await load()
    }
    /// When you leave the field or close Settings.
    func finishMyName() async { if namedNow { await useMyName() } }
    func setUsualIcon(_ icon: String) async -> String? {
        do { try await source.setUsualIcon(icon) } catch { return ChatProblem.of(error).message }
        profile.icon = icon
        await load()
        return nil
    }

    // MARK: People and the chat itself

    public func setIcon(_ icon: String) async {
        guard let chat = selected else { return }
        keep.icon = icon
        await change { try await self.source.setIcon(icon, in: chat.id, agent: nil) }
    }
    /// The names on their way. Leaving the field and closing Chat Info can both ask for the same one.
    @ObservationIgnored private var renaming: [Chat.ID: String] = [:]
    public func rename(_ id: Chat.ID? = nil, to title: String) async {
        guard let chat = id.map({ id in chats.first { $0.id == id } }) ?? selected, title != chat.savedTitle, renaming[chat.id] != title,
              !title.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        renaming[chat.id] = title
        defer { if renaming[chat.id] == title { renaming[chat.id] = nil } }
        await change {
            let renamed = try await self.source.rename(chat.id, to: title)
            if self.keep.nameDrafts[chat.id] == title { self.keep.nameDrafts[chat.id] = nil }
            return renamed
        }
    }
    public func leave() async {
        guard let chat = selected, chat.isActive else { return }
        showsInfo = false
        await change { try await self.source.leave(chat.id) }
    }
    public func remove(_ member: Member) async {
        guard let chat = selected else { return }
        await change { [source] in
            member.isMyAgent ? try await source.dismiss(agent: member.agent ?? member.name, from: chat.id) : try await source.remove(seat: member.seat, from: chat.id)
        }
    }
    public func forget() async {
        guard let chat = selected, !chat.isActive else { return }
        do {
            try await source.forget(chat.id)
            chats.removeAll { $0.id == chat.id }; messages[chat.id] = nil
            keep.drafts[chat.id] = nil; keep.replies[chat.id] = nil; keep.nameDrafts[chat.id] = nil
            drop(waiting(in: chat.id)); keep.files[chat.id] = nil
            selection = restsOnList ? nil : chats.first?.id
        } catch { problem = ChatProblem.of(error).message }
    }

    private func change(_ act: () async throws -> Chat) async {
        problem = nil
        do { let chat = try await act(); update(chat); await reload(chat.id) } catch { problem = ChatProblem.of(error).message }
    }

    /// Makes a link. Nothing is made until someone asks to copy or share one.
    public func makeLink(sharingEverything: Bool) async -> InviteLink? {
        guard let chat = selected else { return nil }
        problem = nil
        do {
            let link = try await source.invite(to: chat.id, sharingEverything: sharingEverything)
            refreshLinks()
            return link
        } catch { problem = ChatProblem.of(error).message; return nil }
    }
    public func agentPrompt(onAnotherComputer: Bool) async -> String? {
        guard let chat = selected else { return nil }
        problem = nil
        do {
            let text = try await source.agentPrompt(for: chat.id, onAnotherComputer: onAnotherComputer)
            refreshLinks()
            return text
        } catch { problem = ChatProblem.of(error).message; return nil }
    }
    public func revoke(_ link: InviteLink) async {
        guard let chat = selected else { return }
        do { try await source.revoke(link.id, in: chat.id); links[chat.id]?.removeAll { $0.id == link.id } } catch { problem = ChatProblem.of(error).message }
        refreshLinks()
    }
    private func refreshLinks() {
        guard let id = selection, selected?.isActive == true else { return }
        Task { if let all = try? await source.links(in: id) { links[id] = all.filter { $0.state == "open" } } }
    }

    // MARK: Remembering

    private func scheduleSave() {
        saving?.cancel()
        saving = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { self?.saveNow() }
        }
    }
    @discardableResult public func saveNow() -> Bool { saving?.cancel(); return keep.save(file) }

    /// Quits, installs the update and opens again. Unsent words come back as they were.
    public func restartToUpdate() {
        guard update.isReady else { return }
        if namedNow { Task { await finishMyName(); restartToUpdate() }; return }
        if saveNow() { updater?.restart() } else { problem = "Hilltop couldn’t save your drafts, so it didn’t restart. Check that your disk isn’t full and try again." }
    }
}
