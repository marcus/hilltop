#if os(macOS)
import AppKit
import SwiftUI

struct ChatView: View {
    @Environment(\.theme) private var theme
    @Bindable var store: ChatStore
    let chat: Chat

    @Environment(\.motion) private var motion
    @State private var underHeader = false
    @State private var hoveringHeader = false
    @State private var wasEmpty = false
    private var said: Bool { talk.contains(where: \.isTalk) }
    private var empty: Bool { chat.isJustYou && !said }

    var body: some View {
        ZStack(alignment: .top) {
            GeometryReader { space in
                let bounds = ThreadWidth(available: space.size.width)
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        ZStack {
                            if !empty {
                                Transcript(store: store, chat: chat, topInset: Metrics.header, underHeader: $underHeader)
                                    // Your first words come from the box by themselves.
                                    .transition(talk.last?.id == store.arrival?.id ? .identity : motion.rise)
                            }
                            if empty || wasEmpty && !said && !motion.reduced {
                                JustYou(store: store, chat: chat)
                                    .padding(.top, Metrics.header)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    .allowsHitTesting(empty).accessibilityHidden(!empty)
                            }
                        }
                        .animation(motion.quick, value: [empty, wasEmpty])
                        .modifier(Meets(empty: empty, said: said, wasEmpty: $wasEmpty))
                        // Words on their way from the message box are over it.
                        .zIndex(1)
                        if chat.canWrite { Composer(store: store, chat: chat.still) } else { Ended(store: store, chat: chat) }
                    }
                    .frame(maxWidth: .infinity)
                    .overlay(alignment: .top) {
                        if !empty { HeaderScrim(scrolled: underHeader, hovered: hoveringHeader) }
                    }
                    // Beside a thread, each takes what is dropped on it.
                    .overlay { if chat.isActive, store.thread != nil { DropArea(store: store) } }
                    .clipped()
                    // Each slides in whole. Without the groups, menus and the formatting buttons get there first.
                    ZStack(alignment: .trailing) {
                        if let thread = store.thread {
                            ThreadPanel(store: store, chat: chat, thread: thread, bounds: bounds)
                                .padding(.top, Metrics.header)
                                .geometryGroup().transition(.move(edge: .trailing))
                        } else if store.showsInfo {
                            InfoPanel(store: store, chat: chat)
                                .padding(.top, Metrics.header)
                                .geometryGroup().transition(.move(edge: .trailing))
                        }
                    }
                }
                .animation(motion.slide, value: store.showsInfo)
                .animation(motion.slide, value: store.thread == nil)
                .clipped()
            }
            ChatHeader(store: store, chat: chat.still, underHeader: !empty && underHeader, hovering: $hoveringHeader).zIndex(1)
        }
        .frame(maxWidth: .infinity).background(Color(theme.page))
        .overlay { if chat.isActive, store.thread == nil { DropArea(store: store) } }
    }
    private var talk: [Message] { store.messages[chat.id] ?? [] }
}

/// What was said in the chat, or in one thread.
struct Transcript: View {
    @Environment(\.theme) private var theme
    @Bindable var store: ChatStore
    let chat: Chat
    var thread: Message.ID?
    var topInset: CGFloat = 0
    var underHeader: Binding<Bool>? = nil
    @Environment(\.motion) private var motion
    @State private var list: TalkPlace
    /// Goes up when a message has waited a minute for an agent it names.
    @State private var looks = 0
    private var place: String { ChatStore.place(chat.id, thread) }
    private var talk: [Message] { store.messages[place] ?? [] }
    /// The newest few threads with something new. Their messages may be a long way up. The last message says so itself.
    private var newReplies: [Message] {
        thread == nil && chat.isActive ? Array(store.newReplies.filter { $0.id != talk.last(where: \.isTalk)?.id }.prefix(3)) : []
    }

    private var replying: [Member] { chat.replying(in: thread, at: store.now()) }

