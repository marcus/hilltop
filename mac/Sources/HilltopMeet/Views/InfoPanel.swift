#if os(macOS)
import SwiftUI

/// Who is here, any open invitations, and leaving.
struct InfoPanel: View {
    @Environment(\.theme) private var theme
    @Environment(\.motion) private var motion
    @Bindable var store: ChatStore
    let chat: Chat

    var body: some View {
        let group = store.showsGroup ? store.group(of: chat) : nil
        ZStack {
            if store.sharedPage != nil { shared.transition(.move(edge: .trailing)) }
            else if let group { InfoPage(store: store, chat: group.room, ofGroup: group).id(group.id).transition(.move(edge: .trailing)) }
            else { InfoPage(store: store, chat: chat).id(chat.id).transition(.move(edge: .leading)) }
        }
        .animation(motion.slide, value: [store.sharedPage == nil, group == nil])
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .background(Color(theme.sidebar), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.trailing, 12).padding(.bottom, 12).frame(width: Metrics.panel)
        .accessibilityElement(children: .contain).accessibilityLabel("Chat Info")
    }

    private var shared: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 2) {
                ToolButton("Back to Chat Info", symbol: "chevron.backward") { store.sharedPage = nil }
                heading(store.shared[chat.id]?.title ?? "")
                Spacer(minLength: 0)
                ToolButton("Close Chat Info", symbol: "xmark") { store.showsInfo = false }
            }
            .padding(.horizontal, 12).padding(.top, 16)
            SharedInChat(store: store, chat: chat)
        }
    }

    private func heading(_ t: String) -> some View {
        Text(t).font(theme.type.secondaryText.weight(.semibold)).foregroundStyle(Color(theme.secondary)).accessibilityAddTraits(.isHeader)
    }
    /// Nine in the morning, when a day usually starts.
    static func tomorrow(after now: Date, calendar: Calendar = .current) -> Date {
        calendar.date(bySettingHour: 9, minute: 0, second: 0, of: calendar.date(byAdding: .day, value: 1, to: now)!)!
    }
}

