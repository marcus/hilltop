import SwiftUI
import UIKit

/// Chat Info, or the page of a whole group. Each leads to the other.
struct PhoneInfo: View {
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Bindable var store: ChatStore
    /// The group whose page this opens with. Otherwise it is the chat.
    var group: ChatGroup?
    var chat: Chat?

    var body: some View {
        NavigationStack {
            Group {
                if let group { PhoneGroup(store: store, group: group, closes: true) { dismiss() } } else if let chat {
                    InfoPage(store: store, chat: chat).toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close Chat Info", systemImage: "xmark", role: .close) { dismiss() }.tint(Color(theme.ink)) } }
                }
            }
            .navigationDestination(isPresented: Binding { store.sharedPage != nil } set: { if !$0 { store.sharedPage = nil } }) {
                if let chat = chat ?? store.selected {
                    SharedInChat(store: store, chat: chat)
                        .background(Color(theme.page)).modifier(SolidEdges(page: Color(theme.page)))
                        .navigationTitle(store.shared[chat.id]?.title ?? "").navigationBarTitleDisplayMode(.inline)
                }
            }
            .navigationDestination(for: InfoStep.self) { step in
                switch step {
                case .profile(let page):
                    MemberProfile(store: store, page: page, pushed: true).navigationTitle("Profile").navigationBarTitleDisplayMode(.inline)
                case .icons(let id):
                    if let room = store.group(id)?.room ?? chat ?? store.selected {
                        IconGrid(choices: .own(in: room)) { file in
                            Task { if let id { await store.setPicture(file, inGroup: id) } else { await store.setPicture(file) } }
                        } choose: { icon in Task { if let id { await store.setIcon(icon, inGroup: id) } else { await store.setIcon(icon) } } }
                    }
                case .groupIcon(let id):
                    if let group = store.group(id) {
                        IconGrid(choices: .letters(group)) { file in Task { await store.setGroupIcon(.picture(file), of: id) } } choose: { color in Task { await store.setGroupIcon(.color(color), of: id) } }
                    }
                case .group(let id): if let group = store.group(id) { PhoneGroup(store: store, group: group) { dismiss() } }
                case .chat(let id): if let chat = store.chat(id) { InfoPage(store: store, chat: chat) }
                }
            }
        }
        // On top of this one, so you come back to who is here.
        .sheet(isPresented: Binding { store.adding != nil } set: { if !$0 { store.adding = nil } }) {
            if let adding = store.adding { AddPeopleSheet(store: store, adding: adding).id(adding.place) }
        }
    }
}

/// Everything about a group, under its letters and its name.
private struct PhoneGroup: View {
    @Environment(\.theme) private var theme
    @Bindable var store: ChatStore
    let group: ChatGroup
    /// It is the first page, and not one you came to from Chat Info.
    var closes = false
    let gone: () -> Void
    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                VStack(spacing: 2) {
                    icon.padding(.bottom, 8)
                    if group.isActive { InfoName(store: store, id: group.id, saved: group.savedTitle, kind: "Group", centered: true) { await store.rename(group: group.id, to: $0) } } else {
                        Text(group.title).font(.panelTitle).foregroundStyle(Color(theme.ink)).multilineTextAlignment(.center).accessibilityAddTraits(.isHeader)
                    }
                    Text(group.counted).font(.secondaryText).foregroundStyle(Color(theme.secondary))
                }.frame(maxWidth: .infinity)
                GroupPage(store: store, group: group, gone: gone)
            }.padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color(theme.page)).modifier(SolidEdges(page: Color(theme.page)))
        .navigationTitle("Group Info").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu("Options for \(group.title)", systemImage: "ellipsis") { GroupPlacing(store: store, group: group) }.tint(Color(theme.ink))
            }
            if closes {
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItem(placement: .topBarTrailing) { Button("Close Group Info", systemImage: "xmark", role: .close, action: gone).tint(Color(theme.ink)) }
            }
        }
    }
    /// Anyone in it can change it.
    @ViewBuilder private var icon: some View {
        if group.isActive {
            NavigationLink(value: InfoStep.groupIcon(group.id)) {
                VStack(spacing: 6) {
                    LetterTile(group, size: 76)
                    Text("Edit").font(.secondaryText).foregroundStyle(Color(theme.accent))
                }.contentShape(Rectangle())
            }.buttonStyle(PressFeedback()).accessibilityLabel("Change Group Icon").accessibilityValue(group.iconName)
        } else { LetterTile(group, size: 76) }
    }
}

