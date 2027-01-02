#if os(macOS)
import QuickLook
import SwiftUI

/// The whole window.
public struct MainWindow: View {
    @Bindable var store: ChatStore
    public init(store: ChatStore) { self.store = store }
    public var body: some View { Content(store: store).modifier(Themed()).environment(store).environment(\.textStep, store.keep.textStep) }

    private struct Content: View {
        @Environment(\.theme) private var theme
        @Bindable var store: ChatStore
        @Environment(\.motion) private var motion

        var body: some View {
            ZStack {
                screen.disabled(store.movie != nil).accessibilityHidden(store.viewing != nil || store.marking != nil || store.movie != nil)
                if let (message, file) = store.viewed { PictureViewer(store: store, message: message, file: file).transition(.opacity).accessibilityHidden(store.marking != nil) }
                if let movie = store.movie { MovieViewer(store: store, movie: movie).id(movie.id) }
                if let marking = store.marking { MarkUpView(store: store, marking: marking).id(ObjectIdentifier(marking)).transition(.identity) }
            }
                .animation(store.viewing?.from == nil ? motion.quick : nil, value: store.viewing == nil)
                .quickLookPreview(Bindable(store.files).looking)
                .animation(motion.quick, value: store.joining != nil)
                .animation(motion.quick, value: store.arrivalMode != nil)
                .animation(motion.quick, value: store.isNew)
                .sheet(item: $store.makingReaction) { PictureCrop(store: store, draft: $0).modifier(Themed()) }
                .sheet(item: $store.memberPage) { page in
                    MemberProfile(store: store, page: page).modifier(Themed()).environment(\.textStep, store.keep.textStep)
                }
                .modifier(AsksToDelete(store: store))
                .sheet(isPresented: $store.pendingPairingSheet) {
                    SignInSheet(store: store, startsWithPairing: true) {
                        store.cancelPairingJoin()
                        store.pendingPairingSheet = false
                    }
                    .modifier(Themed())
                }
                .sheet(isPresented: Binding { store.starting || store.startingIn != nil || store.browsingIn != nil || store.adding != nil } set: { if !$0 { store.starting = false; store.startingIn = nil; store.browsingIn = nil; store.adding = nil } }) {
                    Group {
                        if store.starting { NewGroupSheet(store: store) } else if let group = store.group(store.startingIn) { NewChatSheet(store: store, group: group).id(group.id) }
                        else if let group = store.group(store.browsingIn) { BrowseChats(store: store, group: group) }
                        else if let adding = store.adding { AddPeopleSheet(store: store, adding: adding).id(adding.place) }
                    }.modifier(Themed()).environment(\.textStep, store.keep.textStep)
                }
        }

        @ViewBuilder private var screen: some View {
            if let joining = store.joining { JoinView(store: store, joining: joining) } else {
                switch store.phase {
                case .loading: Color(theme.page)
                case .failed(let why):
                    VStack(spacing: 16) {
                        Text(why).font(theme.type.control).foregroundStyle(Color(theme.ink)).multilineTextAlignment(.center).frame(maxWidth: 380)
                        Button("Try Again") { Task { await store.load() } }.buttonStyle(ActionButton())
                    }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(theme.page))
                case .ready:
                    if let mode = store.arrivalMode, store.isNew {
                        AlreadyUseView(store: store, mode: mode)
                    } else if store.isNew {
                        StartView(store: store)
                    } else {
                        chats
                    }
                }
            }
        }

        private var chats: some View {
            HStack(spacing: 0) {
                Sidebar(store: store)
                if let chat = store.selected {
                    ChatView(store: store, chat: chat)
                        // At once. Fading would draw and measure the chat you left too.
                        .id(chat.id).transition(.identity)
                } else { Color(theme.page) }
            }
            .animation(motion.slide, value: store.keep.sidebarCollapsed)
        }
    }
}

extension ChatStore {
    /// Makes text one step bigger or smaller. False when it's as far as it goes.
    @discardableResult public func stepText(_ way: Int) -> Bool {
        guard let next = SystemType.shared.type.next(way, from: keep.textStep) else { return false }
        keep.textStep = next
        return true
    }
}

private struct TextSizeButton: View {
    let store: ChatStore, title: String, way: Int
    var body: some View {
        Button(title) { store.stepText(way) }.disabled(SystemType.shared.type.next(way, from: store.keep.textStep) == nil)
    }
}

/// Menu commands. Everything in the window can be reached from here or from the keyboard.
public struct ChatCommands: Commands {
    @Bindable var store: ChatStore
    public init(store: ChatStore) { self.store = store }
    @Environment(\.openWindow) private var openWindow
    private var chat: Chat? { store.joining == nil ? store.selected : nil }
    private var active: Bool { chat?.isActive == true }

