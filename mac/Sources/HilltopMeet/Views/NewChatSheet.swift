import SwiftUI

/// A new chat in a group: what it's called, and who it's for. It opens like a new message.
public struct NewChatSheet: View {
    @Environment(\.theme) private var theme
    @Bindable var store: ChatStore
    /// The group, or the chat that becomes one.
    let place: String
    @FocusState private var naming: Bool
    public init(store: ChatStore, place: String) { self.store = store; self.place = place }

    private var new: Binding<NewChat> {
        Binding { store.keep.newChats[place] ?? NewChat() } set: { let now = $0.settled(from: store.keep.newChats[place] ?? NewChat(), among: everyone); store.keep.newChats[place] = now.isEmpty ? nil : now }
    }
    private var everyone: [Member] { store.everyone(in: place) }
    private var isOpen: Bool { new.wrappedValue.isOpen(among: everyone) }
    private var ready: Bool { new.wrappedValue.isReady(among: everyone) && (!store.needsGroupName(place) || new.wrappedValue.isGroupNamed) && !store.isStarting }
    private var room: Chat? { store.group(place)?.room ?? store.chat(place) }
    private var heading: String { store.group(place) == nil ? "Add a Chat" : "New Chat" }
    /// What everyone who can find an open chat is in.
    private var name: String { store.needsGroupName(place) ? (new.wrappedValue.isGroupNamed ? new.wrappedValue.group : "the group") : room?.title ?? "" }

    public var body: some View {
        #if os(macOS)
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(heading).font(theme.type.panelTitle).foregroundStyle(Color(theme.ink)).accessibilityAddTraits(.isHeader)
                Spacer()
                ToolButton("Close", symbol: "xmark") { store.startingIn = nil }.keyboardShortcut(.cancelAction)
            }.padding(.bottom, 8)
            lines
            HStack(spacing: 12) {
                kinds.fixedSize()
                Spacer(minLength: 0)
                Button("Start Chat", action: start).buttonStyle(ActionButton()).keyboardShortcut(.defaultAction).disabled(!ready)
            }.padding(.top, 16)
        }
        .padding(20).frame(width: theme.type.sheetWidth).background(Color(theme.page))
        .onAppear { naming = true }
        #else
        NavigationStack {
            ScrollView { VStack(alignment: .leading, spacing: 0) { lines }.padding(.horizontal, 20).padding(.bottom, 24) }
                .scrollDismissesKeyboard(.interactively).background(Color(theme.page))
                .navigationTitle(heading).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark", role: .close) { store.startingIn = nil }.tint(Color(theme.ink)) }
                    ToolbarItem(placement: .confirmationAction) { Button("Start Chat", action: start).fontWeight(.semibold).buttonStyle(.glassProminent).tint(Color(theme.button)).disabled(!ready) }
                }
        }
        .onAppear { naming = true }
        #endif
    }

    @ViewBuilder private var lines: some View {
        FormLine("In") { whereTo }
        FormLine("Name") { PlainField(label: isOpen ? "" : "Optional", text: new.title).accessibilityLabel("Chat name").focused($naming).onSubmit { if ready { start() } } }
        #if os(iOS)
        kinds.padding(.vertical, 12)
        Color(theme.divider).frame(height: 1)
        #endif
        if let room {
            PeoplePicker(people: store.others(in: place), room: room, picked: new.people,
                         placeholder: !isOpen ? (new.wrappedValue.people.isEmpty ? "Who is it for?" : "") : new.wrappedValue.people.isEmpty ? "Anyone in \(name)" : "and anyone in \(name)",
                         refusal: refusal, rows: Self.rows) { if ready { start() } }
        }
        if let problem = store.problem { Text(problem).font(theme.type.secondaryText).foregroundStyle(Color(theme.alert)).fixedSize(horizontal: false, vertical: true).padding(.top, 12) }
    }
    #if os(macOS)
    private static let rows: Int? = 5
    #else
    private static let rows: Int? = nil
    #endif

    /// The group it goes in. A chat without a name becomes a group with one, asked for here.
    @ViewBuilder private var whereTo: some View {
        if store.group(place) != nil {
            Menu {
                Picker("In", selection: Binding { place } set: { store.beginStarting(in: $0) }) {
                    ForEach(store.orderedGroups.filter(\.isActive)) { Text($0.title).tag($0.id) }
                }.pickerStyle(.inline).labelsHidden()
                Divider()
                Button("With New People") { store.startApart() }
            } label: {
                HStack(spacing: 5) {
                    Text(name).font(theme.type.button).lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down").font(theme.type.smallSymbol.weight(.medium)).foregroundStyle(Color(theme.secondary))
                }.foregroundStyle(Color(theme.ink)).contentShape(Rectangle())
            }
            #if os(macOS)
            .menuStyle(.button).menuIndicator(.hidden)
            #endif
            .buttonStyle(.plain).fixedSize(horizontal: false, vertical: true).accessibilityLabel("In").accessibilityValue(name)
        } else if store.needsGroupName(place) {
            PlainField(label: "Group name", text: new.group)
        } else { Text(name).foregroundStyle(Color(theme.ink)).lineLimit(1) }
    }

    private var kinds: some View {
        Picker("Who can find it", selection: Binding { isOpen } set: { new.wrappedValue.chosen = $0 }) {
            Text("Open").tag(true); Text("Unlisted").tag(false)
        }
        .pickerStyle(.segmented).labelsHidden().accessibilityLabel("Who can find it")
    }
    /// An unlisted chat can't have an agent without its person. While you haven't chosen, picking one keeps the chat open.
    private func refusal(_ m: Member) -> String? {
        !isOpen && everyone.isStranded(m, new.wrappedValue.people) ? ChatStore.only(with: m) : nil
    }
    private func start() { Task { await store.startChat(in: place) } }
}
