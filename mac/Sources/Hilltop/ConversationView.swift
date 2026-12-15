import AppKit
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
    var allMessages: [Message]? = nil
    var focusedRoot: String? = nil
    var openExchange: ((String) -> Void)? = nil
    var initialTarget: String? = nil
    var persistAnchor = true
    var scrollRequest: String? = nil
    @State private var tracker = ReadingTracker()
    @State private var opened = false
    @State private var atBottom = true
    @State private var newCount = 0
    @State private var firstUnread: String?
    @State private var bottomFrame: CGRect = .zero
    @State private var jumpFrame: CGRect = .zero

    private var tracking: Bool { chat != nil }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                // One ForEach keyed by the group's first message: no sibling lists to confuse reuse.
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(Presentation.groups(messages), id: \.first!.id) { group in
                        MessageGroup(messages: group, chat: chat, firstUnread: firstUnread,
                                     history: allMessages ?? messages, focusedRoot: focusedRoot, openExchange: openExchange,
                                     latestStatusID: messages.last?.id, bubbleFrame: tracking ? bubbleFrame : nil)
                    }
                    Color.clear.frame(height: 1).id("bottom")
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                            bottomFrame = frame
                            updateBottom()
                        }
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
                updateBottom()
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
            .onAppear { open(proxy) }
            .onChange(of: scrollRequest) { _, target in
                if let target { proxy.scrollTo(target, anchor: .center) }
            }
            .onChange(of: messages) { old, current in
                if !opened { open(proxy) }
                else if old.last?.id != current.last?.id {
                    let oldIDs = Set(old.map(\.id))
                    let added = current.filter { !oldIDs.contains($0.id) }
                    if atBottom && !covered {
                        withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("bottom", anchor: .bottom) }
                    } else { newCount += added.count }
                }
                report()
            }
            .overlay(alignment: .bottom) {
                if newCount > 0 && !atBottom {
                    Button(newCount == 1 ? "1 new message ↓" : "\(newCount) new messages ↓") {
                        proxy.scrollTo("bottom", anchor: .bottom)
                        newCount = 0
                    }
                    .buttonStyle(.borderedProminent).tint(Theme.brand).padding(10)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { jumpFrame = $0; report() }
                    .onDisappear { jumpFrame = .zero; report() }
                }
            }
            .onChange(of: covered) { _, new in
                tracker.covered = new
                if new { model.stopReading() }
                else { DispatchQueue.main.async { report() } }
            }
            .onChange(of: model.readingCovered) { _, _ in report() }
            .onChange(of: model.notice) { _, _ in report() }
            .onDisappear { if tracking { model.stopReading() } }
        }
    }

    private func open(_ proxy: ScrollViewProxy) {
        guard !opened, !messages.isEmpty else { return }
        opened = true
        let saved = persistAnchor ? chat.flatMap { model.readingAnchor(for: $0.id) } : initialTarget
        firstUnread = persistAnchor && chat?.readsEnabled == true ? InboxPresentation.initialTarget(messages: messages, saved: nil) : nil
        let target = saved.flatMap { id in messages.contains { $0.id == id } ? id : nil } ?? firstUnread
        // The unread divider changes layout. Apply the anchor after that layout pass so the
        // first render and a reopened chat land on the intended message.
        DispatchQueue.main.async {
            proxy.scrollTo(target ?? "bottom", anchor: target == nil ? .bottom : .top)
        }
    }

    private func updateBottom() {
        guard !tracker.viewport.isEmpty, !bottomFrame.isEmpty else { return }
        atBottom = bottomFrame.minY <= tracker.viewport.maxY + 20 && bottomFrame.maxY >= tracker.viewport.minY
        if atBottom { newCount = 0 }
    }

    private func bubbleFrame(_ id: String, _ frame: CGRect?) {
        if let frame { tracker.frames[id] = frame } else { tracker.frames.removeValue(forKey: id) }
        report()
    }

    private func report() {
        guard tracking, let chat, !covered else { return }
        if persistAnchor, opened, tracker.foreground, !covered {
            let anchor = tracker.frames.filter { $0.value.maxY > tracker.viewport.minY && $0.value.minY < tracker.viewport.maxY }
                .min { $0.value.minY < $1.value.minY }?.key
            if let anchor { model.setReadingAnchor(atBottom ? nil : anchor, for: chat.id) }
        }
        tracker.covered = covered || model.readingCovered
        model.reportReading(tracker.snapshot(chat: chat.id, noticeFrame: model.notice == nil ? .zero : model.noticeFrame,
                                             overlays: [jumpFrame]))
    }
}

