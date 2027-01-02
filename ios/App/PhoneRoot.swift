import QuickLook
import SwiftUI
import UIKit

/// The whole app: the list of chats, with one open on top of it.
struct PhoneRoot: View {
    @Environment(\.theme) private var theme
    @Environment(\.motion) private var motion
    @Bindable var store: ChatStore

    var body: some View {
        ZStack {
            Color(theme.page).ignoresSafeArea()
            switch store.phase {
            case .loading: EmptyView()
            case .failed(let why):
                VStack(spacing: 20) {
                    Text(why).foregroundStyle(Color(theme.ink)).multilineTextAlignment(.center)
                    Button { Task { await store.load() } } label: { Text("Try Again").fontWeight(.semibold).padding(.horizontal, 12) }
                        .modifier(FloatingButton(primary: true))
                }.padding(32)
            case .ready:
                if store.isNew { Arrive(store: store).transition(.opacity) } else { ChatList(store: store).transition(.opacity).accessibilityHidden(store.marking != nil) }
            }
            if let marking = store.marking { MarkUpView(store: store, marking: marking).id(ObjectIdentifier(marking)).transition(.identity) }
        }
        .animation(motion.quick, value: store.isNew)
        .background(Dressed(appearance: store.keep.appearance))
        .environment(store)
        .fullScreenCover(item: $store.movie) { movie in MovieViewer(store: store, movie: movie) }
        .quickLookPreview(Bindable(store.files).looking)
    }
}

