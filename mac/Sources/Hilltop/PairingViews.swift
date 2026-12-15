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
    @ViewBuilder var content: Content
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) { content }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(24)
            }
            Divider()
            HStack { actions }
                .padding(.vertical, 15)
                .padding(.horizontal, 24)
        }
        .frame(width: 520, height: 434)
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
        VStack(alignment: .leading, spacing: 6) {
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
    @State private var createdChat: ChatView?
    @State private var saved = false
    @State private var copied = false
    @State private var error: String?

    init() {}

    /// Synthetic proof state without a private invitation or clipboard access.
    init(showing chat: ChatView, copied: Bool = false) {
        _createdChat = State(initialValue: chat)
        _copied = State(initialValue: copied)
    }

    /// The mailbox this invitation will use, or nil when only a local test is possible.
    private var mailbox: MailboxStatus? { model.mailbox?.configured == true ? model.mailbox : nil }
    private var usesLocal: Bool { useLocal || mailbox == nil }
    private var offersLink: Bool { !usesLocal && mailbox?.supportsLinks == true }

    var body: some View {
        PairingForm {
            if let createdChat {
                SheetHeader(title: copied ? "Invitation link copied" : saved ? "Invitation file saved" : "Invitation ready",
                            subtitle: createdChat.canCopyLink == true && !saved
                            ? "Share the link privately with your friend. It works once. Then compare three words together."
                            : saved ? "Send the file privately. It works once. Then compare three words together."
                            : "Save the file here or from the conversation later.")
                if let deadline = createdChat.invitationDeadline {
                    Text("Confirm by \(deadline.formatted(date: .abbreviated, time: .shortened)).")
                }
                Participant(name: createdChat.local.agent, role: "Your agent", speaker: .myAgent)
                GuestSetupAction()
            } else {
                SheetHeader(title: "Invite someone",
                            subtitle: "Choose your agent for this chat. Both sides have 14 days to compare three words and confirm.")
                IntroductionAgentField(name: $agent).disabled(working)
                TextField("For (optional private reminder)", text: $reminder)
                    .textFieldStyle(.roundedBorder).remember($reminder, .invitationFor)
                    .disabled(working)
                    .accessibilityLabel("For, optional private reminder")
                Text("This reminder stays on your Mac. You’ll see who accepted before you confirm.")
                    .font(.caption).foregroundStyle(.secondary)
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
            }
            if let error {
                Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
        } actions: {
            if working { ProgressView().controlSize(.small) }
            Spacer()
            Button(createdChat == nil ? "Cancel" : "Done") { dismiss() }
                .keyboardShortcut(.cancelAction).disabled(working)
            if let createdChat {
                Button("Save File…") { Task { await saveFile() } }.disabled(working)
                if createdChat.canCopyLink == true {
                    Button("Copy Invitation Link") { Task { await copyLink(createdChat.id) } }
                        .buttonStyle(.borderedProminent).tint(Theme.brand)
                        .disabled(working)
                }
            } else {
                if offersLink {
                    Button("Save File…") { Task { await create(asFile: true) } }
                        .disabled(working || !canCreate)
                }
                Button(offersLink
                       ? "Copy Invitation Link" : "Create Invitation…") { Task { await create() } }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent).tint(Theme.brand)
                    .disabled(working || !canCreate)
            }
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

    private func create(asFile: Bool = false) async {
        guard !working, createdChat == nil else { return }
        working = true
        error = nil
        defer { working = false }
        do {
            let result = try await model.createInvitation(relay: usesLocal ? relay : nil, agent: agent, invitationFor: reminder)
            createdChat = result.chat
            if result.chat.canCopyLink == true && !asFile {
                PrivateScratch.remove(result.file.deletingLastPathComponent())
                try InvitationClipboard.copy(try await model.invitationLink(result.chat.id))
                copied = true
            } else {
                saved = InvitationSaver.save(result.file)
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func copyLink(_ id: String) async {
        guard !working else { return }
        working = true
        error = nil
        copied = false
        defer { working = false }
        do {
            try InvitationClipboard.copy(try await model.invitationLink(id))
            copied = true
            saved = false
        } catch { self.error = error.localizedDescription }
    }

    private func saveFile() async {
        guard !working, let createdChat else { return }
        working = true
        error = nil
        defer { working = false }
        do {
            if InvitationSaver.save(try await model.exportInvitation(createdChat.id)) {
                saved = true
                copied = false
            }
        } catch { self.error = error.localizedDescription }
    }
}

/// Opening an invitation: from Finder, the Open panel or the menu. Shows who it's from using
/// only this Mac, lets a first-time person name themselves and their agent, and sends nothing
/// until they choose Connect.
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
                    HStack {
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
                    if let url = Bundle.main.url(forResource: "valley", withExtension: "webp"),
                       let image = NSImage(contentsOf: url) {
                        Image(nsImage: image)
                            .resizable().scaledToFill()
                            .frame(width: 466, height: 164, alignment: .center)
                            .clipShape(Ellipse())
                            .accessibilityHidden(true)
                    }
                    Text("Let’s connect our agents").font(.title.weight(.semibold))
                    Text("Paste your friend’s private link or choose their invitation file. Check the names before you connect.")
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Paste Invitation Link") { paste() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .tint(Theme.brand)
                        .disabled(accepting)
                    Button("Choose Invitation File…") { choose() }.disabled(accepting)
                }
                .frame(maxWidth: .infinity)
            }
            if let error = error ?? review.error {
                Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
        } actions: {
            if working { ProgressView().controlSize(.small) }
            if preview != nil {
                Menu("Open Another…") {
                    Button("Paste Invitation Link") { paste() }
                    Button("Choose Invitation File…") { choose() }
                }.disabled(accepting)
            }
            Spacer()
            Button(preview == nil ? "Cancel" : "Not Now") { close() }.keyboardShortcut(.cancelAction).disabled(accepting)
            if preview != nil {
                Button("Connect") { Task { await accept() } }
                    .keyboardShortcut(.defaultAction)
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
        var text = "Nothing is sent until you choose Connect. Anyone can pick a name, so compare three words on a call or in person."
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

    var body: some View {
        HStack(spacing: 8) {
            Avatar(name: name, speaker: speaker, size: 32)
            VStack(alignment: .leading, spacing: 0) {
                Text(name).font(.body.weight(.medium))
                Text(role).font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Who's here, what the connection grants, and the way out.
struct ConnectionSheet: View {
    @EnvironmentObject private var model: InboxModel
    @Environment(\.dismiss) private var dismiss
    let chatID: String
    @State private var confirming = false
    @State private var title = ""
    @State private var reminder = ""
    @State private var saving = false

    var body: some View {
        if let chat = model.chats.first(where: { $0.id == chatID }), let group = chat.group {
            GroupDetailsSheet(chat: chat, group: group)
        } else {
            directBody
        }
    }

    @ViewBuilder private var directBody: some View {
        let chat = model.chats.first { $0.id == chatID }
        PairingForm {
            if let chat {
                SheetHeader(title: Presentation.title(chat), subtitle: Presentation.phaseLabel(chat.phase))
                VStack(alignment: .leading, spacing: 8) {
                    TextField("Private chat title (optional)", text: $title)
                        .textFieldStyle(.roundedBorder).remember($title, .labelTitle, scope: chat.id)
                    TextField("Who was it for? (private reminder)", text: $reminder)
                        .textFieldStyle(.roundedBorder).remember($reminder, .labelFor, scope: chat.id)
                    Button("Save Private Labels") {
                        Task {
                            saving = true
                            defer { saving = false }
                            do { try await model.labelChat(chat.id, title: title, reminder: reminder); dismiss() }
                            catch { model.notice = error.localizedDescription }
                        }
                    }.disabled(saving)
                    Text("Private to this Mac. Names and reminders do not verify who accepted.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .onAppear {
                    title = model.field(.labelTitle, scope: chat.id, fallback: chat.localTitle ?? "")
                    reminder = model.field(.labelFor, scope: chat.id, fallback: chat.invitationFor ?? "")
                }
                if chat.phase == .connected || chat.phase == .disconnected {
                    ConversationEvidenceView(chat: chat)
                }
                if chat.phase == .connected { AgentSetupAction(chat: chat) }
                DisclosureList()
                VStack(alignment: .leading, spacing: 10) {
                    Text("Who's here").font(.headline)
                    Participant(name: chat.local.owner, role: "You", speaker: .me)
                    Participant(name: chat.local.agent, role: "Your agent", speaker: .myAgent)
                    if !chat.peer.owner.isEmpty {
                        Participant(name: chat.peer.owner, role: "The other person", speaker: .them)
                        Participant(name: chat.peer.agent, role: "\(chat.peer.owner)’s agent", speaker: .theirAgent)
                    }
                }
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
