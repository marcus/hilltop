import SwiftUI

enum Metrics {
    static let sidebar: CGFloat = 264, sidebarCollapsed: CGFloat = 96, header: CGFloat = 56, side: CGFloat = 20
    /// Maximum width of a picture mosaic.
    static let icon: CGFloat = 38, gutter: CGFloat = 12, measure: CGFloat = 600, panel: CGFloat = 300
    /// Room at the right of a message for each button that shows with a pointer: one for reacting, one for replying.
    static let beside: CGFloat = 32
    /// A chat narrower than this has room for one of them. With both, the words would get less than 256.
    static let roomy: CGFloat = 256 + icon + gutter + side * 2 + beside * 2
}

#if os(macOS)
struct Sidebar: View {
    @Environment(\.theme) private var theme
    @Environment(\.motion) private var motion
    @Environment(\.offscreen) private var offscreen
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Bindable var store: ChatStore
    @FocusState private var listFocused: Bool
    @FocusState private var searching: Bool

    /// The group you're asked about before you leave it.
    @State private var leaving: ChatGroup?
    /// Only the icons.
    private var collapsed: Bool { store.keep.sidebarCollapsed }

    var body: some View {
        // The day, and not the time, so a row is drawn again only when its chat changes.
        // Folded to icons, a group is one of them, and its chats are in what it opens.
        let lines = store.lines.filter { !collapsed || $0.isTile }, today = Calendar.current.startOfDay(for: store.now())
        // With no pin symbol and no heading on the icons, a line sets the pinned ones apart, and the people.
        let kinds = lines.map { if case .chat = $0 { 0 } else if case .person = $0 { 2 } else { 1 } }
        let apart = collapsed ? Set(zip(lines, zip(kinds, [kinds.first ?? 0] + kinds)).filter { $1.0 != $1.1 }.map(\.0.id)) : []
        VStack(spacing: 0) {
            // The window's own buttons sit at the left of this row, and fill it when only the icons show.
            if collapsed {
                buttons.padding(.top, Metrics.header).padding(.bottom, 12)
            } else {
                HStack { Spacer(); buttons }.padding(.trailing, 16).frame(height: Metrics.header)
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Color(theme.secondary)).accessibilityHidden(true)
                    PlainField(label: "Search", text: $store.search).focused($searching)
                        .onSubmit { store.openPick() }
                        .onKeyPress(.downArrow) { store.movePick(1); return .handled }
                        .onKeyPress(.upArrow) { store.movePick(-1); return .handled }
                        .onExitCommand { store.endSearch() }
                        // A field that has only just been unfolded can't take the keyboard yet, and says nothing about it. So it asks again.
                        .task(id: store.wantsSearch) {
                            guard store.wantsSearch else { return }
                            for _ in 0..<20 where !searching { searching = true; try? await Task.sleep(for: .milliseconds(10)) }
                            store.wantsSearch = false
                        }
                    if store.search.isEmpty, !store.draftPlaces.isEmpty {
                        Button("Drafts") { store.showsDrafts.toggle() }
                            .buttonStyle(.plain).foregroundStyle(Color(theme.accent))
                            .accessibilityValue(store.showsDrafts ? "Expanded" : "Collapsed")
                    } else if !store.search.isEmpty {
                        Button { store.endSearch() } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Color(theme.secondary)).contentShape(Rectangle()) }
                            .buttonStyle(.plain).help("Clear Search").accessibilityLabel("Clear Search")
                    }
                }
                .font(theme.type.control).padding(.horizontal, 12).padding(.vertical, 6).frame(minHeight: 32)
                .background(Color(theme.field), in: Capsule()).padding(.horizontal, 12).padding(.bottom, 12)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: collapsed ? 4 : 2) {
                        if store.showsDrafts, !collapsed, !finds, !store.draftPlaces.isEmpty {
                            DraftRows(store: store) { searching = false }
                        }
                        if !finds {
                            ForEach(store.invitations) { asking in
                                if collapsed { InvitationTile(store: store, invitation: asking) } else { InvitationRow(store: store, invitation: asking).padding(.horizontal, 12).padding(.vertical, 8) }
                            }
                            if store.asksAboutInvitations, !collapsed { AskAboutInvitations(store: store).padding(.horizontal, 12).padding(.vertical, 8) }
                        }
                        if finds, !lines.isEmpty { heading("Chats") }
                        ForEach(lines) { line in
                            if apart.contains(line.id) { Color(theme.divider).frame(width: 28, height: 1).padding(.vertical, 6) }
                            switch line {
                            case .group(let group, let only):
                                Group {
                                    if collapsed { GroupTile(store: store, group: group, only: only) { leaving = group } } else {
                                        GroupLine(store: store, group: group, only: only, selected: only != nil && only?.id == store.selection) { leaving = group }
                                            .overlay { if only != nil, only?.id == store.selection, listFocused { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color(theme.accent), lineWidth: 2) } }
                                            .padding(.top, line.id == lines.first?.id ? 0 : 6)
                                    }
                                }.id(only.map { Pick.chat($0.id) } ?? .chat(line.id))
                            case .inGroup(let chat, _), .chat(let chat, _), .person(let chat, _):
                                row(line, chat, today)
                                    .onTapGesture { open(chat) }
                                    .accessibilityAction { open(chat) }
                                    .contextMenu { ChatChoices(store: store, chat: chat) }
                                    .id(Pick.chat(chat.id))
                            case .folded(let group, let count): MoreChats(words: MoreChats.hidden(count)) { store.toggle(group) }.help("Show Chats")
                            case .joinable(let group, let count): MoreChats(words: MoreChats.joinable(count)) { store.browse(group.id) }.help("Browse Chats")
                            case .people: heading("People").padding(.top, lines.first?.id == line.id ? 0 : 8)
                            }
                        }
                        if finds {
                            if let found = store.found?.messages, !found.isEmpty {
                                heading("Messages")
                                ForEach(found) { m in
                                    FoundRow(found: m, chat: store.chat(m.chat), group: store.chat(m.chat).flatMap(store.groupTitle(beside:)), now: today).padding(.horizontal, 12).padding(.vertical, 8)
                                        .background(store.pick == .message(m.id) ? Color(theme.selection) : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                        .onTapGesture { store.openFound(message: m) }
                                        .accessibilityAction { store.openFound(message: m) }
                                        .accessibilityAddTraits(store.pick == .message(m.id) ? [.isButton, .isSelected] : .isButton)
                                        .id(Pick.message(m.id))
                                }
                            }
                            FoundNote(store: store).padding(.horizontal, 12).padding(.vertical, 16)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .animation(motion.slide, value: lines.map(\.id))
                    .animation(motion.slide, value: store.invitations.map(\.id)).animation(motion.slide, value: store.asksAboutInvitations)
                    .padding(.horizontal, 8).padding(.bottom, 8)
                }
                .onChange(of: store.showsDrafts) { _, shown in if shown { proxy.scrollTo("drafts", anchor: .top) } }
                .onChange(of: store.draftPlaces.isEmpty || collapsed) { _, hidden in if hidden { store.showsDrafts = false } }
                .onChange(of: store.search) { _, words in if !words.isEmpty { store.showsDrafts = false } }
                .focusable(interactions: .edit).focused($listFocused).focusEffectDisabled()
                .onMoveCommand { way in
                    switch way {
                    case .up: store.step(-1, browsing: true)
                    case .down: store.step(1, browsing: true)
                    // As in a list in the Finder. The open chat stays in sight.
                    case .left, .right: if let group = store.selected.flatMap(store.group(of:)), store.only(in: group) == nil, store.keep.folded.contains(group.id) == (way == .right) { store.toggle(group) }
                    @unknown default: break
                    }
                }
                .onKeyPress(.return) { store.browsing = false; return .handled }
                .onChange(of: listFocused) { _, now in if now { store.browsing = true } }
                .onChange(of: store.selection) { _, id in if let id { proxy.scrollTo(Pick.chat(id)) } }
                .onChange(of: store.picked) { _, pick in if let pick { proxy.scrollTo(pick) } }
                .accessibilityElement(children: .contain).accessibilityLabel("Chats")
            }
            if store.isOffline {
                let offline = Label("Not connected. Trying again…", systemImage: "wifi.slash").foregroundStyle(Color(theme.secondary))
                if collapsed {
                    offline.labelStyle(.iconOnly).font(theme.type.toolSymbol).frame(width: 36, height: 36).contentShape(Rectangle())
                        .help("Not connected. Trying again…").padding(.bottom, 8)
                } else {
                    offline.font(theme.type.secondaryText).padding(.vertical, 10).frame(maxWidth: .infinity)
                }
            }
            if store.update.isReady {
                Group {
                    if collapsed {
                        HeaderButton("Restart to Update Hilltop", symbol: "arrow.clockwise") { store.restartToUpdate() }.padding(.bottom, 12)
                    } else { UpdateNote(store: store) }
                }.transition(motion.rise)
            }
        }
        .task(id: store.missingDraftChats) { await store.findDraftChats() }
        .animation(motion.quick, value: store.update.isReady)
        .modifier(AsksToLeaveGroup(store: store, leaving: $leaving))
        .frame(width: collapsed ? Metrics.sidebarCollapsed : Metrics.sidebar).clipped().background(Color(theme.sidebar))
    }

    private var finds: Bool { store.isSearching && !collapsed }
    private func open(_ chat: Chat) { if finds { store.openFound(chat: chat.id) } else { store.openFromList(chat.id) } }
    private func heading(_ text: String) -> some View {
        Text(text).font(theme.type.detail.weight(.medium)).foregroundStyle(Color(theme.secondary))
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 2).accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var buttons: some View {
        let layout = collapsed ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        let pair = layout {
            HeaderButton(collapsed ? "Expand Sidebar" : "Collapse Sidebar", symbol: "sidebar.left") { store.keep.sidebarCollapsed.toggle() }
            if let group = store.usualGroup { compose(group) } else { HeaderButton("New Group", symbol: "square.and.pencil") { store.beginGroup() } }
        }
        if #available(macOS 26, *), !offscreen, !solid { GlassEffectContainer(spacing: 8) { pair } } else { pair }
    }

    /// Something new: a group, or a chat among people who are together already.
    private func compose(_ group: ChatGroup) -> some View {
        Menu {
            Button { store.beginGroup() } label: { Text("New Group"); Text("People and the chats they share") }
            Button { store.beginStarting(in: group.id) } label: { Text("New Chat in \(group.title)"); Text("With people who are already there") }
        } label: { HeaderSymbol(icon: Image(systemName: "square.and.pencil"), active: false) }
            .menuStyle(.button).menuIndicator(.hidden).buttonStyle(PressFeedback()).fixedSize()
            .help("New Group or Chat").accessibilityLabel("New Group or Chat").modifier(HeaderCircle(active: false))
    }

    private func row(_ line: ChatLine, _ chat: Chat, _ today: Date) -> some View {
        // While you search, the one Return goes to is marked, and not the one that is open.
        let selected = finds || store.picked != nil ? store.pick == .chat(chat.id) : chat.id == store.selection
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return Group {
            let behind = Color(selected ? theme.selection : theme.sidebar)
            if collapsed { ChatTile(chat: chat, behind: behind) } else if case .inGroup = line { GroupedChatRow(chat: chat, behind: behind) } else if case .person(_, let group) = line { GroupedChatRow(chat: chat, behind: behind, isPerson: true, group: group?.title) } else {
                ChatRow(chat: chat, group: store.groupTitle(beside: chat), selected: selected, today: today, line: store.who(in: chat))
            }
        }
        .background(selected ? Color(theme.selection) : .clear, in: shape)
        .overlay { if selected && listFocused { shape.strokeBorder(Color(theme.accent), lineWidth: 2) } }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([chat.title, store.groupTitle(beside: chat)].compactMap { $0 }.joined(separator: ", ") + ". \(store.who(in: chat) ?? chat.line)")
        .accessibilityValue([chat.spokenLock, chat.spokenUnread, chat.isPinned ? "Pinned" : nil].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

/// A chat in the collapsed sidebar: its icons, and a dot when there's something new. Its name shows when the pointer rests on it.
private struct ChatTile: View {
    @Environment(\.theme) private var theme
    let chat: Chat, behind: Color

    var body: some View {
        ChatIcon(chat: chat, behind: behind).compositingGroup().opacity(chat.isActive ? 1 : 0.55)
            .frame(width: 56, height: 56)
            .overlay(alignment: .topTrailing) {
                // The gap around it keeps it apart from a blue icon.
                if chat.isUnread || chat.asks != nil { Circle().fill(Color(theme.accent)).frame(width: 10, height: 10).padding(2).background(behind, in: Circle()).padding(4) }
            }
            .help(chat.asks == nil ? chat.title : "\(chat.title)\n\(chat.line)")
    }
}

/// A group in the collapsed sidebar: the first letters of its name, and a dot when one of its chats has something new. Its chats open beside it, or the only one at once.
private struct GroupTile: View {
    @Environment(\.theme) private var theme
    let store: ChatStore, group: ChatGroup, only: Chat?
    let askToLeave: () -> Void
    @State private var open = false

    var body: some View {
        let chats = store.rooms(in: group), selected = chats.contains { $0.id == store.selection }, behind = Color(selected ? theme.selection : theme.sidebar)
        Button { if let only { store.openFromList(only.id) } else { open.toggle() } } label: {
            LetterTile(group)
                .opacity(group.isActive ? 1 : 0.55)
                .frame(width: 56, height: 56)
                .overlay(alignment: .topTrailing) {
                    if chats.contains(where: { ($0.isUnread || $0.asks != nil) && !$0.isPinned }) { Circle().fill(Color(theme.accent)).frame(width: 10, height: 10).padding(2).background(behind, in: Circle()).padding(4) }
                }
                .background(selected ? Color(theme.selection) : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(only?.asks == nil ? group.title : "\(group.title)\n\(only?.line ?? "")").accessibilityLabel(group.title)
        .accessibilityValue(chats.contains(where: \.isUnread) ? "Unread" : "").accessibilityAddTraits(selected ? .isSelected : [])
        .contextMenu { GroupChoices(store: store, group: group, askToLeave: askToLeave) }
        .popover(isPresented: $open, arrowEdge: .trailing) {
            GroupTileChats(store: store, group: group) { open = false } askToLeave: { open = false; askToLeave() }.modifier(Themed())
        }
    }
}

/// Someone who asks you in, in the collapsed sidebar. The rest opens beside it.
private struct InvitationTile: View {
    @Environment(\.theme) private var theme
    let store: ChatStore, invitation: PersonalInvitation
    @State private var open = false
    var body: some View {
        Button { open.toggle() } label: {
            LetterTile(invitation.title).frame(width: 56, height: 56)
                .overlay(alignment: .topTrailing) { Circle().fill(Color(theme.accent)).frame(width: 10, height: 10).padding(2).background(Color(theme.sidebar), in: Circle()).padding(4) }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help("\(invitation.title): \(invitation.line)").accessibilityLabel("\(invitation.title), \(invitation.line)")
        .popover(isPresented: $open, arrowEdge: .trailing) { InvitationRow(store: store, invitation: invitation).padding(16).frame(width: 264 * theme.type.chrome).modifier(Themed()) }
    }
}

/// The chats of a group, beside its tile.
struct GroupTileChats: View {
    @Environment(\.theme) private var theme
    let store: ChatStore, group: ChatGroup
    let close: () -> Void, askToLeave: () -> Void
    @State private var pointed: Chat.ID?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    // To its people and all its chats.
                    Button { close(); store.showInfo(ofGroup: group.id) } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(group.title).font(theme.type.control.weight(.semibold)).foregroundStyle(Color(theme.ink))
                            Text(group.counted).font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary))
                        }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityHint("Shows its people and chats")
                    Menu { GroupChoices(store: store, group: group, askToLeave: askToLeave) } label: {
                        Image(systemName: "ellipsis").font(theme.type.toolSymbol).foregroundStyle(Color(theme.secondary)).frame(width: 28, height: 28).contentShape(Rectangle())
                    }
                    .menuStyle(.button).menuIndicator(.hidden).buttonStyle(.plain).fixedSize().accessibilityLabel("Options for \(group.title)")
                }.padding(.leading, 12).padding(.bottom, 4)
                ForEach(store.rooms(in: group)) { chat in
                    let selected = chat.id == store.selection
                    Button { close(); store.openFromList(chat.id) } label: {
                        GroupedChatRow(chat: chat, behind: .clear)
                            .background(selected || pointed == chat.id ? Color(theme.selection) : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous)).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).onHover { pointed = $0 ? chat.id : pointed == chat.id ? nil : pointed }
                    .contextMenu { ChatChoices(store: store, chat: chat) }
                    .accessibilityLabel(chat.title).accessibilityValue([chat.spokenLock, chat.isUnread ? "Unread" : nil].compactMap { $0 }.joined(separator: ", ")).accessibilityAddTraits(selected ? .isSelected : [])
                }
                let more = store.joinable(in: group)
                if more > 0 { MoreChats(words: MoreChats.joinable(more)) { close(); store.browse(group.id) }.help("Browse Chats") }
            }.padding(8)
        }
        .scrollBounceBehavior(.basedOnSize).frame(width: 240 * theme.type.chrome).frame(maxHeight: 480).fixedSize(horizontal: false, vertical: true)
    }
}
#endif

