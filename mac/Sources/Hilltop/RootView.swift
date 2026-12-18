import SwiftUI
import HilltopCore
import HilltopUpdating

struct RootView: View {
    @EnvironmentObject private var model: InboxModel
    @EnvironmentObject private var router: Router

    @State private var requestedPicker = false

    var body: some View {
        Group {
            if model.startup == .ready {
                NavigationSplitView {
                    Sidebar()
                        .navigationSplitViewColumnWidth(min: 230, ideal: 260, max: 340)
                } detail: {
                    detail.overlay(alignment: .top) { NoticeBanner() }
                }
            } else {
                detail.overlay(alignment: .top) { NoticeBanner() }
            }
        }
        // Finder, Open With or a double-click on a .hilltop file, including on first launch.
        .onOpenURL { url in
            if url.isFileURL {
                requestedPicker = false
                model.openInvitationFile(url)
            } else if LaunchOptions.requestsInvitationPicker(url), router.sheet == nil {
                requestedPicker = true
                presentOpenedInvitation()
            }
        }
        .onChange(of: model.openedInvitation?.id) { _, _ in presentOpenedInvitation() }
        .onChange(of: router.sheet) { _, _ in presentOpenedInvitation() }
        .onChange(of: model.startup) { _, _ in presentOpenedInvitation() }
        .sheet(item: $router.sheet) { sheet in
            switch sheet {
            case .invite: InviteSheet()
            case .accept: AcceptSheet()
            case .newGroup: NewGroupSheet()
            case .connection(let id): ConnectionSheet(chatID: id)
            }
        }
        .toolbar {
            if model.isolated {
                ToolbarItem(placement: .status) {
                    Tag(text: "Test state", color: .orange)
                        .help("Launched with --state. Nothing here touches your real Hilltop conversations.")
                }
            }
        }
    }

    /// Shows an opened invitation once the app knows whether there's a profile. Waits for any
    /// other sheet the person is using rather than replacing it; an open invitation sheet takes
    /// the new file itself.
    private func presentOpenedInvitation() {
        guard model.openedInvitation != nil || requestedPicker else { return }
        switch model.startup {
        case .loading: return
        case .broken:
            requestedPicker = false
            _ = model.takeOpenedInvitation()
            return
        case .welcome, .ready:
            if router.sheet == nil { requestedPicker = false; router.sheet = .accept }
        }
    }

    @ViewBuilder private var detail: some View {
        switch model.startup {
        case .loading:
            ProgressView("Opening Hilltop…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .broken(let message):
            ProblemView(message: message)
        case .welcome, .ready:
            switch model.selection {
            case .example:
                ExampleConversationView()
            case .chat(let id):
                if let chat = model.chats.first(where: { $0.id == id }) {
                    ConversationView(chat: chat)
                        .id(chat.id)
                } else {
                    EmptyInboxView()
                }
            case nil:
                if model.startup == .welcome { WelcomeView() } else { EmptyInboxView() }
            }
        }
    }
}

struct Sidebar: View {
    @EnvironmentObject private var model: InboxModel
    @EnvironmentObject private var router: Router
    @EnvironmentObject private var updates: UpdateController

    @State private var search = ""
    @State private var closed = false

    private var filtered: [ChatView] { InboxPresentation.search(model.chats, query: search) }

    var body: some View {
        let matches = filtered
        let invitations = matches.filter { InboxPresentation.section($0) == .invitations }
        let chats = matches.filter { InboxPresentation.section($0) == .chats }
        let history = matches.filter { InboxPresentation.section($0) == .closed }
        List(selection: $model.selection) {
            if matches.isEmpty {
                Text(search.isEmpty ? "No chats yet" : "No matching chats").foregroundStyle(.secondary)
            }
            if !invitations.isEmpty {
                Section(isExpanded: search.isEmpty ? $model.invitationsExpanded : .constant(true)) {
                    ForEach(invitations) { chat in
                        ChatRow(chat: chat).tag(InboxModel.Selection.chat(chat.id)).id("invitation-" + chat.id)
                    }
                } header: {
                    Text("Invitations (\(invitations.count))")
                }
            }
            if !chats.isEmpty {
                Section("Chats") {
                    ForEach(chats) { chat in
                        ChatRow(chat: chat).tag(InboxModel.Selection.chat(chat.id)).id("chat-" + chat.id)
                    }
                }
            }
            if !history.isEmpty {
                Section {
                    DisclosureGroup("Closed", isExpanded: $closed) {
                        ForEach(history) { chat in
                            ChatRow(chat: chat).tag(InboxModel.Selection.chat(chat.id)).id("closed-" + chat.id)
                        }
                    }
                }
            }
        }
        .searchable(text: $search, placement: .sidebar, prompt: "Name or title")
        .remember($search, .search)
        .onChange(of: search) { _, text in if !text.isEmpty { closed = true } }
        .listStyle(.sidebar)
        // Keep the native selection tall enough for both lines as the same
        // conversation moves from Invitations to Chats.
        .environment(\.defaultMinListRowHeight, 44)
        .onChange(of: model.selection) { _, new in
            if new == .example, model.example == nil {
                Task { await model.openExampleConversation() }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if model.startup == .ready {
                ProfileFooter()
            }
        }
        .toolbar {
            ToolbarItem {
                Menu {
                    Button("Invite Someone…") { router.sheet = .invite }
                    Button("Paste Invitation Link") { model.openPastedInvitation(InvitationClipboard.paste()) }
                    Button("Open Invitation…") { model.chooseInvitation() }
                    Divider()
                    Button("Start a Project Group…") { router.sheet = .newGroup }
                } label: {
                    Label("New Connection", systemImage: "plus")
                }
                .disabled(model.startup != .ready || updates.busy)
                .help("Invite someone, open an invitation or start a project group")
            }
        }
    }
}

struct ChatRow: View {
    let chat: ChatView

