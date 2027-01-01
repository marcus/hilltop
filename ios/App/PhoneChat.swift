import SwiftUI

/// One chat: what was said, and the box to say something in.
struct PhoneChat: View {
    @Environment(\.theme) private var theme
    @Environment(\.motion) private var motion
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Bindable var store: ChatStore
    let id: Chat.ID
    @State private var underHeader = false
    @State private var wasEmpty = false

    var body: some View {
        if let chat = store.chat(id) { content(chat) } else { Color(theme.page).ignoresSafeArea() }
    }

    private func content(_ chat: Chat) -> some View {
        let talk = store.messages[id] ?? []
        let said = talk.contains(where: \.isTalk), empty = chat.isJustYou && !said
        return ZStack {
            Color(theme.page).ignoresSafeArea()
            if !empty { Transcript(store: store, chat: chat, underHeader: $underHeader) }
            if empty || wasEmpty && !said && !motion.reduced { JustYou(store: store, chat: chat).allowsHitTesting(empty).accessibilityHidden(!empty) }
        }
        .animation(motion.quick, value: [empty, wasEmpty])
        .modifier(Meets(empty: empty, said: said, wasEmpty: $wasEmpty))
        .safeAreaBar(edge: .bottom) {
            if chat.canWrite { PhoneComposer(store: store, chat: chat) } else { Ended(store: store, chat: chat) }
        }
        .modifier(OverTheBox())
        // For the menu on a thread's back button. Here the one below is shown.
        .navigationTitle(chat.title).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                let overContent = !empty && underHeader
                // To everyone in its group and all its chats. The chat with one person has only its own page.
                let group = chat.isDirect ? nil : store.group(of: chat), only = group.flatMap(store.only(in:)) != nil
                let under = only ? group?.counted : store.groupTitle(beside: chat)
                let pill = Button { if let group { store.showInfo(ofGroup: group.id) } else { store.showsInfo = true } } label: {
                    VStack(spacing: 0) {
                        Text(only ? group?.title ?? "" : chat.title).font(.heading).foregroundStyle(Color(theme.ink))
                        if let under { Text(under).font(.detail).foregroundStyle(Color(theme.secondary)) }
                    }
                    .lineLimit(1).padding(.horizontal, 12).padding(.vertical, under == nil ? 6 : 4)
                }
                .buttonStyle(.plain).accessibilityAddTraits(.isHeader).accessibilityHint(group == nil ? "Opens Chat Info" : "Shows its people and chats")
                if solid {
                    pill.background(Color(theme.page).opacity(overContent ? 1 : 0), in: Capsule())
                        .animation(motion.quick, value: overContent)
                } else {
                    pill.glassEffect(overContent ? .regular.interactive() : .identity, in: Capsule())
                        .animation(motion.quick, value: overContent)
                }
            }
            if chat.isActive {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { store.add(to: chat) } label: { ChatSymbol.invite }.accessibilityLabel("Add People").tint(Color(theme.ink))
                }
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
            }
            // Where Add People is once you're in it.
            if chat.isOpen {
                ToolbarItem(placement: .topBarTrailing) { Button("Join") { Task { await store.joinOpen() } }.fontWeight(.semibold).buttonStyle(.glassProminent).tint(Color(theme.button)) }
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { store.showsInfo = true } label: { ChatSymbol.info }.accessibilityLabel("Chat Info").tint(Color(theme.ink))
            }
        }
        .sheet(isPresented: $store.showsInfo) { PhoneInfo(store: store, chat: chat) }
    }
}

