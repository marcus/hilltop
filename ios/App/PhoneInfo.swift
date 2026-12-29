import SwiftUI
import UIKit

/// Chat Info, with the page of the chat's group behind it. Or that page by itself, from the list.
struct PhoneInfo: View {
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Bindable var store: ChatStore
    let chat: Chat
    var ofGroup: ChatGroup?
    enum Page: Hashable { case icons(ChatGroup.ID?), group(ChatGroup.ID) }

    var body: some View {
        NavigationStack {
            InfoPage(store: store, chat: chat, ofGroup: ofGroup)
                .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close \(ofGroup == nil ? "Chat" : "Group") Info", systemImage: "xmark", role: .close) { dismiss() }.tint(Color(theme.ink)) } }
                .navigationDestination(isPresented: Binding { store.sharedPage != nil } set: { if !$0 { store.sharedPage = nil } }) {
                    SharedInChat(store: store, chat: chat)
                        .background(Color(theme.page)).modifier(SolidEdges(page: Color(theme.page)))
                        .navigationTitle(store.shared[chat.id]?.title ?? "").navigationBarTitleDisplayMode(.inline)
                }
                .navigationDestination(for: Page.self) { page in
                    switch page {
                    case .icons(let id):
                        let room = store.group(id)?.room ?? chat
                        IconGrid(current: room.me?.icon, taken: Set(room.others.compactMap(\.icon))) { icon in Task { if let id { await store.setIcon(icon, inGroup: id) } else { await store.setIcon(icon) } } }
                    case .group(let id): if let group = store.group(id) { InfoPage(store: store, chat: group.room, ofGroup: group) }
                    }
                }
        }
    }
}

/// Who is here, any open invitations, what notifies you, and leaving. A whole group is kept the way a chat is, and shows the same way.
private struct InfoPage: View {
    @Environment(\.theme) private var theme
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var type
    @Bindable var store: ChatStore
    let chat: Chat
    /// This is the group's own page, and `chat` has everyone in it.
    var ofGroup: ChatGroup?
    @FocusState private var naming: Bool
    @State private var leaving = false
    @State private var leavingGroup: ChatGroup?
    @State private var inviting = false
    private typealias Page = PhoneInfo.Page
    private var kind: String { ofGroup == nil ? "Chat" : "Group" }

    private var title: Binding<String> {
        Binding { store.keep.nameDrafts[chat.id] ?? chat.savedTitle } set: { value in
            // A name is one line, so Return finishes it.
            let name = value.replacingOccurrences(of: "\n", with: "")
            store.keep.nameDrafts[chat.id] = name == chat.savedTitle ? nil : name
            if value.contains("\n") { naming = false }
        }
    }
    private var links: [InviteLink] { chat.isActive ? store.links[chat.id] ?? [] : [] }