/// A name that can be changed where it stands.
private struct InfoName: View {
    @Environment(\.theme) private var theme
    @Bindable var store: ChatStore
    let id: String, saved: String, kind: String
    var centered = false
    let rename: (String) async -> Void
    @FocusState private var naming: Bool
    private var title: Binding<String> {
        Binding { store.keep.nameDrafts[id] ?? saved } set: { value in
            // A name is one line, so Return finishes it.
            let name = value.replacingOccurrences(of: "\n", with: "")
            store.keep.nameDrafts[id] = name == saved ? nil : name
            if value.contains("\n") { naming = false }
        }
    }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            // As wide as the pencil, so that the name is in the middle.
            if centered, !naming { Color.clear.frame(width: 44, height: 1) }
            TextField("\(kind) name", text: title, prompt: Text("\(kind) name").foregroundStyle(Color(theme.secondary)), axis: .vertical)
                .font(.panelTitle).foregroundStyle(Color(theme.ink)).lineLimit(1...3).multilineTextAlignment(centered ? .center : .leading).submitLabel(.done).focused($naming).accessibilityLabel("\(kind) name")
            if !naming {
                Button { naming = true } label: { Image(systemName: "pencil").foregroundStyle(Color(theme.secondary)).frame(minWidth: 44, minHeight: 44, alignment: .trailing).contentShape(Rectangle()) }.accessibilityLabel("Rename \(kind)")
            }
        }
        .frame(minHeight: 44)
        .onChange(of: naming) { _, now in if !now { save() } }
        // Closed with the new name still in the field.
        .onDisappear { if store.keep.nameDrafts[id] != nil { save() } }
    }
    private func save() { let draft = title.wrappedValue; Task { await rename(draft) } }
}

/// Who is here, any open invitations, what notifies you, and leaving.
private struct InfoPage: View {
    @Environment(\.theme) private var theme
    @Environment(\.openURL) private var openURL
    @Bindable var store: ChatStore
    let chat: Chat
    @State private var leaving = false

    private var links: [InviteLink] { chat.isActive ? store.links[chat.id] ?? [] : [] }

    var body: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 32) {
                    if let problem = store.problem { Text(problem).font(.secondaryText).foregroundStyle(Color(theme.alert)) }
                    if chat.isActive || store.group(of: chat) != nil {
                        VStack(alignment: .leading, spacing: 0) {
                            if chat.isDirect || !chat.isActive || store.isGeneral(chat) { Text(chat.title).font(.panelTitle).foregroundStyle(Color(theme.ink)).accessibilityAddTraits(.isHeader) } else { InfoName(store: store, id: chat.id, saved: chat.savedTitle, kind: "Chat") { await store.rename(chat.id, to: $0) } }
                            if let group = store.group(of: chat) {
                                NavigationLink(value: InfoStep.group(group.id)) { GroupLink(chat: chat, group: group) {}.allowsHitTesting(false).frame(minHeight: 44, alignment: .leading).contentShape(Rectangle()) }.buttonStyle(.plain)
                            }
                        }
                    }
                    members
                    if !links.isEmpty { OpenInvitations(store: store, links: links, place: chat.id) }
                    let choices = chat.isActive && (chat.hasAgents || store.permission != nil)
                    if choices || store.shared[chat.id]?.kinds.isEmpty == false {
                        VStack(alignment: .leading, spacing: 8) {
                            SharedRow(store: store, chat: chat)
                            if chat.isActive, chat.hasAgents { AgentsWait(store: store, chat: chat) }
                            if chat.isActive, store.permission != nil { notifications }
                        }
                    }
                    if chat.isActive, !store.isGeneral(chat) { leave }
                }
                .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color(theme.page)).modifier(SolidEdges(page: Color(theme.page)))
            .navigationTitle("Chat Info").navigationBarTitleDisplayMode(.inline)
    }

    private var members: some View {
        VStack(alignment: .leading, spacing: 14) {
            if store.isWhole(chat), let group = store.group(of: chat) {
                SheetHeading("Everyone in \(group.title)")
                EveryoneHere(chat: chat)
                // Icons alone can’t say which agent won’t answer.
                ForEach(chat.members.filter { $0.absence != nil }) { MemberRow(store: store, room: chat, member: $0) }
            } else {
                SheetHeading(chat.members.count == 1 ? "1 member" : "\(chat.members.count) members")
                MemberList(store: store, room: chat)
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
        LeaveButton(title: "Leave Chat") { if store.wayBack(to: chat) == nil { Task { await store.leave() } } else { leaving = true } }
        .confirmationDialog("Leave \(chat.title)?", isPresented: $leaving, titleVisibility: .visible) {
            Button("Leave Chat", role: .destructive) { Task { await store.leave() } }
        } message: { Text(store.wayBack(to: chat) ?? "") }
    }
}
