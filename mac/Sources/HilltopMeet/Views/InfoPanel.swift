#if os(macOS)
import SwiftUI

/// Who is here, any open invitations, and leaving.
struct InfoPanel: View {
    @Environment(\.theme) private var theme
    @Bindable var store: ChatStore
    let chat: Chat
    private var title: Binding<String> {
        Binding { store.keep.nameDrafts[chat.id] ?? chat.savedTitle } set: { value in
            store.keep.nameDrafts[chat.id] = value == chat.savedTitle ? nil : value
        }
    }
    @State private var choosingIcon = false
    @State private var showingDeviceLink = false
    @FocusState private var editing: Bool

    private var canUseOnAnotherDevice: Bool { chat.isActive && !store.isSignedIn && chat.me != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 6) {
                if chat.isActive { name } else { heading("Chat Info") }
                Spacer(minLength: 0)
                ToolButton("Close Chat Info", symbol: "xmark") { store.showsInfo = false }
            }
            .padding(.leading, 20).padding(.trailing, 12).padding(.top, 16).padding(.bottom, 16)
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    members
                    if !links.isEmpty { invitations }
                }
                .padding(.horizontal, 20).padding(.bottom, 16).frame(maxWidth: .infinity, alignment: .leading)
            }
            if chat.isActive {
                VStack(alignment: .leading, spacing: 16) {
                    if chat.canPauseAgents { PauseAgents(store: store, chat: chat) }
                    notifications
                    if canUseOnAnotherDevice { useOnAnotherDevice }
                    Button(role: .destructive) { Task { await store.leave() } } label: {
                        Label("Leave Chat", systemImage: "rectangle.portrait.and.arrow.right")
                            .font(theme.type.button).foregroundStyle(Color(theme.alert))
                            .frame(maxWidth: .infinity, minHeight: 34)
                            .background(Color(theme.page), in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 20).padding(.vertical, 16)
            }
        }
        .background(Color(theme.sidebar), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.trailing, 12).padding(.bottom, 12).frame(width: Metrics.panel)
        .accessibilityElement(children: .contain).accessibilityLabel("Chat Info")
        .sheet(isPresented: $showingDeviceLink) {
            DeviceLinkSheet(store: store, chat: chat) { showingDeviceLink = false }
                .modifier(Themed())
        }
    }

    private var links: [InviteLink] { chat.isActive ? store.links[chat.id] ?? [] : [] }
    private func heading(_ t: String) -> some View {
        Text(t).font(theme.type.secondaryText.weight(.semibold)).foregroundStyle(Color(theme.secondary)).accessibilityAddTraits(.isHeader)
    }

    private var name: some View {
        HStack(alignment: .top, spacing: 4) {
            // A long name can wrap at rest. Keep the editable field and its
            // keyboard focus in place when the pencil becomes a checkmark.
            Text(title.wrappedValue.isEmpty ? "Chat name" : title.wrappedValue)
                .foregroundStyle(Color(title.wrappedValue.isEmpty ? theme.secondary : theme.ink))
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                .opacity(editing ? 0 : 1).accessibilityHidden(editing)
                .accessibilityLabel("Chat name").accessibilityValue(title.wrappedValue)
                .accessibilityAction(named: "Rename Chat") { editing = true }
                .overlay(alignment: .topLeading) {
                    PlainField(label: "Chat name", text: title)
                        .focused($editing).onSubmit(saveTitle)
                        .frame(minHeight: 28).opacity(editing ? 1 : 0).accessibilityHidden(!editing)
                }
                .font(theme.type.panelTitle)
                .contentShape(Rectangle()).onTapGesture { editing = true }
                .help(title.wrappedValue)
            ToolButton(editing ? "Save Chat Name" : "Rename Chat", symbol: editing ? "checkmark" : "pencil") {
                if editing { saveTitle() } else { editing = true }
            }
        }
    }

    private func saveTitle() {
        let draft = title.wrappedValue
        editing = false
        Task { if store.selection == chat.id { await store.rename(to: draft) } }
    }

    private var members: some View {
        VStack(alignment: .leading, spacing: 14) {
            heading(chat.members.count == 1 ? "1 member" : "\(chat.members.count) members")
            VStack(alignment: .leading, spacing: 18) {
                ForEach(chat.groupedRoster) { group in
                    if let person = group.person {
                        VStack(alignment: .leading, spacing: 6) {
                            memberRow(person, nested: false)
                            if !group.agents.isEmpty {
                                VStack(alignment: .leading, spacing: 6) {
                                    ForEach(group.agents) { agent in
                                        memberRow(agent, nested: true)
                                            .padding(.leading, 32)
                                    }
                                }
                                .background(alignment: .leading) {
                                    Capsule()
                                        .fill(Color(theme.secondary).opacity(0.24))
                                        .frame(width: 1.5)
                                        .padding(.leading, 17.25)
                                        .padding(.vertical, 3)
                                        .accessibilityHidden(true)
                                }
                            }
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 18) {
                            ForEach(group.agents) { orphan in
                                memberRow(orphan, nested: false)
                            }
                        }
                    }
                }
            }
        }
    }

    private func memberRow(_ m: Member, nested: Bool) -> some View {
        let iconSize: CGFloat = nested ? 28 : 36
        let rowSpacing: CGFloat = nested ? 10 : 11
        return HStack(spacing: rowSpacing) {
            if m.isMe && chat.isActive {
                Button { choosingIcon = true } label: { MemberIcon(m, in: chat, size: iconSize) }
                    .buttonStyle(.plain).help("Change Your Icon").accessibilityLabel("Change Your Icon")
                    .popover(isPresented: $choosingIcon, arrowEdge: .leading) {
                        IconPicker(taken: Set(chat.others.compactMap(\.icon)), current: m.icon) { icon in choosingIcon = false; Task { await store.setIcon(icon) } }.modifier(Themed())
                    }
            } else { MemberIcon(m, in: chat, size: iconSize) }
            let textBlock = VStack(alignment: .leading, spacing: 2) {
                Text(m.name).font(theme.type.button).foregroundStyle(Color(theme.ink))
                if let detail = detail(m, nested: nested) {
                    Text(detail).font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary))
                }
            }
            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            if nested {
                textBlock.accessibilityLabel(accessibilityLabel(for: m))
            } else {
                textBlock
            }
            Spacer(minLength: 0)
            if let remove = removal(m) {
                Menu { Button(remove) { Task { await store.remove(m) } } } label: {
                    Image(systemName: "ellipsis").foregroundStyle(Color(theme.secondary)).frame(width: 24, height: 24).contentShape(Rectangle())
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().accessibilityLabel("Options for \(m.name)")
            }
        }
    }

    private func detail(_ member: Member, nested: Bool = false) -> String? {
        if nested, member.kind == .agent {
            if let device = member.deviceName, !device.isEmpty { return "Agent · \(device)" }
            return "Agent"
        }
        if member.isMe { return member.invitedBy.map { "You · Invited by \($0)" } ?? "You" }
        if member.isMyAgent {
            if let device = member.deviceName, !device.isEmpty { return "Your agent · \(device)" }
            return "Your agent"
        }
        if member.kind == .agent, let device = member.deviceName, !device.isEmpty {
            return "\(member.ownership ?? "Agent") · \(device)"
        }
        return member.ownership ?? member.invitedBy.map { "Invited by \($0)" }
    }

    private func accessibilityLabel(for member: Member) -> String {
        var parts = [member.name]
        if let role = member.isMyAgent ? "your agent" : member.ownership {
            parts.append(role)
        }
        if let device = member.deviceName, !device.isEmpty {
            parts.append(device)
        }
        return parts.joined(separator: ", ")
    }

    /// What removing this member would do, naming anyone who shares their place.
    private func removal(_ m: Member) -> String? {
        guard chat.isActive else { return nil }
        if m.isMyAgent { return "Remove \(m.name)" }
        return m.canRemove == true ? "Remove \(chat.leavingWith(m).map(\.name).formatted(.list(type: .and)))" : nil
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
                        Button("Snooze Until Tomorrow") { store.changeAttention(.snooze(until: Self.tomorrow(after: store.now()))) }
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

    /// Nine in the morning, when a day usually starts.
    static func tomorrow(after now: Date, calendar: Calendar = .current) -> Date {
        calendar.date(bySettingHour: 9, minute: 0, second: 0, of: calendar.date(byAdding: .day, value: 1, to: now)!)!
    }

    private var useOnAnotherDevice: some View {
        Button { showingDeviceLink = true } label: {
            HStack(spacing: 10) {
                Image(systemName: "laptopcomputer.and.iphone")
                    .font(theme.type.toolSymbol).frame(width: 22)
                Text("Use on Another Device").font(theme.type.button)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(theme.type.smallSymbol.weight(.medium))
                    .foregroundStyle(Color(theme.secondary)).frame(width: 24)
            }
            .foregroundStyle(Color(theme.ink)).frame(minHeight: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Use on Another Device")
        .accessibilityHint("Makes a one-time link and QR code to open this chat on another device")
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
                        Button("Revoke") { Task { await store.revoke(link) } }.buttonStyle(.plain).font(theme.type.secondaryText.weight(.medium)).foregroundStyle(Color(theme.accent))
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
    let current: String?
    let choose: (String) -> Void
    var body: some View {
        ScrollView {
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