/// What was said in the chat, or in one thread.
struct Transcript: View {
    @Environment(\.theme) private var theme
    @Environment(\.motion) private var motion
    @Environment(\.dynamicTypeSize) private var type
    @Bindable var store: ChatStore
    let chat: Chat
    var thread: Message.ID?
    var underHeader: Binding<Bool>? = nil
    @State private var atBottom: Bool
    /// The last lines nearly show. The button that goes there would only cover them, unless something is new.
    @State private var nearlyThere = true
    /// Goes up when a message has waited a minute for an agent it names.
    @State private var looks = 0
    /// Stays at the end while words arrive, the keyboard opens or the box grows, until you scroll away yourself.
    @State private var follows: Bool
    /// The message you opened a long block in. The rest of it goes under what you're reading, until you scroll.
    @State private var growsDown: Message.ID?
    /// Where you were reading when you left, or when the window got another layout. It stays there until you scroll.
    @State private var goesOn: ChatStore.Reading?
    @State private var rows = Rows()
    /// How far the end has come up under answers in all, and how much of that you have seen.
    @State private var dropped: CGFloat = 0
    @State private var settled: CGFloat = 0
    /// The message VoiceOver is at, for one you went to.
    @AccessibilityFocusState private var heard: Message.ID?
    private static let end = "end"
    private var place: String { ChatStore.place(chat.id, thread) }
    private var talk: [Message] { store.messages[place] ?? [] }
    /// More was said after what is loaded, because you went to a message far back.
    private var hasLater: Bool { store.hasLater[place] == true }
    private var icon: CGFloat { thread == nil ? PhoneMessage.icon : 28 }
    /// Where the words start. Very large text takes the whole width.
    private var indent: CGFloat { type.isAccessibilitySize ? 0 : icon + PhoneMessage.gutter }
    /// The newest few threads with something new. Their messages may be a long way up. The last message says so itself.
    private var newReplies: [Message] {
        thread == nil && chat.isActive ? Array(store.newReplies.filter { $0.id != talk.last(where: \.isTalk)?.id }.prefix(3)) : []
    }

    private var replying: [Member] { chat.replying(in: thread, at: store.now()) }

    init(store: ChatStore, chat: Chat, thread: Message.ID? = nil, underHeader: Binding<Bool>? = nil) {
        self.store = store; self.chat = chat; self.thread = thread; self.underHeader = underHeader
        // Said from the start. Otherwise the store hears that you are at the end, and marks as read what you haven't seen.
        let reading = store.readingAt[ChatStore.place(chat.id, thread)]
        _goesOn = State(initialValue: reading); _atBottom = State(initialValue: reading == nil); _follows = State(initialValue: reading == nil)
    }