    init(store: ChatStore, chat: Chat, thread: Message.ID? = nil, topInset: CGFloat = 0, underHeader: Binding<Bool>? = nil) {
        self.store = store; self.chat = chat; self.thread = thread; self.topInset = topInset; self.underHeader = underHeader
        let place = ChatStore.place(chat.id, thread)
        _list = State(initialValue: TalkPlace(start: store.readingAt[place]) { [weak store] in store?.readingAt[place] = $0 })
    }

    var body: some View {
        let talk = talk, atBottom = list.atEnd
        // All that rows go by is read here, once. The list makes some of them later, when nothing would notice a change.
        // And a sign can run out between two looks at the clock, and the row needs someone in it.
        // What belongs at the end waits for the end.
        let hasLater = store.hasLater[place] == true, replying = hasLater ? [] : replying, seen = hasLater ? [] : seenBy ?? [], newReplies = hasLater ? [] : newReplies
        let hasEarlier = store.hasEarlier[place] == true, newFrom = store.newFrom[place]
        let lead: [TalkLine.What] = topInset > 0 ? [.top(topInset)] : []
        let hello = store.hello(in: place)
        let _ = looks, now = store.now(), overlooked = hasLater ? nil : chat.overlooked(in: talk, thread: { store.messages[ChatStore.place(chat.id, $0)] ?? [] }, at: now), editing = store.keep.edits[place]?.message
        let still = chat.still, today = Calendar.current.startOfDay(for: store.now())
        TalkList(rows: lead.map(\.id) + talk.map(\.id) + ["end"],
                 loose: ["top", "end"], fromTop: thread != nil, goesOn: hasLater,
                 glides: seen.map(\.id) + replying.map(\.id) + newReplies.map(\.id) + [overlooked?.words].compactMap { $0 } + talk.suffix(1).map(\.id).filter { $0 == store.arrival?.id }, topInset: topInset, roomy: thread == nil ? Metrics.roomy : 0, place: list) { row in
            let i = row - lead.count
            let what: TalkLine.What = i < 0 ? lead[row] : i < talk.count ? .message(said(talk, i, still, today, newFrom, hello, overlooked, editing)) : .end(chat, seen: seen, replying: replying, newReplies: newReplies, today: today)
            return TalkLine(store: store, thread: thread, what: what)
        }
        .background { Surroundings(place: list) }
        .modifier(LooksAgain(next: chat.looksAgain(in: talk, at: now), now: store.now, looks: $looks))
        .onChange(of: editing) { _, id in if let id { list.show(id) } }
        // Earlier messages come before you get to them. Each page has another first one, so this goes on for as long as you're near.
        .onChange(of: hasEarlier ? list.nearStart : nil) { _, first in
            if first != nil { Task { await store.loadEarlier(place) } }
        }
        .onChange(of: hasLater ? list.nearEnd : nil) { _, last in
            if last != nil { Task { await store.loadLater(place) } }
        }
        .onChange(of: store.landing) { _, landing in if let landing, landing.place == place { list.go(to: landing.reading) } }
        .onChange(of: store.turns[place]) { _, turn in if let turn { if turn.way == .end { toEnd() } else { list.turn(turn.way) } } }
        .onChange(of: atBottom, initial: true) { _, value in store.scrolled(toBottom: value, in: place) }
        .onChange(of: list.underHeader, initial: true) { was, value in
            guard let value else { return }
            // How the chat opens. After that the title's background comes and goes smoothly.
            var opening = Transaction(); opening.disablesAnimations = was == nil
            withTransaction(opening) { underHeader?.wrappedValue = value }
        }
        // Your own words always come into view. Someone else's don't pull you away from what you're reading.
        .onChange(of: store.sends[place]) { list.toEnd(); lift() }
        .onAppear(perform: lift)
        // In the middle, because a message has its buttons at the right.
        .overlay(alignment: .bottom) {
            ZStack {
                if !atBottom {
                    let new = thread == nil ? chat.unread > 0 : talk.first?.replies?.isUnread == true, label = new ? "New Messages" : "Latest"
                    Button { toEnd() } label: {
                        Image(systemName: "arrow.down").font(theme.type.toolSymbol.weight(.semibold))
                    }
                    .controlSize(.large).modifier(FloatingButton(primary: new, round: true))
                    .accessibilityLabel(label).help(label).padding(.bottom, 8)
                    .transition(motion.rise)
                }
            }
            .animation(motion.quick, value: atBottom)
        }
    }

