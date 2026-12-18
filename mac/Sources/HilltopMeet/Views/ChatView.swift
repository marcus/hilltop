import SwiftUI

struct ChatView: View {
    @Environment(\.theme) private var theme
    @Bindable var store: ChatStore
    let chat: Chat

    @Environment(\.motion) private var motion
    private var empty: Bool { chat.isJustYou && !talk.contains(where: \.isTalk) }

    var body: some View {
        VStack(spacing: 0) {
            ChatHeader(store: store, chat: chat)
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    ZStack {
                        if empty {
                            JustYou(store: store, chat: chat).frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            Transcript(store: store, chat: chat, talk: talk).transition(motion.rise)
                        }
                    }
                    .animation(motion.quick, value: empty)
                    if chat.isActive { Composer(store: store, chat: chat) } else { Ended(store: store, chat: chat) }
                }.frame(maxWidth: .infinity).clipped()
                if store.showsInfo {
                    InfoPanel(store: store, chat: chat).transition(.move(edge: .trailing))
                }
            }
            .animation(motion.slide, value: store.showsInfo)
            .clipped()
        }
        .frame(maxWidth: .infinity).background(Color(theme.page))
    }
    private var talk: [Message] { store.messages[chat.id] ?? [] }
}

private struct Transcript: View {
    @Environment(\.theme) private var theme
    @Bindable var store: ChatStore
    let chat: Chat, talk: [Message]
    @Environment(\.motion) private var motion
    @State private var atBottom = true
    @State private var destination: Message.ID?
    @State private var highlight: Message.ID?
    @AccessibilityFocusState private var spoken: Message.ID?
    private static let end = "end"

    var body: some View {
        ScrollViewReader { proxy in
            GeometryReader { frame in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if store.hasEarlier[chat.id] == true {
                            Button("Show Earlier Messages") {
                                let top = talk.first?.id
                                Task { await store.loadEarlier(chat.id); if let top { proxy.scrollTo(top, anchor: .top) } }
                            }
                            .buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(Color(theme.accent)).frame(maxWidth: .infinity).padding(.top, 10)
                        }
                        ForEach(Array(talk.enumerated()), id: \.element.id) { i, message in
                            let before = i > 0 ? talk[i - 1] : nil
                            VStack(alignment: .leading, spacing: 0) {
                                if let before, !Calendar.current.isDate(before.date, inSameDayAs: message.date) { divider(ChatTime.day(message.date, now: store.now())) }
                                if isFirstNew(message, before) { divider("New", accent: true) }
                                row(message, before)
                                    .accessibilityFocused($spoken, equals: message.id)
                            }
                            .id(message.id)
                            .modifier(Arrival(at: store.arrival?.id == message.id ? store.arrival?.at : nil))
                        }
                        if let seen = seenBy, !seen.isEmpty {
                            SeenBy(chat: chat, members: seen).padding(.leading, Metrics.icon + Metrics.gutter).padding(.top, 7)
                                .transition(.asymmetric(insertion: .opacity, removal: .identity))
                        }
                        Color.clear.frame(height: 6).id(Self.end)
                    }
                    .animation(atBottom ? motion.quick : nil, value: seenBy?.map(\.id))
                    .padding(.horizontal, Metrics.side)
                    .onGeometryChange(for: Bool.self) { g in
                        g.frame(in: .scrollView).maxY <= frame.size.height + 2
                    } action: { atBottom = $0 }
                }
                .modifier(ReadingAnchor(atBottom: atBottom))
                .onChange(of: atBottom, initial: true) { _, value in store.scrolled(toBottom: value) }
                .onChange(of: talk.last?.id) { _, _ in
                    if atBottom { proxy.scrollTo(Self.end, anchor: .bottom) }
                }
                .onChange(of: frame.size.height) { _, _ in
                    if atBottom { proxy.scrollTo(Self.end, anchor: .bottom) }
                }
                .task(id: store.original) {
                    guard let id = store.original else { return }
                    await store.loadEarlier(chat.id, through: id)
                    guard !Task.isCancelled, store.original == id else { return }
                    guard store.messages[chat.id]?.contains(where: { $0.id == id }) == true else {
                        store.original = nil
                        return
                    }
                    // Wait for the new IDs to enter the scroll view before navigating.
                    destination = id
                }
                .onChange(of: destination) { _, target in
                    guard let id = target else { return }
                    withAnimation(motion.slide) { proxy.scrollTo(id, anchor: .center) }
                    spoken = id
                    withAnimation(motion.quick) { highlight = id }
                }
                .task(id: destination) {
                    guard let id = destination else { return }
                    try? await Task.sleep(for: .milliseconds(850))
                    guard !Task.isCancelled, store.original == id else { return }
                    withAnimation(motion.slide) { highlight = nil }
                    destination = nil
                    store.original = nil
                }
                .overlay(alignment: .bottomTrailing) {
                    ZStack {
                        if !atBottom {
                            let label = chat.unread > 0 ? "New Messages" : "Latest"
                            Button { withAnimation(motion.slide) { proxy.scrollTo(Self.end, anchor: .bottom) } } label: {
                                Image(systemName: "arrow.down").font(.system(size: 14, weight: .semibold))
                            }
                            .controlSize(.large).buttonBorderShape(.circle)
                            .modifier(FloatingButton(primary: chat.unread > 0))
                            .accessibilityLabel(label).help(label).padding(.trailing, Metrics.side).padding(.bottom, 8)
                            .transition(motion.rise)
                        }
                    }
                    .animation(motion.quick, value: atBottom)
                }
            }
        }
    }

    @ViewBuilder private func row(_ message: Message, _ before: Message?) -> some View {
        if message.isTalk {
            let continues = before.map { $0.isTalk && $0.from?.id == message.from?.id && message.replyTo == nil && message.at - $0.at < 300_000 } ?? false
            MessageRow(chat: chat, message: message, continues: continues, repliesToPrevious: before?.id == message.replyTo?.id,
                       onReply: { store.reply(to: message.id) },
                       onShowQuoted: { store.original = message.replyTo?.id })
                .background {
                    RoundedRectangle(cornerRadius: 9).fill(Color(theme.selection))
                        .opacity(highlight == message.id ? 0.75 : 0).padding(-5)
                }
                .padding(.top, before == nil ? 8 : continues ? 4 : 15)
        } else { EventRow(message: message).padding(.top, 12) }
    }

    private func isFirstNew(_ m: Message, _ before: Message?) -> Bool {
        guard let from = store.newFrom[chat.id], let pos = m.pos, pos > from, let before else { return false }
        return (before.pos ?? .max) <= from
    }

    private func divider(_ text: String, accent: Bool = false) -> some View {
        HStack(spacing: 10) {
            Color(theme.divider).frame(height: 1)
            Text(text).font(.system(size: 11, weight: .medium)).foregroundStyle(Color(accent ? theme.accent : theme.secondary))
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
    func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content.defaultScrollAnchor(.bottom)
                .defaultScrollAnchor(atBottom ? .bottom : nil, for: .sizeChanges)
        } else {
            content.defaultScrollAnchor(atBottom ? .bottom : nil)
        }
    }
}