    var body: some View {
        let talk = talk
        // Read once. A sign can run out between two looks at the clock, and the row needs someone in it.
        // What belongs at the end waits for the end.
        let replying = hasLater ? [] : replying, newReplies = hasLater ? [] : newReplies, seen = hasLater ? nil : seenBy, still = chat.still, today = Calendar.current.startOfDay(for: store.now()), newFrom = store.newFrom[place]
        let hello = store.hello(in: place)
        let _ = looks, now = store.now(), overlooked = hasLater ? nil : chat.overlooked(in: talk, thread: { store.messages[ChatStore.place(chat.id, $0)] ?? [] }, at: now)
        ScrollViewReader { proxy in
            ScrollView {
                // Not lazy. A lazy stack guesses the height of rows it hasn't made, and with large text a chat could open past its end, on nothing.
                // Messages come a page at a time, so there are never many more than someone asked for.
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(talk.enumerated()), id: \.element.id) { i, message in
                        let coming = Coming(store, for: message.id, in: place)
                        let line = Line(store: store, thread: thread, icon: icon, indent: indent, said: said(talk, i, still, today, newFrom, hello, overlooked), heard: $heard).equatable()
                        line
                        // More of a row is more to read. What you were at stays, and the rest comes in under it.
                        .environment(\.opensDown, .init(row: message.id) { change in goesOn = nil; follows = false; growsDown = message.id; change() })
                        .id(message.id)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.page)) } action: { rows.frames[message.id] = $0 }
                        .modifier(ComesIn(.row, coming)).modifier(Lifts(id: message.id, coming: rows.nearEnd ? coming : nil, words: indent, floor: follows ? nil : rows.screen.map { $0.containerSize.height - $0.contentInsets.bottom }) { line }).environment(\.coming, coming)
                        // It comes in by itself, also while something after it moves.
                        .transition(.identity)
                    }
                    if let seen, !seen.isEmpty {
                        SeenBy(chat: chat, members: seen).padding(.leading, indent).padding(.top, 8)
                            .transition(.asymmetric(insertion: .opacity, removal: .identity))
                    }
                    if !replying.isEmpty {
                        ReplyingRow(chat: chat, members: replying, iconSize: icon, behind: Color(theme.page)) { [place] in store.dotsAt[place, default: .init()][keyPath: $0] = $1 }.padding(.top, 16)
                            .transition(.asymmetric(insertion: .opacity, removal: .identity))
                    }
                    if !newReplies.isEmpty {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(newReplies) { first in NewReplies(first: first, chat: chat, now: store.now()) { store.openThread(first.threadID) } }
                        }
                        .padding(.leading, indent).padding(.top, 4).transition(.opacity)
                    }
                }
                .padding(.bottom, 12)
                .coordinateSpace(.named(Self.page))
                .onPreferenceChange(Landed.Place.self) { [rows] place in MainActor.assumeIsolated { rows.landed = place; bring(proxy) } }
                .background { GrowsUp(ids: talk.dropFirst(thread == nil ? 0 : 1).map(\.id), rows: rows, opened: growsDown) }
                .padding(.horizontal, 16)
                .animation(motion.quick, value: replying.map(\.id) + newReplies.map(\.id))
                .modifier(Settles(dropped: dropped, settled: settled))
                // Its foot is the end, wherever the page is drawn meanwhile.
                .id(Self.end)
            }
            // A reaction or the three dots go, and the page glides to its new end.
            .animation(follows && !isArriving ? motion.slide : nil, value: [talk.reduce(0) { $0 + $1.added }, replying.count])
            .defaultScrollAnchor(goesOn == nil ? .bottom : .top)
            // A short thread starts under its title.
            .defaultScrollAnchor(thread == nil ? .bottom : .top, for: .alignment)
            .defaultScrollAnchor(follows ? .bottom : growsDown != nil ? .top : nil, for: .sizeChanges)
            .scrollDismissesKeyboard(.interactively)
            // Before the messages are there, nothing is at the end.
            .onScrollGeometryChange(for: Bool?.self) { $0.contentSize.height > 0 ? Self.isAtEnd($0) : nil } action: { _, now in if let now { atBottom = now } }
            .onScrollGeometryChange(for: Bool.self) { Self.isAtEnd($0, within: Rows.near) } action: { _, now in nearlyThere = now }
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 1 } action: { _, now in underHeader?.wrappedValue = now }
            .onScrollGeometryChange(for: [CGFloat].self) { [$0.contentSize.height, $0.containerSize.height, $0.contentInsets.bottom] } action: { _, _ in
                // The box gets smaller as its words leave, and the conversation is on its way already.
                if follows { withAnimation(isArriving ? motion.slide : nil) { proxy.scrollTo(Self.end, anchor: .bottom) } } else if let goesOn { proxy.scrollTo(goesOn.message, anchor: UnitPoint(x: 0, y: goesOn.at)) }
            }
            .onScrollPhaseChange { _, now, scroll in
                rows.moves = now != .idle
                if now == .idle {
                    // A new screen says this once before you have touched it.
                    guard goesOn == nil else { return }
                    follows = !hasLater && Self.isAtEnd(scroll.geometry); store.readingAt[place] = follows ? nil : reading(scroll.geometry)
                    // One way there can end a little short when another began meanwhile.
                    // The page may also have been coasting when you sent something, and stopped before it.
                    if follows ? !Self.isAtEnd(scroll.geometry, within: 1) : rows.goesToEnd && !hasLater {
                        follows = true; store.readingAt[place] = nil
                        withAnimation(motion.quick) { proxy.scrollTo(Self.end, anchor: .bottom) }
                    }
                    rows.goesToEnd = false
                } else {
                    goesOn = nil; growsDown = nil
                    if now == .interacting { follows = false; rows.goesToEnd = false }
                }
                loadEarlier(); loadLater()
            }
            .onScrollGeometryChange(for: ScrollGeometry.self) { $0 } action: { was, now in
                rows.screen = now; bring(proxy); loadEarlier(); loadLater()
                // An answer can be shorter than what it replaces. The page goes along with it from where it was, so the dots stay where they are.
                // A scroll view's own way there has a clock of its own, and the answer would tremble.
                if follows, isArriving, now.contentSize.height < was.contentSize.height, now.contentOffset.y < was.contentOffset.y {
                    let all = dropped + was.contentOffset.y - now.contentOffset.y
                    dropped = all; withAnimation(motion.slide) { settled = all }
                }
            }
            // Someone may go while it still scrolls, or have come here with VoiceOver, or have opened a long block.
            .onDisappear { if rows.moves || follows || growsDown != nil, goesOn == nil, let screen = rows.screen { store.readingAt[place] = !hasLater && Self.isAtEnd(screen) ? nil : reading(screen) } }
            .onChange(of: atBottom && !hasLater, initial: true) { _, now in store.scrolled(toBottom: now, in: place) }
            .onChange(of: store.landing) { was, landing in
                // The question you went to shows at the end, so that is where you are.
                if landing == nil, was?.asked == true, was?.place == place, atBottom { goesOn = nil; follows = true }
                guard let landing, landing.place == place else { return }
                goesOn = landing.reading; follows = false; growsDown = nil
                proxy.scrollTo(landing.reading.message, anchor: UnitPoint(x: 0, y: landing.reading.at))
            }
            // Once the search or Chat Info has gone. VoiceOver goes to what is new on the screen by itself, and then on to this.
            .task(id: store.landing) {
                guard let landing = store.landing, landing.place == place, landing.at.duration(to: .now) < .seconds(2) else { return }
                try? await Task.sleep(for: .seconds(0.8))
                if !Task.isCancelled { heard = landing.reading.message }
            }
            .onChange(of: talk.last?.id) { before, _ in
                // More was said since than anyone would scroll back through.
                if let reading = goesOn, talk.count > (thread == nil ? 0 : 1), !talk.contains(where: { $0.id == reading.message }) {
                    goesOn = nil; follows = true; return proxy.scrollTo(Self.end, anchor: .bottom)
                }
                guard before != nil else { return }
                // A thread opens with the message that started it, and its replies follow at once. They are just there, at the newest.
                if thread != nil, goesOn == nil, before == talk.first?.id, talk.count > 2 { return proxy.scrollTo(Self.end, anchor: .bottom) }
                if follows { withAnimation(motion.slide) { proxy.scrollTo(Self.end, anchor: .bottom) } }
            }
            // An emoji under a message makes room for itself, and so does someone who is replying.
            .onChange(of: [talk.map(\.added), [replying.count, newReplies.count]]) { was, now in
                // More messages are not that. A chat opens at its end and doesn't go there.
                if follows, was[0].count == now[0].count { withAnimation(motion.slide) { proxy.scrollTo(Self.end, anchor: .bottom) } }
            }
            // Your own words always come into view, once. Someone else's don't pull you away from what you're reading, and neither do yours when they have gone.
            .onChange(of: store.sends[place]) { goesOn = nil; rows.goesToEnd = true; store.readingAt[place] = nil; follows = true; withAnimation(motion.slide) { proxy.scrollTo(Self.end, anchor: .bottom) } }
            .modifier(SolidEdges(page: Color(theme.page), top: false))
            .modifier(OpensPictures(store: store, thread: thread))
            .modifier(LooksAgain(next: chat.looksAgain(in: talk, at: now), now: store.now, looks: $looks))
            // Each time of asking has its own, and gets only its own answer.
            .background { if let choosing = store.choosing, choosing.chat == chat.id, choosing.thread == thread { SystemEmoji { store.chose($0, for: choosing) }.id(choosing.id).frame(width: 1, height: 1) } }
            .overlay(alignment: .bottomTrailing) {
                let new = thread == nil ? chat.unread > 0 : talk.first?.replies?.isUnread == true, there = !hasLater && (atBottom || nearlyThere && !new)
                ZStack {
                    if !there, !follows {
                        Button(new ? "New Messages" : "Latest", systemImage: "arrow.down") {
                            Task {
                                await store.toNewest(place)
                                goesOn = nil; store.readingAt[place] = nil; follows = true; withAnimation(motion.slide) { proxy.scrollTo(Self.end, anchor: .bottom) }
                            }
                        }
                            .labelStyle(.iconOnly).font(.toolSymbol).buttonBorderShape(.circle).controlSize(.large)
                            .modifier(FloatingButton(primary: new, round: true))
                            .padding(.trailing, 12).padding(.bottom, 8).transition(motion.rise)
                    }
                }.animation(motion.quick, value: there)
            }
        }
    }

    private var isArriving: Bool { store.arrival.map { $0.id == talk.last?.id && $0.at.duration(to: .now) < .milliseconds(300) } ?? false }

    /// Where the messages are on the page. It changes when they are laid out, not while you scroll.
    @MainActor fileprivate final class Rows {
        var frames: [Message.ID: CGRect] = [:]
        var loads = false, landed: Landed.Place?
        /// You sent something, and haven't touched the page since.
        var goesToEnd = false
        /// Words from the box go straight to their place when it is about to be in view. From further up they come with the page, as the rest does.
        var nearEnd: Bool { screen.map { Transcript.isAtEnd($0, within: Self.near) } ?? true }
        static let near: CGFloat = 120
        /// Where it is while it moves.
        var moves = false, screen: ScrollGeometry?
    }
    private static let page = Coming.page
    /// The first message that shows whole, or else the one that shows most. The same point of it goes to the same point of the screen, however its lines break.
    private func reading(_ g: ScrollGeometry) -> ChatStore.Reading? {
        let top = g.contentOffset.y + g.contentInsets.top, screen = g.containerSize.height
        func shows(_ row: CGRect) -> CGFloat { min(row.maxY, screen) - max(row.minY, 0) }
        let shown = talk.compactMap { m in rows.frames[m.id].map { (id: m.id, row: $0.offsetBy(dx: 0, dy: -top)) } }.filter { shows($0.row) > 0 }
        guard let it = shown.first(where: { $0.row.minY >= 0 && $0.row.maxY <= screen }) ?? shown.max(by: { shows($0.row) < shows($1.row) }) else { return nil }
        let room = screen - it.row.height
        // One that starts under the top and goes on past the end is a little outside. Nearly as tall as the screen, any small change would throw it far.
        return .init(message: it.id, at: abs(room) < 1 ? 0 : min(max(it.row.minY / room, -1), 2))
    }

    /// When the beginning of a tall message shows, what you were looking for in it may not.
    private func bring(_ proxy: ScrollViewProxy) {
        // A chat that has only just opened learns its size later than this.
        guard let it = rows.landed, it.count == store.landing?.count, goesOn?.message == it.message, let screen = rows.screen?.containerSize.height, let row = rows.frames[it.message] else { return }
        let room = screen - row.height
        guard let at = goesOn?.at, abs(room) > 1, at * room < 0 || at * room + it.down > screen * 0.8 else { return }
        // Its beginning, unless what you were looking for is further down than that shows.
        let top = it.down < screen * 0.7 ? screen * 0.04 : screen * 0.4 - it.down
        guard abs(top - at * room) > 1 else { return }
        let reading = ChatStore.Reading(message: it.message, at: top / room)
        goesOn = reading; store.readingAt[place] = reading
        proxy.scrollTo(it.message, anchor: UnitPoint(x: 0, y: reading.at))
    }

    /// Earlier messages come before you get to them, once you scroll.
    private func loadEarlier() {
        guard !rows.loads, !atBottom, goesOn == nil, store.hasEarlier[place] == true, let screen = rows.screen,
              let first = talk.dropFirst(thread == nil ? 0 : 1).first, let row = rows.frames[first.id] else { return }
        let above = screen.contentOffset.y + screen.contentInsets.top - row.minY
        // In a long message that started a thread, the replies are still to come. They wait until you get to them.
        guard above < screen.containerSize.height * 2, -above < screen.containerSize.height, thread == nil || growsDown != thread else { return }
        // VoiceOver gets here row by row, and nothing says that it scrolls.
        rows.loads = true; follows = false
        Task {
            let count = talk.count
            // Every row is made at once. This many take about as long as a few frames.
            await store.loadEarlier(place, 30)
            // The page is laid out first. Then there are two screens left above, or it takes another.
            try? await Task.sleep(for: .milliseconds(50))
            rows.loads = false
            if talk.count > count { loadEarlier() }
        }
    }

    /// The same the other way, up to the newest. They come in below, where nothing has to stay.
    private func loadLater() {
        guard !rows.loads, hasLater, goesOn == nil, let screen = rows.screen, screen.contentSize.height - screen.contentOffset.y - screen.containerSize.height < screen.containerSize.height * 2 else { return }
        rows.loads = true
        Task {
            let last = talk.last?.id
            await store.loadLater(place, 30)
            try? await Task.sleep(for: .milliseconds(50))
            rows.loads = false
            if talk.last?.id != last { loadLater() }
        }
    }

    fileprivate static func isAtEnd(_ g: ScrollGeometry, within: CGFloat = 12) -> Bool { g.contentOffset.y + g.contentInsets.top + g.containerSize.height >= g.contentSize.height - within }

    private func said(_ talk: [Message], _ i: Int, _ chat: Chat, _ today: Date, _ newFrom: Int64?, _ hello: Chat.Hello?, _ overlooked: Overlooked?) -> Line.Said {
        let message = talk[i], before = i > 0 ? talk[i - 1] : nil
        // Under the message that started the thread: how many replies there are.
        let sent = thread != nil && i == 1 ? max(talk[0].replies?.count ?? 0, talk.dropFirst().count { ($0.failed ?? "").isEmpty }) : 0
        let firstNew = newFrom.map { from in message.pos ?? 0 > from && before.map { $0.pos ?? .max <= from } ?? false } ?? false
        return .init(chat: chat, message: message, before: before, second: i == 1, sent: sent, firstNew: firstNew && (thread == nil || i > 1), today: today, hello: hello?.event == message.id ? hello : nil, unseen: overlooked?.message == message.id ? overlooked : nil)
    }

    private var seenBy: [Member]? {
        guard let last = talk.last(where: \.isTalk), last.from?.mine == true else { return nil }
        return chat.seenBy(for: last)
    }
}

