import SwiftUI

/// In Chat Info of a chat in a group, under its name: who can find it, and the way to the group's own page.
struct GroupLink: View {
    @Environment(\.theme) private var theme
    let chat: Chat, group: ChatGroup
    let open: () -> Void
    var body: some View {
        Button(action: open) {
            HStack(spacing: 5) {
                Text("\(chat.isDirect ? "Direct chat" : chat.listed == true ? "Open" : "Unlisted") in \(group.title)").lineLimit(2).multilineTextAlignment(.leading)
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

/// Puts people and agents of the group in one of its chats. They don't have to agree or be there.
struct AddFromGroup: View {
    @Environment(\.theme) private var theme
    let store: ChatStore, chat: Chat
    /// What else there is to do makes way while this has someone.
    @Binding var picked: [Member.ID]
    let done: () -> Void
    @State private var everything = false
    @State private var working = false
    #if os(macOS)
    private static let rows: Int? = 4
    #else
    private static let rows: Int? = nil
    #endif

    var body: some View {
        let people = store.missing(from: chat)
        VStack(alignment: .leading, spacing: 12) {
            PeoplePicker(people: people, room: store.group(of: chat)?.room ?? chat, picked: chosen, label: "Add", placeholder: picked.isEmpty ? "Someone in \(store.group(of: chat)?.title ?? "")" : "", refusal: { store.cannotAdd($0, to: chat, with: picked) }, rows: Self.rows) { add() }
            // Anyone in the group can read an open chat from its beginning anyway.
            if chat.listed != true, !picked.isEmpty, (store.messages[chat.id] ?? []).contains(where: \.isTalk) {
                HStack {
                    Text("They’ll see").foregroundStyle(Color(theme.secondary))
                    Spacer()
                    Menu {
                        Picker("They’ll see", selection: $everything) { Text("From now on").tag(false); Text("Everything so far").tag(true) }.pickerStyle(.inline).labelsHidden()
                    } label: {
                        HStack(spacing: 5) {
                            Text(everything ? "Everything so far" : "From now on").fontWeight(.medium)
                            Image(systemName: "chevron.up.chevron.down").font(theme.type.smallSymbol.weight(.medium))
                        }.foregroundStyle(Color(theme.ink)).frame(minHeight: 24).contentShape(Rectangle())
                    }
                    #if os(macOS)
                    .menuStyle(.button).menuIndicator(.hidden)
                    #endif
                    .buttonStyle(.plain).fixedSize().accessibilityLabel("They’ll see").accessibilityValue(everything ? "Everything so far" : "From now on")
                }.font(theme.type.control)
            }
            if !picked.isEmpty { Button(action: add) { Text("Add to Chat").fontWeight(.semibold).frame(maxWidth: .infinity) }
                .controlSize(.large).modifier(FloatingButton(primary: true)).disabled(working) }
        }
    }
    /// Without its person, an agent can't be in an unlisted chat, so it goes with them.
    private var chosen: Binding<[Member.ID]> {
        Binding { picked } set: { now in
            let gone = chat.listed == true ? [] : (store.group(of: chat)?.members ?? []).stranded(now, beside: chat.members).map(\.id)
            picked = now.filter { !gone.contains($0) }
        }
    }
    private func add() {
        let people = store.missing(from: chat).filter { picked.contains($0.id) }
        guard !people.isEmpty, !working else { return }
        working = true
        Task { if await store.add(people, sharingEverything: everything) { done() }; working = false }
    }
}

extension ChatStore {
    /// Everyone in the group is in this chat, so the group's page has the names.
    func isWhole(_ chat: Chat) -> Bool { group(of: chat).map { g in g.isActive && chat.isActive && Set(g.members.map(\.id)) == Set(chat.members.map(\.id)) } ?? false }
    /// What removing a member would do, naming anyone who shares their place, and from where when that could be the chat or the group.
    func removal(of m: Member, from chat: Chat) -> String? {
        guard chat.isActive, m.isMyAgent || m.canRemove == true, !isGeneral(chat) else { return nil }
        let who = m.isMyAgent ? m.name : chat.leavingWith(m).map(\.name).formatted(.list(type: .and))
        return "Remove \(who)" + (chat.group != nil || group(chat.id) != nil ? " from \(chat.title)" : "")
    }
}
