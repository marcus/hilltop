#if os(macOS)
import SwiftUI

struct ChatView: View {
    @Environment(\.theme) private var theme
    @Bindable var store: ChatStore
    let chat: Chat

    @Environment(\.motion) private var motion
    private var empty: Bool { chat.isJustYou && !talk.contains(where: \.isTalk) }

    var body: some View {
        VStack(spacing: 0) {
            ChatHeader(store: store, chat: chat).zIndex(1)
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    ZStack {
                        if empty {
                            JustYou(store: store, chat: chat).frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            Transcript(store: store, chat: chat).transition(motion.rise)
                        }
                    }
                    .animation(motion.quick, value: empty)
                    if chat.isActive { Composer(store: store, chat: chat) } else { Ended(store: store, chat: chat) }
                }
                .frame(maxWidth: .infinity)
                // Beside a thread, each takes what is dropped on it.
                .overlay { if chat.isActive, store.thread != nil { DropArea(store: store) } }
                .clipped()
                // Each slides in whole. Without the groups, menus and the formatting buttons get there first.
                ZStack(alignment: .trailing) {
                    if let thread = store.thread {
                        ThreadPanel(store: store, chat: chat, thread: thread).geometryGroup().transition(.move(edge: .trailing))
                    } else if store.showsInfo {
                        InfoPanel(store: store, chat: chat).geometryGroup().transition(.move(edge: .trailing))
                    }
                }
            }
            .animation(motion.slide, value: store.showsInfo)
            .animation(motion.slide, value: store.thread == nil)
            .clipped()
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
    @Environment(\.motion) private var motion
    @State private var atBottom = true
    @State private var last = Last()
    private static let end = "end"
    /// How far the end is below what is showing, in a window and a list of these sizes.
    private struct Edge: Equatable {
        var below = CGFloat.zero, room = CGSize.zero, list = CGSize.zero
        var top: CGFloat { list.height - room.height - below }
    }
    private final class Last { var edge = Edge(), resized = ContinuousClock.now }
    private var place: String { ChatStore.place(chat.id, thread) }
    private var talk: [Message] { store.messages[place] ?? [] }
    private var icon: CGFloat { thread == nil ? Metrics.icon : 28 }
    /// The newest few threads with something new. Their messages may be a long way up. The last message says so itself.
    private var newReplies: [Message] {
        thread == nil && chat.isActive ? Array(store.newReplies.filter { $0.id != talk.last(where: \.isTalk)?.id }.prefix(3)) : []
    }