private struct ChatList: View {
    #if DEBUG
    private static let startsInSettings = ProcessInfo.processInfo.environment["HILLTOP_SCENE"]?.hasPrefix("settings") == true
    #else
    private static let startsInSettings = false
    #endif
    @Environment(\.theme) private var theme
    @Environment(\.motion) private var motion
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.verticalSizeClass) private var height
    @Bindable var store: ChatStore

    @State private var settings = Self.startsInSettings
    @State private var pendingJoinLink: String?
    /// The chat you're asked about before you leave it from its menu.
    @State private var leaving: Chat?
    @State private var leavingGroup: ChatGroup?

    /// Whether the layout the list last got its place on the screen in was wide. A list first built behind a chat gets a wrong one on iOS 26, and once you go back, taps miss its rows.
    @State private var placed: Bool?
    private var isPlaced: Bool { placed == isWide }
    /// There is room for the list and a chat beside each other. It follows the window, which can change size on an iPad. An iPhone on its side is too low for it.
    private var isWide: Bool { width == .regular && height == .regular }
    /// What the list sits on. Beside a chat it has a color of its own, as on the Mac.
    private var ground: Color { Color(isWide ? theme.sidebar : theme.page) }
    private enum Step: Hashable { case chat(Chat.ID), thread(Message.ID, in: Chat.ID) }
    /// What is on top of the list. The stack has its own copy. When it was worked out from the store each time, iOS sometimes missed what opened just as the list appeared.
    @State private var steps: [Step] = []
    @FocusState private var searching: Bool
    @State private var showingSearch = false
    private var open: [Step] {
        guard let chat = store.selection else { return [] }
        return [.chat(chat)] + (store.thread.map { [.thread($0, in: chat)] } ?? [])
    }
    private var arriving: Binding<Bool> {
        Binding { store.starting || store.joining != nil || store.startingIn != nil || store.browsingIn != nil || store.groupPage != nil || store.adding != nil && !store.showsInfo } set: {
            if !$0 { store.move() }
        }
    }
    /// On a narrow screen everything is on top of the list, once that has its place.
    private var onList: Binding<[Step]> { Binding { isPlaced ? steps : [] } set: { if isPlaced { steps = $0 } } }
    /// On a wide one the chat is beside the list, and only a thread is on top of the chat.
    private var onChat: Binding<[Step]> { Binding { Array(steps.dropFirst()) } set: { steps = steps.prefix(1) + $0 } }

    var body: some View {
        Group {
            if isWide {
                NavigationSplitView(columnVisibility: .constant(.all)) { list.toolbar(removing: .sidebarToggle) } detail: {
                    NavigationStack(path: onChat) {
                        Group {
                            if let chat = steps.first { screen(chat).id(chat) } else {
                                ContentUnavailableView { Label { Text("Choose a Chat") } icon: { Image(systemName: "message").foregroundStyle(Color(theme.secondary)) }.foregroundStyle(Color(theme.secondary)) }.background(Color(theme.page).ignoresSafeArea())
                            }
                        }
                        .navigationDestination(for: Step.self, destination: screen)
                    }
                }
                .navigationSplitViewStyle(.balanced)
            } else {
                NavigationStack(path: onList) { list.navigationDestination(for: Step.self, destination: screen) }
            }
        }
        .onChange(of: open) {
            if !open.isEmpty { settings = false }
            if isPlaced, steps != open {
                // Close the chat's keyboard before pushing a thread, so iOS does not bring it back over the message box on the way back.
                if open.count > steps.count, !steps.isEmpty {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                }
                // A picture on its way back to a thread finds it there already. The stack slides whatever the transaction says, and takes the keyboard with it.
                if store.marking != nil {
                    UIView.setAnimationsEnabled(false)
                    Task { try? await Task.sleep(for: .milliseconds(50)); UIView.setAnimationsEnabled(true) }
                }
                steps = open
            }
        }
        // Going back, with the button or a swipe.
        .onChange(of: steps) {
            guard steps != open else { return }
            if steps.isEmpty { store.selection = nil } else if steps.count == 1 { store.closeThread() }
        }
        // ⌘K. A chat on top of the list goes first, and the field can't take the keyboard until it has.
        .task(id: store.wantsSearch) {
            guard store.wantsSearch else { return }
            settings = false
            if !isWide { store.selection = nil }
            for _ in 0..<50 where !searching { searching = true; try? await Task.sleep(for: .milliseconds(20)) }
            store.wantsSearch = false
        }
        .overlay { if !isPlaced, store.selection != nil { Color(theme.page).ignoresSafeArea() } }
        .sheet(item: $store.memberPage) { page in
            MemberProfile(store: store, page: page).presentationDetents(type.isAccessibilitySize ? [.large] : [.height(660), .large])
        }
        .sheet(isPresented: $settings, onDismiss: openPendingJoinLink) {
            PhoneSettings(store: store) { link in
                pendingJoinLink = link
                settings = false
            }
        }
        // Asked here, because a row can move or go while the question is up.
        .alert("Leave \(leaving?.title ?? "")?", isPresented: Binding { leaving != nil } set: { if !$0 { leaving = nil } }, presenting: leaving) { chat in
            Button("Leave Chat", role: .destructive) { Task { await store.leave(chat.id) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text(store.wayBack(to: $0) ?? "") }
        // iOS shows one sheet at a time. A link you tapped matters more than what was left open.
        .onChange(of: store.joining != nil) { _, joining in if joining { settings = false; store.showsInfo = false; store.adding = nil } }
        .onChange(of: store.pendingPairingSheet) { _, pending in if pending { settings = false; store.showsInfo = false; store.adding = nil } }
        .sheet(isPresented: arriving) {
            Group {
                if store.starting { NewGroupSheet(store: store) }
                else if let group = store.group(store.startingIn) { NewChatSheet(store: store, group: group).id(group.id) }
                else if let group = store.group(store.browsingIn) { BrowseChats(store: store, group: group) }
                else if let group = store.group(store.groupPage) { PhoneInfo(store: store, group: group).id(group.id) }
                else if let adding = store.adding { AddPeopleSheet(store: store, adding: adding).id(adding.place) }
                else { Arrive(store: store) }
            }.interactiveDismissDisabled(store.isStarting || store.joining?.busy == true)
        }
        .modifier(AsksToLeaveGroup(store: store, leaving: $leavingGroup))
        .modifier(AsksToDelete(store: store))
        .sheet(isPresented: $store.pendingPairingSheet, onDismiss: {
            store.cancelPairingJoin()
            openPendingJoinLink()
        }) {
            PhoneSignInSheet(store: store, startsWithPairing: true) { link in
                pendingJoinLink = link
                store.pendingPairingSheet = false
            }
        }
    }

    private func openPendingJoinLink() {
        guard let link = pendingJoinLink else { return }
        pendingJoinLink = nil
        Task { await store.open(link: link) }
    }

    @ViewBuilder private func screen(_ step: Step) -> some View {
        switch step {
        case .chat(let id): PhoneChat(store: store, id: id)
        case .thread(let thread, let id): PhoneThread(store: store, id: id, thread: thread)
        }
    }

    /// Nothing found, and not still looking.
    private var nothing: Bool { store.isSearching && store.visibleChats.isEmpty && store.found?.messages.isEmpty == true }
    private func heading(_ text: String) -> some View {
        Text(text).font(.detail.weight(.medium)).foregroundStyle(Color(theme.secondary)).accessibilityAddTraits(.isHeader)
            .listRowSeparator(.hidden).listRowBackground(ground).listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 0, trailing: 16))
    }

    private func asks(_ row: some View) -> some View {
        row.listRowSeparator(.hidden).listRowBackground(ground).listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
    }

    /// One line, close to the next.
    private func isLine(_ line: ChatLine) -> Bool { if case .chat = line { false } else { true } }
    private func more(_ words: String, act: @escaping () -> Void) -> some View {
        MoreChats(words: words, act: act).listRowSeparator(.hidden).listRowBackground(ground).listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
    }
    /// What a swipe does to a chat, or to a group that is one.
    private func swipes(_ row: some View, _ chat: Chat?) -> some View {
        row.swipeActions(edge: .leading) {
            if let chat, chat.isActive {
                Button(chat.isUnread ? "Mark as Read" : "Mark as Unread", systemImage: chat.isUnread ? "message" : "message.badge") { store.setRead(chat.id, chat.isUnread) }
                    .tint(Color(theme.button))
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: chat?.isActive == true) {
            if let chat {
                if chat.isActive {
                    Button(chat.isPinned ? "Unpin" : "Pin", systemImage: chat.isPinned ? "pin.slash" : "pin") { store.setPinned(chat.id, !chat.isPinned) }
                        .tint(Color(theme.button))
                } else if !store.isGeneral(chat) {
                    // Its symbol is white in the dark too, which needs the deeper red.
                    Button("Delete", systemImage: "trash", role: .destructive) { Task { await store.forget(chat.id) } }.tint(Color(Theme.light.alert))
                }
            }
        }
    }
    private var list: some View {
        let lines = store.lines
        return List {
            if store.isOffline {
                Label("Not connected. Trying again…", systemImage: "wifi.slash").font(.secondaryText).foregroundStyle(Color(theme.secondary))
                    .listRowSeparator(.hidden).listRowBackground(ground)
            }
            if showingSearch, !store.isSearching, !store.draftPlaces.isEmpty {
                Button { store.showsDrafts.toggle() } label: {
                    Label("Drafts", systemImage: "doc.text").foregroundStyle(Color(theme.accent))
                }
                .accessibilityValue(store.showsDrafts ? "Expanded" : "Collapsed")
                .listRowSeparator(.hidden).listRowBackground(ground)
                if store.showsDrafts {
                    DraftRows(store: store) { showingSearch = false }
                        .listRowSeparator(.hidden).listRowBackground(ground)
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                }
            }
            if !store.isSearching {
                ForEach(store.invitations) { asks(InvitationRow(store: store, invitation: $0)) }
                if store.asksAboutInvitations { asks(AskAboutInvitations(store: store)) }
            }
            if store.isSearching, !store.visibleChats.isEmpty { heading("Chats") }
            ForEach(lines) { line in
              switch line {
              case .group(let group, let only):
                let selected = isWide && only != nil && only?.id == store.selection
                swipes(GroupLine(store: store, group: group, only: only, selected: selected) { leavingGroup = group }, only)
                    .listRowSeparator(.hidden).listRowBackground(RowBackground(selected: selected, ground: ground))
                    .listRowInsets(EdgeInsets(top: line.id == lines.first?.id ? 0 : 8, leading: 16, bottom: 0, trailing: 4))
              case .folded(let group, let count): more(MoreChats.hidden(count)) { store.toggle(group) }
              case .joinable(let group, let count): more(MoreChats.joinable(count)) { store.browse(group.id) }
              case .people: heading("People").listRowInsets(EdgeInsets(top: lines.first?.id == line.id ? 8 : 20, leading: 16, bottom: 4, trailing: 16))
              case .chat(let chat, _), .inGroup(let chat, _), .person(let chat, _):
                let selected = isWide && chat.id == store.selection
                let behind = selected ? Color(theme.selection) : ground
                swipes(Button { store.openFromList(chat.id) } label: {
                    switch line {
                    case .inGroup: GroupedChatRow(chat: chat, behind: behind).contentShape(Rectangle())
                    case .person(_, let group): GroupedChatRow(chat: chat, behind: behind, isPerson: true, group: group?.title).contentShape(Rectangle())
                    default: ChatRow(chat: chat, group: store.groupTitle(beside: chat), selected: selected, behind: behind, now: store.now(), line: store.who(in: chat))
                    }
                }
                    .modifier(SpokenLine(line: line, chat: chat, selected: selected))
                    .contextMenu { ChatChoices(store: store, chat: chat) { if store.wayBack(to: chat) == nil { Task { await store.leave(chat.id) } } else { leaving = chat } } }, chat)
                    .listRowSeparator(.hidden).listRowBackground(RowBackground(selected: selected, ground: ground))
                    .listRowInsets(EdgeInsets(top: isLine(line) ? 0 : 8, leading: 16, bottom: isLine(line) ? 0 : 8, trailing: 16))
              }
            }
            if store.isSearching {
                if let found = store.found?.messages, !found.isEmpty {
                    heading("Messages")
                    ForEach(found) { m in
                        let selected = isWide && store.picked == .message(m.id)
                        Button { store.openFound(message: m) } label: { FoundRow(found: m, chat: store.chat(m.chat), group: store.chat(m.chat).flatMap(store.groupTitle(beside:)), now: store.now()) }
                            .accessibilityAddTraits(selected ? .isSelected : [])
                            .listRowSeparator(.hidden).listRowBackground(RowBackground(selected: selected, ground: ground))
                            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                    }
                }
                if !nothing { FoundNote(store: store).listRowSeparator(.hidden).listRowBackground(ground) }
            }
        }
        .onGeometryChange(for: Bool.self) { $0.size.height > 0 } action: { shown in
            guard shown, !isPlaced else { return }
            // Hilltop opens where you left it, so the chat is there without sliding in.
            var still = Transaction(); still.disablesAnimations = true
            withTransaction(still) { placed = isWide; steps = open }
        }
        .listStyle(.plain).scrollContentBackground(.hidden).background(ground)
        // The fade under the title would cover the top of a marked chat.
        .contentMargins(.top, isWide ? 8 : nil, for: .scrollContent)
        // With very large text the search field grows past the room iOS keeps for it.
        .modifier(SolidEdges(page: ground, lift: type.isAccessibilitySize ? 16 : 0))
        .environment(\.defaultMinListRowHeight, 44)
        .animation(motion.slide, value: lines.map(\.id)).animation(motion.slide, value: store.invitations.map(\.id)).animation(motion.slide, value: store.asksAboutInvitations)
        .overlay { if nothing { ContentUnavailableView.search(text: store.query) } }
        .navigationTitle("Hilltop").toolbarTitleDisplayMode(.inline)
        .task(id: store.missingDraftChats) { await store.findDraftChats() }
        .searchable(text: $store.search, isPresented: $showingSearch).searchFocused($searching)
        .onChange(of: showingSearch) { _, shown in if !shown { store.showsDrafts = false } }
        .toolbar {
            // iOS shows nothing in the place of an inline large title, so this stands at its leading edge, and the plain title stays for VoiceOver and the way back.
            ToolbarItem(placement: .topBarLeading) { Wordmark().fixedSize().padding(.leading, isWide ? 8 : 0) }.sharedBackgroundVisibility(.hidden)
            ToolbarItem(placement: .principal) { Color.clear.accessibilityHidden(true) }
            ToolbarItem(placement: .topBarTrailing) {
                Button { settings = true } label: { MemberIcon(name: store.knownIcon ?? "", kind: .person, size: 36, picture: store.profile.picture) }.buttonStyle(.plain).accessibilityLabel("Settings")
            }.sharedBackgroundVisibility(.hidden)
            DefaultToolbarItem(kind: .search, placement: .bottomBar)
            ToolbarSpacer(.fixed, placement: .bottomBar)
            ToolbarItem(placement: .bottomBar) { Button("New Group", systemImage: "square.and.pencil") { store.beginGroup() }.tint(Color(theme.ink)) }
        }
    }
}

