import SwiftUI
import UIKit

/// Who is here, any open invitations, what notifies you, and leaving.
struct PhoneInfo: View {
    #if DEBUG
    private static let startsWithDeviceLink = ProcessInfo.processInfo.environment["HILLTOP_SCENE"] == "device-link"
    #else
    private static let startsWithDeviceLink = false
    #endif
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var type
    @Bindable var store: ChatStore
    let chat: Chat
    @FocusState private var naming: Bool
    @State private var leaving = false
    @State private var showingDeviceLink = Self.startsWithDeviceLink
    private enum Page: Hashable { case icons }

    private var canUseOnAnotherDevice: Bool { chat.isActive && !store.isSignedIn && chat.me != nil }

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
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 32) {
                    if let problem = store.problem { Text(problem).font(.secondaryText).foregroundStyle(Color(theme.alert)) }
                    if chat.isActive { name }
                    members
                    if !links.isEmpty { invitations }
                    if chat.isActive {
                        if chat.canPauseAgents || store.permission != nil || canUseOnAnotherDevice {
                            VStack(alignment: .leading, spacing: 8) {
                                if chat.canPauseAgents { pause }
                                if store.permission != nil { notifications }
                                if canUseOnAnotherDevice { useOnAnotherDevice }
                            }
                        }
                        leave
                    }
                }
                .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color(theme.page)).modifier(SolidEdges(page: Color(theme.page)))
            .navigationTitle("Chat Info").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close Chat Info", systemImage: "xmark", role: .close) { dismiss() }.tint(Color(theme.ink)) } }
            .navigationDestination(for: Page.self) { _ in
                IconGrid(current: chat.me?.icon, taken: Set(chat.others.compactMap(\.icon))) { icon in Task { await store.setIcon(icon) } }
            }
            .sheet(isPresented: $showingDeviceLink) {
                PhoneDeviceLinkSheet(store: store, chat: chat)
            }
        }
        .onChange(of: naming) { _, now in if !now { rename() } }
        // Closed with the new name still in the field.
        .onDisappear { if store.keep.nameDrafts[chat.id] != nil { rename() } }
    }

    private func rename() { let draft = title.wrappedValue; Task { await store.rename(chat.id, to: draft) } }
    private func heading(_ t: String) -> some View { Text(t).font(.secondaryText.weight(.semibold)).foregroundStyle(Color(theme.secondary)).accessibilityAddTraits(.isHeader) }

    private var name: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            TextField("Chat name", text: title, prompt: Text("Chat name").foregroundStyle(Color(theme.secondary)), axis: .vertical)
                .font(.panelTitle).foregroundStyle(Color(theme.ink)).lineLimit(1...3).submitLabel(.done).focused($naming)
            if !naming {
                Button { naming = true } label: { Image(systemName: "pencil").foregroundStyle(Color(theme.secondary)).frame(minWidth: 44, minHeight: 44, alignment: .trailing).contentShape(Rectangle()) }.accessibilityLabel("Rename Chat")
            }
        }.frame(minHeight: 44)
    }

    private var members: some View {
        VStack(alignment: .leading, spacing: 14) {
            heading(chat.members.count == 1 ? "1 member" : "\(chat.members.count) members")
            VStack(alignment: .leading, spacing: 20) {
                ForEach(chat.groupedRoster) { group in
                    if let person = group.person {
                        VStack(alignment: .leading, spacing: 6) {
                            memberRow(person, nested: false)
                            if !group.agents.isEmpty {
                                VStack(alignment: .leading, spacing: 6) {
                                    ForEach(group.agents) { agent in
                                        memberRow(agent, nested: true)
                                            .padding(.leading, 36)
                                    }
                                }
                                .background(alignment: .leading) {
                                    Capsule()
                                        .fill(Color(theme.secondary).opacity(0.24))
                                        .frame(width: 1.5)
                                        .padding(.leading, 19.25)
                                        .padding(.vertical, 4)
                                        .accessibilityHidden(true)
                                }
                            }
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 20) {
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
        HStack(spacing: 12) {
            if m.isMe && chat.isActive {
                NavigationLink(value: Page.icons) { person(m, nested: nested) }.buttonStyle(.plain).accessibilityHint("Changes your icon")
                // Very large text needs the room. Your own row does the same.
                NavigationLink(value: Page.icons) {
                    Group { if type.isAccessibilitySize { Image(systemName: "chevron.forward") } else { Text("Change Icon") } }
                        .font(.secondaryText.weight(.medium)).foregroundStyle(Color(theme.accent)).frame(minHeight: 44)
                }.buttonStyle(.plain).accessibilityHidden(true)
            } else { person(m, nested: nested) }
            if let remove = removal(m) {
                Menu { Button(remove, systemImage: "person.badge.minus", role: .destructive) { Task { await store.remove(m) } } } label: {
                    Image(systemName: "ellipsis").foregroundStyle(Color(theme.secondary)).frame(width: 44, height: 44, alignment: .trailing).contentShape(Rectangle())
                }.accessibilityLabel("Options for \(m.name)")
            }
        }.frame(minHeight: 44)
    }

    private func person(_ m: Member, nested: Bool) -> some View {
        let row = HStack(spacing: nested ? 10 : 12) {
            MemberIcon(m, in: chat, size: nested ? 30 : 40)
            VStack(alignment: .leading, spacing: 1) {
                Text(m.name).font(.button).foregroundStyle(Color(theme.ink))
                if let detail = detail(m, nested: nested) { Text(detail).font(.secondaryText).foregroundStyle(Color(theme.secondary)) }
            }
            .lineLimit(type.isAccessibilitySize ? nil : 2).frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle()).accessibilityElement(children: .combine)
        return Group {
            if nested {
                row.accessibilityLabel(accessibilityLabel(for: m))
            } else {
                row
            }
        }
    }

    private func detail(_ m: Member, nested: Bool = false) -> String? {
        if nested, m.kind == .agent {
            if let device = m.deviceName, !device.isEmpty { return "Agent · \(device)" }
            return "Agent"
        }
        if m.isMe { return m.invitedBy.map { "You · Invited by \($0)" } ?? "You" }
        if m.isMyAgent {
            if let device = m.deviceName, !device.isEmpty { return "Your agent · \(device)" }
            return "Your agent"
        }
        if m.kind == .agent, let device = m.deviceName, !device.isEmpty {
            return "\(m.ownership ?? "Agent") · \(device)"
        }
        return m.ownership ?? m.invitedBy.map { "Invited by \($0)" }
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
                        Button { Task { await store.revoke(link) } } label: { Text("Revoke").font(.secondaryText.weight(.medium)).frame(minHeight: 44).contentShape(Rectangle()) }.accessibilityLabel("Revoke Invitation")
                    }
                }.frame(minHeight: 48)
            }
        }
    }

    private var useOnAnotherDevice: some View {
        Button { showingDeviceLink = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "laptopcomputer.and.iphone").font(.toolSymbol).frame(width: 40)
                Text("Use on Another Device").font(.button)
                    .frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading)
                Image(systemName: "chevron.forward").font(.detail.weight(.medium)).foregroundStyle(Color(theme.secondary))
            }
            .foregroundStyle(Color(theme.ink)).frame(minHeight: 52).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Use on Another Device")
        .accessibilityHint("Makes a one-time link and QR code to open this chat on another device")
    }

    private var pause: some View {
        Toggle(isOn: Binding { chat.agentsPaused == true } set: { store.setPaused(chat.id, $0) }) {
            HStack(spacing: 12) {
                Image(systemName: "pause.circle").font(.toolSymbol).frame(width: 40)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Pause Agents").font(.button)
                    Text("They wake only when mentioned").font(.secondaryText).foregroundStyle(Color(theme.secondary))
                }
            }.foregroundStyle(Color(theme.ink))
        }.tint(Color(theme.button)).frame(minHeight: 52)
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
        Button(role: .destructive) { leaving = true } label: {
            Label("Leave Chat", systemImage: "rectangle.portrait.and.arrow.right").fontWeight(.medium).foregroundStyle(Color(theme.alert)).frame(maxWidth: .infinity, minHeight: 50)
                .background(Color(theme.sidebar), in: Capsule())
        }
        .buttonStyle(.plain)
        .confirmationDialog("Leave \(chat.title)?", isPresented: $leaving, titleVisibility: .visible) {
            Button("Leave Chat", role: .destructive) { Task { await store.leave() } }
        } message: { Text("You’ll need a new link to come back.") }
    }
}
