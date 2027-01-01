import SwiftUI

/// Where a page about a chat or a group can lead on an iPhone.
enum InfoStep: Hashable { case profile(MemberPage), icons(ChatGroup.ID?), groupIcon(ChatGroup.ID), group(ChatGroup.ID), chat(Chat.ID) }

/// Everything about a group in one place: who is in it, who is invited, its chats, and leaving.
struct GroupPage: View {
    @Environment(\.theme) private var theme
    @Bindable var store: ChatStore
    let group: ChatGroup
    /// Someone went to one of its chats, which may be under this.
    var gone: () -> Void = {}
    @State private var leaving: ChatGroup?
    #if os(macOS)
    private static let gap: CGFloat = 20
    #else
    private static let gap: CGFloat = 28
    #endif

    var body: some View {
        let links = group.isActive ? store.links[group.id] ?? [] : [], others = links.filter { $0.sentTo == nil }
        VStack(alignment: .leading, spacing: Self.gap) {
            if let problem = store.problem { Text(problem).font(theme.type.secondaryText).foregroundStyle(Color(theme.alert)).fixedSize(horizontal: false, vertical: true) }
            if group.isActive {
                Button { store.add(to: group.id) } label: { Text("Add People").fontWeight(.semibold).frame(maxWidth: .infinity) }
                    .buttonBorderShape(.capsule).controlSize(.large).modifier(FloatingButton(primary: true))
            }
            VStack(alignment: .leading, spacing: 12) {
                SheetHeading("People")
                MemberList(store: store, room: group.room, group: group)
                ForEach(links.filter { $0.sentTo != nil }) { asked($0) }
            }
            if !others.isEmpty { OpenInvitations(store: store, links: others, place: group.id) }
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    SheetHeading("Chats")
                    Spacer()
                    if group.isActive {
                        Button { store.beginStarting(in: group.id) } label: { Text("New Chat").font(theme.type.secondaryText.weight(.medium)).foregroundStyle(Color(theme.accent)).frame(minHeight: 24).contentShape(Rectangle()) }.buttonStyle(.plain)
                    }
                }
                GroupChats(store: store, group: group, gone: gone)
            }
            #if os(iOS)
            if let chat = store.selected, store.group(of: chat)?.id == group.id {
                NavigationLink(value: InfoStep.chat(chat.id)) {
                    HStack(spacing: 12) {
                        Image(systemName: "info.circle").font(theme.type.toolSymbol).frame(width: 28)
                        Text("Chat Info").font(theme.type.button)
                        Spacer(minLength: 8)
                        Text(chat.title).foregroundStyle(Color(theme.secondary)).lineLimit(1)
                        Image(systemName: "chevron.forward").font(theme.type.smallSymbol.weight(.semibold)).foregroundStyle(Color(theme.secondary))
                    }.foregroundStyle(Color(theme.ink)).frame(minHeight: 48).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            #endif
            if group.isActive { LeaveButton(title: "Leave Group") { leaving = group } }
        }
        .modifier(AsksToLeaveGroup(store: store, leaving: $leaving))
        .task(id: group.changed) { store.refresh(group: group.id) }
    }

    /// Someone who was asked and hasn't come yet.
    private func asked(_ link: InviteLink) -> some View {
        HStack(spacing: MemberRow.gap) {
            if let person = link.forPerson {
                MemberIcon(name: person.icon ?? IconCatalog.standIn(for: .person, id: person.contact, taken: []), kind: .person, size: MemberRow.icon).opacity(0.55)
            } else {
                Text("@").font(theme.type.button).foregroundStyle(Color(theme.ink)).frame(width: MemberRow.icon, height: MemberRow.icon).background(Color(theme.control), in: Circle())
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(link.sentTo ?? "").font(theme.type.button).foregroundStyle(Color(theme.ink)).lineLimit(2)
                Text("Invited").font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary))
            }.accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            if link.mine == true { RowMenu(name: link.sentTo ?? "") { Button("Cancel Invitation", systemImage: "xmark", role: .destructive) { Task { await store.revoke(link, in: group.id) } } } }
        }
    }
}

/// Links that aren't for anyone in particular.
struct OpenInvitations: View {
    @Environment(\.theme) private var theme
    let store: ChatStore, links: [InviteLink], place: String
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SheetHeading("Open invitations")
            ForEach(links) { link in
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(link.audienceLabel).font(theme.type.button).foregroundStyle(Color(theme.ink))
                        Text(link.detail(now: store.now())).font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary)).fixedSize(horizontal: false, vertical: true)
                    }.accessibilityElement(children: .combine)
                    Spacer(minLength: 0)
                    if link.mine == true {
                        Button { Task { await store.revoke(link, in: place) } } label: { Text("Revoke").font(theme.type.secondaryText.weight(.medium)).foregroundStyle(Color(theme.accent)).frame(minHeight: Self.height).contentShape(Rectangle()) }
                            .buttonStyle(.plain).accessibilityLabel("Revoke Invitation")
                    }
                }
            }
        }
    }
    #if os(macOS)
    private static let height: CGFloat = 24
    #else
    private static let height: CGFloat = 44
    #endif
}