/// The name of the app over the list, after the two bubbles from its icon. The whole icon would look like one more group.
private struct Wordmark: View {
    @Environment(\.theme) private var theme
    @ScaledMetric(relativeTo: .largeTitle) private var size = 34
    var body: some View {
        HStack(spacing: size * 0.26) {
            Image("Mark").resizable().scaledToFit().frame(height: size).accessibilityHidden(true)
            Image("Wordmark").resizable().scaledToFit().frame(height: size * 1.18).foregroundStyle(Color(theme.ink)).accessibilityLabel("Hilltop")
        }
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
    }
}

/// What VoiceOver says for a chat on one line. A larger row says it by itself.
private struct SpokenLine: ViewModifier {
    let line: ChatLine, chat: Chat, selected: Bool
    func body(content: Content) -> some View {
        if case .chat = line { content } else {
            content.accessibilityLabel(words).accessibilityValue([chat.spokenLock, chat.spokenUnread].compactMap { $0 }.joined(separator: ", "))
                .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        }
    }
    private var words: String {
        if case .person(_, let group) = line { return [chat.title, group?.title].compactMap { $0 }.joined(separator: ", ") + ". \(chat.line)" }
        return chat.asks == nil ? chat.title : "\(chat.title). \(chat.line)"
    }
}