    var body: some View {
        HStack(spacing: 10) {
            if chat.isGroup {
                GroupBadge().frame(width: 38, height: 36)
            } else if chat.peer.agent.isEmpty {
                ZStack(alignment: .bottomTrailing) {
                    Avatar(name: chat.local.agent, speaker: .myAgent, size: 30)
                    Image(systemName: "envelope.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.brand)
                        .background(Circle().fill(Color(nsColor: .controlBackgroundColor)).padding(1))
                        .offset(x: 3, y: 2)
                }
                .frame(width: 38, height: 36)
            } else {
                ZStack {
                    Avatar(name: chat.peer.agent, speaker: .theirAgent, size: 26)
                        .offset(x: 7, y: 6)
                    Avatar(name: chat.local.agent, speaker: .myAgent, size: 26)
                        .offset(x: -5, y: -4)
                }
                .frame(width: 38, height: 36)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(Presentation.title(chat))
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                Text(rowSubtitle)
                    .font(.caption)
                    .fontWeight(chat.phase == .invited ? .semibold : .regular)
                    .foregroundStyle(chat.phase == .invited ? Theme.brand : .secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if (chat.unreadCount ?? 0) > 0 {
                Circle().fill(Theme.brand).frame(width: 7, height: 7)
                    .accessibilityLabel("\(chat.unreadCount ?? 0) unread for you")
            }
        }
        .padding(.vertical, 3)
        .help("\(Presentation.title(chat))\nYour agent · \(chat.local.agent)\n\(rowSubtitle)")
        .accessibilityElement(children: .combine)
    }

    private var rowSubtitle: String {
        if chat.phase == .waitingForPeer, chat.invitationFor?.isEmpty == false { return "From " + chat.local.agent }
        if chat.isGroup, chat.phase != .connected { return Presentation.groupPhaseLabel(chat) }
        if chat.phase == .connected {
            return chat.queued > 0 ? "\(chat.queued) waiting to send" : Presentation.subtitle(chat)
        }
        return Presentation.phaseLabel(chat.phase)
    }
}

struct ProfileFooter: View {
    @EnvironmentObject private var model: InboxModel

    var body: some View {
        HStack(spacing: 8) {
            Avatar(name: model.profile.owner, speaker: .me, size: 24)
            VStack(alignment: .leading, spacing: 0) {
                Text(model.profile.owner).font(.callout.weight(.medium))
                Text("Default agent · \(model.profile.agent)").font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            if let issue = model.liveDeliveryIssue {
                Button { Task { await model.syncAll(userInitiated: true) } } label: {
                    Image(systemName: "exclamationmark.circle")
                }
                .buttonStyle(.plain)
                .accessibilityLabel(issue)
                .help(issue)
            } else if model.offline {
                Image(systemName: "wifi.slash")
                    .foregroundStyle(.secondary)
                    .help("Can't reach the mailbox. Messages are saved and will send when it's back.")
                    .accessibilityLabel("Offline")
            } else if model.syncing {
                ProgressView().controlSize(.small)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }
}

struct NoticeBanner: View {
    @EnvironmentObject private var model: InboxModel

    var body: some View {
        if let notice = model.notice {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
                Text(notice).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button {
                    model.notice = nil
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Dismiss")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .shadow(color: .black.opacity(0.08), radius: 8, y: 2)
            .padding(12)
            .frame(maxWidth: 560)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { model.noticeFrame = $0 }
            .onDisappear { model.noticeFrame = .zero }
            .transition(.move(edge: .top).combined(with: .opacity))
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isStaticText)
        }
    }
}

struct ProblemView: View {
    @EnvironmentObject private var model: InboxModel
    let message: String
    @State private var retrying = false

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "wrench.and.screwdriver")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Text("Hilltop needs a repair").font(.title2.weight(.semibold))
            Text(message)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 420)
            HStack(spacing: 10) {
                Button("Try Again") {
                    guard !retrying else { return }
                    retrying = true
                    Task {
                        await model.start()
                        model.startAutoSync()
                        retrying = false
                    }
                }
                .disabled(retrying)
                if retrying { ProgressView().controlSize(.small) }
            }
            .padding(.top, 4)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct EmptyInboxView: View {
    @EnvironmentObject private var model: InboxModel
    @EnvironmentObject private var router: Router

    var body: some View {
        VStack(spacing: 16) {
            Spacer(minLength: 16)
            ValleyArt()
                .aspectRatio(2.48, contentMode: .fit)
                .frame(maxWidth: 440)
            VStack(spacing: 10) {
                Text(model.chats.isEmpty ? "Start a shared conversation" : "Pick a conversation")
                    .font(.title2.weight(.semibold))
                Text(model.chats.isEmpty
                     ? "Invite a friend with a private link, or paste an invitation link they sent you."
                     : "Choose a conversation on the left, or start a new one.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: 440)
                HStack(spacing: 12) {
                    Button("Invite Someone…") { router.sheet = .invite }
                        .buttonStyle(InvitationAction())
                    Button("Paste Invitation Link") {
                        model.openPastedInvitation(InvitationClipboard.paste())
                    }
                    .controlSize(.large)
                }
                .padding(.top, 6)
            }
            .padding(.horizontal, 32)
            Spacer(minLength: 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