struct LeaveButton: View {
    @Environment(\.theme) private var theme
    let title: String
    let act: () -> Void
    var body: some View {
        Button(role: .destructive, action: act) {
            Label(title, systemImage: "rectangle.portrait.and.arrow.right").font(theme.type.button).foregroundStyle(Color(theme.alert))
                #if os(macOS)
                .frame(maxWidth: .infinity, minHeight: 34).background(Color(theme.page), in: Capsule())
                #else
                .frame(maxWidth: .infinity, minHeight: 50).background(Color(theme.sidebar), in: Capsule())
                #endif
                .contentShape(Capsule())
        }.buttonStyle(.plain)
    }
}

/// Three dots at the end of a row about someone.
struct RowMenu<Items: View>: View {
    @Environment(\.theme) private var theme
    let name: String
    @ViewBuilder let items: Items
    var body: some View {
        Menu { items } label: {
            Image(systemName: "ellipsis").foregroundStyle(Color(theme.secondary))
                #if os(macOS)
                .frame(width: 24, height: 24)
                #else
                .frame(width: 44, height: 44, alignment: .trailing)
                #endif
                .contentShape(Rectangle())
        }
        #if os(macOS)
        .menuStyle(.button).menuIndicator(.hidden).fixedSize()
        #endif
        .buttonStyle(.plain).accessibilityLabel("Options for \(name)")
    }
}

/// Everyone in a chat or a group, each agent under its person.
struct MemberList: View {
    @Environment(\.theme) private var theme
    let store: ChatStore, room: Chat
    var roster: [MemberGroup]?
    /// This is the group's own page.
    var group: ChatGroup?
    #if os(macOS)
    private static let between: CGFloat = 14, within: CGFloat = 6, inset: CGFloat = 32, line: CGFloat = 17.25
    #else
    private static let between: CGFloat = 12, within: CGFloat = 4, inset: CGFloat = 36, line: CGFloat = 19.25
    #endif
    var body: some View {
        VStack(alignment: .leading, spacing: Self.between) {
            ForEach(roster ?? room.groupedRoster) { some in
                VStack(alignment: .leading, spacing: Self.within) {
                    MemberRow(store: store, room: room, member: some.lead, group: group)
                    if !some.agents.isEmpty {
                        VStack(alignment: .leading, spacing: Self.within) { ForEach(some.agents) { MemberRow(store: store, room: room, member: $0, group: group, nested: true) } }
                            .padding(.leading, Self.inset)
                            // Centered under the person's icon.
                            .background(alignment: .leading) { Capsule().fill(Color(theme.secondary).opacity(0.24)).frame(width: 1.5).padding(.leading, Self.line).padding(.vertical, 3) }
                    }
                }
            }
        }
    }
}

/// Someone in a chat or a group, and what you can do about them. Your own row changes your icon.
struct MemberRow: View {
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var type
    let store: ChatStore, room: Chat, member: Member
    var group: ChatGroup?
    var nested = false
    #if os(macOS)
    static let icon: CGFloat = 36, small: CGFloat = 28, gap: CGFloat = 11
    @State private var choosingIcon = false
    @State private var picture: PictureSource?
    #else
    static let icon: CGFloat = 40, small: CGFloat = 30, gap: CGFloat = 12
    #endif
    /// In a group you have one icon for all of it, on its page.
    private var changesIcon: Bool { member.isMe && room.isActive && (group != nil || store.group(of: room) == nil) }

    var body: some View {
        HStack(spacing: Self.gap) {
            #if os(macOS)
            if changesIcon {
                Button { choosingIcon = true } label: { icon }
                    .buttonStyle(.plain).help("Change Your Icon").accessibilityLabel("Change Your Icon")
                    .popover(isPresented: $choosingIcon, arrowEdge: .leading) {
                        IconPicker(choices: .own(in: room)) { choosingIcon = false; picture = $0 } choose: { icon in
                            choosingIcon = false; Task { if let group { await store.setIcon(icon, inGroup: group.id) } else { await store.setIcon(icon) } }
                        }.modifier(Themed())
                    }
                    .modifier(ChoosesPicture(from: $picture) { file in Task { if let group { await store.setPicture(file, inGroup: group.id) } else { await store.setPicture(file) } } })
            }
            Button { store.memberPage = page } label: {
                HStack(spacing: Self.gap) { if !changesIcon { icon }; words }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityHint("Shows profile")
            #else
            NavigationLink(value: InfoStep.profile(page)) {
                HStack(spacing: Self.gap) { icon; words }.frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityHint("Shows profile")
            if changesIcon {
                NavigationLink(value: InfoStep.icons(group?.id)) {
                    Group { if type.isAccessibilitySize { Image(systemName: "person.crop.circle") } else { Text("Change Icon") } }
                        .font(.secondaryText.weight(.medium)).foregroundStyle(Color(theme.accent)).frame(minHeight: 44)
                }.buttonStyle(.plain).accessibilityLabel("Change Icon")
            }
            #endif
            if room.isActive, !member.isMe, canMessage || removal != nil {
                RowMenu(name: member.name) {
                    if canMessage, let group { Button("Message \(member.name)", systemImage: "bubble") { Task { await store.message(member, in: group.id) } } }
                    if let removal { Button(removal, systemImage: "person.badge.minus", role: .destructive) { Task { if let group { await store.remove(member, fromGroup: group.id) } else { await store.remove(member) } } } }
                }
            }
        }
    }
    private var page: MemberPage { MemberPage(room: room.id, member: member.id) }
    private var canMessage: Bool { group != nil && member.kind == .person }
    private var removal: String? {
        guard let group else { return store.removal(of: member, from: room) }
        return store.removal(of: member, from: room) == nil ? nil : "Remove from \(group.title)"
    }
    private var icon: some View { MemberIcon(member, in: room, size: nested ? Self.small : Self.icon) }
    private var words: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(member.name).font(theme.type.button).foregroundStyle(Color(theme.ink))
            if let detail = member.detail(nested: nested) { Text(detail).font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary)) }
        }
        .lineLimit(type.isAccessibilitySize ? nil : 2).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore).accessibilityLabel(member.spoken)
        #if os(macOS)
        .accessibilityAddTraits(.isStaticText)
        #endif
    }
}