    public var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Chat") { openWindow(id: "main"); store.beginStarting() }.keyboardShortcut("n").disabled(store.phase != .ready)
            Button("New Group") { openWindow(id: "main"); store.beginGroup() }.keyboardShortcut("n", modifiers: [.command, .shift]).disabled(store.phase != .ready || store.isNew)
            Button("Join with a Link…") { openWindow(id: "main"); store.beginJoining() }.keyboardShortcut("o").disabled(store.phase != .ready)
        }
        CommandGroup(replacing: .saveItem) {
            // It replaces Close too, so that comes back with it.
            Button("Close") { NSApp.keyWindow?.performClose(nil) }.keyboardShortcut("w")
            Button("Save to Downloads") { if let (message, file) = store.viewed { store.saveToDownloads(file, of: message) } }.keyboardShortcut("s").disabled(store.viewed == nil)
        }
        CommandGroup(after: .pasteboard) {
            Divider()
            Button("Search") { search() }.keyboardShortcut("f").disabled(!canSearch)
        }
        CommandGroup(before: .sidebar) {
            Button(store.keep.sidebarCollapsed ? "Expand Sidebar" : "Collapse Sidebar") {
                openWindow(id: "main")
                store.keep.sidebarCollapsed.toggle()
            }
            .keyboardShortcut("s", modifiers: [.command, .control])
            .disabled(store.phase != .ready || store.isNew || store.joining != nil)
            Divider()
            TextSizeButton(store: store, title: "Make Text Bigger", way: 1).keyboardShortcut("+")
            TextSizeButton(store: store, title: "Make Text Smaller", way: -1).keyboardShortcut("-")
            Button("Actual Size") { store.keep.textStep = 0 }.keyboardShortcut("0").disabled(store.keep.textStep == 0)
            Divider()
        }
        CommandMenu("Chat") {
            // With words selected in the message box, ⌘K makes them a link.
            Button("Go To…") { search() }.keyboardShortcut(store.formatting?.takesLink == true ? nil : KeyboardShortcut("k")).disabled(!canSearch)
            Divider()
            Button("Attach Files…") { openWindow(id: "main"); store.chooseFiles() }.keyboardShortcut("a", modifiers: [.command, .shift]).disabled(!active)
            Button("Make Reaction…") {
                if let (message, file) = store.viewed { store.makeReaction(file, of: message, in: store.viewing?.thread) }
            }.disabled(store.viewed.map { !store.canMakeReaction($0.file, of: $0.message) } ?? true)
            Button("Mark Up Picture") { openWindow(id: "main"); store.markUpPicture() }.keyboardShortcut("m", modifiers: [.command, .shift]).disabled(!store.canMarkUpPicture)
            Button("Reply in Thread") { openWindow(id: "main"); store.replyToPrevious() }.keyboardShortcut("r").disabled(!active)
            Button("Edit Last Message") { openWindow(id: "main"); store.editLast(in: store.thread) }.disabled(!active || !store.canEditLast)
            Menu("React to Newest Message") {
                if let newest = store.newest { ArtChoices(store: store, message: newest, thread: store.thread) }
                ForEach(Message.quickEmoji, id: \.self) { emoji in Button(emoji) { openWindow(id: "main"); if let newest = store.newest { store.react(emoji, to: newest, in: store.thread) } } }
            }.disabled(!active || store.newest == nil)
            Button("Go to New Replies") { openWindow(id: "main"); Task { await store.openNewReplies() } }
                .keyboardShortcut("t", modifiers: [.command, .shift]).disabled(!store.hasNewReplies)
            Button("Close Thread") { store.closeThread() }.disabled(chat == nil || store.thread == nil)
            Divider()
            Button("Add People…") { add() }.keyboardShortcut("i", modifiers: [.command, .shift]).disabled(!active)
            Button("Bring an Agent…") { add(agents: true) }.keyboardShortcut("b", modifiers: [.command, .shift]).disabled(!active)
            Button(store.showsInfo ? "Hide Chat Info" : "Show Chat Info") { openWindow(id: "main"); store.showsInfo.toggle(); store.showsGroup = false }.keyboardShortcut("i", modifiers: [.command, .option]).disabled(chat == nil)
            Divider()
            Toggle(AgentsWait.title, isOn: Binding { chat?.agentsPaused == true && chat?.hasAgents == true } set: { on in if let chat { store.setPaused(chat.id, on) } })
                .keyboardShortcut("p", modifiers: [.command, .shift]).disabled(chat?.hasAgents != true)
            Button(chat?.isPinned == true ? "Unpin Chat" : "Pin Chat") { if let chat { store.setPinned(chat.id, !chat.isPinned) } }.disabled(!active && chat?.isPinned != true)
            Button(chat?.isUnread == true ? "Mark as Read" : "Mark as Unread") { if let chat { store.setRead(chat.id, chat.isUnread) } }
                .keyboardShortcut("u", modifiers: [.command, .shift]).disabled(!active)
            Divider()
            Button("Previous Chat") { store.step(-1) }.keyboardShortcut("[", modifiers: [.command, .shift]).disabled(store.chats.count < 2)
            Button("Next Chat") { store.step(1) }.keyboardShortcut("]", modifiers: [.command, .shift]).disabled(store.chats.count < 2)
            Divider()
            Button("Browse Chats…") { if let group { openWindow(id: "main"); store.browse(group.id) } }.keyboardShortcut("b", modifiers: [.command, .option]).disabled(group?.isActive != true)
            Button("Group Info") { if let group { openWindow(id: "main"); store.showInfo(ofGroup: group.id) } }.disabled(group == nil)
            Divider()
            Button("Leave Chat") { Task { await store.leave() } }.disabled(!active || chat.map(store.isGeneral) == true)
        }
    }
    private var group: ChatGroup? { chat.flatMap(store.group(of:)) }
    private var canSearch: Bool { store.phase == .ready && !store.isNew && store.joining == nil }
    private func search() { openWindow(id: "main"); store.beginSearch() }
    private func add(agents: Bool = false) {
        guard let chat else { return }
        openWindow(id: "main")
        store.add(to: chat, agents: agents)
    }
}
#endif
