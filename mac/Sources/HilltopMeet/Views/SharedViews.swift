import SwiftUI

/// The two pages under Shared here. Leave out whatever is empty.
struct SharedRows: View {
    let store: ChatStore, chat: Chat
    var body: some View {
        if let list = store.shared[chat.id], list.hasDecisions || !list.kinds.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                SheetHeading("Shared here")
                if list.hasDecisions {
                    InfoChoice(title: SharedKind.decisions.title, symbol: "checkmark.circle") { store.sharedPage = .decisions }
                }
                if let first = list.kinds.first {
                    InfoChoice(title: list.title, symbol: first == .links ? "link" : first == .files ? "doc" : "photo.on.rectangle") { store.sharedPage = first }
                }
            }
        }
    }
}

/// Everything shared in the chat, one kind at a time. Pressing something goes to its message.
struct SharedInChat: View {
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var size
    @Bindable var store: ChatStore
    let chat: Chat
    #if os(macOS)
    private static let tile: CGFloat = 80, above: CGFloat = 0
    #else
    private static let tile: CGFloat = 104, above: CGFloat = 8
    #endif

    var body: some View {
        let list = store.shared[chat.id], kinds = list?.kinds ?? [], kind = store.sharedPage
        VStack(spacing: 0) {
            if kind != .decisions, kinds.count > 1 {
                let choice = Picker("Show", selection: Binding { kind } set: { store.sharedPage = $0 }) { ForEach(kinds, id: \.self) { Text($0.title).tag(Optional($0)) } }.labelsHidden()
                // The segments never grow, so very large text gets a menu.
                Group { if size.isAccessibilitySize { choice.pickerStyle(.menu) } else { choice.pickerStyle(.segmented) } }.padding(.horizontal, 20).padding(.top, Self.above).padding(.bottom, 4)
            }
            if let kind, let part = list?.parts[kind] {
                ScrollView {
                    Group {
                        if kind == .pictures {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: Self.tile), spacing: 4)], spacing: 4) { each(part, kind) }
                        } else {
                            LazyVStack(spacing: 0) { each(part, kind) }.padding(.horizontal, -8)
                        }
                    }
                    .padding(.horizontal, 20).padding(.vertical, 16)
                }
                #if os(macOS)
                .overlay(alignment: .top) { SoftEdge(.top) }.overlay(alignment: .bottom) { SoftEdge(.bottom) }
                #else
                .overlay(alignment: .top) {
                    LinearGradient(colors: [Color(theme.page), Color(theme.page).opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: 8).allowsHitTesting(false)
                }
                #endif
                .id(kind)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder private func each(_ part: SharedList.Part, _ kind: SharedKind) -> some View {
        if kind == .decisions {
            ForEach(part.decisions) { decision in
                DecisionLine(store: store, decision: decision)
                    .onAppear { loadMore(near: decision.id, in: part.decisions, kind) }
            }
        } else {
            ForEach(part.items) { item in
                Group { if kind == .pictures { SharedTile(store: store, item: item) } else { SharedLine(store: store, item: item) } }
                    .onAppear { loadMore(near: item.id, in: part.items, kind) }
            }
        }
    }

    private func loadMore<T: Identifiable>(near id: T.ID, in items: [T], _ kind: SharedKind) {
        if id == items.dropLast(12).last?.id || id == items.last?.id { store.loadOlderShared(kind, in: chat.id) }
    }
}

private struct DecisionLine: View {
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var size
    let store: ChatStore, decision: Decision
    @State private var hovering = false

    var body: some View {
        Button { store.go(to: decision) } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(decision.conclusion).font(theme.type.button).foregroundStyle(Color(theme.ink))
                Text(decision.detail(store.now(), stacked: size.isAccessibilitySize)).font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary))
            }
            .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            .padding(8).frame(minHeight: 44)
            .background(Color(theme.page).opacity(hovering ? 1 : 0), in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
        .accessibilityHint("Shows the question")
    }
}

/// One picture, cut to a square.
private struct SharedTile: View {
    @Environment(\.theme) private var theme
    @Environment(\.motion) private var motion
    let store: ChatStore, item: SharedItem
    /// It can be on screen in the chat as well.
    private static let place = "shared"