/// What you can do to a chat from the list. Only Chat Info and Add People go to it.
struct ChatChoices: View {
    @Environment(\.theme) private var theme
    let store: ChatStore, chat: Chat
    /// Asks first, where leaving does. Without it you leave at once.
    var askToLeave: (() -> Void)?

    var body: some View {
        // One you only look inside.
        if chat.isOpen {
            Button("Join", systemImage: "person.badge.plus") { Task { await store.joinOpen() } }
            Button("Chat Info", systemImage: "info.circle") { store.showInfo(of: chat.id) }
        } else { mine }
    }
    @ViewBuilder private var mine: some View {
        if chat.isActive || chat.isPinned {
            Button(chat.isPinned ? "Unpin" : "Pin", systemImage: chat.isPinned ? "pin.slash" : "pin") { store.setPinned(chat.id, !chat.isPinned) }
        }
        if chat.isActive {
            Button(chat.isUnread ? "Mark as Read" : "Mark as Unread", systemImage: chat.isUnread ? "message" : "message.badge") { store.setRead(chat.id, chat.isUnread) }
        }
        Button("Chat Info", systemImage: "info.circle") { store.showInfo(of: chat.id) }
        if chat.isActive {
            Button("Add People", systemImage: "person.badge.plus") { store.add(to: chat) }
        }
        // General goes with its group.
        if !store.isGeneral(chat) { Divider(); leave }
    }
    // The symbol is as red as the words. It would have the app's blue.
    private var leave: some View {
        Group {
            if chat.isActive {
                Button("Leave Chat", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                    if let askToLeave { askToLeave() } else { Task { await store.leave(chat.id) } }
                }
            } else {
                Button("Delete Chat", systemImage: "trash", role: .destructive) { Task { await store.forget(chat.id) } }
            }
        }.tint(Color(theme.alert))
    }
}