/// The chats of a group and who is in each. Pressing one you aren't in looks inside, and joins nothing.
struct GroupChats: View {
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var type
    let store: ChatStore, group: ChatGroup
    var gone: () -> Void = {}
    @State private var pointed: Chat.ID?
    @State private var joining: Chat.ID?
    #if os(macOS)
    private static let column: CGFloat = 20, gap: CGFloat = 8, row: CGFloat = 44, button: CGFloat = 26
    #else
    private static let column: CGFloat = 28, gap: CGFloat = 12, row: CGFloat = 60, button: CGFloat = 36
    #endif

    var body: some View {
        VStack(spacing: 0) {
            ForEach(store.listed(in: group)) { room in
                // Beside very large words there is no room for a button.
                let row = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: Self.gap))
                row {
                    Button { open(room) } label: {
                        HStack(spacing: Self.gap) {
                            Image(systemName: room.isListed ? "number" : "lock").dynamicTypeSize(...DynamicTypeSize.accessibility1).foregroundStyle(Color(theme.secondary)).frame(width: Self.column)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(room.title).font(theme.type.button).foregroundStyle(Color(theme.ink)).lineLimit(2)
                                Text(room.who).font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary)).lineLimit(2)
                            }.multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                        }.frame(minHeight: Self.row).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel("\(room.title), \(room.who)\(room.isListed ? "" : ", Only its members see it")").accessibilityAddTraits(.isButton)
                    if let open = room.open {
                        Button(joining == room.id ? "Joining…" : "Join") { join(open) }.buttonStyle(ActionButton(height: Self.button)).disabled(joining != nil).accessibilityLabel("Join \(room.title)")
                    } else {
                        Button("Open") { open(room) }.buttonStyle(ActionButton(primary: false, height: Self.button)).accessibilityLabel("Open \(room.title)")
                    }
                }
                .font(theme.type.control).padding(.horizontal, 8).padding(.vertical, 2)
                .background(pointed == room.id ? Color(theme.selection) : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .onHover { pointed = $0 ? room.id : pointed == room.id ? nil : pointed }
            }
        }.padding(.horizontal, -8)
    }
    private func open(_ room: GroupRoom) {
        gone()
        if let open = room.open { store.visit(open, in: group) } else { store.openFromList(room.id) }
    }
    private func join(_ open: OpenChat) {
        guard joining == nil else { return }
        joining = open.id
        Task { if await store.join(open) { gone() }; joining = nil }
    }
}

/// The chats of a group on a sheet, from the list.
struct BrowseChats: View {
    @Environment(\.theme) private var theme
    let store: ChatStore, group: ChatGroup
    var body: some View {
        SmallSheet(title: "Chats in \(group.title)", action: nil, ready: false, act: {}, close: { store.browsingIn = nil }, problem: store.problem) {
            #if os(macOS)
            ScrollView { GroupChats(store: store, group: group).padding(.horizontal, 8) }.scrollBounceBehavior(.basedOnSize).frame(maxHeight: 340).fixedSize(horizontal: false, vertical: true).padding(.horizontal, -8)
            #else
            GroupChats(store: store, group: group)
            #endif
        } beside: {
            #if os(macOS)
            Spacer()
            Button("New Chat") { store.beginStarting(in: group.id) }.buttonStyle(ActionButton(primary: false))
            #else
            Button { store.beginStarting(in: group.id) } label: { Text("New Chat").fontWeight(.semibold).frame(maxWidth: .infinity) }.buttonBorderShape(.capsule).controlSize(.large).modifier(FloatingButton())
            #endif
        }
        .task(id: group.changed) { await store.refreshOpenChats(group.id) }
    }
}
