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
    private var empty: Bool { chat.isJustYou && !talk.contains(where: \.isTalk) }

    var body: some View {
        ZStack(alignment: .top) {
            GeometryReader { space in
                let bounds = ThreadWidth(available: space.size.width)
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        ZStack {
                            if empty {
                                JustYou(store: store, chat: chat)
                                    .padding(.top, Metrics.header)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                            } else {
                                Transcript(store: store, chat: chat, topInset: Metrics.header, underHeader: $underHeader)
                                    .transition(motion.rise)
                            }
                        }
                        .animation(motion.quick, value: empty)
                        if chat.isActive { Composer(store: store, chat: chat) } else { Ended(store: store, chat: chat) }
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
            ChatHeader(store: store, chat: chat, underHeader: !empty && underHeader, hovering: $hoveringHeader).zIndex(1)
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
    @State private var list = TalkPlace()
    private var place: String { ChatStore.place(chat.id, thread) }
    private var talk: [Message] { store.messages[place] ?? [] }
    private var icon: CGFloat { thread == nil ? Metrics.icon : 28 }
    /// The newest few threads with something new. Their messages may be a long way up. The last message says so itself.
    private var newReplies: [Message] {
        thread == nil && chat.isActive ? Array(store.newReplies.filter { $0.id != talk.last(where: \.isTalk)?.id }.prefix(3)) : []
    }

    private var replying: [Member] { chat.replying(in: thread, at: store.now()) }

    var body: some View {
        let talk = talk, atBottom = list.atEnd
        // Read once. A sign can run out between two looks at the clock, and the row needs someone in it.
        let replying = replying
        let topRow = topInset > 0 ? 1 : 0, earlierRow = thread == nil && store.hasEarlier[place] == true ? 1 : 0, lead = topRow + earlierRow
        TalkList(rows: (topRow == 1 ? ["top"] : []) + (earlierRow == 1 ? ["earlier"] : []) + talk.map(\.id) + ["end"],
                 loose: ["top", "earlier", "end"], fromTop: thread != nil,
                 glides: (seenBy ?? []).map(\.id) + replying.map(\.id) + newReplies.map(\.id), topInset: topInset, roomy: thread == nil ? Metrics.roomy : 0, place: list) { row in
            if topRow == 1, row == 0 {
                Color.clear.frame(height: topInset)
            } else {
                let i = row - lead
                Group {
                    if i < 0 { earlier } else if i == talk.count { finish(replying) } else { line(talk[i], i > 0 ? talk[i - 1] : nil, i) }
                }
                .padding(.horizontal, thread == nil ? Metrics.side : Metrics.threadSide)
            }
        }
        .onChange(of: atBottom, initial: true) { _, value in store.scrolled(toBottom: value, in: place) }
        .onChange(of: list.underHeader, initial: true) { _, value in underHeader?.wrappedValue = value }
        // Your own words always come into view. Someone else's don't pull you away from what you're reading.
        .onChange(of: store.sends[place]) { list.toEnd() }
        // In the middle, because a message has its buttons at the right.
        .overlay(alignment: .bottom) {
            ZStack {
                if !atBottom {
                    let new = thread == nil ? chat.unread > 0 : talk.first?.replies?.isUnread == true, label = new ? "New Messages" : "Latest"
                    Button { list.toEnd() } label: {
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

    /// A message, with what comes between it and the one before.
    private func line(_ message: Message, _ before: Message?, _ i: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if thread != nil, i == 1 {
                let sent = max(talk[0].replies?.count ?? 0, talk.dropFirst().count { ($0.failed ?? "").isEmpty })
                if sent > 0 { divider(Replies.label(sent)) }
                if store.hasEarlier[place] == true { earlier }
            }
            if let before, !Calendar.current.isDate(before.date, inSameDayAs: message.date) { divider(ChatTime.day(message.date, now: store.now())) }
            if isFirstNew(message, before), thread == nil || i > 1 { divider("New", accent: true) }
            row(message, before)
        }
        .modifier(Arrival(at: store.arrival?.id == message.id ? store.arrival?.at : nil))
    }

    /// Who has seen the last message, who is replying, new replies in threads, and the end of the list.
    private func finish(_ replying: [Member]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let seen = seenBy, !seen.isEmpty {
                SeenBy(chat: chat, members: seen).padding(.leading, icon + Metrics.gutter).padding(.top, 7)
                    .transition(.asymmetric(insertion: .opacity, removal: .identity))
            }
            if !replying.isEmpty {
                ReplyingRow(chat: chat, members: replying, iconSize: icon, behind: Color(thread == nil ? theme.page : theme.sidebar)).padding(.top, 15)
                    .transition(.asymmetric(insertion: .opacity, removal: .identity))
            }
            if !newReplies.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(newReplies) { first in NewReplies(first: first, chat: chat, now: store.now()) { store.openThread(first.threadID) } }
                }
                .padding(.leading, Metrics.icon + Metrics.gutter).padding(.top, 12).transition(.opacity)
            }
            Color.clear.frame(height: 6)
        }
        .animation(motion.quick, value: (seenBy ?? []).map(\.id) + replying.map(\.id) + newReplies.map(\.id))
    }

    private var earlier: some View {
        Button(thread == nil ? "Show Earlier Messages" : "Show Earlier Replies") {
            if let top = talk.dropFirst(thread == nil ? 0 : 1).first?.id { list.hold(top) }
            Task { await store.loadEarlier(place) }
        }
        .buttonStyle(.plain).font(theme.type.secondaryText.weight(.medium)).foregroundStyle(Color(theme.accent)).frame(maxWidth: .infinity).padding(.top, 10)
    }

    @ViewBuilder private func row(_ message: Message, _ before: Message?) -> some View {
        if message.isTalk {
            // Someone going on keeps their name, unless it is the reply under the message that started the thread.
            let apart = thread == nil ? message.replyTo != nil || before?.replies != nil : before?.id == talk.first?.id
            let continues = before.map { $0.isTalk && $0.from?.id == message.from?.id && !apart && message.at - $0.at < 300_000 } ?? false
            MessageRow(chat: chat, message: message, continues: continues, repliesToPrevious: before?.id == message.replyTo?.id, iconSize: icon, now: store.now(),
                       onReply: thread == nil ? { store.reply(to: message.id) } : nil)
                .padding(.top, before == nil ? 8 : !continues ? 15 : message.files == nil && before?.files == nil ? 4 : 12)
        } else { EventRow(message: message).padding(.top, 12) }
    }

    private func isFirstNew(_ m: Message, _ before: Message?) -> Bool {
        guard let from = store.newFrom[place], let pos = m.pos, pos > from, let before else { return false }
        return (before.pos ?? .max) <= from
    }

    private func divider(_ text: String, accent: Bool = false) -> some View {
        HStack(spacing: 10) {
            Color(theme.divider).frame(height: 1)
            Text(text).font(theme.type.detail.weight(.medium)).foregroundStyle(Color(accent ? theme.accent : theme.secondary))
            Color(theme.divider).frame(height: 1)
        }.padding(.top, 16)
    }

    private var seenBy: [Member]? {
        guard let last = talk.last(where: \.isTalk), last.from?.mine == true else { return nil }
        return chat.seenBy(for: last)
    }
}

/// A row may be made a little after its message came.
/// Start on appearance, only for the live row and only for its remaining time.
private struct Arrival: ViewModifier {
    @Environment(\.motion) private var motion
    let at: ContinuousClock.Instant?
    @State private var shown = false

    func body(content: Content) -> some View {
        let duration = Duration.milliseconds(180)
        let elapsed = at?.duration(to: .now) ?? duration
        let remaining = motion.reduced ? 0 : max(0, 1 - elapsed / duration)
        content
            .opacity(shown ? 1 : 1 - 0.85 * remaining)
            .offset(y: shown ? 0 : 9 * remaining)
            .onAppear {
                if remaining > 0 { withAnimation(.easeOut(duration: 0.18 * remaining)) { shown = true } }
            }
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
                HeaderMembers(chat: chat)
                Color.clear.frame(width: 0, height: 24)
            }.layoutPriority(2)
            actions
        }
        .padding(.horizontal, 16).frame(height: Metrics.header)
        .onHover { hovering = $0 }
        .onChange(of: activity) { _, state in if state == .inactive { hovering = false } }
    }

    @ViewBuilder private var titleButton: some View {
        let pill = Button { store.showsInfo.toggle() } label: {
            HStack(spacing: 5) {
                Text(chat.title).font(theme.type.heading).foregroundStyle(Color(theme.ink))
                if chat.isActive && chat.automaticTitle == true {
                    Image(systemName: "pencil").font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary))
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 36)
            .contentShape(Capsule())
        }
        .buttonStyle(PressFeedback())
        .accessibilityAddTraits(.isHeader)
        .help(chat.isActive ? "Name this chat in Chat Info" : "Chat Info")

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
                HeaderButton("Invite or Bring an Agent", icon: ChatSymbol.invite) { store.adding = .both }
                    // The chat you came from closes its own, not the one here.
                    .popover(isPresented: Binding { store.adding == .both && store.selection == chat.id } set: { if !$0, store.adding == .both, store.selection == chat.id { store.adding = nil } }, arrowEdge: .bottom) {
                        AddPopover(store: store, chat: chat, showing: .both).modifier(Themed())
                    }
            }
            HeaderButton("Chat Info", icon: ChatSymbol.info, active: store.showsInfo) { store.showsInfo.toggle() }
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
            if let me = chat.me { TweetingBird(me, in: chat, size: 72) }
            Text("It’s just you here").font(theme.type.panelTitle).multilineTextAlignment(.center)
                .foregroundStyle(Color(theme.ink)).accessibilityAddTraits(.isHeader)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { actions }
                VStack(spacing: 12) { actions }
            }
        }.padding(.bottom, 20)
    }

    @ViewBuilder private var actions: some View {
        button("Invite Someone", .invite)
        button("Bring an Agent", .agent)
    }

    private func button(_ title: String, _ kind: ChatStore.AddPopover) -> some View {
        Button { store.adding = kind } label: {
            Text(title).font(theme.type.button).frame(minWidth: 112)
        }
        .controlSize(.large).modifier(FloatingButton(primary: kind == .invite))
            .popover(isPresented: Binding { store.adding == kind } set: { if !$0, store.adding == kind { store.adding = nil } }, arrowEdge: .bottom) {
                AddPopover(store: store, chat: chat, showing: kind).modifier(Themed())
            }
    }
}

/// Where the message box was, once you're no longer in the chat.
private struct Ended: View {
    @Environment(\.theme) private var theme
    @Bindable var store: ChatStore
    let chat: Chat
    var body: some View {
        // Beside a panel in a small window there's no room for both on one line.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { note.frame(minWidth: 0, idealWidth: 130, maxWidth: .infinity, alignment: .leading); delete }
            VStack(alignment: .leading, spacing: 8) { note; delete }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, Metrics.side).padding(.vertical, 14)
    }

    private var note: some View {
        Text(chat.note ?? "You’re no longer in this chat.").font(theme.type.control).foregroundStyle(Color(theme.secondary)).fixedSize(horizontal: false, vertical: true)
    }
    private var delete: some View { Button("Delete Chat") { Task { await store.forget() } }.buttonStyle(ActionButton(primary: false)).fixedSize() }
}
#endif
