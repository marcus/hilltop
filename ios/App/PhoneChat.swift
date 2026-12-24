import SwiftUI

/// One chat: what was said, and the box to say something in.
struct PhoneChat: View {
    @Environment(\.theme) private var theme
    @Environment(\.motion) private var motion
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Bindable var store: ChatStore
    let id: Chat.ID
    @State private var underHeader = false

    var body: some View {
        if let chat = store.chats.first(where: { $0.id == id }) { content(chat) } else { Color(theme.page).ignoresSafeArea() }
    }

    private func content(_ chat: Chat) -> some View {
        let talk = store.messages[id] ?? []
        let empty = chat.isJustYou && !talk.contains(where: \.isTalk)
        return ZStack {
            Color(theme.page).ignoresSafeArea()
            if empty { JustYou(store: store, chat: chat) } else { Transcript(store: store, chat: chat, underHeader: $underHeader) }
        }
        .animation(motion.quick, value: empty)
        .safeAreaBar(edge: .bottom) {
            if chat.isActive { PhoneComposer(store: store, chat: chat) } else { Ended(store: store, chat: chat) }
        }
        // For the menu on a thread's back button. Here the one below is shown.
        .navigationTitle(chat.title).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                let overContent = !empty && underHeader
                let pill = Button { store.showsInfo = true } label: {
                    Text(chat.title).font(.heading).foregroundStyle(Color(theme.ink)).lineLimit(1)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                }
                .buttonStyle(.plain).accessibilityAddTraits(.isHeader).accessibilityHint("Opens Chat Info")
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
                    Button { store.adding = .both } label: { ChatSymbol.invite }.accessibilityLabel("Invite or Bring an Agent").tint(Color(theme.ink))
                }
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { store.showsInfo = true } label: { ChatSymbol.info }.accessibilityLabel("Chat Info").tint(Color(theme.ink))
            }
        }
        .sheet(isPresented: $store.showsInfo) { PhoneInfo(store: store, chat: chat) }
        .sheet(isPresented: Binding { store.adding != nil } set: { if !$0 { store.adding = nil } }) {
            AddSheetPhone(store: store, chat: chat, showing: store.adding ?? .both)
        }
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
    /// Stays at the end while words arrive, the keyboard opens or the box grows, until you scroll away yourself.
    @State private var follows: Bool
    /// You opened a long block. The rest of it goes under what you're reading, until you scroll.
    @State private var growsDown = false
    /// Where you were reading when the window got another layout. It stays there until you scroll.
    @State private var goesOn: ChatStore.Reading?
    @State private var rows = Rows()
    private static let end = "end"
    private var place: String { ChatStore.place(chat.id, thread) }
    private var talk: [Message] { store.messages[place] ?? [] }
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
        let replying = replying
        ScrollViewReader { proxy in
            ScrollView {
                // Not lazy. A lazy stack guesses the height of rows it hasn't made, and with large text a chat could open past its end, on nothing.
                // Messages come a page at a time, so there are never many more than someone asked for.
                VStack(alignment: .leading, spacing: 0) {
                    if thread == nil { earlier(proxy) }
                    ForEach(Array(talk.enumerated()), id: \.element.id) { i, message in
                        let before = i > 0 ? talk[i - 1] : nil
                        VStack(alignment: .leading, spacing: 0) {
                            if thread != nil, i == 1 {
                                let sent = max(talk[0].replies?.count ?? 0, talk.dropFirst().count { ($0.failed ?? "").isEmpty })
                                if sent > 0 { divider(Replies.label(sent)) }
                                earlier(proxy)
                            }
                            if let before, !Calendar.current.isDate(before.date, inSameDayAs: message.date) { divider(ChatTime.day(message.date, now: store.now())) }
                            if isFirstNew(message, before), thread == nil || i > 1 { divider("New", accent: true) }
                            row(message, before)
                        }
                        .id(message.id)
                        // It comes in by itself, below, also while something after it moves.
                        .transition(.identity)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.page)) } action: { rows.frames[message.id] = $0 }
                        .modifier(Arriving(at: store.arrival?.id == message.id ? store.arrival?.at : nil))
                    }
                    if let seen = seenBy, !seen.isEmpty {
                        SeenBy(chat: chat, members: seen).padding(.leading, indent).padding(.top, 8)
                            .transition(.asymmetric(insertion: .opacity, removal: .identity))
                    }
                    if !replying.isEmpty {
                        ReplyingRow(chat: chat, members: replying, iconSize: icon, behind: Color(theme.page)).padding(.top, 16)
                            .transition(.asymmetric(insertion: .opacity, removal: .identity))
                    }
                    if !newReplies.isEmpty {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(newReplies) { first in NewReplies(first: first, chat: chat, now: store.now()) { store.openThread(first.threadID) } }
                        }
                        .padding(.leading, indent).padding(.top, 4).transition(.opacity)
                    }
                    Color.clear.frame(height: 12).id(Self.end)
                }
                .coordinateSpace(.named(Self.page))
                // More of a row is more to read. What you were at stays, and the rest comes in under it.
                .environment(\.opensDown, .init(row: "") { change in goesOn = nil; follows = false; growsDown = true; change() })
                .padding(.horizontal, 16)
                .animation(motion.quick, value: replying.map(\.id) + newReplies.map(\.id))
            }
            .defaultScrollAnchor(goesOn == nil ? .bottom : .top)
            // A short thread starts under its title.
            .defaultScrollAnchor(thread == nil ? .bottom : .top, for: .alignment)
            .defaultScrollAnchor(follows ? .bottom : growsDown ? .top : nil, for: .sizeChanges)
            .scrollDismissesKeyboard(.interactively)
            // Before the messages are there, nothing is at the end.
            .onScrollGeometryChange(for: Bool?.self) { $0.contentSize.height > 0 ? Self.isAtEnd($0) : nil } action: { _, now in if let now { atBottom = now } }
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 1 } action: { _, now in underHeader?.wrappedValue = now }
            .onScrollGeometryChange(for: [CGFloat].self) { [$0.contentSize.height, $0.containerSize.height, $0.contentInsets.bottom] } action: { _, _ in
                if follows { proxy.scrollTo(Self.end, anchor: .bottom) } else if let goesOn { proxy.scrollTo(goesOn.message, anchor: UnitPoint(x: 0, y: goesOn.at)) }
            }
            .onScrollPhaseChange { _, now, scroll in
                if now == .idle {
                    // A new screen says this once before you have touched it.
                    guard goesOn == nil else { return }
                    follows = Self.isAtEnd(scroll.geometry); store.readingAt[place] = follows ? nil : reading(scroll.geometry)
                } else {
                    goesOn = nil; growsDown = false
                    if now == .interacting { follows = false }
                }
            }
            .onChange(of: atBottom, initial: true) { _, now in store.scrolled(toBottom: now, in: place) }
            .onChange(of: talk.last?.id) { before, _ in
                guard before != nil else { return }
                // A thread opens with the message that started it, and its replies follow at once. They are just there, at the newest.
                if thread != nil, before == talk.first?.id, talk.count > 2 { return proxy.scrollTo(Self.end, anchor: .bottom) }
                if follows { withAnimation(motion.slide) { proxy.scrollTo(Self.end, anchor: .bottom) } }
            }
            // Your own words always come into view, once. Someone else's don't pull you away from what you're reading, and neither do yours when they have gone.
            .onChange(of: store.sends[place]) { goesOn = nil; store.readingAt[place] = nil; follows = true; withAnimation(motion.slide) { proxy.scrollTo(Self.end, anchor: .bottom) } }
            .modifier(SolidEdges(page: Color(theme.page), top: false))
            .modifier(OpensPictures(store: store, thread: thread))
            // Each time of asking has its own, and gets only its own answer.
            .background { if let choosing = store.choosing, choosing.chat == chat.id, choosing.thread == thread { SystemEmoji { store.chose($0, for: choosing) }.id(choosing.id).frame(width: 1, height: 1) } }
            .overlay(alignment: .bottomTrailing) {
                ZStack {
                    if !atBottom, !follows {
                        let new = thread == nil ? chat.unread > 0 : talk.first?.replies?.isUnread == true
                        Button(new ? "New Messages" : "Latest", systemImage: "arrow.down") { goesOn = nil; store.readingAt[place] = nil; follows = true; withAnimation(motion.slide) { proxy.scrollTo(Self.end, anchor: .bottom) } }
                            .labelStyle(.iconOnly).font(.toolSymbol).buttonBorderShape(.circle).controlSize(.large)
                            .modifier(FloatingButton(primary: new, round: true))
                            .padding(.trailing, 12).padding(.bottom, 8).transition(motion.rise)
                    }
                }.animation(motion.quick, value: atBottom)
            }
        }
    }

    /// Where the messages are on the page. It changes when they are laid out, not while you scroll.
    @MainActor private final class Rows { var frames: [Message.ID: CGRect] = [:] }
    private static let page = "page"
    /// The first message that shows whole, or else the one that shows most. The same point of it goes to the same point of the screen, however its lines break.
    private func reading(_ g: ScrollGeometry) -> ChatStore.Reading? {
        let top = g.contentOffset.y + g.contentInsets.top, screen = g.containerSize.height
        func shows(_ row: CGRect) -> CGFloat { min(row.maxY, screen) - max(row.minY, 0) }
        let shown = talk.compactMap { m in rows.frames[m.id].map { (id: m.id, row: $0.offsetBy(dx: 0, dy: -top)) } }.filter { shows($0.row) > 0 }
        guard let it = shown.first(where: { $0.row.minY >= 0 && $0.row.maxY <= screen }) ?? shown.max(by: { shows($0.row) < shows($1.row) }) else { return nil }
        let room = screen - it.row.height
        return .init(message: it.id, at: abs(room) < 1 ? 0 : min(max(it.row.minY / room, 0), 1))
    }

    private static func isAtEnd(_ g: ScrollGeometry) -> Bool { g.contentOffset.y + g.contentInsets.top + g.containerSize.height >= g.contentSize.height - 12 }

    @ViewBuilder private func earlier(_ proxy: ScrollViewProxy) -> some View {
        if store.hasEarlier[place] == true {
            Button(thread == nil ? "Show Earlier Messages" : "Show Earlier Replies") {
                let top = talk.dropFirst(thread == nil ? 0 : 1).first?.id
                Task { await store.loadEarlier(place); if let top { proxy.scrollTo(top, anchor: .top) } }
            }
            .font(.secondaryText.weight(.medium)).frame(maxWidth: .infinity, minHeight: 44)
        }
    }

    @ViewBuilder private func row(_ message: Message, _ before: Message?) -> some View {
        if message.isTalk {
            // Someone going on keeps their name, unless it is the reply under the message that started the thread.
            let apart = thread == nil ? message.replyTo != nil || before?.replies != nil : before?.id == talk.first?.id
            let continues = before.map { $0.isTalk && $0.from?.id == message.from?.id && !apart && message.at - $0.at < 300_000 } ?? false
            let canReply = thread == nil && chat.isActive && message.pos != nil
            PhoneMessage(chat: chat, message: message, now: store.now(), continues: continues, icon: icon, repliesToPrevious: before?.id == message.replyTo?.id,
                         inThread: thread != nil, onOpen: canReply || thread == nil && (message.replies != nil || message.replyTo?.from != nil) ? { store.openThread(message.threadID) } : nil,
                         onReply: canReply ? { store.reply(to: message.id) } : nil)
                .padding(.top, before == nil ? 8 : continues ? 4 : 16)
        } else {
            Text(message.text).font(.secondaryText).foregroundStyle(Color(theme.secondary))
                .padding(.leading, indent).padding(.top, 12)
        }
    }

    private func isFirstNew(_ m: Message, _ before: Message?) -> Bool {
        guard let from = store.newFrom[place], let pos = m.pos, pos > from, let before else { return false }
        return (before.pos ?? .max) <= from
    }

    private func divider(_ text: String, accent: Bool = false) -> some View {
        HStack(spacing: 12) {
            Color(theme.divider).frame(height: 1)
            Text(text).font(.detail.weight(.medium)).foregroundStyle(Color(accent ? theme.accent : theme.secondary)).fixedSize()
            Color(theme.divider).frame(height: 1)
        }.padding(.top, 16).accessibilityElement(children: .ignore).accessibilityLabel(accent ? "New messages" : text).accessibilityAddTraits(.isStaticText)
    }

    private var seenBy: [Member]? {
        guard let last = talk.last(where: \.isTalk), last.from?.mine == true else { return nil }
        return chat.seenBy(for: last)
    }
}

