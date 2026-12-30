import SwiftUI

/// In Chat Info of a chat in a group, under its name: who can find it, and the way to the group's own page.
struct GroupLink: View {
    @Environment(\.theme) private var theme
    let chat: Chat, group: ChatGroup
    let open: () -> Void
    private var words: String {
        if group.isAlone { return group.counted }
        if chat.isDirect || group.general == chat.id { return "In \(group.title)" }
        return chat.listed == true ? "Everyone in \(group.title) can join" : "Only these people, in \(group.title)"
    }
    var body: some View {
        Button(action: open) {
            HStack(spacing: 5) {
                Text(words).lineLimit(2).multilineTextAlignment(.leading)
                Image(systemName: "chevron.forward").font(theme.type.smallSymbol.weight(.medium))
            }
            .font(theme.type.secondaryText.weight(.medium)).foregroundStyle(Color(theme.accent)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityHint("Shows the group")
    }
}

/// The icons of a chat everyone in the group is in. Their names are on the group's page.
struct EveryoneHere: View {
    let chat: Chat
    #if os(macOS)
    private static let size: CGFloat = 28
    #else
    private static let size: CGFloat = 36
    #endif
    var body: some View {
        Wrapping(gap: 6, between: 6) { ForEach(chat.groupedRoster.flatMap { [$0.lead] + $0.agents }) { m in MemberIcon(m, in: chat, size: Self.size).help(m.label) } }
            .accessibilityElement(children: .ignore).accessibilityLabel(chat.roster.map { $0.isMe ? "You" : $0.label }.formatted(.list(type: .and)))
    }
}

/// One of the choices in Chat Info that leads somewhere.
struct InfoChoice: View {
    @Environment(\.theme) private var theme
    let title: String, symbol: String
    let action: () -> Void
    #if os(macOS)
    private static let icon: CGFloat = 22, gap: CGFloat = 10, height: CGFloat = 24
    #else
    private static let icon: CGFloat = 40, gap: CGFloat = 12, height: CGFloat = 52
    #endif
    var body: some View {
        Button(action: action) {
            HStack(spacing: Self.gap) {
                Image(systemName: symbol).font(theme.type.toolSymbol).frame(width: Self.icon)
                Text(title).font(theme.type.button)
                Spacer(minLength: 0)
            }.foregroundStyle(Color(theme.ink)).frame(minHeight: Self.height).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

extension ChatStore {
    /// Everyone in the group is in this chat, so the group's page has the names.
    func isWhole(_ chat: Chat) -> Bool { group(of: chat).map { g in g.isActive && chat.isActive && Set(g.members.map(\.id)) == Set(chat.members.map(\.id)) } ?? false }
    /// What removing a member would do, naming anyone who shares their place, and from where when that could be the chat or the group.
    func removal(of m: Member, from chat: Chat) -> String? {
        guard chat.isActive, m.isMyAgent || m.canRemove == true, !isGeneral(chat) else { return nil }
        let who = m.isMyAgent ? m.name : chat.leavingWith(m).map(\.name).formatted(.list(type: .and))
        return "Remove \(who)" + (chat.group != nil ? " from \(chat.title)" : "")
    }
}
