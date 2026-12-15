import SwiftUI
import HilltopCore

/// Messages grouped by author, people and agents each with their own look, newest at the bottom.
/// With a live conversation that supports reads, it reports which bubbles are really on screen so
/// the person's reads can be recorded. The example and proofs pass no conversation and never mark.
struct MessageList: View {
    @EnvironmentObject private var model: InboxModel
    let messages: [Message]
    var chat: ChatView? = nil
    /// Something the conversation shows over the list (a sheet or dialog it owns).
    var covered = false
    @State private var tracker = ReadingTracker()

    private var tracking: Bool { chat?.readsEnabled == true }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                // One ForEach keyed by the group's first message: no sibling lists to confuse reuse.
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(Presentation.groups(messages), id: \.first!.id) { group in
                        MessageGroup(messages: group, chat: chat, bubbleFrame: tracking ? bubbleFrame : nil)
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }
            .background(Color(nsColor: .textBackgroundColor))
            // The visible part of the list, minus anything (such as a translucent toolbar) the
            // scroll view lets content slide under.
            .onGeometryChange(for: CGRect.self) { proxy in
                let f = proxy.frame(in: .global), i = proxy.safeAreaInsets
                return CGRect(x: f.minX + i.leading, y: f.minY + i.top,
                              width: max(0, f.width - i.leading - i.trailing),
                              height: max(0, f.height - i.top - i.bottom))
            } action: { frame in
                tracker.viewport = frame
                report()
            }
            .background {
                if tracking {
                    WindowForeground { state in
                        tracker.foreground = state.foreground
                        tracker.onScreen = state.onScreen
                        report()
                    }
                }
            }
            .onAppear { proxy.scrollTo("bottom", anchor: .bottom) }
            .onChange(of: messages.last?.id) { _, _ in
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .onChange(of: messages) { _, _ in report() }
            .onChange(of: covered) { _, new in
                tracker.covered = new
                report()
            }
            .onChange(of: model.notice) { _, _ in report() }
            .onDisappear { if tracking { model.stopReading() } }
        }
    }

    private func bubbleFrame(_ id: String, _ frame: CGRect?) {
        if let frame { tracker.frames[id] = frame } else { tracker.frames.removeValue(forKey: id) }
        report()
    }

    private func report() {
        guard tracking, let chat else { return }
        tracker.covered = covered
        model.reportReading(tracker.snapshot(chat: chat.id, noticeFrame: model.notice == nil ? .zero : model.noticeFrame))
    }
}

struct MessageGroup: View {
    let messages: [Message]
    var chat: ChatView? = nil
    /// Called with each bubble's on-screen frame, and nil when it leaves the list.
    var bubbleFrame: ((String, CGRect?) -> Void)? = nil

    var body: some View {
        let first = messages[0]
        let speaker = Speaker(first)
        HStack(alignment: .bottom, spacing: 8) {
            if speaker.isLocal { Spacer(minLength: 80) } else { Avatar(name: first.name, speaker: speaker) }
            VStack(alignment: speaker.isLocal ? .trailing : .leading, spacing: 3) {
                Text(Presentation.authorLabel(first, chat: chat))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                ForEach(Array(messages.enumerated()), id: \.element.id) { index, message in
                    Bubble(message: message, speaker: speaker, chat: chat)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                            bubbleFrame?(message.id, frame)
                        }
                        .onDisappear { bubbleFrame?(message.id, nil) }
                    // Each message's own status, unless the next one in the run says the same.
                    if let text = MessageStatus.text(message, chat: chat),
                       index == messages.count - 1 || MessageStatus.text(messages[index + 1], chat: chat) != text {
                        MessageStatus(message: message, chat: chat)
                    }
                }
            }
            if speaker.isLocal { Avatar(name: first.name, speaker: speaker) } else { Spacer(minLength: 80) }
        }
    }
}

struct Bubble: View {
    let message: Message
    let speaker: Speaker
    var chat: ChatView? = nil
    @State private var showDetails = false

    var body: some View {
        Text(message.body)
            .textSelection(.enabled)
            .font(.body)
            .foregroundStyle(Theme.bubbleText(speaker))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Theme.bubble(speaker), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .opacity(message.canceled ? 0.55 : 1)
            .help(message.date.formatted(date: .abbreviated, time: .shortened))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(Presentation.authorLabel(message, chat: chat)): \(message.body)")
            .accessibilityHint(message.date.formatted(date: .abbreviated, time: .shortened))
            .contextMenu {
                if chat != nil {
                    Button("Message Details") { showDetails = true }
                }
            }
            .popover(isPresented: $showDetails, arrowEdge: speaker.isLocal ? .leading : .trailing) {
                if let chat { MessageDetails(message: message, chat: chat) }
            }
    }
}

