import SwiftUI

/// A group in the list: its name, how many are in it, and what you can add. Pressing it opens its page, or its chat where that is all there is.
struct GroupLine: View {
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var type
    let store: ChatStore, group: ChatGroup, only: Chat?, selected: Bool
    /// Asks before you leave it.
    let askToLeave: () -> Void
    @State private var pointed = false
    #if os(macOS)
    static let tile: CGFloat = 30, gap: CGFloat = 10, side: CGFloat = 8
    private static let height: CGFloat = 44, button: CGFloat = 28, dot: CGFloat = 8
    #else
    static let tile: CGFloat = 40, gap: CGFloat = 12, side: CGFloat = 0
    private static let height: CGFloat = 56, button: CGFloat = 44, dot: CGFloat = 10
    #endif

    var body: some View {
        let unread = only?.isUnread == true
        HStack(spacing: 0) {
            Button(action: open) {
                HStack(spacing: Self.gap) {
                    LetterTile(group, size: Self.tile)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(group.title).font(theme.type.control.weight(.semibold)).foregroundStyle(Color(theme.ink))
                        if let only, only.asks != nil { LastLine(chat: only) } else { Text(group.counted).font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary)) }
                    }.lineLimit(type.isAccessibilitySize ? 2 : 1).multilineTextAlignment(.leading)
                    Spacer(minLength: 4)
                    if group.isPinned { Image(systemName: "pin.fill").font(theme.type.smallSymbol).foregroundStyle(Color(theme.secondary)) }
                    if unread { Circle().fill(Color(theme.accent)).frame(width: Self.dot, height: Self.dot) }
                }
                .opacity(group.isActive ? 1 : 0.55)
                .frame(minHeight: Self.height).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(group.title). \(only?.asks == nil ? group.counted : only?.line ?? "")")
            .accessibilityValue([only?.spokenUnread, group.isPinned ? "Pinned" : nil].compactMap { $0 }.joined(separator: ", ")).accessibilityHint(only == nil ? "Shows its people and chats" : "")
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            if group.isActive {
                Menu { GroupAdditions(store: store, group: group) } label: {
                    Image(systemName: "plus").font(theme.type.control.weight(.medium)).dynamicTypeSize(...DynamicTypeSize.xxxLarge).foregroundStyle(Color(theme.secondary)).frame(width: Self.button, height: Self.button).contentShape(Rectangle())
                }
                #if os(macOS)
                .menuStyle(.button).menuIndicator(.hidden).fixedSize()
                #endif
                .buttonStyle(.plain).help("Add to \(group.title)").accessibilityLabel("Add to \(group.title)")
            }
        }
        .padding(.leading, Self.side)
        #if os(macOS)
        .padding(.trailing, 4)
        .background(selected || pointed ? Color(theme.selection).opacity(selected ? 1 : 0.5) : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onHover { pointed = $0 }
        #endif
        .contextMenu { GroupChoices(store: store, group: group, askToLeave: askToLeave) }
    }
    private func open() { if let only { store.openFromList(only.id) } else { store.showInfo(ofGroup: group.id) } }
}

/// What the plus beside a group adds to it.
struct GroupAdditions: View {
    let store: ChatStore, group: ChatGroup
    var body: some View {
        Button("Add People", systemImage: "person.badge.plus") { store.add(to: group.id) }
        Button("New Chat", systemImage: "square.and.pencil") { store.beginStarting(in: group.id) }
    }
}

/// What you can do to a group from the list.
struct GroupChoices: View {
    @Environment(\.theme) private var theme
    let store: ChatStore, group: ChatGroup
    let askToLeave: () -> Void
    var body: some View {
        let only = store.only(in: group)
        if group.isActive {
            GroupAdditions(store: store, group: group)
            if only == nil { Button("Browse Chats", systemImage: "number") { store.browse(group.id) } }
            Divider()
        }
        Button("Group Info", systemImage: "info.circle") { store.showInfo(ofGroup: group.id) }
        if let only {
            Button("Chat Info", systemImage: "message") { store.showInfo(of: only.id) }
            if only.isActive { Button(only.isUnread ? "Mark as Read" : "Mark as Unread", systemImage: only.isUnread ? "message" : "message.badge") { store.setRead(only.id, only.isUnread) } }
        }
        GroupPlacing(store: store, group: group)
        Divider()
        Group {
            if group.isActive { Button("Leave Group", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive, action: askToLeave) } else {
                Button("Delete Group", systemImage: "trash", role: .destructive) { Task { await store.forget(group: group.id) } }
            }
        }.tint(Color(theme.alert))
    }
}
/// How it stands in the list. Its page has these too.
struct GroupPlacing: View {
    let store: ChatStore, group: ChatGroup
    var body: some View {
        if group.isActive || group.isPinned {
            Button(group.isPinned ? "Unpin Group" : "Pin Group", systemImage: group.isPinned ? "pin.slash" : "pin") { store.setPinned(group: group.id, !group.isPinned) }
        }
        if store.only(in: group) == nil {
            let hides = store.keep.folded.contains(group.id)
            Button(hides ? "Show Chats" : "Hide Chats", systemImage: hides ? "chevron.down" : "chevron.right") { store.toggle(group) }
        }
    }
}