private struct ChatHeader: View {
    @Environment(\.motion) private var motion
    @Environment(\.theme) private var theme
    @Bindable var store: ChatStore
    let chat: Chat

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Button { store.showsInfo.toggle() } label: {
                    HStack(spacing: 5) {
                        Text(chat.title).font(.system(size: 16, weight: .bold)).foregroundStyle(Color(theme.ink))
                        if chat.isActive && chat.automaticTitle == true {
                            Image(systemName: "pencil").font(.system(size: 12)).foregroundStyle(Color(theme.secondary))
                        }
                    }
                }
                .buttonStyle(.plain).accessibilityAddTraits(.isHeader)
                .help(chat.isActive ? "Name this chat in Chat Info" : "Chat Info")
                if chat.automaticTitle != true { Text(chat.memberNames).font(.system(size: 11.5)).foregroundStyle(Color(theme.secondary)) }
            }.lineLimit(1).layoutPriority(1)
            Spacer(minLength: 0)
            // The icons give way first when the panel takes the room.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) { ForEach(chat.roster.prefix(8)) { MemberIcon($0, in: chat, size: 24).transition(motion.rise) } }
                    .animation(motion.quick, value: chat.roster.map(\.id))
                Color.clear.frame(width: 0, height: 24)
            }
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
        HStack(spacing: 4) {
            Text("Seen by").font(.system(size: 11)).foregroundStyle(Color(theme.secondary)).padding(.trailing, 2)
            ForEach(members.prefix(12)) { MemberIcon($0, in: chat, size: 16) }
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
            Text("It’s just you here").font(.system(size: 21, weight: .semibold))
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
            Text(title).font(.system(size: 13.5, weight: .medium)).frame(width: 110)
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
        HStack(spacing: 12) {
            Text(chat.note ?? "You’re no longer in this chat.").font(.system(size: 13)).foregroundStyle(Color(theme.secondary)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("Delete Chat") { Task { await store.forget() } }.buttonStyle(ActionButton(primary: false))
        }
        .padding(.horizontal, Metrics.side).padding(.vertical, 14)
    }
}