/// A message, with what comes above it. It is drawn again only when something it shows has changed, so a page that comes in doesn't draw the others again.
private struct Line: View, Equatable {
    /// All that a row goes by. Something new for it to show belongs here too, or the row won't follow it.
    struct Said: Equatable {
        let chat: Chat, message: Message, before: Message?
        let second: Bool, sent: Int, firstNew: Bool, today: Date, hello: Chat.Hello?, unseen: Overlooked?
    }
    @Environment(\.theme) private var theme
    let store: ChatStore, thread: Message.ID?, icon: CGFloat, indent: CGFloat, said: Said, heard: AccessibilityFocusState<Message.ID?>.Binding
    nonisolated static func == (a: Line, b: Line) -> Bool { a.said == b.said && a.indent == b.indent }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if said.sent > 0 { divider(Replies.label(said.sent)) }
            if let before = said.before, !Calendar.current.isDate(before.date, inSameDayAs: said.message.date) { divider(ChatTime.day(said.message.date, now: said.today)) }
            if said.firstNew { divider("New", accent: true) }
            row(said.message, said.before)
        }
        .coordinateSpace(.named(Landed.row))
    }

    @ViewBuilder private func row(_ message: Message, _ before: Message?) -> some View {
        if message.isTalk {
            // Someone going on keeps their name, unless it is the reply under the message that started the thread.
            let chat = said.chat, apart = thread == nil ? message.replyTo != nil || before?.replies != nil : said.second
            let continues = before.map { $0.isTalk && $0.from?.id == message.from?.id && !apart && message.edited != true && message.at - $0.at < 300_000 } ?? false
            let canReply = thread == nil && chat.isActive && message.pos != nil
            PhoneMessage(chat: chat, message: message, now: said.today, continues: continues, icon: icon, repliesToPrevious: before?.id == message.replyTo?.id, unseen: said.unseen,
                         inThread: thread != nil, onOpen: canReply || thread == nil && (message.replies != nil || message.replyTo?.from != nil) ? { store.openThread(message.threadID) } : nil,
                         onReply: canReply ? { store.reply(to: message.id) } : nil, heard: heard)
                .modifier(SwipesToReply(reply: canReply ? { store.reply(to: message.id) } : nil))
                .modifier(Landed(store: store, message: message.id, place: ChatStore.place(chat.id, thread)))
                .padding(.top, before == nil ? 8 : continues ? 4 : 16)
        } else {
            EventLine(store: store, chat: said.chat, message: message, hello: said.hello)
                .padding(.leading, indent).padding(.top, 12)
        }
    }

    private func divider(_ text: String, accent: Bool = false) -> some View {
        HStack(spacing: 12) {
            Color(theme.divider).frame(height: 1)
            Text(text).font(.detail.weight(.medium)).foregroundStyle(Color(accent ? theme.accent : theme.secondary)).fixedSize()
            Color(theme.divider).frame(height: 1)
        }.padding(.top, 16).accessibilityElement(children: .ignore).accessibilityLabel(accent ? "New messages" : text).accessibilityAddTraits(.isStaticText)
    }
}

