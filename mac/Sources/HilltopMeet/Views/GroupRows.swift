import SwiftUI

/// The name of a group above its chats. Pressing it folds them away.
struct GroupHeading: View {
    @Environment(\.theme) private var theme
    @Environment(\.motion) private var motion
    @Environment(\.previewPointer) private var preview
    let store: ChatStore, group: ChatGroup, isFolded: Bool
    /// Asks before you leave it.
    let askToLeave: () -> Void
    @State private var hovering = false
    #if os(macOS)
    private static let height: CGFloat = 32, side: CGFloat = 12, button: CGFloat = 28
    /// Both show with the pointer, and the chevron also while there is something folded away.
    private var pointed: Bool { hovering || preview }
    #else
    private static let height: CGFloat = 44, side: CGFloat = 0, button: CGFloat = 44
    private let pointed = true
    #endif

    var body: some View {
        HStack(spacing: 0) {
            Button { store.toggle(group) } label: {
                HStack(spacing: 6) {
                    Text(group.title).font(Self.font(theme)).foregroundStyle(Color(theme.ink)).lineLimit(1)
                    Image(systemName: "chevron.down").font(theme.type.smallSymbol.weight(.semibold)).foregroundStyle(Color(theme.secondary))
                        .rotationEffect(.degrees(isFolded ? -90 : 0)).opacity(pointed || isFolded ? 1 : 0)
                    Spacer(minLength: 4)
                    if group.isPinned { Image(systemName: "pin.fill").font(theme.type.smallSymbol).foregroundStyle(Color(theme.secondary)) }
                }
                .opacity(group.isActive ? 1 : 0.55)
                .frame(minHeight: Self.height).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(group.title).accessibilityValue(isFolded ? "Folded" : "Open").accessibilityAddTraits(.isHeader)
            Menu { GroupChoices(store: store, group: group, askToLeave: askToLeave) } label: {
                Image(systemName: "ellipsis").font(theme.type.toolSymbol).dynamicTypeSize(...DynamicTypeSize.xxxLarge).foregroundStyle(Color(theme.secondary)).frame(width: Self.button, height: Self.height).contentShape(Rectangle())
            }
            #if os(macOS)
            .menuStyle(.button).menuIndicator(.hidden).fixedSize()
            #endif
            .buttonStyle(.plain).opacity(pointed ? 1 : 0)
            .help("Options for \(group.title)").accessibilityLabel("Options for \(group.title)")
        }
        .padding(.leading, Self.side)
        .animation(motion.quick, value: isFolded)
        .onHover { hovering = $0 }
        .contextMenu { GroupChoices(store: store, group: group, askToLeave: askToLeave) }
    }
    private static func font(_ theme: Theme) -> Font {
        #if os(macOS)
        theme.type.control.weight(.semibold)
        #else
        Font.heading
        #endif
    }
}

/// What you can do to a group from its heading.
struct GroupChoices: View {
    @Environment(\.theme) private var theme
    let store: ChatStore, group: ChatGroup
    let askToLeave: () -> Void
    var body: some View {
        if group.isActive {
            if group.canBring { Button("New Chat", systemImage: "square.and.pencil") { store.beginStarting(in: group.id) } }
            Button("Browse Chats", systemImage: "number") { store.browse(group.id) }
            if group.canBring, let general = group.general { Button("Invite", systemImage: "person.badge.plus") { store.invite(to: general) } }
            Divider()
        }
        Button("Group Info", systemImage: "info.circle") { store.showInfo(ofGroup: group.id) }
        if group.isActive || group.isPinned {
            Button(group.isPinned ? "Unpin Group" : "Pin Group", systemImage: group.isPinned ? "pin.slash" : "pin") { store.setPinned(group: group.id, !group.isPinned) }
        }
        Divider()
        Group {
            if group.isActive { Button("Leave Group", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive, action: askToLeave) } else {
                Button("Delete Group", systemImage: "trash", role: .destructive) { Task { await store.forget(group: group.id) } }
            }
        }.tint(Color(theme.alert))
    }
}

/// Under the name of a chat: what was said last, or the question that waits for you.
struct LastLine: View {
    @Environment(\.theme) private var theme
    let chat: Chat
    /// Whom a search found, if it did.
    var instead: String?
    var body: some View {
        let asks = instead == nil ? chat.asks : nil, strong = chat.isUnread || asks != nil
        Group { if let asks { Text("\(Text("Asks you:").fontWeight(.bold)) \(asks.title)") } else { Text(instead ?? chat.preview) } }
            .font(theme.type.secondaryText.weight(chat.isUnread ? .medium : .regular)).foregroundStyle(Color(strong ? theme.ink : theme.secondary))
    }
}

/// A chat under the heading of its group, on one line, with a question that waits for you under it. Everyone in a group is in much the same chats, so their icons would say little here.
struct GroupedChatRow: View {
    @Environment(\.theme) private var theme
    let chat: Chat, behind: Color
    #if os(macOS)
    private static let height: CGFloat = 28, side: CGFloat = 12, column: CGFloat = 20, gap: CGFloat = 8, dot: CGFloat = 8
    #else
    private static let height: CGFloat = 44, side: CGFloat = 0, column: CGFloat = 28, gap: CGFloat = 12, dot: CGFloat = 10
    #endif

