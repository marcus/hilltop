import SwiftUI

/// A new chat in a group: what it's called, and whether it's for everyone there or for a few.
struct NewChatSheet: View {
    @Environment(\.theme) private var theme
    @Bindable var store: ChatStore
    let group: ChatGroup
    @State private var pointed: Bool?
    @FocusState private var focus: Field?
    private enum Field { case name, group, kinds }

    private var new: Binding<NewChat> {
        Binding { store.keep.newChats[group.id] ?? NewChat() } set: { let now = $0.settled(among: group.members); store.keep.newChats[group.id] = now.isEmpty ? nil : now }
    }
    /// Nobody has named the group, so that is asked too.
    private var unnamed: Bool { group.automaticTitle == true }
    private var name: String { !unnamed ? group.title : new.wrappedValue.group.trimmed.isEmpty ? "the group" : new.wrappedValue.group.trimmed }
    private var ready: Bool { new.wrappedValue.isReady && (!unnamed || !new.wrappedValue.group.trimmed.isEmpty) && !store.isStarting }

    var body: some View {
        SmallSheet(title: "New Chat", action: "Start Chat", ready: ready, act: start, close: { store.startingIn = nil }, problem: store.problem) {
            VStack(spacing: 0) {
                FormLine("In") { whereTo }
                FormLine("Name") { PlainField(label: "", text: new.title).accessibilityLabel("Chat name").focused($focus, equals: .name).onSubmit(start) }
            }
            VStack(alignment: .leading, spacing: 4) {
                SheetHeading("Who’s it for?")
                kinds
            }
            if new.wrappedValue.isPicked {
                TickRows(rows: Tick.members(group.others, in: group.room) { group.members.isStranded($0, new.wrappedValue.people) ? ChatStore.only(with: $0) : nil }, label: "Only people you pick",
                         picked: Binding { new.wrappedValue.people.map { "m/" + $0 } } set: { new.wrappedValue.people = Tick.ids("m", in: $0) })
            }
        } beside: {}
        .onAppear { focus = unnamed ? .group : .name }
    }

    @ViewBuilder private var whereTo: some View {
        let groups = store.orderedGroups.filter(\.isActive)
        HStack(spacing: 8) {
            LetterTile(name == "the group" ? group.title : name, size: 24, color: LetterTile.color(of: group.id)).accessibilityHidden(true)
            if unnamed { PlainField(label: "Group name", text: new.group).focused($focus, equals: .group) }
            if groups.count > 1 {
                Menu {
                    Picker("In", selection: Binding(get: { group.id }, set: go)) { ForEach(groups) { Text($0.title).tag($0.id) } }.pickerStyle(.inline).labelsHidden()
                } label: {
                    HStack(spacing: 5) {
                        if !unnamed { Text(name).font(theme.type.button).lineLimit(1) }
                        Image(systemName: "chevron.up.chevron.down").font(theme.type.smallSymbol.weight(.medium)).foregroundStyle(Color(theme.secondary))
                    }.foregroundStyle(Color(theme.ink)).contentShape(Rectangle())
                }
                #if os(macOS)
                .menuStyle(.button).menuIndicator(.hidden)
                #endif
                .buttonStyle(.plain).fixedSize(horizontal: false, vertical: true).accessibilityLabel(unnamed ? "Another Group" : "In").accessibilityValue(name)
            } else if !unnamed { Text(name).font(theme.type.button).foregroundStyle(Color(theme.ink)).lineLimit(1).accessibilityLabel("In \(name)") }
        }
    }
    /// What was filled in comes along, but for who it was for.
    private func go(to id: ChatGroup.ID) {
        let title = new.wrappedValue.title
        if id != group.id, !title.isEmpty, (store.keep.newChats[id]?.title ?? "").isEmpty { store.keep.newChats[id, default: NewChat()].title = title }
        store.beginStarting(in: id)
    }

    private var kinds: some View {
        VStack(spacing: 0) {
            kind(false, "Everyone in \(name)", "Anyone there can find it and join", "number")
            kind(true, "Only people you pick", "Nobody else sees that it exists", "lock")
        }
        .padding(.horizontal, -8)
        #if os(macOS)
        .focusable(interactions: .edit).focused($focus, equals: .kinds).focusEffectDisabled()
        .onKeyPress(.downArrow) { new.wrappedValue.picks = true; return .handled }.onKeyPress(.upArrow) { new.wrappedValue.picks = nil; return .handled }
        #endif
        .accessibilityElement(children: .contain).accessibilityLabel("Who’s it for?")
    }
    private func kind(_ picks: Bool, _ title: String, _ about: String, _ symbol: String) -> some View {
        let on = new.wrappedValue.isPicked == picks
        return Button { new.wrappedValue.picks = picks ? true : nil } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol).foregroundStyle(Color(theme.secondary)).frame(width: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(theme.type.control).foregroundStyle(Color(theme.ink))
                    Text(about).font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary))
                }.multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                TickMark(on: on)
            }
            .font(theme.type.control).padding(.horizontal, 8).padding(.vertical, 6).frame(minHeight: 48)
            .background(pointed == picks || focus == .kinds && on ? Color(theme.selection) : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { pointed = $0 ? picks : pointed == picks ? nil : pointed }
        .accessibilityElement(children: .ignore).accessibilityLabel("\(title). \(about)").accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
    private func start() { if ready { Task { await store.startChat(in: group.id) } } }
}
