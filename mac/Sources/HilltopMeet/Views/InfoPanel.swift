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
    @FocusState private var editing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 6) {
                if chat.isActive { name } else { heading("Chat Info") }
                Spacer(minLength: 0)
                ToolButton("Close Chat Info", symbol: "xmark") { store.showsInfo = false }
            }
            .padding(.leading, 20).padding(.trailing, 12).padding(.top, 14).padding(.bottom, 16)
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    members
                    if !links.isEmpty { invitations }
                }
                .padding(.horizontal, 20).padding(.bottom, 16).frame(maxWidth: .infinity, alignment: .leading)
            }
            if chat.isActive {
                VStack(alignment: .leading, spacing: 16) {
                    notifications
                    Button(role: .destructive) { Task { await store.leave() } } label: {
                        Label("Leave Chat", systemImage: "rectangle.portrait.and.arrow.right")
                            .font(.system(size: 13, weight: .medium)).foregroundStyle(Color(theme.alert))
                            .frame(maxWidth: .infinity, minHeight: 34)
                            .background(Color(theme.page).opacity(0.88), in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 18).padding(.vertical, 16)
            }
        }
        .background(Color(theme.sidebar).opacity(0.88), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.trailing, 10).padding(.bottom, 10).frame(width: Metrics.panel)
        .accessibilityElement(children: .contain).accessibilityLabel("Chat Info")
    }

    private var links: [InviteLink] { chat.isActive ? store.links[chat.id] ?? [] : [] }
    private func heading(_ t: String) -> some View {
        Text(t).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color(theme.secondary)).accessibilityAddTraits(.isHeader)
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
                        .frame(height: 28).opacity(editing ? 1 : 0).accessibilityHidden(!editing)
                }
                .font(.system(size: 18, weight: .semibold))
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
            ForEach(chat.roster) { m in
                HStack(spacing: 11) {
                    if m.isMe && chat.isActive {
                        Button { choosingIcon = true } label: { MemberIcon(m, in: chat, size: 36) }
                            .buttonStyle(.plain).help("Change Your Icon").accessibilityLabel("Change Your Icon")
                            .popover(isPresented: $choosingIcon, arrowEdge: .leading) {
                                IconPicker(chat: chat, current: m.icon) { icon in choosingIcon = false; Task { await store.setIcon(icon) } }.modifier(Themed())
                            }
                    } else { MemberIcon(m, in: chat, size: 36) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(m.name).font(.system(size: 14, weight: .medium)).foregroundStyle(Color(theme.ink))
                        if let detail = detail(m) {
                            Text(detail).font(.system(size: 12)).foregroundStyle(Color(theme.secondary))
                        }
                    }
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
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

    private func detail(_ member: Member) -> String? {
        if member.isMe { return member.invitedBy.map { "You · Invited by \($0)" } ?? "You" }
        if member.isMyAgent { return "Your agent" }
        return member.ownership ?? member.invitedBy.map { "Invited by \($0)" }
    }

    /// What removing this member would do, naming anyone who shares their place.
    private func removal(_ m: Member) -> String? {
        guard chat.isActive else { return nil }
        if m.isMyAgent { return "Remove \(m.name)" }
        return m.canRemove == true ? "Remove \(chat.leavingWith(m).map(\.name).formatted(.list(type: .and)))" : nil
    }

    @ViewBuilder private var notifications: some View {
        VStack(alignment: .leading, spacing: 6) {
            if store.notificationsOff {
                heading("Notifications")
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
                    HStack(spacing: 10) {
                        Image(systemName: snoozed != nil || now.mode == "nothing" ? "bell.slash" : "bell")
                            .font(.system(size: 15)).frame(width: 22)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Notifications").font(.system(size: 13, weight: .medium))
                            Text(snoozed.map { "Snoozed until \(ChatTime.until($0, now: store.now()))" } ?? Attention.name(now.mode))
                                .font(.system(size: 12)).foregroundStyle(Color(theme.secondary))
                        }
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .medium))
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
#endif
