import SwiftUI

struct ChatView: View {
    @Environment(\.theme) private var theme
    @Bindable var store: ChatStore
    let chat: Chat

    var body: some View {
        VStack(spacing: 0) {
            ChatHeader(store: store, chat: chat)
            if chat.isJustYou && !talk.contains(where: \.isTalk) {
                JustYou(store: store, chat: chat).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Transcript(store: store, chat: chat, talk: talk).id(chat.id)
            }
            if chat.isActive { Composer(store: store, chat: chat).id(chat.id) } else { Ended(store: store, chat: chat) }
        }
        .frame(maxWidth: .infinity).background(Color(theme.page))
    }
    private var talk: [Message] { store.messages[chat.id] ?? [] }
}

private struct Transcript: View {
    @Environment(\.theme) private var theme
    @Bindable var store: ChatStore
    let chat: Chat, talk: [Message]
    @State private var atBottom = true
    private static let end = "end"

    var body: some View {
        ScrollViewReader { proxy in
            GeometryReader { frame in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if store.hasEarlier[chat.id] == true {
                            Button("Show Earlier Messages") {
                                let top = talk.first?.id
                                Task { await store.loadEarlier(chat.id); if let top { proxy.scrollTo(top, anchor: .top) } }
                            }
                            .buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(Color(theme.accent)).frame(maxWidth: .infinity).padding(.top, 10)
                        }
                        ForEach(Array(talk.enumerated()), id: \.element.id) { i, message in
                            let before = i > 0 ? talk[i - 1] : nil
                            if let before, !Calendar.current.isDate(before.date, inSameDayAs: message.date) { divider(ChatTime.day(message.date, now: store.now())) }
                            if isFirstNew(message, before) { divider("New", accent: true) }
                            row(message, before, proxy).id(message.id)
                        }
                        if let seen = seenBy, !seen.isEmpty {
                            SeenBy(chat: chat, members: seen).padding(.leading, Metrics.icon + Metrics.gutter).padding(.top, 7)
                        }
                        Color.clear.frame(height: 6).id(Self.end)
                            .background(GeometryReader { g in Color.clear.preference(key: EndKey.self, value: g.frame(in: .named("talk")).maxY) })
                    }
                    .padding(.horizontal, Metrics.side)
                }
                .coordinateSpace(name: "talk")
                .defaultScrollAnchor(.bottom)
                .onAppear { store.scrolled(toBottom: true) }
                .onPreferenceChange(EndKey.self) { y in
                    let now = y <= frame.size.height + 40
                    if now != atBottom { atBottom = now; store.scrolled(toBottom: now) }
                }
                .onChange(of: talk.last?.id) { _, _ in
                    // Follow the conversation, unless the reader has gone back to something. Your own words always show.
                    if atBottom || talk.last?.from?.isMe == true { proxy.scrollTo(Self.end, anchor: .bottom) }
                }
                .onChange(of: talk.isEmpty) { _, _ in proxy.scrollTo(Self.end, anchor: .bottom) }
                .overlay(alignment: .bottom) {
                    if !atBottom {
                        Button(chat.unread > 0 ? "New Messages" : "Latest") { withAnimation { proxy.scrollTo(Self.end, anchor: .bottom) } }
                            .buttonStyle(ActionButton(primary: chat.unread > 0)).padding(.bottom, 8)
                    }
                }
            }
        }
    }

    @ViewBuilder private func row(_ message: Message, _ before: Message?, _ proxy: ScrollViewProxy) -> some View {
        if message.isTalk {
            let continues = before.map { $0.isTalk && $0.from?.id == message.from?.id && message.replyTo == nil && message.at - $0.at < 300_000 } ?? false
            MessageRow(chat: chat, message: message, continues: continues, onReply: { store.reply(to: message.id) },
                       onShowQuoted: { if let id = message.replyTo?.id { withAnimation { proxy.scrollTo(id, anchor: .center) } } })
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

private struct EndKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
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
                HStack(spacing: 4) { ForEach(chat.roster.prefix(8)) { MemberIcon($0, in: chat, size: 24) } }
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