#if os(macOS)
private struct ChatRow: View {
    @Environment(\.theme) private var theme
    let chat: Chat
    /// The group a pinned or found chat is in, since it isn't under its heading.
    let group: String?
    let selected: Bool, today: Date
    /// Instead of what was said last.
    var line: String?

    var body: some View {
        let unread = chat.isUnread
        let separateTime = theme.type.chrome > 1.3
        let time = Text(ChatTime.brief(chat.lastActivity, now: today)).font(theme.type.detail).foregroundStyle(Color(theme.secondary))
        HStack(spacing: 10) {
            ChatIcon(chat: chat, behind: Color(selected ? theme.selection : theme.sidebar)).compositingGroup().opacity(chat.isActive ? 1 : 0.55)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(chat.title).font(theme.type.control.weight(.semibold)).foregroundStyle(Color(theme.ink)).layoutPriority(0.5)
                    if let group { Text(group).font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary)) }
                    Spacer(minLength: 6)
                    if chat.isPinned { Image(systemName: "pin.fill").font(theme.type.smallSymbol).foregroundStyle(Color(theme.secondary)).transition(.opacity) }
                    if !separateTime { time.layoutPriority(1) }
                }
                HStack(spacing: 6) {
                    LastLine(chat: chat, instead: line)
                    Spacer(minLength: 0)
                    if unread { Circle().fill(Color(theme.accent)).frame(width: 8, height: 8) }
                }
                if separateTime { time }
            }.lineLimit(1)
        }
        .padding(.horizontal, 12).padding(.vertical, 8).frame(minHeight: 60)
    }
}
#endif