struct MessageGroup: View {
    let messages: [Message]
    var chat: ChatView? = nil
    var firstUnread: String? = nil
    var history: [Message] = []
    var focusedRoot: String? = nil
    var openExchange: ((String) -> Void)? = nil
    var latestStatusID: String? = nil
    /// Called with each bubble's on-screen frame, and nil when it leaves the list.
    var bubbleFrame: ((String, CGRect?) -> Void)? = nil

    var body: some View {
        let first = messages[0]
        let speaker = Speaker(first)
        HStack(alignment: .bottom, spacing: 8) {
            if speaker.isLocal { Spacer(minLength: 38) } else { Avatar(name: first.name, speaker: speaker) }
            VStack(alignment: speaker.isLocal ? .trailing : .leading, spacing: 3) {
                Text(Presentation.authorLabel(first, chat: chat))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                ForEach(messages) { message in
                    if message.id == firstUnread {
                        Text("New messages").font(.caption.weight(.medium)).foregroundStyle(Theme.brand).padding(.vertical, 6)
                    }
                    Bubble(message: message, speaker: speaker, chat: chat, history: history,
                           focusedRoot: focusedRoot, openExchange: openExchange)
                        .id(message.id == first.id ? "bubble-" + message.id : message.id)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                            bubbleFrame?(message.id, frame)
                        }
                        .onDisappear { bubbleFrame?(message.id, nil) }
                    // Keep every failure; condense routine receipts to the end of a run.
                    if MessageStatus.text(message, chat: chat) != nil,
                       message.canceled || (message.outgoing && !message.sent) || message.id == latestStatusID {
                        MessageStatus(message: message, chat: chat)
                    }
                }
            }
            if speaker.isLocal { Avatar(name: first.name, speaker: speaker) } else { Spacer(minLength: 38) }
        }
        .id(first.id)
    }
}

struct Bubble: View {
    let message: Message
    let speaker: Speaker
    var chat: ChatView? = nil
    var history: [Message] = []
    var focusedRoot: String? = nil
    var openExchange: ((String) -> Void)? = nil
    @State private var showDetails = false
    @State private var hovered = false
    @State private var overlayID = UUID()
    @FocusState private var actionFocused: Bool
    @EnvironmentObject private var model: InboxModel

    private var replyCount: Int { ReplyExchange.count(replyingTo: message.id, in: history) }
    private var alignment: HorizontalAlignment { speaker.isLocal ? .trailing : .leading }