/// Earlier messages come in above what is on screen, and nothing on it moves, not even while a flick goes on.
/// SwiftUI does this for lazy stacks alone, and its own ways to scroll would stop the flick.
private struct GrowsUp: UIViewRepresentable {
    let ids: [Message.ID], rows: Transcript.Rows, opened: Message.ID?
    func makeUIView(context: Context) -> Page { let page = Page(); page.isUserInteractionEnabled = false; return page }
    func updateUIView(_ page: Page, context: Context) {
        page.rows = rows; page.opened = opened
        if let first = page.ids.first, first != ids.first, ids.contains(first), let was = rows.frames[first] { page.holds = (first, was) }
        page.ids = ids
    }

    final class Page: UIView {
        var ids: [Message.ID] = [], rows: Transcript.Rows?, opened: Message.ID?
        /// The row they come in above, and where it was.
        var holds: (id: Message.ID, was: CGRect)?
        private var size: NSKeyValueObservation?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            var up = superview; while let view = up, !(view is UIScrollView) { up = view.superview }
            size = (up as? UIScrollView)?.observe(\.contentSize) { [weak self] scroll, _ in
                MainActor.assumeIsolated {
                    guard let self, let (id, was) = self.holds, let now = self.rows?.frames[id], now != was else { return }
                    self.holds = nil
                    // The message that started a thread stays itself when it fills the screen, or when you have just opened it.
                    if let opened = self.opened, !self.ids.contains(opened) { return }
                    if was.minY - scroll.contentOffset.y > scroll.bounds.height - scroll.adjustedContentInset.bottom { return }
                    // It may lose its name to the one above, so its last line is what stays. A long block that was opened grows down from its top.
                    scroll.contentOffset.y += self.opened == id ? now.minY - was.minY : now.maxY - was.maxY
                }
            }
        }
    }
}