/// The chat you see beside the list is marked in it.
private struct RowBackground: View {
    @Environment(\.theme) private var theme
    let selected: Bool, ground: Color
    var body: some View {
        ground.overlay { if selected { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(theme.selection)).padding(.horizontal, 8) } }
    }
}

private struct ChatRow: View {
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var type
    let chat: Chat
    /// The group a pinned or found chat is in, since it isn't under its heading.
    let group: String?
    let selected: Bool, behind: Color, now: Date
    /// Instead of what was said last.
    var line: String?

    var body: some View {
        let unread = chat.isUnread
        HStack(alignment: type.isAccessibilitySize ? .top : .center, spacing: 12) {
            ChatIcon(chat: chat, behind: behind, size: 52).opacity(chat.isActive ? 1 : 0.55)
            VStack(alignment: .leading, spacing: 2) {
                if type.isAccessibilitySize { title; time } else {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        title.layoutPriority(0.5)
                        if let group { Text(group).font(.secondaryText).foregroundStyle(Color(theme.secondary)).lineLimit(1) }
                        Spacer(minLength: 4); time
                    }
                }
                HStack(alignment: .top, spacing: 8) {
                    LastLine(chat: chat, instead: line)
                        .lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                    if unread { Circle().fill(Color(theme.accent)).frame(width: 10, height: 10).padding(.top, 5) }
                }
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([chat.title, group].compactMap { $0 }.joined(separator: ", ") + ". \(line ?? chat.line)")
        .accessibilityValue([chat.spokenLock, chat.spokenUnread, chat.isPinned ? "Pinned" : nil].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var title: some View {
        Text(chat.title).font(.heading).foregroundStyle(Color(theme.ink)).lineLimit(type.isAccessibilitySize ? 2 : 1)
    }
    private var time: some View {
        HStack(spacing: 5) {
            if chat.isPinned { Image(systemName: "pin.fill").font(.smallSymbol) }
            Text(ChatTime.brief(chat.lastActivity, now: now)).font(.secondaryText)
        }.foregroundStyle(Color(theme.secondary)).lineLimit(1).fixedSize()
    }
}