    var body: some View {
        ScrollViewReader { proxy in
            GeometryReader { frame in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        LazyVStack(alignment: .leading, spacing: 0) {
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
                                .modifier(Arrival(at: store.arrival?.id == message.id ? store.arrival?.at : nil))
                            }
                        }
                        // Not among the lazy rows. With the end in there, the messages were sometimes left undrawn.
                        finish
                    }
                    .animation(atBottom ? motion.quick : nil, value: seenBy?.map(\.id))
                    .animation(atBottom ? motion.quick : nil, value: newReplies.map(\.id))
                    .padding(.horizontal, thread == nil ? Metrics.side : Metrics.threadSide)
                    .onGeometryChange(for: Edge.self) { g in
                        Edge(below: g.frame(in: .scrollView).maxY - frame.size.height, room: frame.size, list: g.size)
                    } action: { now in
                        // Only scrolling up leaves the end. A smaller window, a panel or rows being measured move it, and someone reading there stays there.
                        let was = last.edge, resized = now.room != was.room, measured = now.list != was.list
                        last.edge = now
                        if resized { last.resized = .now }
                        // After a new size the list takes a few steps to settle, and may say it is at the end before it is.
                        let settling = .now - last.resized < .milliseconds(300)
                        if atBottom, resized || now.below > 2 && (settling || measured && now.top >= was.top) {
                            // Once this layout is done. Until then the list still scrolls within its old size.
                            DispatchQueue.main.async { if atBottom { proxy.scrollTo(Self.end, anchor: .bottom) } }
                        } else if now.below <= 2 { atBottom = true } else if !measured, now.below > was.below { atBottom = false }
                    }
                }
                .modifier(ReadingAnchor(atBottom: atBottom, fromTop: thread != nil))
                .onChange(of: atBottom, initial: true) { _, value in store.scrolled(toBottom: value, inThread: thread != nil) }
                .onChange(of: [talk.last?.id] + newReplies.map(\.id)) { _, _ in
                    if atBottom { proxy.scrollTo(Self.end, anchor: .bottom) }
                }
                .overlay(alignment: .bottomTrailing) {
                    ZStack {
                        if !atBottom {
                            let new = thread == nil ? chat.unread > 0 : talk.first?.replies?.isUnread == true, label = new ? "New Messages" : "Latest"
                            Button { withAnimation(motion.slide) { proxy.scrollTo(Self.end, anchor: .bottom) } } label: {
                                Image(systemName: "arrow.down").font(.toolSymbol.weight(.semibold))
                            }
                            .controlSize(.large).modifier(FloatingButton(primary: new, round: true))
                            .accessibilityLabel(label).help(label).padding(.trailing, Metrics.side).padding(.bottom, 8)
                            .transition(motion.rise)
                        }
                    }
                    .animation(motion.quick, value: atBottom)
                }
            }
        }
    }

    /// Who has seen the last message, new replies in threads, and the end of the list.
    @ViewBuilder private var finish: some View {
        if let seen = seenBy, !seen.isEmpty {
            SeenBy(chat: chat, members: seen).padding(.leading, icon + Metrics.gutter).padding(.top, 7)
                .transition(.asymmetric(insertion: .opacity, removal: .identity))
        }
        if !newReplies.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(newReplies) { first in NewReplies(first: first, chat: chat, now: store.now()) { store.openThread(first.threadID) } }
            }
            .padding(.leading, Metrics.icon + Metrics.gutter).padding(.top, 12).transition(.opacity)
        }
        Color.clear.frame(height: 6).id(Self.end)
    }

    @ViewBuilder private func earlier(_ proxy: ScrollViewProxy) -> some View {
        if store.hasEarlier[place] == true {
            Button(thread == nil ? "Show Earlier Messages" : "Show Earlier Replies") {
                let top = talk.dropFirst(thread == nil ? 0 : 1).first?.id
                Task { await store.loadEarlier(place); if let top { atBottom = false; proxy.scrollTo(top, anchor: .top) } }
            }
            .buttonStyle(.plain).font(.secondaryText.weight(.medium)).foregroundStyle(Color(theme.accent)).frame(maxWidth: .infinity).padding(.top, 10)
        }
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
            Text(text).font(.detail.weight(.medium)).foregroundStyle(Color(accent ? theme.accent : theme.secondary))
            Color(theme.divider).frame(height: 1)
        }.padding(.top, 16)
    }

    private var seenBy: [Member]? {
        guard let last = talk.last(where: \.isTalk), last.from?.mine == true, let seen = last.seenBy else { return nil }
        return chat.others.filter { seen.contains($0.label) }
    }
}

/// Lazy stacks may create a new cell after the scroll transaction has ended.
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

private struct ReadingAnchor: ViewModifier {
    let atBottom: Bool
    /// A short thread starts under its title.
    var fromTop = false
    func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content.defaultScrollAnchor(.bottom)
                .defaultScrollAnchor(fromTop ? .top : .bottom, for: .alignment)
                .defaultScrollAnchor(atBottom ? .bottom : nil, for: .sizeChanges)
        } else {
            content.defaultScrollAnchor(atBottom ? .bottom : nil)
        }
    }
}

