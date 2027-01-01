#if os(macOS)
import SwiftUI

/// Who is here, any open invitations, and leaving.
struct InfoPanel: View {
    @Environment(\.theme) private var theme
    @Environment(\.motion) private var motion
    @Bindable var store: ChatStore
    let chat: Chat

    var body: some View {
        let group = store.showsGroup ? store.group(of: chat) : nil
        ZStack {
            if store.sharedPage != nil { shared.transition(.move(edge: .trailing)) }
            else if let group { groupPage(group).id(group.id).transition(.move(edge: .trailing)) }
            else { InfoPage(store: store, chat: chat).id(chat.id).transition(.move(edge: .leading)) }
        }
        .animation(motion.slide, value: [store.sharedPage == nil, group == nil])
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .background(Color(theme.sidebar), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.trailing, 12).padding(.bottom, 12).frame(width: Metrics.panel)
        .accessibilityElement(children: .contain).accessibilityLabel(group == nil ? "Chat Info" : "Group Info")
    }

    private func groupPage(_ group: ChatGroup) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 2) {
                if store.fromChatInfo { ToolButton("Back to Chat Info", symbol: "chevron.backward") { store.showsGroup = false }.padding(.leading, -8) }
                GroupIconButton(store: store, group: group)
                Spacer(minLength: 0)
                Menu { GroupPlacing(store: store, group: group) } label: {
                    Image(systemName: "ellipsis").font(theme.type.toolSymbol).foregroundStyle(Color(theme.secondary)).frame(width: 28, height: 28).contentShape(Rectangle())
                }.menuStyle(.button).menuIndicator(.hidden).buttonStyle(.plain).fixedSize().help("Options for \(group.title)").accessibilityLabel("Options for \(group.title)")
                ToolButton("Close Group Info", symbol: "xmark") { store.showsInfo = false }
            }.padding(.leading, 20).padding(.trailing, 12).padding(.top, 16)
            VStack(alignment: .leading, spacing: 0) {
                if group.isActive { NameField(store: store, id: group.id, saved: group.savedTitle, kind: "Group") { await store.rename(group: group.id, to: $0) } } else {
                    Text(group.title).font(theme.type.panelTitle).foregroundStyle(Color(theme.ink)).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                }
                Text(group.counted).font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary))
            }.padding(.leading, 20).padding(.trailing, 12).padding(.top, 8)
            ScrollView { GroupPage(store: store, group: group).padding(.horizontal, 20).padding(.vertical, SoftEdge.height).frame(maxWidth: .infinity, alignment: .leading) }
                .overlay(alignment: .top) { SoftEdge(.top) }.overlay(alignment: .bottom) { SoftEdge(.bottom) }
        }
    }
    private var shared: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 2) {
                ToolButton("Back to Chat Info", symbol: "chevron.backward") { store.sharedPage = nil }
                Text(store.shared[chat.id]?.title(for: store.sharedPage) ?? "").font(theme.type.chatTitle).foregroundStyle(Color(theme.ink)).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                ToolButton("Close Chat Info", symbol: "xmark") { store.showsInfo = false }
            }
            .padding(.horizontal, 12).padding(.top, 16)
            SharedInChat(store: store, chat: chat)
        }
    }

    /// Nine in the morning, when a day usually starts.
    static func tomorrow(after now: Date, calendar: Calendar = .current) -> Date {
        calendar.date(bySettingHour: 9, minute: 0, second: 0, of: calendar.date(byAdding: .day, value: 1, to: now)!)!
    }
}

