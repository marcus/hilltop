import AppKit
import SwiftUI
import UniformTypeIdentifiers
import HilltopCore

/// Asks where to keep a helper-written invitation, then moves it there privately. The scratch
/// copy is always removed, saved or not.
@MainActor
enum InvitationSaver {
    @discardableResult
    static func save(_ file: URL) -> Bool {
        defer { PrivateScratch.remove(file.deletingLastPathComponent()) }
        let panel = NSSavePanel()
        panel.title = "Save Private Invitation"
        panel.message = "Keep this file private. Send it only to the person you're inviting."
        panel.nameFieldStringValue = PrivateFile.suggestedInvitationName
        panel.allowedContentTypes = [PrivateFile.invitationType]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        do {
            try PrivateFileExport.move(file, to: url)
            return true
        } catch {
            return false
        }
    }
}

/// Let the content grow without pushing actions outside the sheet.
struct PairingForm<Content: View, Actions: View>: View {
    var height: CGFloat = 484
    @ViewBuilder var content: Content
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) { content }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(24)
            }
            Divider()
            HStack { actions }
                .padding(.vertical, 14)
                .padding(.horizontal, 24)
        }
        .frame(width: 520, height: height)
    }
}

struct DisclosureList: View {
    var body: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Disclosure.items, id: \.title) { item in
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
            Label("End-to-end encrypted", systemImage: "lock.fill")
                .foregroundStyle(Theme.brand)
        }
    }
}

struct SheetHeader: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.title2.weight(.semibold))
            Text(subtitle)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A fresh sheet follows the profile default until the person edits the field.
private struct IntroductionAgentField: View {
    @EnvironmentObject private var model: InboxModel
    @Binding var name: String?

