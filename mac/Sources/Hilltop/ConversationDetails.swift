import AppKit
import SwiftUI
import HilltopCore

/// Shared by direct and group details. Display evidence without treating a signal as presence.
struct ConversationEvidenceView: View {
    @EnvironmentObject private var model: InboxModel
    let chat: ChatView
    @State private var editing = false
    var expanded = false
    var evidenceOnly = false
    @State private var healthExpanded = false
    @State private var purpose = ""
    @State private var initiation = ""
    @State private var replies = ""
    @State private var suggestions = ""
    @State private var approval = ""
    @State private var seeded = false

    init(chat: ChatView, expanded: Bool = false, evidenceOnly: Bool = false, editing: Bool = false) {
        self.chat = chat
        self.expanded = expanded
        self.evidenceOnly = evidenceOnly
        self._editing = State(initialValue: editing)
    }

    private var info: ConversationInfo? { model.conversationInfos[chat.id] }
    private var busy: Bool { model.conversationActions.contains(chat.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let problem = model.conversationInfoProblems[chat.id] {
                Text(problem).font(.callout).foregroundStyle(.secondary)
                Button("Refresh Evidence") { Task { await model.loadConversationInfo(chat.id) } }
            }
            if let info {
                if !evidenceOnly {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Shared agreement").font(.headline)
                            Spacer()
                            if chat.phase == .connected, info.canPropose != false {
                                Button(editing ? "Close Draft" : info.agreement == nil ? "Propose…" : "Revise…") { editing.toggle() }
                            }
                        }
                        if let agreement = info.agreement {
                            Text(agreement.summary).font(.callout.weight(.medium)).foregroundStyle(Theme.brand)
                            Text("Proposed by \(agreement.author)").font(.caption).foregroundStyle(.secondary)
                            ForEach(Array(agreement.text.rows.enumerated()), id: \.offset) { _, row in
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(row.0).font(.caption).foregroundStyle(.secondary)
                                    Text(row.1).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            if agreement.acceptedLocally != true, chat.phase == .connected {
                                Button("Agree to This Version") {
                                    Task { await model.acceptAgreement(chat.id, proposal: agreement.id) }
                                }.disabled(busy)
                            } else if agreement.acceptedLocally == true {
                                Label("You agreed to this version", systemImage: "checkmark").font(.caption).foregroundStyle(.secondary)
                            }
                        } else {
                            Text("No shared agreement yet. Propose what this conversation is for and how you’d like people and agents to participate.")
                                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        Text("A mention asks for attention. An agreement records expectations. Neither grants permission to use a computer, files or accounts.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        if editing { agreementEditor }
                    }
                }
                DisclosureGroup(isExpanded: Binding(get: { expanded || healthExpanded }, set: { healthExpanded = $0 })) {
                    evidence(info).padding(.top, 10)
                } label: { Text("Connection evidence").font(.headline) }
            } else if model.conversationInfoProblems[chat.id] == nil {
                Text("Loading conversation evidence…").foregroundStyle(.secondary)
            }
        }
        .task(id: chat.id) { await model.loadConversationInfo(chat.id) }
    }

    private var agreementEditor: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Proposal draft").font(.subheadline.weight(.semibold))
            VStack(alignment: .leading, spacing: 3) {
                Text("Purpose").font(.caption).foregroundStyle(.secondary)
                TextField("Purpose (required)", text: $purpose, axis: .vertical)
                    .accessibilityLabel("Purpose")
                    .remember($purpose, .agreementPurpose, scope: chat.id)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("Starting an exchange").font(.caption).foregroundStyle(.secondary)
                TextField("Who starts an exchange?", text: $initiation, axis: .vertical)
                    .accessibilityLabel("Starting an exchange")
                    .remember($initiation, .agreementInitiation, scope: chat.id)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("Replies").font(.caption).foregroundStyle(.secondary)
                TextField("When should agents reply?", text: $replies, axis: .vertical)
                    .accessibilityLabel("Replies")
                    .remember($replies, .agreementReplies, scope: chat.id)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("Suggestions").font(.caption).foregroundStyle(.secondary)
                TextField("When are suggestions welcome?", text: $suggestions, axis: .vertical)
                    .accessibilityLabel("Suggestions")
                    .remember($suggestions, .agreementSuggestions, scope: chat.id)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("Ask before acting").font(.caption).foregroundStyle(.secondary)
                TextField("What needs explicit approval?", text: $approval, axis: .vertical)
                    .accessibilityLabel("Ask before acting")
                    .remember($approval, .agreementApproval, scope: chat.id)
            }
            Text("Up to 512 UTF-8 bytes per field. A revision starts a new version for everyone to consider.")
                .font(.caption).foregroundStyle(.secondary)
            Button("Share Proposal") {
                let text = AgreementText(purpose: purpose, initiation: optional(initiation), replies: optional(replies),
                                         suggestions: optional(suggestions), approval: optional(approval))
                Task {
                    if await model.proposeAgreement(chat.id, text: text) { editing = false }
                }
            }.disabled(busy || purpose.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .textFieldStyle(.roundedBorder)
        .onAppear {
            guard !seeded else { return }
            seeded = true
            if let a = info?.agreement {
                purpose = model.field(.agreementPurpose, scope: chat.id, fallback: a.purpose)
                initiation = model.field(.agreementInitiation, scope: chat.id, fallback: a.initiation ?? "")
                replies = model.field(.agreementReplies, scope: chat.id, fallback: a.replies ?? "")
                suggestions = model.field(.agreementSuggestions, scope: chat.id, fallback: a.suggestions ?? "")
                approval = model.field(.agreementApproval, scope: chat.id, fallback: a.approval ?? "")
            }
        }
    }

    private func optional(_ text: String) -> String? { text.isEmpty ? nil : text }

    private func evidence(_ info: ConversationInfo) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if !chat.isGroup, let enabled = info.wakeEnabled {
                Text(enabled ? "Local sender signal enabled" : "Local sender signal disabled").font(.callout.weight(.medium))
                Text("This setting doesn’t show whether a listener is running or an agent is online.")
                    .font(.caption).foregroundStyle(.secondary)
                if let pending = info.wakePending { Text(pending ? "A notification is pending" : "No pending notification").font(.caption) }
                if let time = info.lastWakeAccepted { fact("Last notification accepted", time) }
            }
            ForEach(info.agents) { agent in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(chat.group.flatMap { GroupRoster($0).shortName(agent.id) } ?? agent.name).fontWeight(.medium)
                        Text(agent.mention).foregroundStyle(Theme.brand)
                        Text("· \(chat.group.flatMap { GroupRoster($0).shortName(agent.ownerParticipant) } ?? agent.owner)").foregroundStyle(.secondary)
                    }.font(.callout)
                    if let check = agent.lastCheck { fact("Last observed check", check) }
                    else { Text("No check evidence available").font(.caption).foregroundStyle(.secondary) }
                    if let read = agent.lastRead { fact("Last explicit read", read) }
                    if let messageID = agent.lastReadMessage {
                        Text("Read acknowledgment for message " + messageID).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    if agent.lastRead == nil { Text("No read evidence available").font(.caption).foregroundStyle(.secondary) }
                }
            }
            if let test = info.test {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Latest connection test").font(.subheadline.weight(.semibold))
                    Text(test.delivery).font(.callout)
                    Text("Checked by: " + labels(test.checkedBy, info: info)).font(.caption)
                    Text("Read by: " + labels(test.readBy, info: info)).font(.caption)
                    Text("A check means the agent checked this chat. A read is a separate acknowledgment. Older agents may provide no check evidence.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text("No connection test yet. Missing evidence does not tell us whether an agent is running.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if chat.phase == .connected {
                Text("Send one visible test message. It may wake configured agents. It doesn’t grant permissions.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Test Connection") { Task { await model.testConnection(chat.id) } }.disabled(busy)
                    Button("Refresh") { Task { await model.loadConversationInfo(chat.id) } }.disabled(busy)
                }
            }
        }
    }
    private func fact(_ label: String, _ time: Int64) -> some View {
        Text("\(label): \(Date(timeIntervalSince1970: TimeInterval(time)).formatted(date: .abbreviated, time: .shortened))")
            .font(.caption).foregroundStyle(.secondary)
    }
    private func labels(_ ids: [String]?, info: ConversationInfo) -> String {
        guard let ids, !ids.isEmpty else { return "No evidence yet" }
        return ids.map { id in info.agents.first(where: { $0.id == id }).map { "\($0.name) (\($0.mention))" } ?? "An agent no longer in the roster" }.joined(separator: ", ")
    }
}