/// The first page of a chat.
private struct InfoPage: View {
    @Environment(\.theme) private var theme
    @Bindable var store: ChatStore
    let chat: Chat

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 2) {
                if chat.isDirect || store.isGeneral(chat) { Text(chat.title).font(theme.type.panelTitle).foregroundStyle(Color(theme.ink)).frame(minHeight: 28).accessibilityAddTraits(.isHeader) }
                else if chat.isActive { NameField(store: store, id: chat.id, saved: chat.savedTitle, kind: "Chat") { if store.selection == chat.id { await store.rename(to: $0) } } } else { SheetHeading("Chat Info") }
                Spacer(minLength: 0)
                ToolButton("Close Chat Info", symbol: "xmark") { store.showsInfo = false }
            }
            .padding(.leading, 20).padding(.trailing, 12).padding(.top, 16)
            if let group = store.group(of: chat) { GroupLink(chat: chat, group: group) { store.fromChatInfo = true; store.showsGroup = true }.padding(.horizontal, 20).padding(.top, 2) }
            ViewThatFits(in: .vertical) {
                VStack(alignment: .leading, spacing: 8) {
                    ScrollView { roster(compact: false) }
                        .overlay(alignment: .top) { SoftEdge(.top) }.overlay(alignment: .bottom) { SoftEdge(.bottom) }
                        .frame(minHeight: 104, idealHeight: 104)
                    actions.fixedSize(horizontal: false, vertical: true)
                }
                // A short window with larger type needs the whole page to scroll.
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) { roster(compact: true); actions }
                }
                .overlay(alignment: .top) { SoftEdge(.top) }.overlay(alignment: .bottom) { SoftEdge(.bottom) }
            }
        }
    }

    private func roster(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            ChatMembers(store: store, chat: chat, compact: compact)
            if chat.isActive, let links = store.links[chat.id], !links.isEmpty {
                OpenInvitations(store: store, links: links, place: chat.id)
            }
        }
        .padding(.horizontal, 20).padding(.vertical, SoftEdge.height).frame(maxWidth: .infinity, alignment: .leading)
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: 20) {
            SharedRows(store: store, chat: chat)
            if chat.isActive {
                if chat.hasAgents || store.permission == .off || store.attention[chat.id] != nil {
                    VStack(alignment: .leading, spacing: 12) {
                        SheetHeading("Settings")
                        notifications
                        if chat.hasAgents { AgentsWait(store: store, chat: chat) }
                    }
                }
                if !store.isGeneral(chat) {
                    InfoChoice(title: "Leave Chat", symbol: "rectangle.portrait.and.arrow.right", role: .destructive) { Task { await store.leave() } }
                }
            }
        }
        .padding(.horizontal, 20).padding(.bottom, 20)
    }

    @ViewBuilder private var notifications: some View {
        VStack(alignment: .leading, spacing: 6) {
            if store.permission == .off {
                SheetHeading("Notifications")
                Text("Off for Hilltop on this Mac").font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary))
                SystemNotices().buttonStyle(.plain).font(theme.type.secondaryText.weight(.medium)).foregroundStyle(Color(theme.accent))
            } else if let now = store.attention[chat.id] {
                let snoozed = now.snoozed(at: store.now())
                Menu {
                    Picker("Notifications", selection: Binding(get: { now.mode }, set: { store.changeAttention(.mode($0)) })) {
                        ForEach(Attention.choices + (Attention.choices.contains(now.mode) ? [] : [now.mode]), id: \.self) { Text(Attention.name($0)).tag($0) }
                    }.pickerStyle(.inline).labelsHidden()
                    Divider()
                    if snoozed != nil { Button("End Snooze") { store.changeAttention(.unsnooze) } } else {
                        Button("Snooze for an Hour") { store.changeAttention(.snooze(until: store.now().addingTimeInterval(3600))) }
                        Button("Snooze Until Tomorrow") { store.changeAttention(.snooze(until: InfoPanel.tomorrow(after: store.now()))) }
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: snoozed != nil || now.mode == "nothing" ? "bell.slash" : "bell")
                            .font(theme.type.toolSymbol).frame(width: 22)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Notifications").font(theme.type.button)
                            Text(snoozed.map { "Snoozed until \(ChatTime.until($0, now: store.now()))" } ?? Attention.name(now.mode))
                                .font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary))
                        }
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down").font(theme.type.smallSymbol.weight(.medium))
                            .foregroundStyle(Color(theme.secondary)).frame(width: 24)
                    }
                    .foregroundStyle(Color(theme.ink)).contentShape(Rectangle())
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                .accessibilityLabel("Notifications")
                .accessibilityValue(snoozed.map { "Snoozed until \(ChatTime.until($0, now: store.now()))" } ?? Attention.name(now.mode))
            }
        }
    }
}

