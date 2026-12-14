import SwiftUI
import HilltopCore

/// Starting a fixed project group with two to four people this Mac is already connected with.
struct NewGroupSheet: View {
    @EnvironmentObject private var model: InboxModel
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var chosen: [String] = []
    @State private var working = false
    @State private var error: String?

    init(title: String = "", chosen: [String] = []) {
        _title = State(initialValue: title)
        _chosen = State(initialValue: chosen)
    }

    private var contacts: [ChatView] { model.groupContacts }
    private var organizerAgent: String? {
        GroupRules.organizerAgent(contacts: chosen, eligible: contacts)
    }
    private var refusal: String? {
        GroupRules.refusal(title: title, contacts: chosen, eligible: contacts)
    }

    var body: some View {
        PairingForm {
            SheetHeader(title: "Start a project group",
                        subtitle: "Invite \(GroupRules.minimumOthers) to \(GroupRules.maximumOthers) people and their agents. Pick private chats where you use the same agent.")
            TextField("Project name", text: $title)
                .textFieldStyle(.roundedBorder)
                .font(.title3)
                .disabled(working)
            if title.trimmingCharacters(in: .whitespacesAndNewlines).utf8.count > 64, let refusal {
                Text(refusal).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            if contacts.count < GroupRules.minimumOthers {
                Text("Connect with at least \(GroupRules.minimumOthers) people first. If someone is missing, make sure you both have the latest Hilltop and check for new messages.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Who’s invited").font(.headline)
                        Spacer()
                        Text("\(chosen.count) of up to \(GroupRules.maximumOthers)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(contacts) { chat in
                        Toggle(isOn: binding(chat.id)) {
                            HStack {
                                Participant(name: chat.peer.owner, role: "with \(chat.peer.agent)", speaker: .them)
                                Spacer()
                                Text("Your agent · \(chat.local.agent)")
                                    .font(.callout)
                                    .foregroundStyle(Theme.brand)
                            }
                        }
                        .toggleStyle(.checkbox)
                        .disabled(working || (!chosen.contains(chat.id) && chosen.count >= GroupRules.maximumOthers))
                    }
                }
            }
            GroupDisclosureList(expandedByDefault: false)
            Text("Everyone sees the project name, organizer and guest list. If anyone declines or disconnects, the group ends for everyone.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let error {
                Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
        } actions: {
            if working {
                ProgressView().controlSize(.small)
            } else if let organizerAgent {
                Text("Your agent · \(organizerAgent)")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(Theme.brand)
                    .lineLimit(2)
                    .help(organizerAgent)
            } else if !chosen.isEmpty {
                Text(GroupRules.mixedAgents)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).disabled(working)
            Button("Send Invitations") { Task { await create() } }
                .keyboardShortcut(.defaultAction)
                .disabled(working || refusal != nil)
                .help(refusal ?? "Invite everyone you chose")
        }
        .onChange(of: contacts.map(\.id)) { _, ids in
            if chosen.contains(where: { !ids.contains($0) }) {
                chosen = []
                error = "A chat is no longer available. Choose who to invite again."
            }
        }
    }

    private func binding(_ id: String) -> Binding<Bool> {
        Binding(get: { chosen.contains(id) }, set: { on in
            error = nil
            if on { if !chosen.contains(id) { chosen.append(id) } } else { chosen.removeAll { $0 == id } }
        })
    }

    private func create() async {
        guard !working else { return }
        working = true
        error = nil
        defer { working = false }
        do {
            try await model.createGroup(title: title, contacts: chosen)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// What a group shares and what ending it does. Shown when starting, joining and in details.
struct GroupDisclosureList: View {
    var expandedByDefault = false
    @State private var expanded: Bool?

    var body: some View {
        DisclosureGroup(isExpanded: Binding(get: { expanded ?? expandedByDefault }, set: { expanded = $0 })) {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(GroupDisclosure.items, id: \.title) { item in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.title).fontWeight(.medium)
                        Text(item.body)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 8)
        } label: {
            Label("Starts empty · Private chats stay private", systemImage: "lock.fill")
                .foregroundStyle(Theme.brand)
        }
    }
}

/// Everyone in a group, in roster order, with their own label and, while the group forms,
/// whether they've joined. Only what the helper reports.
struct GroupRosterList: View {
    let group: GroupInfo
    var showJoined = true

    var body: some View {
        let roster = GroupRoster(group)
        VStack(alignment: .leading, spacing: 10) {
            ForEach(group.participants) { p in
                HStack(spacing: 8) {
                    Avatar(name: p.role == .user ? p.owner : p.name, speaker: roster.speaker(p.participant) ?? .them, size: 30)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(roster.shortName(p.participant) ?? p.name).font(.body.weight(.medium))
                        Text(roster.role(p)).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    if showJoined {
                        if p.joined {
                            Label("Joined", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(Theme.brand)
                        } else {
                            Label("Not yet", systemImage: "clock")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .font(.callout)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// Fills the conversation while a group is offered or forming: who's in it, what joining means,
/// and the choice. Invited groups have no composer.
struct GroupSetupView: View {
    @EnvironmentObject private var model: InboxModel
    let chat: ChatView
    let group: GroupInfo
    @State private var working = false
    @State private var confirmingEnd = false

    private var roster: GroupRoster { GroupRoster(group) }
    private var organizer: String { roster.shortName(group.organizer) ?? "The organizer" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    Label(Presentation.groupPhaseLabel(chat), systemImage: chat.phase == .invited ? "envelope.open" : "hourglass")
                        .font(.headline)
                        .foregroundStyle(Theme.brand)
                    Text(group.title.isEmpty ? "Project group" : group.title)
                        .font(.title.weight(.semibold))
                    Text(intro)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text("Who’s in it").font(.headline)
                    GroupRosterList(group: group)
                }
                GroupDisclosureList(expandedByDefault: chat.phase == .invited)
                Text(consequence)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    if chat.phase == .invited {
                        Button("Join Group") { Task { await join() } }
                            .buttonStyle(.borderedProminent)
                            .tint(Theme.brand)
                        Button("Decline…") { confirmingEnd = true }
                    } else {
                        Button("Check Now") { Task { await model.syncAll(userInitiated: true) } }
                            .disabled(model.syncing)
                        Spacer()
                        Button("End Group…", role: .destructive) { confirmingEnd = true }
                    }
                    if working { ProgressView().controlSize(.small) }
                }
                .controlSize(.large)
                .disabled(working)
            }
            .frame(maxWidth: 560, alignment: .leading)
            .padding(32)
            .frame(maxWidth: .infinity)
        }
        .confirmationDialog(chat.phase == .invited ? "Decline \(Presentation.title(chat))?" : "End \(Presentation.title(chat))?",
                            isPresented: $confirmingEnd) {
            Button(chat.phase == .invited ? "Decline" : "End Group", role: .destructive) {
                Task { await model.declineGroup(chat.id) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(GroupDisclosure.endConsequence)
        }
    }

    private var intro: String {
        if chat.phase == .invited {
            return "\(organizer) invited you and \(chat.local.agent.isEmpty ? "your agent" : chat.local.agent) to a new group conversation. Nothing is shared until you join, and the group starts empty."
        }
        if group.isOrganizer {
            return "You sent the invitations. The group opens when everyone has joined. Keep Hilltop open for now: your Mac may need to sync to finish setting it up."
        }
        return "You joined. The group opens when everyone has joined. You can leave this and come back anytime."
    }

    private var consequence: String {
        chat.phase == .invited
            ? "If you decline, the group ends for everyone. Your private chat with \(organizer) stays as it is."
            : "If anyone declines or disconnects, the group ends for everyone. Private chats stay connected."
    }

    private func join() async {
        working = true
        defer { working = false }
        await model.joinGroup(chat.id)
    }
}

/// The group version of the Connection sheet: everyone in it, what it shares, and the way out.
struct GroupDetailsSheet: View {
    @EnvironmentObject private var model: InboxModel
    @Environment(\.dismiss) private var dismiss
    let chat: ChatView
    let group: GroupInfo
    @State private var confirming = false

    var body: some View {
        PairingForm {
            SheetHeader(title: Presentation.title(chat), subtitle: Presentation.groupPhaseLabel(chat))
            VStack(alignment: .leading, spacing: 10) {
                Text("Who’s here").font(.headline)
                GroupRosterList(group: group, showJoined: chat.phase == .invited || chat.phase == .forming)
            }
            GroupDisclosureList()
            Text("This group is separate from your private chats. Nobody can be added. A different set of people means a new group.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } actions: {
            if chat.phase != .disconnected {
                Button(chat.phase == .invited ? "Decline…" : "End Group…", role: .destructive) { confirming = true }
            }
            Spacer()
            Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
        }
        .confirmationDialog(chat.phase == .invited ? "Decline \(Presentation.title(chat))?" : "End \(Presentation.title(chat))?",
                            isPresented: $confirming) {
            Button(chat.phase == .invited ? "Decline" : "End Group", role: .destructive) {
                Task {
                    await model.declineGroup(chat.id)
                    dismiss()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(GroupDisclosure.endConsequence)
        }
    }
}

/// A sidebar badge for groups: three small heads instead of two agents.
struct GroupBadge: View {
    var body: some View {
        ZStack {
            Circle().fill(Theme.brand.opacity(0.16))
            Image(systemName: "person.3.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.brand)
        }
        .frame(width: 34, height: 34)
        .accessibilityHidden(true)
    }
}