    var body: some View {
        if case .file(let file) = item.what {
            let image = store.files.images[file.id]
            Button { store.go(to: item.message, spot: item.spot) } label: {
                Color(theme.code).aspectRatio(1, contentMode: .fit)
                    .overlay {
                        if let image { Image(decorative: image, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: .fill).transition(.opacity) }
                        else if isMissing(file) { Image(systemName: "photo").font(theme.type.toolSymbol).foregroundStyle(Color(theme.secondary)) }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color(theme.ink).opacity(0.08)) }
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressFeedback())
            .animation(motion.quick, value: image != nil)
            .modifier(OnScreen { if $0 { store.files.show(file, of: item.message, in: Self.place) } else { store.files.hide(file, in: Self.place) } })
            .contextMenu { SharedChoices(store: store, item: item) }
            .help(item.about(store.now())).accessibilityLabel(item.about(store.now()))
        }
    }

    /// It won't come by itself.
    private func isMissing(_ file: Attachment) -> Bool {
        if case .loading = store.files.states[file.id] { return false }
        return store.files.states[file.id] != nil || file.gone == true || file.waitsToBeAsked
    }
}

/// A file or a link: what it's called, who shared it and when.
private struct SharedLine: View {
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var size
    let store: ChatStore, item: SharedItem
    @State private var hovering = false
    private var isLink: Bool { item.address != nil }
    #if os(macOS)
    private static let icon: CGFloat = 22, gap: CGFloat = 10, height: CGFloat = 44
    #else
    private static let icon: CGFloat = 28, gap: CGFloat = 12, height: CGFloat = 56
    #endif

    var body: some View {
        Button { store.go(to: item.message, spot: item.spot) } label: {
            HStack(spacing: Self.gap) {
                Image(systemName: item.symbol).font(theme.type.toolSymbol).foregroundStyle(Color(theme.accent)).frame(width: Self.icon).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name).font(theme.type.button).foregroundStyle(Color(theme.ink)).lineLimit(size.isAccessibilitySize ? 3 : isLink ? 2 : 1)
                        // A file is known by its ending, and an address by its site.
                        .truncationMode(isLink ? .tail : .middle)
                    Text(item.detail(store.now())).font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary)).lineLimit(size.isAccessibilitySize ? 3 : 2)
                }
                .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 8).padding(.vertical, 6).frame(minHeight: Self.height)
            .background(Color(theme.page).opacity(hovering ? 1 : 0), in: RoundedRectangle(cornerRadius: 8, style: .continuous)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
        .contextMenu { SharedChoices(store: store, item: item) }
        .help(item.address ?? item.name)
        .accessibilityElement(children: .ignore).accessibilityLabel(item.about(store.now())).accessibilityAddTraits(.isButton)
    }
}

/// What can be done with it without going there.
private struct SharedChoices: View {
    @Environment(\.openURL) private var openURL
    let store: ChatStore, item: SharedItem
    var body: some View {
        switch item.what {
        case .link(let link):
            Button("Open Link", systemImage: "safari") { openURL(link.url) }
            Button("Copy Link", systemImage: "doc.on.doc") { Clipboard.copy(link.address) }
        case .file(let file):
            if file.gone != true {
                #if os(macOS)
                if !file.isPicture { Button("Open") { Task { await store.files.open(file, of: item.message) } } }
                Button("Save to Downloads") { store.saveToDownloads(file, of: item.message) }
                Button("Copy") { store.copy(file, of: item.message) }
                #elseif !SHARING
                Button("Share", systemImage: "square.and.arrow.up") { store.share(file, of: item.message) }
                if file.isPicture { Button("Copy", systemImage: "doc.on.doc") { store.copy(file, of: item.message) } }
                #endif
            }
        }
    }
}

extension SharedItem {
    var name: String { switch what { case .file(let file): file.name; case .link(let link): link.words } }
    var symbol: String { switch what { case .file(let file): file.symbol; case .link: "link" } }
    var address: String? { if case .link(let link) = what { link.address } else { nil } }
    /// Where someone's own words for a link lead, then who and when.
    func detail(_ now: Date) -> String {
        var place: String?
        if case .link(let link) = what, link.words != link.address, link.words != LinkName.of(link.url) { place = link.url.host() }
        return [place, message.from?.isMe == true ? "You" : message.from?.name, ChatTime.brief(message.date, now: now)].compactMap { $0 }.joined(separator: ", ")
    }
    func about(_ now: Date) -> String { name + ", " + detail(now) }
}