    /// The words you send set off from where you wrote them.
    private func lift() {
        guard let id = talk.last?.id, let coming = Coming(store, for: id, in: place), coming.left(motion) > 0, case .box(let from) = coming.from else { return }
        list.lift(id, from: from, words: thread == nil ? Metrics.side + Metrics.icon + Metrics.gutter : Metrics.threadSide + 28 + Metrics.gutter)
    }

    private func toEnd() { if store.hasLater[place] == true { Task { await store.toNewest(place); list.toEnd() } } else { list.toEnd() } }

    private func said(_ talk: [Message], _ i: Int, _ chat: Chat, _ today: Date, _ newFrom: Int64?, _ hello: Chat.Hello?, _ overlooked: Overlooked?, _ editing: Message.ID?) -> TalkLine.Said {
        let message = talk[i], before = i > 0 ? talk[i - 1] : nil
        // Under the message that started the thread: how many replies there are.
        let sent = thread != nil && i == 1 ? max(talk[0].replies?.count ?? 0, talk.dropFirst().count { ($0.failed ?? "").isEmpty }) : 0
        return .init(chat: chat, message: message, before: before, second: i == 1, sent: sent,
                     firstNew: isFirstNew(message, before, newFrom) && (thread == nil || i > 1), today: today,
                     hello: hello?.event == message.id ? hello : nil, unseen: overlooked?.message == message.id ? overlooked : nil, editing: editing == message.id)
    }

    private func isFirstNew(_ m: Message, _ before: Message?, _ from: Int64?) -> Bool {
        guard let from, let pos = m.pos, pos > from, let before else { return false }
        return (before.pos ?? .max) <= from
    }

    private var seenBy: [Member]? {
        guard let last = talk.last(where: \.isTalk), last.from?.mine == true else { return nil }
        return chat.seenBy(for: last)
    }
}

/// One row of a conversation. It is drawn and measured again when what it shows changes, and not because something else did.
struct TalkLine: View {
    enum What: Equatable, Sendable {
        /// Room for the floating header.
        case top(CGFloat)
        case message(Said)
        /// Who has seen the last message, who is replying, new replies in threads, and the end of the list.
        case end(Chat, seen: [Member], replying: [Member], newReplies: [Message], today: Date)

        var id: String { switch self { case .top: "top"; case .message(let said): said.message.id; case .end: "end" } }
    }
    /// A message, and all that its row goes by. Something new for the row to show belongs here too, or the row won't follow it.
    struct Said: Equatable, Sendable {
        let chat: Chat, message: Message, before: Message?
        let second: Bool, sent: Int, firstNew: Bool, today: Date
        let hello: Chat.Hello?, unseen: Overlooked?, editing: Bool
    }

    @Environment(\.theme) private var theme
    @Environment(\.motion) private var motion
    /// Only `what` is compared. The others stay the same for as long as the list is there.
    let store: ChatStore, thread: Message.ID?, what: What
    private var icon: CGFloat { thread == nil ? Metrics.icon : 28 }

    var body: some View {
        Group {
            switch what {
            case .top(let height): Color.clear.frame(height: height)
            case .message(let said): line(said)
            case .end(let chat, let seen, let replying, let newReplies, let today): finish(chat, seen, replying, newReplies, today)
            }
        }
        .padding(.horizontal, thread == nil ? Metrics.side : Metrics.threadSide)
    }

