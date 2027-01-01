import SwiftUI

/// In Chat Info of a chat in a group, under its name: who can find it, and the way to the group's own page.
struct GroupLink: View {
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var size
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
                Text(words).lineLimit(size.isAccessibilitySize ? nil : 2).multilineTextAlignment(.leading)
                Image(systemName: "chevron.forward").font(theme.type.smallSymbol.weight(.medium))
            }
            .font(theme.type.secondaryText.weight(.medium)).foregroundStyle(Color(theme.accent)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityHint("Shows the group")
    }
}

/// A short preview leaves Shared here and Settings within reach on a phone.
/// A person and their agents stay together unless the first group alone is too big.
extension Chat {
    func rosterPreview(limit: Int) -> [MemberGroup] {
        var result: [MemberGroup] = [], remaining = limit
        for group in groupedRoster {
            if group.agents.count >= remaining {
                if result.isEmpty { result.append(MemberGroup(lead: group.lead, agents: Array(group.agents.prefix(limit - 1)))) }
                break
            }
            result.append(group)
            remaining -= 1 + group.agents.count
        }
        return result
    }
}

struct ChatMembers: View {
    @Environment(\.theme) private var theme
    let store: ChatStore, chat: Chat
    var compact = true
    @State private var expanded = false
    #if os(macOS)
    private static let icon: CGFloat = 28, target: CGFloat = 24
    #else
    private static let icon: CGFloat = 36, target: CGFloat = 44
    #endif

    var body: some View {
        if !chat.members.isEmpty {
            let whole = store.isWhole(chat) ? store.group(of: chat) : nil
            let folds = (compact || whole != nil) && chat.members.count > 6
            let groups = folds && !expanded ? chat.rosterPreview(limit: whole == nil ? 4 : 6) : chat.groupedRoster
            VStack(alignment: .leading, spacing: 12) {
                if let whole {
                    SheetHeading("Everyone in \(whole.title)" + (folds ? " · \(chat.members.count) members" : ""))
                    let members = groups.flatMap { [$0.lead] + $0.agents }
                    Wrapping(gap: 6, between: 6) {
                        ForEach(members) { m in MemberIcon(m, in: chat, size: Self.icon).help(m.label) }
                    }
                    .accessibilityElement(children: .ignore).accessibilityLabel(members.map { $0.isMe ? "You" : $0.label }.formatted(.list(type: .and)))
                    // Icons alone can’t say which agent won’t answer.
                    ForEach(members.filter { $0.absence != nil }) { MemberRow(store: store, room: chat, member: $0) }
                } else {
                    SheetHeading(chat.members.count == 1 ? "1 member" : "\(chat.members.count) members")
                    MemberList(store: store, room: chat, roster: groups)
                }
                if folds {
                    Button { expanded.toggle() } label: {
                        Text(expanded ? "Show Fewer Members" : "Show All Members")
                            .font(theme.type.button).foregroundStyle(Color(theme.accent))
                            .frame(minHeight: Self.target).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        }
    }
}

/// One of the choices in Chat Info that leads somewhere.
struct InfoChoice: View {
    @Environment(\.theme) private var theme
    let title: String, symbol: String
    var role: ButtonRole?
    let action: () -> Void
    @State private var pointed = false
    #if os(macOS)
    private static let icon: CGFloat = 22, gap: CGFloat = 10, height: CGFloat = 28
    #else
    private static let icon: CGFloat = 40, gap: CGFloat = 12, height: CGFloat = 48
    #endif
    var body: some View {
        Button(role: role, action: action) {
            HStack(spacing: Self.gap) {
                Image(systemName: symbol).font(theme.type.toolSymbol).dynamicTypeSize(...DynamicTypeSize.xxxLarge).frame(width: Self.icon)
                Text(title).font(theme.type.button).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if role == nil {
                    Image(systemName: "chevron.forward").font(theme.type.smallSymbol.weight(.medium)).foregroundStyle(Color(theme.secondary))
                        #if os(macOS)
                        .frame(width: 24)
                        #endif
                }
            }
            .foregroundStyle(Color(role == .destructive ? theme.alert : theme.ink)).frame(minHeight: Self.height)
            .padding(.horizontal, 8).background(Color(theme.page).opacity(pointed ? 1 : 0), in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle()).padding(.horizontal, -8)
        }.buttonStyle(.plain).onHover { pointed = $0 }.accessibilityLabel(title)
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