/// A message you have just sent, on its way from the box to its row.
private struct Lift: Identifiable {
    let id: Message.ID, row: AnyView, from: CGPoint, words: CGFloat, place: Anchor<CGRect>
    /// Where the box begins, once you scroll. What goes under it is out of sight again.
    let floor: CGFloat?
    struct All: PreferenceKey {
        static var defaultValue: [Lift] { [] }
        static func reduce(value: inout [Lift], nextValue: () -> [Lift]) { value += nextValue() }
    }
}

/// Where the page was, on its way to where it is.
private struct Settles: GeometryEffect {
    let dropped: CGFloat
    var settled: CGFloat
    var animatableData: CGFloat { get { settled } set { settled = newValue } }
    func effectValue(size: CGSize) -> ProjectionTransform { ProjectionTransform(CGAffineTransform(translationX: 0, y: settled - dropped)) }
}

/// The list goes by under the box, so a row on its way from there is drawn over both, and its place is empty until it gets there.
private struct Lifts<Row: View>: ViewModifier {
    @Environment(\.motion) private var motion
    let id: Message.ID, words: CGFloat, floor: CGFloat?, row: () -> Row
    /// As it was when this was made.
    @State private var coming: Coming?
    @State private var flies: Bool
    init(id: Message.ID, coming: Coming?, words: CGFloat, floor: CGFloat?, row: @escaping () -> Row) {
        self.id = id; self.words = words; self.floor = floor; self.row = row
        var sent = coming
        if case .box = coming?.from {} else { sent = nil }
        _coming = State(initialValue: sent); _flies = State(initialValue: sent.map { $0.left(Motion(reduced: false)) > 0 } ?? false)
    }