    var body: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 32) {
                    if let problem = store.problem { Text(problem).font(.secondaryText).foregroundStyle(Color(theme.alert)) }
                    if chat.isActive || chat.group != nil {
                        VStack(alignment: .leading, spacing: 0) {
                            if chat.isDirect || !chat.isActive || store.isGeneral(chat) { Text(chat.title).font(.panelTitle).foregroundStyle(Color(theme.ink)).accessibilityAddTraits(.isHeader) } else { name }
                            if let group = store.group(of: chat) {
                                NavigationLink(value: Page.group(group.id)) { GroupLink(chat: chat, group: group) {}.allowsHitTesting(false).frame(minHeight: 44, alignment: .leading).contentShape(Rectangle()) }.buttonStyle(.plain)
                            }
                        }
                    }
                    members
                    if !links.isEmpty { invitations }
                    if let ofGroup, ofGroup.isActive {
                        VStack(alignment: .leading, spacing: 8) {
                            if chat.canBring {
                                InfoChoice(title: "Invite", symbol: "person.badge.plus") { inviting = true }
                                InfoChoice(title: "New Chat", symbol: "square.and.pencil") { store.beginStarting(in: ofGroup.id) }
                            }
                            InfoChoice(title: "Browse Chats", symbol: "number") { store.browse(ofGroup.id) }
                        }
                    }
                    let choices = ofGroup == nil && chat.isActive && (chat.canPauseAgents || store.permission != nil)
                    if choices || store.shared[chat.id]?.kinds.isEmpty == false {
                        VStack(alignment: .leading, spacing: 8) {
                            SharedRow(store: store, chat: chat)
                            if store.canAddChat(to: chat) { InfoChoice(title: "Add a Chat", symbol: "plus.message") { store.beginStarting(in: chat.id) } }
                            if chat.canPauseAgents { AgentsWait(store: store, chat: chat) }
                            if chat.isActive, store.permission != nil { notifications }
                        }
                    }
                    if chat.isActive, !store.isGeneral(chat) { leave }
                }
                .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color(theme.page)).modifier(SolidEdges(page: Color(theme.page)))
            .navigationTitle("\(kind) Info").navigationBarTitleDisplayMode(.inline)
            .modifier(AsksToLeaveGroup(store: store, leaving: $leavingGroup))
            .sheet(isPresented: $inviting) { AddSheetPhone(store: store, chat: chat, showing: .both, place: ofGroup?.general) }
            .onAppear { if let ofGroup { store.refreshLinks(for: ofGroup.id) } }
        .onChange(of: naming) { _, now in if !now { rename() } }
        .onChange(of: chat.onlyChat) { if inviting, chat.onlyChat == true { inviting = false; store.sayOnlyChat(in: chat) } }
        // Closed with the new name still in the field.
        .onDisappear { if store.keep.nameDrafts[chat.id] != nil { rename() } }
    }

    private func rename() { let draft = title.wrappedValue; Task { if let ofGroup { await store.rename(group: ofGroup.id, to: draft) } else { await store.rename(chat.id, to: draft) } } }
    private func heading(_ t: String) -> some View { Text(t).font(.secondaryText.weight(.semibold)).foregroundStyle(Color(theme.secondary)).accessibilityAddTraits(.isHeader) }

    private var name: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            TextField("\(kind) name", text: title, prompt: Text("\(kind) name").foregroundStyle(Color(theme.secondary)), axis: .vertical)
                .font(.panelTitle).foregroundStyle(Color(theme.ink)).lineLimit(1...3).submitLabel(.done).focused($naming).accessibilityLabel("\(kind) name")
            if !naming {
                Button { naming = true } label: { Image(systemName: "pencil").foregroundStyle(Color(theme.secondary)).frame(minWidth: 44, minHeight: 44, alignment: .trailing).contentShape(Rectangle()) }.accessibilityLabel("Rename \(kind)")
            }
        }.frame(minHeight: 44)
    }

    private var members: some View {
        VStack(alignment: .leading, spacing: 14) {
            if store.isWhole(chat), let group = store.group(of: chat) {
                heading("Everyone in \(group.title)")
                EveryoneHere(chat: chat)
                ForEach(chat.apart) { memberRow($0) }
            } else {
            heading(chat.members.count == 1 ? "1 member" : "\(chat.members.count) members")
            VStack(alignment: .leading, spacing: 20) {
                ForEach(chat.groupedRoster) { group in
                    VStack(alignment: .leading, spacing: 6) {
                        memberRow(group.lead)
                        if !group.agents.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(group.agents) { memberRow($0, nested: true) }
                            }
                            .padding(.leading, 36)
                            // Centered under the person's icon.
                            .background(alignment: .leading) {
                                Capsule().fill(Color(theme.secondary).opacity(0.24)).frame(width: 1.5)
                                    .padding(.leading, 19.25).padding(.vertical, 4)
                            }
                        }
                    }
                }
            }
            }
        }
    }

    private func memberRow(_ m: Member, nested: Bool = false) -> some View {
        HStack(spacing: 12) {
            if m.isMe && chat.isActive && chat.group == nil {
                NavigationLink(value: Page.icons(ofGroup?.id)) { person(m, nested: nested) }.buttonStyle(.plain).accessibilityHint("Changes your icon")
                // Very large text needs the room. Your own row does the same.
                NavigationLink(value: Page.icons(ofGroup?.id)) {
                    Group { if type.isAccessibilitySize { Image(systemName: "chevron.forward") } else { Text("Change Icon") } }
                        .font(.secondaryText.weight(.medium)).foregroundStyle(Color(theme.accent)).frame(minHeight: 44)
                }.buttonStyle(.plain).accessibilityHidden(true)
            } else { person(m, nested: nested) }
            let remove = store.removal(of: m, from: chat), limits = store.canLimit(m, in: chat)
            if remove != nil || limits {
                Menu {
                    if limits { Toggle(CanOnlyChat.title, isOn: Binding { m.onlyChat == true } set: { on in Task { await store.setOnlyChat(m, on, in: chat.id) } }); Divider() }
                    if let remove { Button(remove, systemImage: "person.badge.minus", role: .destructive) { Task { if let ofGroup { await store.remove(m, fromGroup: ofGroup.id) } else { await store.remove(m) } } }.tint(Color(theme.alert)) }
                } label: {
                    Image(systemName: "ellipsis").foregroundStyle(Color(theme.secondary)).frame(width: 44, height: 44, alignment: .trailing).contentShape(Rectangle())
                }.accessibilityLabel("Options for \(m.name)")
            }
        }.frame(minHeight: 44)
    }

    private func person(_ m: Member, nested: Bool) -> some View {
        HStack(spacing: nested ? 10 : 12) {
            MemberIcon(m, in: chat, size: nested ? 30 : 40)
            VStack(alignment: .leading, spacing: 1) {
                Text(m.name).font(.button).foregroundStyle(Color(theme.ink))
                if let detail = m.detail(nested: nested) { Text(detail).font(.secondaryText).foregroundStyle(Color(theme.secondary)) }
            }
            // A long name before it never cuts off that someone can only chat.
            .lineLimit(type.isAccessibilitySize || m.onlyChat == true ? nil : 2).frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle()).accessibilityElement(children: .ignore).accessibilityLabel(m.spoken)
    }

    private var invitations: some View {
        VStack(alignment: .leading, spacing: 8) {
            heading("Open invitations")
            ForEach(links) { link in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(link.audienceLabel).font(.button).foregroundStyle(Color(theme.ink))
                        Text(link.detail(now: store.now())).font(.secondaryText).foregroundStyle(Color(theme.secondary))
                    }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
                    if link.mine == true {
                        Button { Task { await store.revoke(link, in: chat.id) } } label: { Text("Revoke").font(.secondaryText.weight(.medium)).frame(minHeight: 44).contentShape(Rectangle()) }.accessibilityLabel("Revoke Invitation")
                    }
                }.frame(minHeight: 48)
            }
        }
    }

    @ViewBuilder private var notifications: some View {
        if store.permission == .off {
            VStack(alignment: .leading, spacing: 4) {
                Text("Notifications").font(.button).foregroundStyle(Color(theme.ink))
                Text("Off for Hilltop on this iPhone").font(.secondaryText).foregroundStyle(Color(theme.secondary))
                Button("Open Settings") { if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) } }.font(.secondaryText.weight(.medium)).frame(minHeight: 44)
            }
        } else if let now = store.attention[chat.id] {
            let snoozed = now.snoozed(at: store.now())
            let state = snoozed.map { "Snoozed until \(ChatTime.until($0, now: store.now()))" } ?? Attention.name(now.mode)
            Menu {
                Picker("Notifications", selection: Binding(get: { now.mode }, set: { store.changeAttention(.mode($0)) })) {
                    ForEach(Attention.choices + (Attention.choices.contains(now.mode) ? [] : [now.mode]), id: \.self) { Text(Attention.name($0)).tag($0) }
                }.pickerStyle(.inline).labelsHidden()
                Divider()
                if snoozed != nil { Button("End Snooze") { store.changeAttention(.unsnooze) } } else {
                    Button("Snooze for an Hour") { store.changeAttention(.snooze(until: store.now().addingTimeInterval(3600))) }
                    Button("Snooze Until Tomorrow") { store.changeAttention(.snooze(until: Self.tomorrow(after: store.now()))) }
                }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: snoozed != nil || now.mode == "nothing" ? "bell.slash" : "bell").font(.toolSymbol).frame(width: 40)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Notifications").font(.button)
                        Text(state).font(.secondaryText).foregroundStyle(Color(theme.secondary))
                    }.frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading)
                    Image(systemName: "chevron.up.chevron.down").font(.detail.weight(.medium)).foregroundStyle(Color(theme.secondary))
                }.foregroundStyle(Color(theme.ink)).frame(minHeight: 52).contentShape(Rectangle())
            }
            .accessibilityLabel("Notifications").accessibilityValue(state)
        }
    }

    /// Nine in the morning, when a day usually starts.
    private static func tomorrow(after now: Date, calendar: Calendar = .current) -> Date {
        calendar.date(bySettingHour: 9, minute: 0, second: 0, of: calendar.date(byAdding: .day, value: 1, to: now)!)!
    }

    private var leave: some View {
        Button(role: .destructive) {
            if let ofGroup { leavingGroup = ofGroup } else if store.wayBack(to: chat) == nil { Task { await store.leave() } } else { leaving = true }
        } label: {
            Label("Leave \(kind)", systemImage: "rectangle.portrait.and.arrow.right").fontWeight(.medium).foregroundStyle(Color(theme.alert)).frame(maxWidth: .infinity, minHeight: 50)
                .background(Color(theme.sidebar), in: Capsule())
        }
        .buttonStyle(.plain)
        .confirmationDialog("Leave \(chat.title)?", isPresented: $leaving, titleVisibility: .visible) {
            Button("Leave Chat", role: .destructive) { Task { await store.leave() } }
        } message: { Text(store.wayBack(to: chat) ?? "") }
    }
}