private struct ChatHeader: View {
    @Environment(\.theme) private var theme
    @Bindable var store: ChatStore
    let chat: Chat

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Button { store.showsInfo.toggle() } label: {
                    HStack(spacing: 5) {
                        Text(chat.title).font(.heading).foregroundStyle(Color(theme.ink))
                        if chat.isActive && chat.automaticTitle == true {
                            Image(systemName: "pencil").font(.secondaryText).foregroundStyle(Color(theme.secondary))
                        }
                    }
                }
                .buttonStyle(.plain).accessibilityAddTraits(.isHeader)
                .help(chat.isActive ? "Name this chat in Chat Info" : "Chat Info")
                if chat.automaticTitle != true { Text(chat.memberNames).font(.secondaryText).foregroundStyle(Color(theme.secondary)) }
            }.lineLimit(1).layoutPriority(1)
            Spacer(minLength: 0)
            // Keep the icons available when a long list of names needs truncation.
            ViewThatFits(in: .horizontal) {
                HeaderMembers(chat: chat)
                Color.clear.frame(width: 0, height: 24)
            }.layoutPriority(2)
            HStack(spacing: 4) {
                if chat.isActive {
                    ToolButton("Invite or Bring an Agent", symbol: "person.badge.plus") { store.adding = .both }
                        .popover(isPresented: Binding { store.adding == .both } set: { if !$0, store.adding == .both { store.adding = nil } }, arrowEdge: .bottom) {
                            AddPopover(store: store, chat: chat, showing: .both).modifier(Themed())
                        }
                }
                ToolButton("Chat Info", symbol: "info.circle") { store.showsInfo.toggle() }.accessibilityAddTraits(store.showsInfo ? .isSelected : [])
            }
        }
        .padding(.leading, Metrics.side).padding(.trailing, 16).frame(height: Metrics.header)
    }
}

private struct SeenBy: View {
    @Environment(\.theme) private var theme
    let chat: Chat, members: [Member]
    var body: some View {
        // As many icons as there is room for, on one line.
        ViewThatFits(in: .horizontal) {
            ForEach(atOnce: [12, 8, 5, 3, 2, 1, 0]) { most in
                HStack(spacing: 4) {
                    Text("Seen by").padding(.trailing, 2)
                    ForEach(atOnce: members.prefix(most)) { MemberIcon($0, in: chat, size: 16) }
                    if members.count > most { Text(most == 0 ? "\(members.count)" : "+\(members.count - most)") }
                }
                .font(.detail).foregroundStyle(Color(theme.secondary)).lineLimit(1).fixedSize()
            }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("Seen by \(members.map(\.name).formatted(.list(type: .and)))")
        .help(members.map(\.name).formatted(.list(type: .and)))
    }
}

/// A chat nobody else has joined yet.
private struct JustYou: View {
    @Environment(\.theme) private var theme
    @Bindable var store: ChatStore
    let chat: Chat
    var body: some View {
        VStack(spacing: 18) {
            if let me = chat.me { MemberIcon(me, in: chat, size: 72) }
            Text("It’s just you here").font(.panelTitle)
                .foregroundStyle(Color(theme.ink)).accessibilityAddTraits(.isHeader)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { actions }
                VStack(spacing: 10) { actions }
            }
        }.padding(.bottom, 20)
    }

    @ViewBuilder private var actions: some View {
        button("Invite Someone", .invite)
        button("Bring an Agent", .agent)
    }

    private func button(_ title: String, _ kind: ChatStore.AddPopover) -> some View {
        Button { store.adding = kind } label: {
            Text(title).font(.button).frame(width: 110)
        }
        .controlSize(.large).modifier(FloatingButton())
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
        Text(chat.note ?? "You’re no longer in this chat.").font(.control).foregroundStyle(Color(theme.secondary)).fixedSize(horizontal: false, vertical: true)
    }
    private var delete: some View { Button("Delete Chat") { Task { await store.forget() } }.buttonStyle(ActionButton(primary: false)).fixedSize() }
}
#endif