    @ViewBuilder func body(content: Content) -> some View {
        if let coming, case .box(let from) = coming.from {
            let flies = flies && !motion.reduced
            content.opacity(flies ? 0 : 1)
                .anchorPreference(key: Lift.All.self, value: .bounds) { flies ? [Lift(id: id, row: AnyView(row().environment(\.coming, coming)), from: from, words: words, place: $0, floor: floor)] : [] }
                .task { try? await Task.sleep(for: .seconds(Motion.glide.settlingDuration)); self.flies = false }
        } else { content }
    }
}

/// Where rows on their way are drawn.
struct OverTheBox: ViewModifier {
    func body(content: Content) -> some View {
        content.overlayPreferenceValue(Lift.All.self) { lifts in
            GeometryReader { space in
                let origin = space.frame(in: .global).origin
                ForEach(lifts) { one in
                    let to = space[one.place]
                    let from = CGPoint(x: one.from.x - origin.x - one.words, y: one.from.y - origin.y - to.height)
                    Flying(row: one.row, to: to, from: from)
                        // Someone scrolled away meanwhile, and its place went with the page.
                        .opacity(to.minY - from.y > Transcript.Rows.near ? 0 : 1)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .mask(alignment: .top) { Rectangle().frame(height: one.floor.map { max(0, $0 - origin.y) }).ignoresSafeArea() }
                }
            }
            .allowsHitTesting(false).accessibilityHidden(true)
        }
    }
    private struct Flying: View {
        @Environment(\.motion) private var motion
        let row: AnyView, to: CGRect, from: CGPoint
        @State private var there = false
        var body: some View {
            row.frame(width: to.width).modifier(Between(from: from, to: to.origin, left: there ? 0 : 1))
                .onAppear { withAnimation(motion.slide) { there = true } }
        }
    }
    /// Its place can move meanwhile, when you send something else or scroll. It never goes lower than where it was in the box.
    private struct Between: GeometryEffect {
        let from: CGPoint, to: CGPoint
        var left: Double
        var animatableData: Double { get { left } set { left = newValue } }
        func effectValue(size: CGSize) -> ProjectionTransform { ProjectionTransform(CGAffineTransform(translationX: to.x + (from.x - to.x) * left, y: min(from.y, to.y + (from.y - to.y) * left))) }
    }
}