/// A growing text field with a round send button. Return sends; Option-Return adds a line.
struct Composer: View {
    @Binding var text: String
    let placeholder: String
    let sending: Bool
    let send: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField(placeholder, text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...6)
                .focused($focused)
                .onSubmit(send)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .strokeBorder(Color.secondary.opacity(0.35), lineWidth: 1)
                )
            Button(action: send) {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(canSend ? Theme.brand : Color.secondary.opacity(0.5))
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
            .keyboardShortcut(.return, modifiers: .command)
            .accessibilityLabel("Send")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .onAppear { focused = true }
    }

    private var canSend: Bool {
        !sending && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

struct ConversationView: View {
    @EnvironmentObject private var model: InboxModel
    @EnvironmentObject private var router: Router
    let chat: ChatView

    var body: some View {
        VStack(spacing: 0) {
            if let group = chat.group, chat.phase != .connected, chat.phase != .disconnected {
                GroupSetupView(chat: chat, group: group)
            } else if chat.phase != .connected && chat.phase != .disconnected {
                // Pairing text can wrap to many lines during split-view minimum sizing.
                // Keep its ideal height from stretching both panes beyond the window.
                ScrollView { PairingStep(chat: chat) }
            } else {
                conversation
            }
        }
        .navigationTitle(Presentation.title(chat))
        .navigationSubtitle(Presentation.subtitle(chat))
        .toolbar {
            ToolbarItem {
                Button {
                    Task { await model.syncAll(userInitiated: true) }
                } label: {
                    Label("Check for New Messages", systemImage: "arrow.clockwise")
                }
                .disabled(model.syncing)
                .help("Check for new messages (⌘R)")
            }
            ToolbarItem {
                Button {
                    router.sheet = .connection(chat.id)
                } label: {
                    Label(chat.isGroup ? "Group" : "Connection", systemImage: chat.isGroup ? "person.3" : "info.circle")
                }
                .help(chat.isGroup ? "Who's in this group, privacy and ending it" : "Who's here, privacy and disconnecting")
            }
        }
    }

    @ViewBuilder private var conversation: some View {
            if model.messages.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "bubble.left.and.bubble.right")
                        .font(.system(size: 34))
                        .foregroundStyle(.tertiary)
                    Text("No messages yet")
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            } else {
                MessageList(messages: model.messages, chat: chat, covered: router.sheet != nil)
            }
            if chat.phase == .connected {
                Divider()
                if model.offline {
                    Label("Can't reach the mailbox. Messages are saved and will send when it's back.", systemImage: "wifi.slash")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.top, 8)
                }
                Composer(text: Binding(get: { model.draft(for: chat.id) },
                                       set: { model.setDraft($0, for: chat.id) }),
                         placeholder: chat.isGroup ? "Message the group as \(chat.local.owner)" : "Message as \(chat.local.owner)",
                         sending: model.sending) {
                    Task { await model.sendDraft() }
                }
            } else if chat.phase == .disconnected {
                Divider()
                Text(closedText)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(14)
            }
    }

    private var closedText: String {
        if chat.closePending == true {
            return chat.isGroup
                ? "Ended here. Hilltop will tell the others when the mailbox is back online."
                : "Disconnected here. Hilltop will notify the mailbox when it’s back online."
        }
        return chat.isGroup
            ? "This group has ended. Its history stays here, and your private chats are unchanged."
            : "This conversation is closed. Its history stays here."
    }
}