    var body: some View {
        VStack(alignment: alignment, spacing: 5) {
            if let parent = message.replyTo, message.id != focusedRoot, parent != focusedRoot {
                Button { openExchange?(parent) } label: {
                    Label(parentLabel(parent), systemImage: "arrow.turn.up.left")
                        .lineLimit(1)
                }
                .buttonStyle(.plain).font(.caption2).foregroundStyle(.secondary)
                .help(message.replyTo.flatMap { id in history.first { $0.id == id } }.map { "Reply to " + Presentation.authorLabel($0, chat: chat) + ": " + $0.body } ?? "The original message is unavailable")
                .disabled(openExchange == nil)
            }
            HStack(spacing: 6) {
                if speaker.isLocal { actions }
                Text(message.body)
                    .textSelection(.enabled)
                    .font(.body)
                    .foregroundStyle(Theme.bubbleText(speaker))
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(Theme.bubble(speaker), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .opacity(message.canceled ? 0.55 : 1)
                    .help(message.date.formatted(date: .abbreviated, time: .shortened))
                    .accessibilityLabel("\(Presentation.authorLabel(message, chat: chat)): \(message.body)")
                    .accessibilityAction(named: Text("Reply")) { reply() }
                    .accessibilityAction(named: Text("Message Details")) { showDetails = true }
                    .contextMenu {
                        if chat?.phase == .connected { Button("Reply") { reply() } }
                        if openExchange != nil, replyCount > 0 || message.replyTo != nil {
                            Button("Show Exchange") { openExchange?(message.id) }
                        }
                        if chat != nil { Button("Message Details") { showDetails = true } }
                        Button("Copy Message") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(message.body, forType: .string)
                        }
                    }
                if !speaker.isLocal { actions }
            }
            if replyCount > 0, openExchange != nil, focusedRoot == nil {
                Button { openExchange?(message.id) } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "bubble.left.and.bubble.right").imageScale(.small)
                        Text(replyCount == 1 ? "1 reply" : "\(replyCount) replies")
                        Image(systemName: "chevron.right").font(.system(size: 8, weight: .semibold))
                    }
                }
                .buttonStyle(.plain).font(.caption.weight(.medium)).foregroundStyle(Theme.brand)
                .padding(.horizontal, 10).padding(.vertical, 2)
                .accessibilityHint("Focuses this exchange without leaving the conversation")
            }
        }
        .frame(maxWidth: 560, alignment: speaker.isLocal ? .trailing : .leading)
        .onHover { hovered = $0 }
        .popover(isPresented: $showDetails, arrowEdge: speaker.isLocal ? .leading : .trailing) {
            if let chat { MessageDetails(message: message, chat: chat) }
        }
        .onChange(of: showDetails) { _, visible in model.setReadingOverlay(overlayID, visible: visible) }
        .onDisappear { model.setReadingOverlay(overlayID, visible: false) }
    }

    @ViewBuilder private var actions: some View {
        if chat != nil {
            Menu {
                if chat?.phase == .connected { Button("Reply") { reply() } }
                if openExchange != nil { Button("Show Exchange") { openExchange?(message.id) } }
                Button("Message Details") { showDetails = true }
            } label: { Image(systemName: "ellipsis.circle").font(.body) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .focused($actionFocused)
            .opacity(hovered || actionFocused ? 1 : 0)
            .accessibilityLabel("Actions for \(Presentation.authorLabel(message, chat: chat))’s message")
            .help("Reply, show exchange or message details")
        }
    }

    private func parentLabel(_ id: String) -> String {
        guard let parent = history.first(where: { $0.id == id }) else { return "Earlier message unavailable" }
        if let group = chat?.group, let id = parent.participant, let name = GroupRoster(group).shortName(id) { return "To " + name }
        return "To " + (Speaker(parent) == .me ? "You" : parent.name)
    }
    private func reply() {
        guard let chat, chat.phase == .connected else { return }
        model.setReply(message.id, for: chat.id)
    }
}

/// A growing text field with a round send button. Return sends; Option-Return adds a line.
struct Composer: View {
    @Binding var text: String
    let placeholder: String
    let sending: Bool
    var focusToken: String? = nil
    var agents: [ConversationAgent] = []
    var group: GroupInfo? = nil
    @State private var choosingMention = false
    @State private var dismissedQuery: String?
    let send: () -> Void
    @FocusState private var focused: Bool

    private var mentionVisible: Bool {
        !agents.isEmpty && (choosingMention || (MentionCompletion.query(in: text) != nil && dismissedQuery != text))
    }
    private func closeMention() { choosingMention = false; dismissedQuery = text }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if mentionVisible {
                MentionPicker(agents: agents, group: group, query: choosingMention ? "" : MentionCompletion.query(in: text) ?? "") { token in
                    text = MentionCompletion.inserting(token, into: text)
                    choosingMention = false
                    focused = true
                } close: { closeMention() }
            }
            HStack(alignment: .bottom, spacing: 8) {
                if !agents.isEmpty {
                    Button { if mentionVisible { closeMention() } else { choosingMention = true } } label: { Image(systemName: "at") }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                        .frame(width: 22, height: 30).help("Mention an agent")
                        .accessibilityLabel("Mention an agent")
                }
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
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .onAppear { focused = true }
        .onExitCommand(perform: mentionVisible ? { closeMention() } : nil)
        .onChange(of: focusToken) { _, target in if target != nil { focused = true } }
    }