/// Your words rise from the composer and everyone else's fade in. History is already there.
private struct Arriving: ViewModifier {
    @Environment(\.motion) private var motion
    let at: ContinuousClock.Instant?
    @State private var shown = false

    func body(content: Content) -> some View {
        let length = Duration.milliseconds(180), elapsed = at?.duration(to: .now) ?? length
        let left = motion.reduced ? 0 : max(0, 1 - elapsed / length)
        content.opacity(shown ? 1 : 1 - 0.85 * left).offset(y: shown ? 0 : 9 * left)
            .onAppear { if left > 0 { withAnimation(.easeOut(duration: 0.18 * left)) { shown = true } } }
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
                if let me = chat.me { TweetingBird(me, in: chat, size: 80) }
                Text("It’s just you here").font(.panelTitle).foregroundStyle(Color(theme.ink)).multilineTextAlignment(.center).accessibilityAddTraits(.isHeader)
                VStack(spacing: 12) {
                    choice("Invite Someone", .invite, primary: true)
                    choice("Bring an Agent", .agent)
                }.frame(maxWidth: type.isAccessibilitySize ? .infinity : 220)
            }.padding(24).frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center, for: .alignment).scrollBounceBehavior(.basedOnSize)
    }
    private func choice(_ title: String, _ kind: ChatStore.AddPopover, primary: Bool = false) -> some View {
        Button { store.adding = kind } label: { Text(title).fontWeight(.medium).frame(maxWidth: .infinity) }
            .buttonBorderShape(.capsule).controlSize(.large).modifier(FloatingButton(primary: primary))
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
            Text(chat.note ?? "You’re no longer in this chat.").font(.secondaryText).foregroundStyle(Color(theme.secondary)).multilineTextAlignment(.center)
            if deletes { Button("Delete Chat") { Task { await store.forget() } }.controlSize(.large).modifier(FloatingButton()) }
        }
        .frame(maxWidth: .infinity).padding(.horizontal, 24).padding(.vertical, 12)
    }
}
