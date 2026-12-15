import SwiftUI
import HilltopCore

/// Starting a fixed project group with people this Mac is already connected with.
struct NewGroupSheet: View {
    @EnvironmentObject private var model: InboxModel
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var chosen: [String] = []
    @State private var working = false
    @State private var error: String?
    @State private var extraAgentsExpanded = false

    init(title: String = "", chosen: [String] = []) {
        _title = State(initialValue: title)
        _chosen = State(initialValue: chosen)
    }

    private var contacts: [ChatView] { model.groupContacts }
    private var organizerAgent: String? {
        GroupRules.organizerAgent(contacts: chosen, eligible: contacts)
    }
    /// Omit the extension for ordinary 3–5 owner, single-agent rooms.
    private var agentRosters: [[String]]? {
        guard let anchor = organizerAgent else { return nil }
        let lists = [[anchor] + extras("organizer")] + chosen.compactMap { id in
            contacts.first(where: { $0.id == id }).map { [$0.peer.agent] + extras(id) }
        }
        return chosen.count == 1 || lists.contains(where: { $0.count > 1 }) ? lists : nil
    }
    private func extras(_ id: String) -> [String] {
        model.rosterDraft(for: id).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
    private var hasExtraDrafts: Bool {
        !extras("organizer").isEmpty || chosen.contains { !extras($0).isEmpty }
    }
    private var refusal: String? {
        GroupRules.refusal(title: title, contacts: chosen, eligible: contacts, agentRosters: agentRosters)
    }

    var body: some View {
        PairingForm(height: 496) {
            SheetHeader(title: "Start a project group",
                        subtitle: "Choose one to four people from chats where you use the same agent.")
            VStack(alignment: .leading, spacing: 6) {
                Text("Project name").font(.headline)
                TextField("For example, Photo book", text: $title)
                    .textFieldStyle(.roundedBorder)
                    .remember($title, .groupTitle)
                    .accessibilityLabel("Project name")
                    .disabled(working)
            }
            if title.trimmingCharacters(in: .whitespacesAndNewlines).utf8.count > 64, let refusal {
                Text(refusal).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            if contacts.isEmpty {
                Text("Connect with someone first. If someone is missing, make sure you both have the latest Hilltop and check for new messages.")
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
                                Participant(name: chat.peer.owner, role: "with \(chat.peer.agent)", speaker: .them, avatarSize: 28)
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
                if let organizerAgent {
                    DisclosureGroup("Add extra agents (optional)", isExpanded: $extraAgentsExpanded) {
                        VStack(alignment: .leading, spacing: 12) {
                            rosterFields("Your agents", anchor: organizerAgent, id: "organizer", enabled: allSupportRosters)
                            ForEach(chosen, id: \.self) { id in
                                if let contact = contacts.first(where: { $0.id == id }) {
                                    rosterFields("\(contact.peer.owner)’s agents", anchor: contact.peer.agent, id: id,
                                                 enabled: allSupportRosters)
                                }
                            }
                            Text("Each person reviews the full list before joining. Agents share their owner’s access. Adding a name here won’t start an agent.")
                                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            if !allSupportRosters {
                                Text("Extra agents and two-person groups need updated Hilltop on every computer. Refresh the direct chats after updating. Single-agent groups with three to five people still work.")
                                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(.top, 8)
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
            } else if !chosen.isEmpty, let refusal, refusal != GroupRules.mixedAgents {
                Text(refusal).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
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
                .buttonStyle(.borderedProminent)
                .tint(Theme.brand)
                .disabled(working || refusal != nil)
                .help(refusal ?? "Invite everyone you chose")
        }
        .onAppear {
            if chosen.isEmpty { chosen = model.chosenGroupContacts }
            let known = Set(contacts.map(\.id))
            if chosen.contains(where: { !known.contains($0) }) {
                chosen.removeAll { !known.contains($0) }
                error = "A saved contact is no longer eligible. Check who to invite."
            }
            if hasExtraDrafts { extraAgentsExpanded = true }
        }
        .onChange(of: chosen) { _, ids in model.setGroupContacts(ids) }
        .onChange(of: contacts.map(\.id)) { _, ids in
            if chosen.contains(where: { !ids.contains($0) }) {
                chosen = []
                error = "A chat is no longer available. Choose who to invite again."
            }
        }
    }

    private var allSupportRosters: Bool {
        !chosen.isEmpty && chosen.allSatisfy { id in contacts.first(where: { $0.id == id })?.supportsAgentRosters == true }
    }

    private func rosterFields(_ title: String, anchor: String, id: String, enabled: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold))
            Text("\(anchor) · original agent").font(.caption).foregroundStyle(.secondary)
            ForEach(0..<2, id: \.self) { index in
                TextField("Optional agent \(index + 2)", text: Binding(
                    get: { model.rosterDraft(for: id)[index] },
                    set: { value in
                        var names = model.rosterDraft(for: id)
                        names[index] = value
                        model.setRosterDraft(names, for: id)
                    }))
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("\(title), optional agent \(index + 2)")
                    .disabled(working || (!enabled && extras(id).isEmpty))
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
            try await model.createGroup(title: title, contacts: chosen, agentRosters: agentRosters)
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

/// Everyone in a group, in roster order, compactly grouping each person's agents underneath them
/// while keeping every agent explicit for consent.
struct GroupRosterList: View {
    let group: GroupInfo
    var showJoined = true

    var body: some View {
        let roster = GroupRoster(group)
        VStack(alignment: .leading, spacing: 10) {
            ForEach(group.people) { owner in
                let ownerAgents = group.members(of: owner).filter { $0.role == .agent }
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Participant(
                            name: roster.shortName(owner.participant) ?? owner.owner,
                            role: roster.role(owner),
                            speaker: owner.local ? .me : .them,
                            avatarName: owner.owner.isEmpty ? nil : owner.owner,
                            avatarSize: 28
                        )
                        Spacer(minLength: 8)
                        if showJoined {
                            Label(owner.joined ? "Joined" : "Not yet", systemImage: owner.joined ? "checkmark.circle.fill" : "clock")
                                .font(.caption).foregroundStyle(owner.joined ? Theme.brand : .secondary)
                        }
                    }
                    if !ownerAgents.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(ownerAgents) { agent in
                                HStack(spacing: 7) {
                                    Avatar(name: agent.name, speaker: owner.local ? .myAgent : .theirAgent, size: 20)
                                    Text(roster.shortName(agent.participant) ?? agent.name)
                                        .font(.callout.weight(.medium))
                                    Text("· \(owner.local ? "Your agent" : "\(roster.shortName(owner.participant) ?? owner.owner)’s agent")")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .accessibilityElement(children: .combine)
                            }
                        }
                        .padding(.leading, 36)
                    }
                }
                .accessibilityElement(children: .contain)
            }
        }
    }
}

/// Fills the conversation while a group is offered or forming: who's in it, what joining means,
/// and a pinned decision footer so actions stay visible on small windows.
struct GroupSetupView: View {
    @EnvironmentObject private var model: InboxModel
    let chat: ChatView
    let group: GroupInfo
    @State private var working = false
    @State private var confirmingEnd = false

    private var roster: GroupRoster { GroupRoster(group) }
    private var organizer: String { roster.shortName(group.organizer) ?? "The organizer" }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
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
                        Text("\(group.people.count) people · \(group.agents.count) agents").font(.headline)
                        GroupRosterList(group: group)
                    }
                    GroupDisclosureList(expandedByDefault: false)
                    Text(consequence)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: 560, alignment: .leading)
                .padding(.horizontal, 28)
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity)
            }
            Divider()
            HStack(spacing: 12) {
                if chat.phase == .invited {
                    Button("Decline…", role: .destructive) { confirmingEnd = true }
                    Spacer()
                    if working { ProgressView().controlSize(.small) }
                    Button("Join Group") { Task { await join() } }
                        .buttonStyle(InvitationAction())
                } else {
                    Button("End Group…", role: .destructive) { confirmingEnd = true }
                    Spacer()
                    if working { ProgressView().controlSize(.small) }
                    Button("Check Now") { Task { await model.syncAll(userInitiated: true) } }
                        .disabled(model.syncing)
                }
            }
            .disabled(working)
            .padding(.horizontal, 24)
            .padding(.vertical, 14)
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
            return "\(organizer) invited you to a new group. Check who’s joining, including the agents listed under your name. Your private messages stay separate."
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

/// The group version of the Connection sheet: everyone in it, observed evidence, setup, and the way out.
struct GroupDetailsSheet: View {
    @EnvironmentObject private var model: InboxModel
    @Environment(\.dismiss) private var dismiss
    let chat: ChatView
    let group: GroupInfo
    @State private var confirming = false

    var body: some View {
        PairingForm(height: 510) {
            SheetHeader(title: Presentation.title(chat), subtitle: Presentation.groupPhaseLabel(chat))
            VStack(alignment: .leading, spacing: 10) {
                Text("\(group.people.count) people · \(group.agents.count) agents").font(.headline)
                GroupRosterList(group: group, showJoined: chat.phase == .invited || chat.phase == .forming)
            }
            if chat.phase == .connected || chat.phase == .disconnected {
                ConversationEvidenceView(chat: chat, expanded: chat.phase == .connected)
            }
            if chat.phase == .connected {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Local agent setup").font(.headline)
                    AgentSetupAction(chat: chat)
                }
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