    private var canSend: Bool {
        !sending && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// Give one local agent its own participant selector. A copied prompt never
/// suggests that one agent should read or speak as another.
struct AgentSetupAction: View {
    @EnvironmentObject private var model: InboxModel
    let chat: ChatView
    @State private var feedback: String?

    var body: some View {
        let agents = chat.group?.agents.filter(\.local) ?? []
        VStack(spacing: 8) {
            GuestSetupAction()
            if agents.count > 1 {
                Menu("Copy Setup Instructions") {
                    ForEach(agents) { actor in
                        Button("For \(actor.name)") { copy(actor.id) }
                    }
                }.fixedSize()
            } else {
                Button("Copy Setup Instructions") { copy(agents.first?.id) }
            }
            if let feedback {
                Text(feedback).font(.caption).foregroundStyle(.secondary)
                    .task { try? await Task.sleep(for: .seconds(3)); if !Task.isCancelled { self.feedback = nil } }
            }
        }
    }

    private func copy(_ participant: String?) {
        guard let text = model.setupInstructions(for: chat, participant: participant) else {
            feedback = "Choose an agent in this chat."
            return
        }
        NSPasteboard.general.clearContents()
        feedback = NSPasteboard.general.setString(text, forType: .string) ? "Instructions copied" : "Couldn’t copy instructions."
    }
}

struct ConversationView: View {
    @EnvironmentObject private var model: InboxModel
    @EnvironmentObject private var router: Router
    let chat: ChatView
    @State var focusedMessage: String? = nil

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
        .onExitCommand {
            if focusedMessage != nil { focusedMessage = nil }
            else { model.setReply(nil, for: chat.id) }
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
            if model.loadingHistory && model.messages.isEmpty {
                ProgressView("Opening conversation…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.messages.isEmpty {
                VStack(spacing: 14) {
                    Spacer(minLength: 16)
                    Image(systemName: "bubble.left.and.bubble.right").font(.system(size: 32)).foregroundStyle(Theme.brand)
                    Text(chat.phase == .connected ? "Ready for a first exchange" : "No messages").font(.title2.weight(.semibold))
                    if chat.phase == .connected {
                        Text("Give your agent the instructions for this chat. You can edit the suggested message before sending it.")
                            .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 400)
                        AgentSetupAction(chat: chat)
                        Button("Use suggested first message") {
                            if model.draft(for: chat.id).isEmpty {
                                model.setDraft("Please say hello and confirm you can read this chat.", for: chat.id)
                            }
                        }.disabled(!model.draft(for: chat.id).isEmpty)
                        Text("Connecting opens the chat. Your agent starts when you ask it to.")
                            .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 400)
                    }
                    Spacer(minLength: 16)
                }.padding(20).frame(maxWidth: .infinity)
            } else {
                ZStack {
                    MessageList(messages: model.messages, chat: chat, covered: router.sheet != nil || focusedMessage != nil,
                                openExchange: { model.stopReading(); focusedMessage = $0 })
                        .opacity(focusedMessage == nil ? 1 : 0)
                        .allowsHitTesting(focusedMessage == nil).accessibilityHidden(focusedMessage != nil)
                    if let focusedMessage {
                        FocusedExchangeView(chat: chat, focus: focusedMessage, covered: router.sheet != nil) {
                            model.stopReading()
                            self.focusedMessage = nil
                        }
                    }
                }
            }
            if chat.phase == .connected {
                Divider()
                if model.offline {
                    Label("Can't reach the mailbox. Messages are saved and will send when it's back.", systemImage: "wifi.slash")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.top, 8)
                }
                if let target = model.replyTarget(for: chat.id) {
                    HStack {
                        Label(model.messages.first(where: { $0.id == target }).map { "Replying to \(Presentation.authorLabel($0, chat: chat)): \($0.body)" } ?? "Replying to an earlier message",
                              systemImage: "arrowshape.turn.up.left")
                            .font(.caption).lineLimit(2)
                        Spacer()
                        Button { model.setReply(nil, for: chat.id) } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.borderless).accessibilityLabel("Cancel quoted reply")
                    }.padding(.horizontal, 18).padding(.top, 10)
                }
                Composer(text: Binding(get: { model.draft(for: chat.id) },
                                       set: { model.setDraft($0, for: chat.id) }),
                         placeholder: focusedMessage != nil ? "Reply as \(chat.local.owner)" : chat.isGroup ? "Message the group as \(chat.local.owner)" : "Message as \(chat.local.owner)",
                         sending: model.sending, focusToken: model.replyTarget(for: chat.id),
                         agents: model.conversationInfos[chat.id]?.agents ?? [], group: chat.group) {
                    let root = focusedMessage.map { ReplyExchange(focusing: $0, in: model.messages).rootID }
                    Task { await model.sendDraft(replyFallback: model.messages.contains(where: { $0.id == root }) ? root : nil) }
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
    @State private var cancelInvitation = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if chat.phase != .waitingForPeer {
                Label(chat.phase == .awaitingConfirmation ? "Compare three words" : Presentation.title(chat), systemImage: icon)
                    .font(.title2.weight(.semibold))
            }
            if let reminder = chat.invitationFor, !reminder.isEmpty, chat.phase != .waitingForPeer {
                Text("Your reminder · \(reminder)").foregroundStyle(.secondary)
                Text("Accepted as \(chat.peer.owner) · Agent \(chat.peer.agent)").fontWeight(.medium)
            }
            if chat.phase != .waitingForPeer, let deadline = chat.invitationDeadline {
                Text("Confirm by \(deadline.formatted(date: .abbreviated, time: .shortened)).")
                    .foregroundStyle(.secondary)
            }
            switch chat.phase {
            case .waitingForPeer:
                VStack(spacing: 16) {
                    ValleyArt().aspectRatio(2.48, contentMode: .fit)
                        .frame(maxWidth: 500)
                    Text(chat.invitationFor.flatMap { $0.isEmpty ? nil : "Waiting for \($0) to join" } ?? "Waiting for someone to join")
                        .font(.largeTitle.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(chat.canCopyLink == true
                         ? "Share the link privately. When the invitation is accepted, compare three words on both computers."
                         : "Share the file privately. When the invitation is accepted, compare three words on both computers.")
                        .font(.title3).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 420)
                    HStack(spacing: 12) {
                        Button {
                            Task { if chat.canCopyLink == true { await copyLink() } else { await saveAgain() } }
                        } label: {
                            Label(chat.canCopyLink == true ? (copied ? "Link Copied" : "Copy Invitation Link") : "Save Invitation File…",
                                  systemImage: copied ? "checkmark" : chat.canCopyLink == true ? "link" : "doc")
                            .fontWeight(.semibold)
                            .padding(.horizontal, 8)
                        }
                        .buttonStyle(InvitationAction())
                        Menu {
                            if chat.canCopyLink == true { Button("Save Invitation File…") { Task { await saveAgain() } } }
                            Button("Cancel Invitation…", role: .destructive) { cancelInvitation = true }
                        } label: { Label("More", systemImage: "ellipsis.circle").labelStyle(.iconOnly) }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .font(.title2).help("More invitation options")
                    }.disabled(working)
                    GuestSetupAction()
                    if let deadline = chat.invitationDeadline {
                        Text("Confirm by \(deadline.formatted(date: .abbreviated, time: .shortened))")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
                .multilineTextAlignment(.center)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
                .task(id: copied) {
                    guard copied else { return }
                    try? await Task.sleep(for: .seconds(3))
                    if !Task.isCancelled { copied = false }
                }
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
                    Text("Compare the words on both computers, on a call or in person. Do they match exactly?")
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
                    Text("Check the names, then compare the words on both computers.")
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
        .confirmationDialog("Cancel this invitation?", isPresented: $cancelInvitation) {
            Button("Cancel Invitation", role: .destructive) { Task { await model.disconnect(chat.id) } }
            Button("Keep Invitation", role: .cancel) {}
        } message: { Text("The invitation will stop working. You can make a new invitation later.") }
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