/// A name that can be changed where it stands.
struct NameField: View {
    @Environment(\.theme) private var theme
    @Bindable var store: ChatStore
    let id: String, saved: String, kind: String
    let rename: (String) async -> Void
    @FocusState private var editing: Bool
    private var title: Binding<String> {
        Binding { store.keep.nameDrafts[id] ?? saved } set: { store.keep.nameDrafts[id] = $0 == saved ? nil : $0 }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 4) {
            // A long name can wrap at rest. Keep the editable field and its
            // keyboard focus in place when the pencil becomes a checkmark.
            Text(title.wrappedValue.isEmpty ? "\(kind) name" : title.wrappedValue)
                .foregroundStyle(Color(title.wrappedValue.isEmpty ? theme.secondary : theme.ink))
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                .opacity(editing ? 0 : 1).accessibilityHidden(editing)
                .accessibilityLabel("\(kind) name").accessibilityValue(title.wrappedValue)
                .accessibilityAction(named: "Rename \(kind)") { editing = true }
                .overlay(alignment: .topLeading) {
                    PlainField(label: "\(kind) name", text: title)
                        .focused($editing).onSubmit(saveTitle)
                        .frame(minHeight: 28).opacity(editing ? 1 : 0).accessibilityHidden(!editing)
                }
                .font(theme.type.panelTitle)
                .contentShape(Rectangle()).onTapGesture { editing = true }
                .help(title.wrappedValue)
            ToolButton(editing ? "Save \(kind) Name" : "Rename \(kind)", symbol: editing ? "checkmark" : "pencil") {
                if editing { saveTitle() } else { editing = true }
            }
        }
    }

    private func saveTitle() {
        let draft = title.wrappedValue
        editing = false
        Task { await rename(draft) }
    }
}

/// A group's icon at the top of its page, which anyone in it can change.
private struct GroupIconButton: View {
    @Environment(\.theme) private var theme
    @Environment(\.motion) private var motion
    let store: ChatStore, group: ChatGroup
    private static let size: CGFloat = 44
    @State private var choosing = false
    @State private var picture: PictureSource?
    @State private var pointed = false

    var body: some View {
        if group.isActive {
            Button { choosing = true } label: {
                LetterTile(group, size: Self.size)
                    .overlay(alignment: .bottom) {
                        // As on your own in Settings.
                        Text("Edit").font(theme.type.detail.weight(.medium)).foregroundStyle(Color(theme.onButton))
                            .frame(width: Self.size, height: 16).background(.black.opacity(0.6)).opacity(pointed || choosing ? 1 : 0)
                    }
                    .clipShape(IconShape.group).contentShape(IconShape.group)
            }
            .buttonStyle(PressFeedback()).onHover { pointed = $0 }.animation(motion.quick, value: pointed)
            .help("Change Group Icon").accessibilityLabel("Change Group Icon").accessibilityValue(group.iconName)
            .popover(isPresented: $choosing, arrowEdge: .leading) {
                IconPicker(choices: .letters(group)) { choosing = false; picture = $0 } choose: { color in
                    choosing = false; Task { await store.setGroupIcon(.color(color), of: group.id) }
                }.modifier(Themed())
            }
            .modifier(ChoosesPicture(from: $picture, shape: .group) { file in Task { await store.setGroupIcon(.picture(file), of: group.id) } })
        } else { LetterTile(group, size: Self.size) }
    }
}

/// What an icon can be changed to: drawn ones, or the letters of a group on each of its colors.
struct IconPicker: View {
    @Environment(\.theme) private var theme
    let choices: IconChoices
    let from: (PictureSource) -> Void
    let choose: (String) -> Void
    var body: some View {
        switch choices {
        case .drawn:
            ScrollView { VStack(spacing: 14) { sources; grid(columns: 6, size: 40) }.padding(14) }.frame(width: 344, height: 300).background(Color(theme.page))
        case .letters:
            VStack(spacing: 14) { sources; grid(columns: 4, size: 48) }.padding(14).frame(width: 260).background(Color(theme.page))
        }
    }
    private var sources: some View {
        VStack(spacing: 8) {
            source("Choose Picture…", "photo", .file)
            WherePicturesAreMade { source("Create a Picture…", PictureMaker.symbol, .words) }
        }
    }
    private func source(_ title: String, _ symbol: String, _ source: PictureSource) -> some View {
        Button { from(source) } label: { Label(title, systemImage: symbol).frame(maxWidth: .infinity) }.buttonStyle(ActionButton(primary: false))
    }
    private func grid(columns: Int, size: CGFloat) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(size + 4), spacing: 8), count: columns), spacing: 8) { IconChoiceButtons(choices: choices, size: size, choose: choose) }
    }
}
#endif