    var body: some View {
        let unread = chat.isUnread
        HStack(spacing: Self.gap) {
            Group {
                if chat.isDirect { ChatIcon(chat: chat, behind: behind, size: Self.column) } else {
                    Image(systemName: chat.listed == true ? "number" : "lock").font(theme.type.control).dynamicTypeSize(...DynamicTypeSize.accessibility1).foregroundStyle(Color(unread ? theme.ink : theme.secondary))
                }
            }.frame(width: Self.column).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(chat.title).font(theme.type.control.weight(unread ? .semibold : .regular)).foregroundStyle(Color(theme.ink))
                if chat.asks != nil { LastLine(chat: chat) }
            }.lineLimit(1).padding(.vertical, chat.asks == nil ? 0 : 5)
            Spacer(minLength: 0)
            if unread { Circle().fill(Color(theme.accent)).frame(width: Self.dot, height: Self.dot) }
        }
        .opacity(chat.isActive || chat.isOpen ? 1 : 0.55)
        .padding(.horizontal, Self.side).frame(minHeight: Self.height)
    }
}

/// Asks before you leave a group, and says what goes with it.
struct AsksToLeaveGroup: ViewModifier {
    let store: ChatStore
    @Binding var leaving: ChatGroup?
    func body(content: Content) -> some View {
        content.alert("Leave \(leaving?.title ?? "")?", isPresented: Binding { leaving != nil } set: { if !$0 { leaving = nil } }, presenting: leaving) { group in
            Button("Leave Group", role: .destructive) { Task { await store.leave(group: group.id) } }
            Button("Cancel", role: .cancel) {}
        } message: { group in
            let count = store.chats(in: group).filter(\.isActive).count
            Text(count > 1 ? "You’ll leave all \(count) of its chats too, and need a new link to come back." : "You’ll need a new link to come back.")
        }
    }
}

extension Chat {
    /// The lock, said aloud.
    var isUnlisted: Bool { group != nil && listed != true && direct != true }
}

extension ChatStore {
    /// Above the first things to do in a chat nobody else is in. An open one is there for everyone in its group.
    func alone(in chat: Chat) -> String {
        if chat.listed == true, let group = group(of: chat) { "Anyone in \(group.title) can join" } else { "It’s just you here" }
    }
    /// How to come back to a chat you leave. Nil for an open one, where leaving takes nothing away.
    func wayBack(to chat: Chat) -> String? {
        group(of: chat) == nil ? "You’ll need a new link to come back." : chat.listed == true ? nil : "Someone in it will have to add you again."
    }
}
