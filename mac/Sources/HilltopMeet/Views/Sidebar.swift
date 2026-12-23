import SwiftUI

enum Metrics {
    static let sidebar: CGFloat = 264, header: CGFloat = 56, side: CGFloat = 20
    static let icon: CGFloat = 38, gutter: CGFloat = 12, measure: CGFloat = 600, panel: CGFloat = 300
    /// Room beside a block of code for each button that shows with a pointer: one for reacting, one for replying.
    #if os(macOS)
    static let beside: CGFloat = 32
    #else
    static let beside: CGFloat = 0
    #endif
}

#if os(macOS)
struct Sidebar: View {
    @Environment(\.theme) private var theme
    @Environment(\.motion) private var motion
    @Bindable var store: ChatStore
    @FocusState private var listFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            // The window's own buttons sit at the left of this row.
            HStack { Spacer(); HeaderButton("New Chat", symbol: "square.and.pencil") { store.beginStarting() } }
                .padding(.trailing, 16).frame(height: Metrics.header)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(Color(theme.secondary)).accessibilityHidden(true)
                PlainField(label: "Search", text: $store.search)
            }
            .font(theme.type.control).padding(.horizontal, 12).padding(.vertical, 6).frame(minHeight: 32)
            .background(Color(theme.field), in: Capsule()).padding(.horizontal, 12).padding(.bottom, 12)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(store.visibleChats) { chat in
                            ChatRow(chat: chat, selected: chat.id == store.selection && !store.starting, focused: listFocused, now: store.now())
                                .onTapGesture { store.show(chat.id) }
                                .accessibilityAction { store.show(chat.id) }
                                .contextMenu { ChatChoices(store: store, chat: chat) }
                                .id(chat.id)
                        }
                    }
                    .animation(motion.slide, value: store.chats.map(\.id))
                    .padding(.horizontal, 8).padding(.bottom, 8)
                }
                .focusable(interactions: .edit).focused($listFocused).focusEffectDisabled()
                .onMoveCommand { way in
                    if way == .up { store.step(-1, browsing: true) } else if way == .down { store.step(1, browsing: true) }
                }
                .onKeyPress(.return) { store.browsing = false; return .handled }
                .onChange(of: listFocused) { _, now in if now { store.browsing = true } }
                .onChange(of: store.selection) { _, id in if let id { proxy.scrollTo(id) } }
                .accessibilityElement(children: .contain).accessibilityLabel("Chats")
            }
            if store.isOffline {
                Label("Not connected. Trying again…", systemImage: "wifi.slash").font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary))
                    .padding(.vertical, 10).frame(maxWidth: .infinity)
            }
            if store.update.isReady { UpdateNote(store: store).transition(motion.rise) }
        }
        .animation(motion.quick, value: store.update.isReady)
        .frame(width: Metrics.sidebar).background(Color(theme.sidebar))
    }
}
#endif

/// What you can do to a chat from the list. The Chat menu has the same.
struct ChatChoices: View {
    let store: ChatStore, chat: Chat

    var body: some View {
        Button(chat.isPinned ? "Unpin" : "Pin", systemImage: chat.isPinned ? "pin.slash" : "pin") { store.setPinned(chat.id, !chat.isPinned) }
        if chat.isActive {
            Button(chat.isUnread ? "Mark as Read" : "Mark as Unread", systemImage: chat.isUnread ? "message" : "message.badge") { store.setRead(chat.id, chat.isUnread) }
        }
    }
}

private struct ChatRow: View {
    @Environment(\.theme) private var theme
    let chat: Chat, selected: Bool, focused: Bool, now: Date

    var body: some View {
        let unread = chat.isUnread
        #if os(macOS)
        let separateTime = theme.type.chrome > 1.3
        #else
        let separateTime = false
        #endif
        let time = Text(ChatTime.brief(chat.lastActivity, now: now)).font(theme.type.detail).foregroundStyle(Color(theme.secondary))
        HStack(spacing: 10) {
            ChatIcon(chat: chat, behind: Color(selected ? theme.selection : theme.sidebar)).opacity(chat.isActive ? 1 : 0.55)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(chat.title).font(theme.type.control.weight(.semibold)).foregroundStyle(Color(theme.ink))
                    Spacer(minLength: 6)
                    if chat.isPinned { Image(systemName: "pin.fill").font(theme.type.smallSymbol).foregroundStyle(Color(theme.secondary)).transition(.opacity) }
                    if !separateTime { time.layoutPriority(1) }
                }
                HStack(spacing: 6) {
                    Text(chat.preview).font(theme.type.secondaryText.weight(unread ? .medium : .regular)).foregroundStyle(Color(unread ? theme.ink : theme.secondary))
                    Spacer(minLength: 0)
                    if unread { Circle().fill(Color(theme.accent)).frame(width: 8, height: 8) }
                }
                if separateTime { time }
            }.lineLimit(1)
        }
        .padding(.horizontal, 12).padding(.vertical, 8).frame(minHeight: 60)
        .background(selected ? Color(theme.selection) : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay { if selected && focused { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color(theme.accent), lineWidth: 2) } }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(chat.title). \(chat.preview)")
        .accessibilityValue([chat.unread > 0 && unread ? "\(chat.unread) unread" : unread ? "Marked unread" : nil, chat.isPinned ? "Pinned" : nil].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}
