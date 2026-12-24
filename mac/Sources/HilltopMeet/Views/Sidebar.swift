import SwiftUI

enum Metrics {
    static let sidebar: CGFloat = 264, sidebarCollapsed: CGFloat = 96, header: CGFloat = 56, side: CGFloat = 20
    /// Maximum width of a picture mosaic.
    static let icon: CGFloat = 38, gutter: CGFloat = 12, measure: CGFloat = 600, panel: CGFloat = 300
    /// Room at the right of a message for each button that shows with a pointer: one for reacting, one for replying.
    static let beside: CGFloat = 32
    /// A chat narrower than this has room for one of them. With both, the words would get less than 256.
    static let roomy: CGFloat = 256 + icon + gutter + side * 2 + beside * 2
}

#if os(macOS)
struct Sidebar: View {
    @Environment(\.theme) private var theme
    @Environment(\.motion) private var motion
    @Environment(\.offscreen) private var offscreen
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Bindable var store: ChatStore
    @FocusState private var listFocused: Bool

    /// Only the icons.
    private var collapsed: Bool { store.keep.sidebarCollapsed }

    var body: some View {
        // The day, and not the time, so a row is drawn again only when its chat changes.
        let chats = store.visibleChats, today = Calendar.current.startOfDay(for: store.now())
        // With no pin symbol on the icons, a line sets the pinned ones apart.
        let firstUnpinned = collapsed && chats.first?.isPinned == true ? chats.first { !$0.isPinned }?.id : nil
        VStack(spacing: 0) {
            // The window's own buttons sit at the left of this row, and fill it when only the icons show.
            if collapsed {
                buttons.padding(.top, Metrics.header).padding(.bottom, 12)
            } else {
                HStack { Spacer(); buttons }.padding(.trailing, 16).frame(height: Metrics.header)
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Color(theme.secondary)).accessibilityHidden(true)
                    PlainField(label: "Search", text: $store.search)
                }
                .font(theme.type.control).padding(.horizontal, 12).padding(.vertical, 6).frame(minHeight: 32)
                .background(Color(theme.field), in: Capsule()).padding(.horizontal, 12).padding(.bottom, 12)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: collapsed ? 4 : 2) {
                        ForEach(chats) { chat in
                            if chat.id == firstUnpinned { Color(theme.divider).frame(width: 28, height: 1).padding(.vertical, 6) }
                            row(chat, today)
                                .onTapGesture { store.show(chat.id) }
                                .accessibilityAction { store.show(chat.id) }
                                .contextMenu { ChatChoices(store: store, chat: chat) }
                                .id(chat.id)
                        }
                    }
                    .frame(maxWidth: .infinity)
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
                let offline = Label("Not connected. Trying again…", systemImage: "wifi.slash").foregroundStyle(Color(theme.secondary))
                if collapsed {
                    offline.labelStyle(.iconOnly).font(theme.type.toolSymbol).frame(width: 36, height: 36).contentShape(Rectangle())
                        .help("Not connected. Trying again…").padding(.bottom, 8)
                } else {
                    offline.font(theme.type.secondaryText).padding(.vertical, 10).frame(maxWidth: .infinity)
                }
            }
            if store.update.isReady {
                Group {
                    if collapsed {
                        HeaderButton("Restart to Update Hilltop", symbol: "arrow.clockwise") { store.restartToUpdate() }.padding(.bottom, 12)
                    } else { UpdateNote(store: store) }
                }.transition(motion.rise)
            }
        }
        .animation(motion.quick, value: store.update.isReady)
        .frame(width: collapsed ? Metrics.sidebarCollapsed : Metrics.sidebar).clipped().background(Color(theme.sidebar))
    }

    @ViewBuilder private var buttons: some View {
        let layout = collapsed ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        let pair = layout {
            HeaderButton(collapsed ? "Expand Sidebar" : "Collapse Sidebar", symbol: "sidebar.left") { store.keep.sidebarCollapsed.toggle() }
            HeaderButton("New Chat", symbol: "square.and.pencil") { store.beginStarting() }
        }
        if #available(macOS 26, *), !offscreen, !solid { GlassEffectContainer(spacing: 8) { pair } } else { pair }
    }

    private func row(_ chat: Chat, _ today: Date) -> some View {
        let selected = chat.id == store.selection && !store.starting, unread = chat.isUnread
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return Group {
            if collapsed { ChatTile(chat: chat, behind: Color(selected ? theme.selection : theme.sidebar)) } else { ChatRow(chat: chat, selected: selected, today: today) }
        }
        .background(selected ? Color(theme.selection) : .clear, in: shape)
        .overlay { if selected && listFocused { shape.strokeBorder(Color(theme.accent), lineWidth: 2) } }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(chat.title). \(chat.preview)")
        .accessibilityValue([chat.unread > 0 && unread ? "\(chat.unread) unread" : unread ? "Marked unread" : nil, chat.isPinned ? "Pinned" : nil].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

/// A chat in the collapsed sidebar: its icons, and a dot when there's something new. Its name shows when the pointer rests on it.
private struct ChatTile: View {
    @Environment(\.theme) private var theme
    let chat: Chat, behind: Color

    var body: some View {
        ChatIcon(chat: chat, behind: behind).compositingGroup().opacity(chat.isActive ? 1 : 0.55)
            .frame(width: 56, height: 56)
            .overlay(alignment: .topTrailing) {
                // The gap around it keeps it apart from a blue icon.
                if chat.isUnread { Circle().fill(Color(theme.accent)).frame(width: 10, height: 10).padding(2).background(behind, in: Circle()).padding(4) }
            }
            .help(chat.title)
    }
}
#endif

/// What you can do to a chat from the list. Only Chat Info and Invite go to it.
struct ChatChoices: View {
    @Environment(\.theme) private var theme
    let store: ChatStore, chat: Chat
    /// Asks first, where leaving does. Without it you leave at once.
    var askToLeave: (() -> Void)?

    var body: some View {
        Button(chat.isPinned ? "Unpin" : "Pin", systemImage: chat.isPinned ? "pin.slash" : "pin") { store.setPinned(chat.id, !chat.isPinned) }
        if chat.isActive {
            Button(chat.isUnread ? "Mark as Read" : "Mark as Unread", systemImage: chat.isUnread ? "message" : "message.badge") { store.setRead(chat.id, chat.isUnread) }
        }
        Button("Chat Info", systemImage: "info.circle") { store.showInfo(of: chat.id) }
        if chat.isActive {
            Button("Invite", systemImage: "person.badge.plus") { store.invite(to: chat.id) }
        }
        Divider()
        // The symbol is as red as the words. It would have the app's blue.
        Group {
            if chat.isActive {
                Button("Leave Chat", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                    if let askToLeave { askToLeave() } else { Task { await store.leave(chat.id) } }
                }
            } else {
                Button("Delete Chat", systemImage: "trash", role: .destructive) { Task { await store.forget(chat.id) } }
            }
        }.tint(Color(theme.alert))
    }
}

#if os(macOS)
private struct ChatRow: View {
    @Environment(\.theme) private var theme
    let chat: Chat, selected: Bool, today: Date

    var body: some View {
        let unread = chat.isUnread
        let separateTime = theme.type.chrome > 1.3
        let time = Text(ChatTime.brief(chat.lastActivity, now: today)).font(theme.type.detail).foregroundStyle(Color(theme.secondary))
        HStack(spacing: 10) {
            ChatIcon(chat: chat, behind: Color(selected ? theme.selection : theme.sidebar)).compositingGroup().opacity(chat.isActive ? 1 : 0.55)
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
    }
}
#endif