    /// A message, with what comes between it and the one before.
    private func line(_ said: Said) -> some View {
        let message = said.message, coming = Coming(store, for: message.id, in: ChatStore.place(said.chat.id, thread))
        return VStack(alignment: .leading, spacing: 0) {
            if said.sent > 0 { divider(Replies.label(said.sent)) }
            if let before = said.before, !Calendar.current.isDate(before.date, inSameDayAs: message.date) { divider(ChatTime.day(message.date, now: said.today)) }
            if said.firstNew { divider("New", accent: true) }
            row(said)
        }
        .modifier(ComesIn(.row, coming)).environment(\.coming, coming)
    }

    private func finish(_ chat: Chat, _ seen: [Member], _ replying: [Member], _ newReplies: [Message], _ today: Date) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if !seen.isEmpty {
                SeenBy(chat: chat, members: seen).padding(.leading, icon + Metrics.gutter).padding(.top, 7)
                    .transition(.asymmetric(insertion: .opacity, removal: .identity))
            }
            if !replying.isEmpty {
                ReplyingRow(chat: chat, members: replying, iconSize: icon, behind: Color(thread == nil ? theme.page : theme.sidebar)) { [place = ChatStore.place(chat.id, thread)] in store.dotsAt[place, default: .init()][keyPath: $0] = $1 }.padding(.top, 15)
                    .transition(.asymmetric(insertion: .opacity, removal: .identity))
            }
            if !newReplies.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(newReplies) { first in NewReplies(first: first, chat: chat, now: today) { store.openThread(first.threadID) } }
                }
                .padding(.leading, Metrics.icon + Metrics.gutter).padding(.top, 12).transition(.opacity)
            }
            Color.clear.frame(height: 6)
        }
        .animation(motion.quick, value: seen.map(\.id) + replying.map(\.id) + newReplies.map(\.id))
    }

    @ViewBuilder private func row(_ said: Said) -> some View {
        let message = said.message, before = said.before
        if message.isTalk {
            // Someone going on keeps their name, unless it is the reply under the message that started the thread.
            let apart = thread == nil ? message.replyTo != nil || before?.replies != nil : said.second
            let continues = before.map { $0.isTalk && $0.from?.id == message.from?.id && !apart && message.edited != true && message.at - $0.at < 300_000 } ?? false
            MessageRow(chat: said.chat, message: message, continues: continues, repliesToPrevious: before?.id == message.replyTo?.id, iconSize: icon, now: said.today, editing: said.editing, unseen: said.unseen,
                       onReply: thread == nil ? { store.reply(to: message.id) } : nil)
                .modifier(Landed(store: store, message: message.id, place: ChatStore.place(said.chat.id, thread)))
                .padding(.top, before == nil ? 8 : !continues ? 15 : message.files == nil && before?.files == nil ? 4 : 12)
        } else {
            EventLine(store: store, chat: said.chat, message: message, hello: said.hello)
                .padding(.leading, Metrics.icon + Metrics.gutter).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 12)
        }
    }

    private func divider(_ text: String, accent: Bool = false) -> some View {
        HStack(spacing: 10) {
            Color(theme.divider).frame(height: 1)
            Text(text).font(theme.type.detail.weight(.medium)).foregroundStyle(Color(accent ? theme.accent : theme.secondary))
            Color(theme.divider).frame(height: 1)
        }.padding(.top, 16)
    }
}

/// Soft frosted edge behind the floating chat header as messages scroll underneath.
private struct HeaderScrim: View {
    @Environment(\.theme) private var theme
    @Environment(\.motion) private var motion
    @Environment(\.offscreen) private var offscreen
    @Environment(\.accessibilityReduceTransparency) private var solid
    let scrolled: Bool
    let hovered: Bool