private struct SeenBy: View {
    @Environment(\.theme) private var theme
    let chat: Chat, members: [Member]
    var body: some View {
        HStack(spacing: 4) {
            Text("Seen by").font(.detail).foregroundStyle(Color(theme.secondary)).padding(.trailing, 2)
            ForEach(members.prefix(10)) { MemberIcon($0, in: chat, size: 18) }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("Seen by \(chat.seenByList(for: members))")
    }
}

/// A chat nobody else has joined yet.
private struct JustYou: View {
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var type
    @Bindable var store: ChatStore
    let chat: Chat
    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                Birds(chat: chat, size: 80)
                Group {
                    Text(store.alone(in: chat)).font(.panelTitle).foregroundStyle(Color(theme.ink)).multilineTextAlignment(.center).accessibilityAddTraits(.isHeader)
                    VStack(spacing: 12) {
                        choice("Add People", agents: false)
                        choice("Bring an Agent", agents: true)
                    }.frame(maxWidth: type.isAccessibilitySize ? .infinity : 220)
                }
                // The birds stay where they are.
                .opacity(chat.isJustYou ? 1 : 0)
            }.padding(24).frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center, for: .alignment).scrollBounceBehavior(.basedOnSize)
        .task(id: chat.changed) { store.refreshInvited(to: chat) }
    }
    private func choice(_ title: String, agents: Bool) -> some View {
        Button { store.add(to: chat, agents: agents) } label: { Text(title).fontWeight(.medium).frame(maxWidth: .infinity) }
            .buttonBorderShape(.capsule).controlSize(.large).modifier(FloatingButton(primary: !agents))
    }
}

/// Where the message box was, once you're no longer in the chat.
struct Ended: View {
    @Environment(\.theme) private var theme
    @Bindable var store: ChatStore
    let chat: Chat
    /// The chat is deleted from the chat, not from one of its threads.
    var deletes = true
    var body: some View {
        VStack(spacing: 12) {
            Text(store.ending(of: chat)).font(.secondaryText).foregroundStyle(Color(theme.secondary)).multilineTextAlignment(.center)
            let group = store.group(of: chat).flatMap { $0.isActive ? nil : $0 }
            if deletes { Button(group == nil ? "Delete Chat" : "Delete Group") { Task { if let group { await store.forget(group: group.id) } else { await store.forget() } } }.controlSize(.large).modifier(FloatingButton()) }
        }
        .frame(maxWidth: .infinity).padding(.horizontal, 24).padding(.vertical, 12)
    }
}