/// The first page: of the chat, or of its whole group, which is kept the way a chat is.
private struct InfoPage: View {
    @Environment(\.theme) private var theme
    @Bindable var store: ChatStore
    let chat: Chat
    /// This is the group's own page, and `chat` has everyone in it.
    var ofGroup: ChatGroup?
    private var kind: String { ofGroup == nil ? "Chat" : "Group" }
    private var title: Binding<String> {
        Binding { store.keep.nameDrafts[chat.id] ?? chat.savedTitle } set: { value in
            store.keep.nameDrafts[chat.id] = value == chat.savedTitle ? nil : value
        }
    }
    @State private var choosingIcon = false
    @State private var choosingPicture = false
    @State private var inviting = false
    @State private var leaving: ChatGroup?
    @FocusState private var editing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 2) {
                if ofGroup != nil { ToolButton("Back to Chat Info", symbol: "chevron.backward") { store.showsGroup = false }.padding(.leading, -8) }
                if chat.isDirect || store.isGeneral(chat) { Text(chat.title).font(theme.type.panelTitle).foregroundStyle(Color(theme.ink)).frame(minHeight: 28).accessibilityAddTraits(.isHeader) }
                else if chat.isActive { name } else { heading("\(kind) Info") }
                Spacer(minLength: 0)
                ToolButton("Close Chat Info", symbol: "xmark") { store.showsInfo = false }
            }
            .padding(.leading, 20).padding(.trailing, 12).padding(.top, 16)
            if let group = store.group(of: chat) { GroupLink(chat: chat, group: group) { store.showsGroup = true; store.refreshLinks(for: group.id) }.padding(.horizontal, 20).padding(.top, 2) }
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    members
                    if !links.isEmpty { invitations }
                }
                .padding(.horizontal, 20).padding(.vertical, SoftEdge.height).frame(maxWidth: .infinity, alignment: .leading)
            }
            .overlay(alignment: .top) { SoftEdge(.top) }.overlay(alignment: .bottom) { SoftEdge(.bottom) }
            if let ofGroup, ofGroup.isActive {
                VStack(alignment: .leading, spacing: 12) {
                    InfoChoice(title: "Invite", symbol: "person.badge.plus") { inviting = true }
                        .popover(isPresented: $inviting, arrowEdge: .leading) { AddPopover(store: store, chat: chat, showing: .both, place: ofGroup.general).modifier(Themed()) }
                    InfoChoice(title: "New Chat", symbol: "square.and.pencil") { store.beginStarting(in: ofGroup.id) }
                    InfoChoice(title: "Browse Chats", symbol: "number") { store.browse(ofGroup.id) }
                    leave("Leave Group") { leaving = ofGroup }
                }
                .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 16).modifier(AsksToLeaveGroup(store: store, leaving: $leaving))
            } else if ofGroup == nil, chat.isActive || store.shared[chat.id]?.kinds.isEmpty == false {
                VStack(alignment: .leading, spacing: 12) {
                    SharedRow(store: store, chat: chat)
                    if chat.isActive {
                        if store.canAddChat(to: chat) { InfoChoice(title: "Add a Chat", symbol: "plus.message") { store.beginStarting(in: chat.id) } }
                        if chat.hasAgents { AgentsWait(store: store, chat: chat) }
                        notifications
                        if !store.isGeneral(chat) { leave("Leave Chat") { Task { await store.leave() } } }
                    }
                }
                .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 16)
            }
        }
    }

    private func leave(_ title: String, _ act: @escaping () -> Void) -> some View {
        Button(role: .destructive, action: act) {
            Label(title, systemImage: "rectangle.portrait.and.arrow.right")
                .font(theme.type.button).foregroundStyle(Color(theme.alert))
                .frame(maxWidth: .infinity, minHeight: 34)
                .background(Color(theme.page), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var links: [InviteLink] { chat.isActive ? store.links[chat.id] ?? [] : [] }
    private func heading(_ t: String) -> some View {
        Text(t).font(theme.type.secondaryText.weight(.semibold)).foregroundStyle(Color(theme.secondary)).accessibilityAddTraits(.isHeader)
    }

    private var name: some View {
        HStack(alignment: .top, spacing: 4) {
            // A long name can wrap at rest. Keep the editable field and its
            // keyboard focus in place when the pencil becomes a checkmark.
            Text(title.wrappedValue.isEmpty ? "\(kind) name" : title.wrappedValue)
                .foregroundStyle(Color(title.wrappedValue.isEmpty ? theme.secondary : theme.ink))
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                .opacity(editing ? 0 : 1).accessibilityHidden(editing)
                .accessibilityLabel("\(kind) name").accessibilityValue(title.wrappedValue)
                .accessibilityAction(named: "Rename \(kind)") { editing = true }
                .overlay(alignment: .topLeading) {
                    PlainField(label: "\(kind) name", text: title)
                        .focused($editing).onSubmit(saveTitle)
                        .frame(minHeight: 28).opacity(editing ? 1 : 0).accessibilityHidden(!editing)
                }
                .font(theme.type.panelTitle)
                .contentShape(Rectangle()).onTapGesture { editing = true }
                .help(title.wrappedValue)
            ToolButton(editing ? "Save \(kind) Name" : "Rename \(kind)", symbol: editing ? "checkmark" : "pencil") {
                if editing { saveTitle() } else { editing = true }
            }
        }
    }

    private func saveTitle() {
        let draft = title.wrappedValue
        editing = false
        Task {
            if let ofGroup { await store.rename(group: ofGroup.id, to: draft) } else if store.selection == chat.id { await store.rename(to: draft) }
        }
    }

    private var members: some View {
        VStack(alignment: .leading, spacing: 14) {
            if store.isWhole(chat), let group = store.group(of: chat) {
                heading("Everyone in \(group.title)")
                EveryoneHere(chat: chat)
                // Icons alone can’t say which agent won’t answer.
                ForEach(chat.members.filter { $0.absence != nil }) { memberRow($0) }
            } else {
            heading(chat.members.count == 1 ? "1 member" : "\(chat.members.count) members")
            VStack(alignment: .leading, spacing: 18) {
                ForEach(chat.groupedRoster) { group in
                    VStack(alignment: .leading, spacing: 6) {
                        memberRow(group.lead)
                        if !group.agents.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(group.agents) { memberRow($0, nested: true) }
                            }
                            .padding(.leading, 32)
                            // Centered under the person's icon.
                            .background(alignment: .leading) {
                                Capsule().fill(Color(theme.secondary).opacity(0.24)).frame(width: 1.5)
                                    .padding(.leading, 17.25).padding(.vertical, 3)
                            }
                        }
                    }
                }
            }
            }
        }
    }

    private func memberRow(_ m: Member, nested: Bool = false) -> some View {
        let iconSize: CGFloat = nested ? 28 : 36
        return HStack(spacing: nested ? 10 : 11) {
            if m.isMe && chat.isActive && chat.group == nil {
                Button { choosingIcon = true } label: { MemberIcon(m, in: chat, size: iconSize) }
                    .buttonStyle(.plain).help("Change Your Icon").accessibilityLabel("Change Your Icon")
                    .popover(isPresented: $choosingIcon, arrowEdge: .leading) {
                        IconPicker(taken: Set(chat.others.compactMap(\.icon)), current: m.picture == nil ? m.icon : nil) { choosingIcon = false; choosingPicture = true } choose: { icon in
                            choosingIcon = false; Task { if let ofGroup { await store.setIcon(icon, inGroup: ofGroup.id) } else { await store.setIcon(icon) } }
                        }.modifier(Themed())
                    }
                    .modifier(ChoosesPicture(isPresented: $choosingPicture) { file in Task { if let ofGroup { await store.setPicture(file, inGroup: ofGroup.id) } else { await store.setPicture(file) } } })
            } else { MemberIcon(m, in: chat, size: iconSize) }
            VStack(alignment: .leading, spacing: 2) {
                Text(m.name).font(theme.type.button).foregroundStyle(Color(theme.ink))
                if let detail = m.detail(nested: nested) {
                    Text(detail).font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary))
                }
            }
            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .ignore).accessibilityLabel(m.spoken)
            Spacer(minLength: 0)
            if let remove = store.removal(of: m, from: chat) {
                Menu { Button(remove) { Task { if let ofGroup { await store.remove(m, fromGroup: ofGroup.id) } else { await store.remove(m) } } } } label: {
                    Image(systemName: "ellipsis").foregroundStyle(Color(theme.secondary)).frame(width: 24, height: 24).contentShape(Rectangle())
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().accessibilityLabel("Options for \(m.name)")
            }
        }
    }

    @ViewBuilder private var notifications: some View {
        VStack(alignment: .leading, spacing: 6) {
            if store.permission == .off {
                heading("Notifications")
                Text("Off for Hilltop on this Mac").font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary))
                SystemNotices().buttonStyle(.plain).font(theme.type.secondaryText.weight(.medium)).foregroundStyle(Color(theme.accent))
            } else if let now = store.attention[chat.id] {
                let snoozed = now.snoozed(at: store.now())
                Menu {
                    Picker("Notifications", selection: Binding(get: { now.mode }, set: { store.changeAttention(.mode($0)) })) {
                        ForEach(Attention.choices + (Attention.choices.contains(now.mode) ? [] : [now.mode]), id: \.self) { Text(Attention.name($0)).tag($0) }
                    }.pickerStyle(.inline).labelsHidden()
                    Divider()
                    if snoozed != nil { Button("End Snooze") { store.changeAttention(.unsnooze) } } else {
                        Button("Snooze for an Hour") { store.changeAttention(.snooze(until: store.now().addingTimeInterval(3600))) }
                        Button("Snooze Until Tomorrow") { store.changeAttention(.snooze(until: InfoPanel.tomorrow(after: store.now()))) }
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: snoozed != nil || now.mode == "nothing" ? "bell.slash" : "bell")
                            .font(theme.type.toolSymbol).frame(width: 22)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Notifications").font(theme.type.button)
                            Text(snoozed.map { "Snoozed until \(ChatTime.until($0, now: store.now()))" } ?? Attention.name(now.mode))
                                .font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary))
                        }
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down").font(theme.type.smallSymbol.weight(.medium))
                            .foregroundStyle(Color(theme.secondary)).frame(width: 24)
                    }
                    .foregroundStyle(Color(theme.ink)).contentShape(Rectangle())
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                .accessibilityLabel("Notifications")
                .accessibilityValue(snoozed.map { "Snoozed until \(ChatTime.until($0, now: store.now()))" } ?? Attention.name(now.mode))
            }
        }
    }

    private var invitations: some View {
        VStack(alignment: .leading, spacing: 12) {
            heading("Open invitations")
            ForEach(links) { link in
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(link.audienceLabel).font(theme.type.button).foregroundStyle(Color(theme.ink))
                        Text(link.detail(now: store.now())).font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary)).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    if link.mine == true {
                        Button("Revoke") { Task { await store.revoke(link, in: chat.id) } }.buttonStyle(.plain).font(theme.type.secondaryText.weight(.medium)).foregroundStyle(Color(theme.accent))
                            .accessibilityLabel("Revoke Invitation")
                    }
                }
            }
        }
    }
}

struct IconPicker: View {
    @Environment(\.theme) private var theme
    var taken: Set<String> = []
    /// None while there is a picture in its place.
    let current: String?
    let choosePicture: () -> Void
    let choose: (String) -> Void
    var body: some View {
        ScrollView {
            Button(action: choosePicture) { Label("Choose Picture…", systemImage: "photo").frame(maxWidth: .infinity) }
                .buttonStyle(ActionButton(primary: false)).padding([.horizontal, .top], 14)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(44), spacing: 8), count: 6), spacing: 8) {
                ForEach(IconCatalog.all.filter { $0.kind == .person && !taken.contains($0.name) }) { e in
                    Button { choose(e.name) } label: {
                        MemberIcon(name: e.name, kind: e.kind, size: 40).padding(2).overlay { if e.name == current { Circle().strokeBorder(Color(theme.accent), lineWidth: 2.5) } }
                    }
                    .buttonStyle(.plain).accessibilityLabel(e.description).accessibilityAddTraits(e.name == current ? .isSelected : [])
                }
            }.padding(14)
        }
        .frame(width: 344, height: 300).background(Color(theme.page))
    }
}
#endif