    var body: some View {
        ZStack {
            if !offscreen && !solid {
                WindowBlur()
                    .mask {
                        LinearGradient(stops: [
                            .init(color: .black, location: 0),
                            .init(color: .black.opacity(0.9), location: 0.68),
                            .init(color: .clear, location: 1),
                        ], startPoint: .top, endPoint: .bottom)
                    }
            }
            LinearGradient(stops: solid ? [
                .init(color: Color(theme.page), location: 0),
                .init(color: Color(theme.page), location: 0.8),
                .init(color: Color(theme.page).opacity(0), location: 1),
            ] : [
                .init(color: Color(theme.page).opacity(hovered ? 0.56 : 0.36), location: 0),
                .init(color: Color(theme.page).opacity(hovered ? 0.3 : 0.16), location: 0.68),
                .init(color: Color(theme.page).opacity(0), location: 1),
            ], startPoint: .top, endPoint: .bottom)
        }
        .frame(height: Metrics.header + 10)
        .opacity(scrolled || hovered ? 1 : 0)
        .animation(motion.quick, value: scrolled)
        .animation(motion.quick, value: hovered)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct WindowBlur: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .withinWindow
        view.material = .headerView
        view.state = .active
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

private struct ChatHeader: View {
    @Environment(\.theme) private var theme
    @Environment(\.motion) private var motion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.offscreen) private var offscreen
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.controlActiveState) private var activity
    @Bindable var store: ChatStore
    let chat: Chat
    let underHeader: Bool
    @Binding var hovering: Bool

    private var usesGlass: Bool {
        if #available(macOS 26, *) { return !offscreen && !solid }
        return false
    }
    private var bordered: Bool { hovering || (underHeader && !usesGlass) }

    var body: some View {
        HStack(spacing: 10) {
            titleButton.lineLimit(1).layoutPriority(1)
            Spacer(minLength: 0)
            // Keep the icons available when a long title needs truncation.
            ViewThatFits(in: .horizontal) {
                HeaderMembers(store: store, chat: chat)
                Color.clear.frame(width: 0, height: 24)
            }.layoutPriority(2)
            actions
        }
        .padding(.horizontal, 16).frame(height: Metrics.header)
        .onHover { hovering = $0 }
        .onChange(of: activity) { _, state in if state == .inactive { hovering = false } }
    }

    @ViewBuilder private var titleButton: some View {
        // To the page of its group, with everyone and all its chats. The chat with one person has only its own.
        let group = chat.isDirect ? nil : store.group(of: chat), only = group.flatMap(store.only(in:)) != nil
        let isOpen = store.showsInfo && (group == nil || store.showsGroup)
        let pill = Button { if isOpen { store.showsInfo = false } else if let group { store.showInfo(ofGroup: group.id) } else { store.showsInfo = true; store.showsGroup = false } } label: {
            HStack(spacing: 6) {
                if let group { LetterTile(group, size: 22).padding(.trailing, 2) }
                Text(only ? group?.title ?? "" : chat.title).font(theme.type.chatTitle).foregroundStyle(Color(theme.ink)).layoutPriority(1)
                if !only, let title = store.groupTitle(beside: chat) { Text(title).font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary)) }
                if chat.isActive && chat.automaticTitle == true && group == nil && !chat.isDirect {
                    Image(systemName: "pencil").font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary))
                }
            }
            .padding(.leading, group == nil ? 12 : 8).padding(.trailing, 12)
            .frame(height: 36)
            .contentShape(Capsule())
        }
        .buttonStyle(PressFeedback())
        .accessibilityAddTraits(.isHeader)
        .help(group != nil ? "People and Chats" : chat.isActive && !chat.isDirect ? "Name this chat in Chat Info" : "Chat Info")

        let rim = Capsule().strokeBorder(
            Color(theme.outline).opacity(bordered ? (colorScheme == .dark ? 0.55 : 0.35) : 0),
            lineWidth: 1
        )
        if #available(macOS 26, *), usesGlass {
            pill
                .glassEffect(underHeader || hovering ? .regular.interactive() : .identity, in: Capsule())
                .overlay { rim }
                .animation(motion.quick, value: hovering)
                .animation(motion.quick, value: underHeader)
        } else {
            pill
                .background(Color(theme.page).opacity(underHeader || hovering ? 1 : 0), in: Capsule())
                .overlay { rim }
                .animation(motion.quick, value: hovering)
                .animation(motion.quick, value: underHeader)
        }
    }

    @ViewBuilder private var actions: some View {
        let row = HStack(spacing: 8) {
            if chat.isActive {
                HeaderButton("Add People", icon: ChatSymbol.invite) { store.add(to: chat) }
            }
            // Where Add People is once you're in it.
            if chat.isOpen { Button("Join") { Task { await store.joinOpen() } }.buttonStyle(ActionButton(height: 36)) }
            let isOpen = store.showsInfo && !store.showsGroup
            HeaderButton("Chat Info", icon: ChatSymbol.info, active: isOpen) { if isOpen { store.showsInfo = false } else { store.showsInfo = true; store.showsGroup = false } }
        }
        if #available(macOS 26, *), !offscreen, !solid {
            GlassEffectContainer(spacing: 8) { row }
        } else {
            row
        }
    }
}

