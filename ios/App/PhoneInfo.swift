import SwiftUI
import UIKit

/// Who is here, any open invitations, what notifies you, and leaving.
struct PhoneInfo: View {
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var type
    @Bindable var store: ChatStore
    let chat: Chat
    @FocusState private var naming: Bool
    @State private var leaving = false
    private enum Page: Hashable { case icons }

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
                    if chat.isActive { name }
                    members
                    if !links.isEmpty { invitations }
                    if chat.isActive { notifications; leave }
                }
                .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color(theme.page))
            .navigationTitle("Chat Info").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close Chat Info", systemImage: "xmark", role: .close) { dismiss() }.tint(Color(theme.ink)) } }
            .navigationDestination(for: Page.self) { _ in IconGrid(store: store, chat: chat) }
        }
        .onChange(of: naming) { _, now in if !now { let draft = title.wrappedValue; Task { await store.rename(to: draft) } } }
    }

    private func heading(_ t: String) -> some View { Text(t).font(.subheadline.weight(.semibold)).foregroundStyle(Color(theme.secondary)).accessibilityAddTraits(.isHeader) }

    private var name: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            TextField("Chat name", text: title, prompt: Text("Chat name").foregroundStyle(Color(theme.secondary)), axis: .vertical)
                .font(.title2.weight(.semibold)).foregroundStyle(Color(theme.ink)).lineLimit(1...3).submitLabel(.done).focused($naming)
            if !naming {
                Button("Rename Chat", systemImage: "pencil") { naming = true }.labelStyle(.iconOnly).foregroundStyle(Color(theme.secondary)).frame(minWidth: 44, minHeight: 44, alignment: .trailing)
            }
        }.frame(minHeight: 44)
    }

    private var members: some View {
        VStack(alignment: .leading, spacing: 8) {
            heading(chat.members.count == 1 ? "1 member" : "\(chat.members.count) members").padding(.bottom, 4)
            ForEach(chat.roster) { m in
                HStack(spacing: 12) {
                    if m.isMe && chat.isActive {
                        NavigationLink(value: Page.icons) { person(m) }.buttonStyle(.plain).accessibilityHint("Changes your icon")
                        // Very large text needs the room. Your own row does the same.
                        NavigationLink(value: Page.icons) {
                            Group { if type.isAccessibilitySize { Image(systemName: "chevron.forward") } else { Text("Change Icon") } }
                                .font(.subheadline.weight(.medium)).foregroundStyle(Color(theme.accent)).frame(minHeight: 44)
                        }.buttonStyle(.plain).accessibilityHidden(true)
                    } else { person(m) }
                    if let remove = removal(m) {
                        Menu { Button(remove, systemImage: "person.badge.minus", role: .destructive) { Task { await store.remove(m) } } } label: {
                            Image(systemName: "ellipsis").foregroundStyle(Color(theme.secondary)).frame(width: 44, height: 44, alignment: .trailing).contentShape(Rectangle())
                        }.accessibilityLabel("Options for \(m.name)")
                    }
                }.frame(minHeight: 52)
            }
        }
    }

    private func person(_ m: Member) -> some View {
        HStack(spacing: 12) {
            MemberIcon(m, in: chat, size: 40)
            VStack(alignment: .leading, spacing: 1) {
                Text(m.name).font(.body.weight(.medium)).foregroundStyle(Color(theme.ink))
                if let detail = detail(m) { Text(detail).font(.subheadline).foregroundStyle(Color(theme.secondary)) }
            }
            .lineLimit(type.isAccessibilitySize ? nil : 2).frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle()).accessibilityElement(children: .combine)
    }

    private func detail(_ m: Member) -> String? {
        if m.isMe { return m.invitedBy.map { "You · Invited by \($0)" } ?? "You" }
        if m.isMyAgent { return "Your agent" }
        return m.ownership ?? m.invitedBy.map { "Invited by \($0)" }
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
                        Text((link.forAgent ?? "").isEmpty ? "For a friend" : "For an agent").font(.body.weight(.medium)).foregroundStyle(Color(theme.ink))
                        Text(detail(link)).font(.subheadline).foregroundStyle(Color(theme.secondary))
                    }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
                    if link.mine == true {
                        Button("Revoke") { Task { await store.revoke(link) } }.font(.subheadline.weight(.medium)).frame(minHeight: 44).accessibilityLabel("Revoke Invitation")
                    }
                }.frame(minHeight: 48)
            }
        }
    }
    private func detail(_ link: InviteLink) -> String {
        let from = link.mine == true ? "From you" : "From \(link.madeBy ?? "someone")"
        guard let expires = link.expires, expires > 0 else { return from }
        return "\(from), until \(Date(milliseconds: expires).formatted(.dateTime.month(.abbreviated).day()))"
    }

    @ViewBuilder private var notifications: some View {
        if store.notificationsOff {
            VStack(alignment: .leading, spacing: 4) {
                Text("Notifications").font(.body.weight(.medium)).foregroundStyle(Color(theme.ink))
                Text("Off for Hilltop on this iPhone").font(.subheadline).foregroundStyle(Color(theme.secondary))
                Button("Open Settings") { if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) } }.font(.subheadline.weight(.medium)).frame(minHeight: 44)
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
                    Image(systemName: snoozed != nil || now.mode == "nothing" ? "bell.slash" : "bell").font(.title3).frame(width: 40)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Notifications").font(.body.weight(.medium))
                        Text(state).font(.subheadline).foregroundStyle(Color(theme.secondary))
                    }.frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading)
                    Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.medium)).foregroundStyle(Color(theme.secondary))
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

private struct IconGrid: View {
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    let store: ChatStore, chat: Chat

    var body: some View {
        let taken = Set(chat.others.compactMap(\.icon)), current = chat.me?.icon
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 60), spacing: 12)], spacing: 12) {
                ForEach(IconCatalog.all.filter { $0.kind == .person && !taken.contains($0.name) }) { e in
                    Button { dismiss(); Task { await store.setIcon(e.name) } } label: {
                        MemberIcon(name: e.name, kind: e.kind, size: 54).padding(4).overlay { if e.name == current { Circle().strokeBorder(Color(theme.accent), lineWidth: 3) } }
                    }
                    .buttonStyle(.plain).accessibilityLabel(e.description).accessibilityAddTraits(e.name == current ? .isSelected : [])
                }
            }.padding(20)
        }
        .background(Color(theme.page)).navigationTitle("Your Icon").navigationBarTitleDisplayMode(.inline)
    }
}