/// Under a group: how many chats it hides, or how many more there are to join.
struct MoreChats: View {
    @Environment(\.theme) private var theme
    let words: String
    let act: () -> Void
    var body: some View {
        Button(action: act) {
            Text(words).font(theme.type.control).foregroundStyle(Color(theme.secondary)).lineLimit(1)
                .padding(.leading, GroupLine.side + GroupLine.tile + GroupLine.gap).frame(maxWidth: .infinity, minHeight: GroupedChatRow.height, alignment: .leading).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    static func hidden(_ count: Int) -> String { count == 1 ? "1 more chat" : "\(count) more chats" }
    static func joinable(_ count: Int) -> String { "\(count) more to join" }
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

/// A chat under its group, or the chat with one person, on one line, with a question that waits for you under it. Everyone in a group is in much the same chats, so their icons would say little there.
struct GroupedChatRow: View {
    @Environment(\.theme) private var theme
    let chat: Chat, behind: Color
    /// Among the people, with its group where another has the same name.
    var isPerson = false
    var group: String?
    #if os(macOS)
    static let height: CGFloat = 28
    private static let face: CGFloat = 24, dot: CGFloat = 8
    #else
    static let height: CGFloat = 44
    private static let face: CGFloat = 36, dot: CGFloat = 10
    #endif

    var body: some View {
        let unread = chat.isUnread
        HStack(spacing: GroupLine.gap) {
            Group {
                if isPerson { ChatIcon(chat: chat, behind: behind, size: Self.face) } else {
                    Image(systemName: chat.listed == true ? "number" : "lock").font(theme.type.control).dynamicTypeSize(...DynamicTypeSize.accessibility1).foregroundStyle(Color(unread ? theme.ink : theme.secondary))
                }
            }.frame(width: GroupLine.tile).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(chat.title).font(theme.type.control.weight(unread ? .semibold : .regular)).foregroundStyle(Color(theme.ink)).layoutPriority(1)
                    if let group { Text(group).font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary)) }
                }
                if chat.asks != nil { LastLine(chat: chat) }
            }.lineLimit(1).padding(.vertical, chat.asks == nil ? 0 : 5)
            Spacer(minLength: 0)
            if unread { Circle().fill(Color(theme.accent)).frame(width: Self.dot, height: Self.dot) }
        }
        .opacity(chat.isActive || chat.isOpen ? 1 : 0.55)
        .padding(.leading, GroupLine.side).padding(.trailing, GroupLine.side == 0 ? 0 : 12).frame(minHeight: isPerson ? Self.height + 6 : Self.height)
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
            let count = store.rooms(in: group).filter(\.isActive).count
            Text(count > 1 ? "You’ll leave all \(count) of its chats too, and need a new link to come back." : "You’ll need a new link to come back.")
        }
    }
}

extension Chat {
    /// The dot, said aloud.
    var spokenUnread: String? { unread > 0 && isUnread ? "\(unread) unread" : isUnread ? "Marked unread" : nil }
    /// The lock, said aloud.
    var spokenLock: String? { isUnlisted ? "Only its members see it" : nil }
    private var isUnlisted: Bool { group != nil && listed != true && direct != true }
}

extension ChatStore {
    /// Above the first things to do in a chat nobody else is in: who was asked, or who could come.
    func alone(in chat: Chat) -> String {
        let invited = invited(to: chat)
        if !invited.isEmpty { return "\(invited.formatted(.list(type: .and))) \(invited.count == 1 ? "is" : "are") invited" }
        if chat.listed == true, !isGeneral(chat), let group = group(of: chat) { return "Anyone in \(group.title) can join" }
        return "It’s just you here"
    }
    /// How to come back to a chat you leave. Nil for an open one, where leaving takes nothing away.
    func wayBack(to chat: Chat) -> String? {
        group(of: chat) == nil ? "You’ll need a new link to come back." : chat.listed == true ? nil : "Someone in it will have to add you again."
    }
}