private struct SeenBy: View {
    @Environment(\.theme) private var theme
    let chat: Chat, members: [Member]
    var body: some View {
        let names = chat.seenByList(for: members)
        return ViewThatFits(in: .horizontal) {
            ForEach(atOnce: [12, 8, 5, 3, 2, 1, 0]) { most in
                HStack(spacing: 4) {
                    Text("Seen by").padding(.trailing, 2)
                    ForEach(atOnce: members.prefix(most)) { MemberIcon($0, in: chat, size: 16) }
                    if members.count > most { Text(most == 0 ? "\(members.count)" : "+\(members.count - most)") }
                }
                .font(theme.type.detail).foregroundStyle(Color(theme.secondary)).lineLimit(1).fixedSize()
            }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("Seen by \(names)")
        .help(names)
    }
}

/// A chat nobody else has joined yet.
private struct JustYou: View {
    @Environment(\.theme) private var theme
    @Bindable var store: ChatStore
    let chat: Chat
    var body: some View {
        VStack(spacing: 20) {
            Birds(chat: chat, size: 72)
            Group {
                Text(store.alone(in: chat)).font(theme.type.panelTitle).multilineTextAlignment(.center)
                    .foregroundStyle(Color(theme.ink)).accessibilityAddTraits(.isHeader)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { actions }
                    VStack(spacing: 12) { actions }
                }
            }
            // The birds stay where they are.
            .opacity(chat.isJustYou ? 1 : 0)
        }.padding(.bottom, 20)
            .task(id: chat.changed) { store.refreshInvited(to: chat) }
    }

    @ViewBuilder private var actions: some View {
        button("Add People", agents: false)
        button("Bring an Agent", agents: true)
    }

    private func button(_ title: String, agents: Bool) -> some View {
        Button { store.add(to: chat, agents: agents) } label: {
            Text(title).font(theme.type.button).frame(minWidth: 112)
        }
        .controlSize(.large).modifier(FloatingButton(primary: !agents))
    }
}

/// Where the message box was, once you're no longer in the chat.
private struct Ended: View {
    @Environment(\.theme) private var theme
    @Bindable var store: ChatStore
    let chat: Chat
    @State private var since = Date.now
    var body: some View {
        // Beside a panel in a small window there's no room for both on one line.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { note.frame(minWidth: 0, idealWidth: 130, maxWidth: .infinity, alignment: .leading); delete }
            VStack(alignment: .leading, spacing: 8) { note; delete }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, Metrics.side).padding(.vertical, 14)
    }

    private var note: some View {
        Text(store.ending(of: chat)).font(theme.type.control).foregroundStyle(Color(theme.secondary)).fixedSize(horizontal: false, vertical: true)
    }
    private var delete: some View {
        // It comes where Leave Chat just was, so the second press of a double-click does nothing.
        let group = store.group(of: chat).flatMap { $0.isActive ? nil : $0 }
        return Button(group == nil ? "Delete Chat" : "Delete Group") {
            guard Date.now.timeIntervalSince(since) > 0.7 else { return }
            Task { if let group { await store.forget(group: group.id) } else { await store.forget() } }
        }.buttonStyle(ActionButton(primary: false)).fixedSize()
    }
}
#endif