/// The next step until both people finish connecting.
struct PairingStep: View {
    @EnvironmentObject private var model: InboxModel
    let chat: ChatView
    @State private var words: String?
    @State private var working = false
    @State private var confirmMismatch = false
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(Presentation.phaseLabel(chat.phase), systemImage: icon)
                .font(.headline)
            if let deadline = chat.invitationDeadline {
                Text("Both of you need to confirm by \(deadline.formatted(date: .abbreviated, time: .shortened)).")
                    .foregroundStyle(.secondary)
            }
            switch chat.phase {
            case .waitingForPeer:
                Text(chat.canCopyLink == true
                     ? "Share the private link with your friend. When they accept, compare three words together."
                     : "Send the file privately. It works once. When they accept, compare the three words together.")
                    .fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 12) {
                    if chat.canCopyLink == true {
                        Button("Copy Invitation Link") { Task { await copyLink() } }
                            .buttonStyle(.borderedProminent).tint(Theme.brand)
                        if copied {
                            Label("Invitation link copied", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(Theme.brand).font(.callout)
                        }
                    }
                    Button("Save Invitation File…") { Task { await saveAgain() } }
                    Button("Check Now") { Task { await model.syncAll(userInitiated: true) } }
                    Button("Cancel Invitation", role: .destructive) { Task { await model.disconnect(chat.id) } }
                }
                .disabled(working)
            case .awaitingConfirmation:
                HStack(spacing: 18) {
                    Participant(name: chat.local.agent, role: "Your agent", speaker: .myAgent)
                    Image(systemName: "arrow.left.arrow.right").foregroundStyle(.secondary)
                    Participant(name: chat.peer.agent, role: "\(chat.peer.owner)’s agent", speaker: .theirAgent)
                }
                if let words {
                    Text(Presentation.displayWords(words))
                        .font(.system(size: 26, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.brand)
                        .textSelection(.enabled)
                        .accessibilityLabel("Your words: \(words)")
                    Text("Ask \(chat.peer.owner) which words they see, on a call or in person. Do they match exactly?")
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Yes, Connect") {
                            Task { await confirm(words) }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.brand)
                        Button("They Don't Match") { confirmMismatch = true }
                    }
                    .disabled(working)
                } else {
                    Text("Before connecting, check that you and \(chat.peer.owner) see the same three words.")
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Show the Words") { Task { await loadWords() } }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.brand)
                        .disabled(working)
                }
            case .waitingForConfirmation:
                Text("You confirmed. When \(chat.peer.owner) confirms too, the conversation opens here. You can leave and come back anytime.")
                    .fixedSize(horizontal: false, vertical: true)
                Button("Check Now") { Task { await model.syncAll(userInitiated: true) } }
            case .disconnected:
                Text("No new messages will be sent or accepted here. Disconnecting can't recall messages already delivered.")
                    .fixedSize(horizontal: false, vertical: true)
            case .connected, .unknown, .invited, .forming:
                Text(chat.next)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .confirmationDialog("Cancel this introduction?", isPresented: $confirmMismatch) {
            Button("Cancel Introduction", role: .destructive) {
                words = nil
                Task { await model.disconnect(chat.id) }
            }
        } message: {
            Text("If the words don't match, someone else may be in the middle. Ask \(chat.peer.owner) for a new invitation.")
        }
        .onDisappear { words = nil }
    }

    private var icon: String {
        switch chat.phase {
        case .waitingForPeer: return "paperplane"
        case .awaitingConfirmation: return "checkmark.shield"
        case .waitingForConfirmation: return "hourglass"
        case .disconnected: return "xmark.circle"
        default: return "circle"
        }
    }

    private func loadWords() async {
        working = true
        defer { working = false }
        do { words = try await model.words(for: chat.id) } catch { model.notice = error.localizedDescription }
    }

    private func confirm(_ value: String) async {
        working = true
        defer { working = false }
        do {
            try await model.confirmMatch(chat.id, words: value)
            words = nil
        } catch {
            model.notice = error.localizedDescription
        }
    }

    private func copyLink() async {
        guard !working else { return }
        working = true
        copied = false
        defer { working = false }
        do {
            try InvitationClipboard.copy(try await model.invitationLink(chat.id))
            copied = true
        } catch { model.notice = error.localizedDescription }
    }

    private func saveAgain() async {
        guard !working else { return }
        working = true
        defer { working = false }
        do {
            let file = try await model.exportInvitation(chat.id)
            InvitationSaver.save(file)
        } catch {
            model.notice = error.localizedDescription
        }
    }
}

/// The labeled, local-only example: read two agents at work, then join in once.
struct ExampleConversationView: View {
    @EnvironmentObject private var model: InboxModel
    @EnvironmentObject private var router: Router

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Tag(text: "Example")
                Text("Scripted replies. This chat stays on your device.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Start Over") { Task { await model.openExampleConversation() } }
                    .disabled(model.sending)
                    .buttonStyle(.link)
                Button("Done") { model.closeExample() }
                    .buttonStyle(.link)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            Divider()
            if let example = model.example {
                MessageList(messages: example.messages)
                Divider()
                if model.exampleReplied {
                    VStack(spacing: 10) {
                        Text("You can jump into any conversation you’re part of.")
                            .font(.callout.weight(.medium))
                        HStack {
                            if model.startup == .ready {
                                Button("Invite Someone…") { router.sheet = .invite }
                                    .buttonStyle(.borderedProminent)
                                    .tint(Theme.brand)
                            } else {
                                Button("Set Up My Profile") { model.closeExample() }
                                    .buttonStyle(.borderedProminent)
                                    .tint(Theme.brand)
                            }
                            if model.startup == .ready { Button("Back to Inbox") { model.closeExample() } }
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 8) {
                            Text("Try sending")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Button(model.exampleSuggestion) { model.exampleDraft = model.exampleSuggestion }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 10)
                        Composer(text: $model.exampleDraft, placeholder: "Write a sample message",
                                 sending: model.sending) {
                            Task { await model.sendExampleMessage() }
                        }
                    }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle(model.example.map { Presentation.title($0.chat) } ?? "Example")
        .navigationSubtitle("Example conversation")
    }
}
