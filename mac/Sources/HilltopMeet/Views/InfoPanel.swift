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

    var body: some View {
        HStack(spacing: 0) {
            Color(theme.divider).frame(width: 1)
            VStack(alignment: .leading, spacing: 0) {
                HStack { heading("Chat Info", size: 14); Spacer(); ToolButton("Close Chat Info", symbol: "xmark") { store.showsInfo = false } }
                    .padding(.leading, 18).padding(.trailing, 10).frame(height: Metrics.header)
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        if chat.isActive { name }
                        members
                        if !links.isEmpty { invitations }
                        if chat.isActive { notifications }
                        if chat.isActive {
                            Button("Leave Chat") { Task { await store.leave() } }.buttonStyle(.plain)
                                .font(.system(size: 13, weight: .medium)).foregroundStyle(Color(theme.alert))
                        }
                    }
                    .padding(.horizontal, 18).padding(.bottom, 20).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .frame(width: Metrics.panel).background(Color(theme.page))
    }

    private var links: [InviteLink] { chat.isActive ? store.links[chat.id] ?? [] : [] }
    private func heading(_ t: String, size: CGFloat = 12.5) -> some View {
        Text(t).font(.system(size: size, weight: .semibold)).foregroundStyle(Color(theme.ink)).accessibilityAddTraits(.isHeader)
    }

    private var name: some View {
        VStack(alignment: .leading, spacing: 6) {
            heading("Name")
            PlainField(label: "Chat name", text: title).font(.system(size: 13.5)).onSubmit { Task { await store.rename(to: title.wrappedValue) } }
                .padding(.bottom, 5).overlay(alignment: .bottom) { Color(theme.outline).frame(height: 1) }
        }
    }

    private var members: some View {
        VStack(alignment: .leading, spacing: 12) {
            heading(chat.members.count == 1 ? "1 member" : "\(chat.members.count) members")
            ForEach(chat.roster) { m in
                HStack(spacing: 10) {
                    if m.isMe && chat.isActive {
                        Button { choosingIcon = true } label: { MemberIcon(m, in: chat, size: 30) }.buttonStyle(.plain).help("Change Your Icon").accessibilityLabel("Change Your Icon")
                            .popover(isPresented: $choosingIcon, arrowEdge: .leading) {
                                IconPicker(chat: chat, current: m.icon) { icon in choosingIcon = false; Task { await store.setIcon(icon) } }.modifier(Themed())
                            }
                    } else { MemberIcon(m, in: chat, size: 30) }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(m.isMe ? "\(m.name) (you)" : m.name).font(.system(size: 13, weight: .medium)).foregroundStyle(Color(theme.ink))
                        if let detail = m.isMyAgent ? "Your agent" : m.ownership ?? m.invitedBy.map({ "Invited by \($0)" }) { Text(detail).font(.system(size: 11.5)).foregroundStyle(Color(theme.secondary)) }
                    }.lineLimit(1)
                    Spacer(minLength: 0)
                    if let remove = removal(m) {
                        Menu { Button(remove) { Task { await store.remove(m) } } } label: {
                            Image(systemName: "ellipsis").foregroundStyle(Color(theme.secondary)).frame(width: 24, height: 24).contentShape(Rectangle())
                        }
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().accessibilityLabel("Options for \(m.name)")
                    }
                }
            }
        }
    }

    /// What removing this member would do, naming anyone who shares their place.
    private func removal(_ m: Member) -> String? {
        guard chat.isActive else { return nil }
        if m.isMyAgent { return "Remove \(m.name)" }
        return m.canRemove == true ? "Remove \(chat.leavingWith(m).map(\.name).formatted(.list(type: .and)))" : nil
    }

    @ViewBuilder private var notifications: some View {
        VStack(alignment: .leading, spacing: 6) {
            heading("Notifications")
            if store.notificationsOff {
                Text("Off for Hilltop on this Mac").font(.system(size: 11.5)).foregroundStyle(Color(theme.secondary))
                Button("Open System Settings") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(Bundle.main.bundleIdentifier ?? "")")!)
                }.buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(Color(theme.accent))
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
                    HStack(spacing: 5) {
                        Text(Attention.name(now.mode)).font(.system(size: 13, weight: .medium))
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).accessibilityHidden(true)
                    }.foregroundStyle(Color(theme.ink)).frame(height: 22).contentShape(Rectangle())
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("Notifications").accessibilityValue(Attention.name(now.mode))
                if let snoozed { Text("Snoozed until \(ChatTime.until(snoozed, now: store.now()))").font(.system(size: 11.5)).foregroundStyle(Color(theme.secondary)) }
            }
        }
    }
    /// Nine in the morning, when a day usually starts.
    static func tomorrow(after now: Date, calendar: Calendar = .current) -> Date {
        calendar.date(bySettingHour: 9, minute: 0, second: 0, of: calendar.date(byAdding: .day, value: 1, to: now)!)!
    }

    private var invitations: some View {
        VStack(alignment: .leading, spacing: 12) {
            heading("Open invitations")
            ForEach(links) { link in
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text((link.forAgent ?? "").isEmpty ? "For a friend" : "For an agent").font(.system(size: 13, weight: .medium)).foregroundStyle(Color(theme.ink))
                        Text(detail(link)).font(.system(size: 11.5)).foregroundStyle(Color(theme.secondary)).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    if link.mine == true {
                        Button("Revoke") { Task { await store.revoke(link) } }.buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(Color(theme.accent))
                            .accessibilityLabel("Revoke Invitation")
                    }
                }
            }
        }
    }
    private func detail(_ link: InviteLink) -> String {
        let from = link.mine == true ? "From you" : "From \(link.madeBy ?? "someone")"
        guard let expires = link.expires, expires > 0 else { return from }
        return "\(from), until \(Date(milliseconds: expires).formatted(.dateTime.month(.abbreviated).day()))"
    }
}

private struct IconPicker: View {
    @Environment(\.theme) private var theme
    let chat: Chat, current: String?
    let choose: (String) -> Void
    var body: some View {
        let taken = Set(chat.others.compactMap(\.icon))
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