    var body: some View {
        let names = model.localAgentNames
        let value = Binding(get: { name ?? model.profile.agent }, set: { name = $0 })
        VStack(alignment: .leading, spacing: 6) {
            Text("Your agent for this chat").font(.headline)
            HStack {
                Avatar(name: value.wrappedValue, speaker: .myAgent, size: 28)
                TextField("For example, Wren", text: value)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Your agent for this chat")
                if names.count > 1 {
                    Menu("Choose…") {
                        ForEach(names, id: \.self) { option in
                            Button(option == model.profile.agent ? "\(option) (default)" : option) { name = option }
                        }
                    }
                    .fixedSize()
                    .accessibilityLabel("Choose an agent you’ve used before")
                }
            }
            Text(model.startup == .ready
                 ? "Type a different name to use another agent. Your default stays the same."
                 : "This will be your default agent. Naming it doesn’t start it or give it access to your Mac.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct InviteSheet: View {
    @EnvironmentObject private var model: InboxModel
    @Environment(\.dismiss) private var dismiss
    @State private var advanced = false
    @State private var useLocal = false
    @State private var relay = "http://127.0.0.1:8787"
    @State private var agent: String?
    @State private var working = false
    @State private var reminder = ""
    @State private var error: String?

    init() {}

    /// The mailbox this invitation will use, or nil when only a local test is possible.
    private var mailbox: MailboxStatus? { model.mailbox?.configured == true ? model.mailbox : nil }
    private var usesLocal: Bool { useLocal || mailbox == nil }
    private var offersLink: Bool { !usesLocal && mailbox?.supportsLinks == true }

    var body: some View {
        PairingForm {
            SheetHeader(title: "Invite someone",
                        subtitle: "Choose your agent for this chat. Both sides have 14 days to compare three words and confirm.")
            IntroductionAgentField(name: $agent).disabled(working)
            VStack(alignment: .leading, spacing: 6) {
                Text("Private note (optional)").font(.headline)
                TextField("For example, Sam or Garden guest", text: $reminder)
                    .textFieldStyle(.roundedBorder)
                    .remember($reminder, .invitationFor)
                    .disabled(working)
                    .accessibilityLabel("Private note, optional")
                Text("Stays on this Mac. You’ll see who accepted before you confirm.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            DisclosureList()
            if model.mailbox == nil {
                ProgressView().controlSize(.small)
            } else if let mailbox, !useLocal {
                Label("Uses your private mailbox at \(mailbox.host)", systemImage: "tray.full")
                    .fixedSize(horizontal: false, vertical: true)
            } else if model.mailboxSupported, !useLocal {
                VStack(alignment: .leading, spacing: 8) {
                    Text("This Mac can't start conversations yet. If the person who runs your mailbox gave you a mailbox file, add it here. People you invite don't need one.")
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Add Mailbox File…") { Task { await addMailboxFile() } }
                        .disabled(working)
                }
            }
            advancedOptions
            if let error {
                Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
        } actions: {
            if working { ProgressView().controlSize(.small) }
            Spacer()
            Button("Cancel") { dismiss() }
                .keyboardShortcut(.cancelAction).disabled(working)
            Button(offersLink ? "Create & Copy Link" : "Create & Save File…") { Task { await create() } }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent).tint(Theme.brand)
                .disabled(working || !canCreate)
        }
        .interactiveDismissDisabled(working)
        .task {
            if agent == nil { agent = model.field(.inviteAgent, fallback: model.profile.agent) }
            await model.loadMailbox()
        }
        .onChange(of: agent) { _, name in if let name { model.setField(name, .inviteAgent) } }
    }

    private var canCreate: Bool {
        guard !(agent ?? model.profile.agent).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        if usesLocal { return (useLocal || !model.mailboxSupported) && !relay.trimmingCharacters(in: .whitespaces).isEmpty }
        return mailbox != nil
    }

    @ViewBuilder private var advancedOptions: some View {
        DisclosureGroup(isExpanded: Binding(get: { advanced || !model.mailboxSupported }, set: { advanced = $0 })) {
            VStack(alignment: .leading, spacing: 10) {
                if model.mailboxSupported {
                    Toggle("Use a local test mailbox instead", isOn: $useLocal)
                }
                if useLocal || !model.mailboxSupported {
                    TextField("http://127.0.0.1:8787", text: $relay)
                        .remember($relay, .testRelay)
                        .textFieldStyle(.roundedBorder)
                    Text("For trying Hilltop on one Mac. Run “hilltop relay serve” first. Only addresses on this Mac work.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if mailbox != nil {
                    Button("Replace Mailbox File…") { Task { await addMailboxFile() } }
                        .disabled(working)
                }
            }
            .padding(.top, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Text("Advanced").foregroundStyle(.secondary)
        }
    }

    private func addMailboxFile() async {
        let panel = NSOpenPanel()
        panel.title = "Add Mailbox File"
        panel.message = "Choose the private mailbox file you were given."
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        working = true
        error = nil
        defer { working = false }
        do {
            try await model.importMailboxFile(url)
            useLocal = false
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func create() async {
        guard !working else { return }
        working = true
        error = nil
        defer { working = false }
        do {
            let result = try await model.createInvitation(relay: usesLocal ? relay : nil, agent: agent, invitationFor: reminder)
            if result.chat.canCopyLink == true {
                PrivateScratch.remove(result.file.deletingLastPathComponent())
                try InvitationClipboard.copy(try await model.invitationLink(result.chat.id))
                model.lastCopiedLinkChatID = result.chat.id
            } else {
                _ = InvitationSaver.save(result.file)
            }
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Opening an invitation: from a pasted private link, Finder, the Open panel, or the menu.
/// Shows who it's from using only this Mac, lets a first-time person name themselves and their
/// agent, and sends nothing until they choose Accept.
struct AcceptSheet: View {
    @EnvironmentObject private var model: InboxModel
    @Environment(\.dismiss) private var dismiss
    @StateObject private var review: InvitationReview
    @State private var owner = ""
    @State private var agent: String?
    @State private var accepting = false
    @State private var error: String?

    init() { _review = StateObject(wrappedValue: InvitationReview()) }

    /// For proofs: start on an already-previewed invitation.
    init(showing preview: InvitationPreview, agent: String? = nil) {
        _review = StateObject(wrappedValue: InvitationReview(preview: preview))
        _agent = State(initialValue: agent)
    }

    private var preview: InvitationPreview? { review.preview }
    private var working: Bool { accepting || review.loading }

    private var needsProfile: Bool { model.startup != .ready }
    private var existingAgent: String? { preview.flatMap { model.existingAgent(for: $0) } }
    private var myAgent: String { existingAgent ?? agent ?? model.profile.agent }
    private var canConnect: Bool {
        !myAgent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (!needsProfile || !owner.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    var body: some View {
        PairingForm {
            if let preview {
                SheetHeader(title: "\(preview.inviter.owner) invited you",
                            subtitle: "Your agents will share a private chat. You and \(preview.inviter.owner) can both read and reply.")
                Participant(name: preview.inviter.agent, role: "\(preview.inviter.owner)’s agent", speaker: .theirAgent)
                if needsProfile {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Your name").font(.headline)
                        TextField("For example, Robin", text: $owner)
                            .textFieldStyle(.roundedBorder)
                            .remember($owner, .acceptOwner)
                            .accessibilityLabel("Your name")
                            .disabled(working)
                    }
                }
                if let existingAgent {
                    Participant(name: existingAgent, role: "Your agent", speaker: .myAgent)
                    Text("You’ve already chosen an agent for this chat. To use a different agent, start a new invitation.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    IntroductionAgentField(name: $agent).disabled(working)
                }
                DisclosureList()
                Text(footnote(preview))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(spacing: 14) {
                    ValleyArt()
                        .aspectRatio(2.48, contentMode: .fit)
                        .frame(maxWidth: 440)
                    Text("Join a conversation").font(.title.weight(.semibold))
                    Text("Paste the private link your friend sent you. Nothing is sent until you accept.")
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 400)
                    Button { paste() } label: {
                        Label("Paste Invitation Link", systemImage: "link")
                    }
                    .buttonStyle(InvitationAction())
                    .disabled(accepting)
                    Button("Open an older invitation file…") { choose() }
                        .buttonStyle(.plain)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.top, 2)
                        .disabled(accepting)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 8)
            }
            if let error = error ?? review.error {
                Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
        } actions: {
            if working { ProgressView().controlSize(.small) }
            if preview != nil {
                Menu("Different Link…") {
                    Button("Paste Invitation Link") { paste() }
                    Button("Open an Older Invitation File…") { choose() }
                }
                .fixedSize()
                .disabled(accepting)
            }
            Spacer()
            Button(preview == nil ? "Cancel" : "Not Now") { close() }.keyboardShortcut(.cancelAction).disabled(accepting)
            if preview != nil {
                Button(existingAgent == nil ? "Accept & Compare Words" : "Resume Invitation") { Task { await accept() } }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.brand)
                    .disabled(working || review.invitation == nil || !canConnect)
            }
        }
        .interactiveDismissDisabled(accepting)
        .task {
            if agent == nil { agent = model.field(.acceptAgent, fallback: model.profile.agent) }
            await takeOpened()
        }
        .onChange(of: agent) { _, name in if let name { model.setField(name, .acceptAgent) } }
        .onChange(of: model.openedInvitation?.id) { _, _ in Task { await takeOpened() } }
        .onDisappear { review.clear() }
    }

    private func footnote(_ preview: InvitationPreview) -> String {
        var text = "Nothing is sent until you accept. Anyone can pick a name, so compare three words afterward."
        text += " Expires \(preview.expiryDate.formatted(date: .abbreviated, time: .shortened))."
        if let host = preview.relayHost { text += " Mailbox: \(host)." }
        return text
    }

    /// An invitation opened from Finder while this sheet is up replaces the one shown.
    private func takeOpened() async {
        guard !accepting, let data = model.takeOpenedInvitation() else { return }
        await load(data)
    }

    private func paste() {
        guard !accepting else { return }
        error = nil
        guard let data = InvitationClipboard.paste() else {
            review.refuse("Copy your friend’s invitation link first, then choose Paste Invitation Link.")
            return
        }
        review.clear()
        Task { await load(data) }
    }

    private func choose() {
        guard !accepting else { return }
        let panel = NSOpenPanel()
        panel.title = "Open Invitation"
        panel.allowedContentTypes = [PrivateFile.invitationType, .json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        error = nil
        do {
            let data = try PrivateFile.read(url, kind: .invitation)
            review.clear()
            Task { await load(data) }
        } catch {
            review.refuse(error.localizedDescription)
        }
    }

    private func load(_ data: Data) async {
        error = nil
        await review.load(data, using: model.helper)
    }

    private func accept() async {
        guard !working, let invitation = review.invitation else { return }
        accepting = true
        error = nil
        do {
            _ = try await model.accept(invitation: invitation, owner: owner, agent: myAgent)
            close()
        } catch {
            self.error = error.localizedDescription
            accepting = false
            await takeOpened()
        }
    }

    private func close() {
        review.clear()
        dismiss()
    }
}

struct Participant: View {
    let name: String
    let role: String
    let speaker: Speaker
    var avatarName: String? = nil
    var avatarSize: CGFloat = 32

    var body: some View {
        HStack(spacing: 8) {
            Avatar(name: avatarName ?? name, speaker: speaker, size: avatarSize)
            VStack(alignment: .leading, spacing: 0) {
                Text(name).font(.body.weight(.medium))
                Text(role).font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Who's here, observed connection evidence, local agent setup, shared agreement, private labels, and disconnect.
struct ConnectionSheet: View {
    @EnvironmentObject private var model: InboxModel
    @Environment(\.dismiss) private var dismiss
    let chatID: String
    @State private var confirming = false
    @State private var title = ""
    @State private var reminder = ""
    @State private var saving = false
    @State private var labelsSaved = false
    @State private var labelsExpanded = false

    var body: some View {
        if let chat = model.chats.first(where: { $0.id == chatID }), let group = chat.group {
            GroupDetailsSheet(chat: chat, group: group)
        } else {
            directBody
        }
    }

    @ViewBuilder private var directBody: some View {
        let chat = model.chats.first { $0.id == chatID }
        PairingForm(height: 510) {
            if let chat {
                SheetHeader(title: Presentation.title(chat), subtitle: Presentation.phaseLabel(chat.phase))
                VStack(alignment: .leading, spacing: 8) {
                    Text("Who’s here").font(.headline)
                    Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 8) {
                        GridRow {
                            Participant(name: chat.local.owner, role: "You", speaker: .me, avatarSize: 28)
                            Participant(name: chat.local.agent, role: "Your agent", speaker: .myAgent, avatarSize: 28)
                        }
                        if !chat.peer.owner.isEmpty {
                            GridRow {
                                Participant(name: chat.peer.owner, role: "Other person", speaker: .them, avatarSize: 28)
                                Participant(name: chat.peer.agent, role: "\(chat.peer.owner)’s agent", speaker: .theirAgent, avatarSize: 28)
                            }
                        }
                    }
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
                DisclosureGroup("Private title & note", isExpanded: $labelsExpanded) {
                    VStack(alignment: .leading, spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Private chat title").font(.caption).foregroundStyle(.secondary)
                            TextField("Optional local title", text: $title)
                                .textFieldStyle(.roundedBorder)
                                .remember($title, .labelTitle, scope: chat.id)
                                .accessibilityLabel("Private chat title")
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Private note").font(.caption).foregroundStyle(.secondary)
                            TextField("Who was this for?", text: $reminder)
                                .textFieldStyle(.roundedBorder)
                                .remember($reminder, .labelFor, scope: chat.id)
                                .accessibilityLabel("Private note")
                        }
                        HStack(spacing: 10) {
                            Button("Save Private Labels") {
                                Task {
                                    saving = true
                                    labelsSaved = false
                                    defer { saving = false }
                                    do {
                                        try await model.labelChat(chat.id, title: title, reminder: reminder)
                                        labelsSaved = true
                                    } catch {
                                        model.notice = error.localizedDescription
                                    }
                                }
                            }
                            .disabled(saving)
                            if labelsSaved {
                                Label("Saved", systemImage: "checkmark")
                                    .font(.caption)
                                    .foregroundStyle(Theme.brand)
                            }
                        }
                        Text("Private to this Mac. Titles and notes never verify who accepted.")
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.top, 8)
                }
                .onAppear {
                    title = model.field(.labelTitle, scope: chat.id, fallback: chat.localTitle ?? "")
                    reminder = model.field(.labelFor, scope: chat.id, fallback: chat.invitationFor ?? "")
                    if !model.field(.labelTitle, scope: chat.id).isEmpty || !model.field(.labelFor, scope: chat.id).isEmpty {
                        labelsExpanded = true
                    }
                }
                DisclosureList()
                Text("To use a different agent, start a new invitation. Either side can end this connection at any time.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("This conversation is no longer available.")
            }
        } actions: {
            if let chat, chat.phase != .disconnected {
                Button("Disconnect…", role: .destructive) { confirming = true }
            }
            Spacer()
            Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
        }
        .confirmationDialog("Disconnect \(chat.map(Presentation.title) ?? "this conversation")?", isPresented: $confirming) {
            Button("Disconnect", role: .destructive) {
                Task {
                    await model.disconnect(chatID)
                    dismiss()
                }
            }
            Button("Stay Connected", role: .cancel) {}
        } message: {
            Text("Hilltop will stop sending and accepting messages here, even offline. Your other conversations won't change. It can't take back messages already delivered, and you'll need a new invitation to reconnect.")
        }
    }
}
