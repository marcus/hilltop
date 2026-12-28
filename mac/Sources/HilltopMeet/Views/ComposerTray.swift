import SwiftUI

/// What goes with the message being written, above its words. Nothing is drawn while there is nothing.
struct ComposerTray: View {
    @Environment(\.motion) private var motion
    @Bindable var store: ChatStore
    let place: String
    #if os(macOS)
    @Environment(\.theme) private var theme
    private var height: CGFloat { max(64, 44 * theme.type.chrome) }
    #else
    @ScaledMetric(relativeTo: .subheadline) private var height = 64.0
    #endif

    var body: some View {
        let waiting = store.waiting(in: place), adding = (store.files.adding[place] ?? 0) > 0, page = store.preview(in: place)
        if !waiting.isEmpty || adding || page != nil {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(waiting) { file in
                        WaitingTile(store: store, place: place, file: file, height: height) { store.detach(file, from: place) }.transition(motion.rise)
                    }
                    if adding { Adding(height: height) { store.stopAdding(to: place) }.transition(motion.rise) }
                    if let page { PageTile(store: store, page: page, height: height) { store.takeOffPreview(in: place) }.transition(motion.rise) }
                }
                .padding(.top, 16).padding(.bottom, 6)
            }
            // More than fit run off under the edge of the box, not short of it.
            .contentMargins(.horizontal, 16, for: .scrollContent)
            .scrollIndicators(.never).scrollBounceBehavior(.basedOnSize)
            .animation(motion.quick, value: waiting).animation(motion.quick, value: page)
            .accessibilityElement(children: .contain).accessibilityLabel("Goes along")
            // Once they are sent they are in the conversation, not here too.
            .transition(.asymmetric(insertion: .opacity, removal: .identity))
        }
    }

    /// Shown only if a copy is slow, such as a photo that is still in iCloud.
    private struct Adding: View {
        @Environment(\.theme) private var theme
        @Environment(\.offscreen) private var offscreen
        let height: CGFloat, stop: () -> Void
        @State private var slow = false
        var body: some View {
            ZStack {
                if slow || offscreen {
                    RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(theme.code)).overlay { ProgressView().controlSize(.small) }
                        .accessibilityElement(children: .ignore).accessibilityLabel("Adding")
                        .modifier(Cross(label: "Stop Adding", help: "Stop Adding", press: stop))
                }
            }
            .frame(width: slow || offscreen ? height : 1, height: height)
            .task { try? await Task.sleep(for: .milliseconds(400)); slow = true }
            .accessibilityElement(children: .contain)
        }
    }
}

/// A small round sign on the corner of something that waits, over its edge.
private struct Sign: View {
    @Environment(\.theme) private var theme
    let symbol: String
    #if os(iOS)
    private static let size: CGFloat = 22
    #else
    private static let size: CGFloat = 18
    #endif
    static let over: CGFloat = 4
    var body: some View {
        Image(systemName: symbol).font(theme.type.smallSymbol.weight(.bold)).foregroundStyle(Color(theme.page)).dynamicTypeSize(...DynamicTypeSize.large)
            .frame(width: Self.size, height: Self.size).background(Color(theme.secondary), in: Circle())
            .overlay { Circle().strokeBorder(Color(theme.page), lineWidth: 1.5).padding(-1.5) }
    }
}

/// Takes something out of the message box, from its corner.
private struct Cross: ViewModifier {
    let label: String, help: String, press: () -> Void
    #if os(iOS)
    // Large enough for a finger, with the cross in the corner.
    private static let reach: CGFloat = 11
    #else
    private static let reach: CGFloat = 4
    #endif

    func body(content: Content) -> some View {
        content.overlay(alignment: .topTrailing) {
            Button(action: press) {
                Sign(symbol: "xmark").padding(Self.reach).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help(help).accessibilityLabel(label).offset(x: Self.reach + Sign.over, y: -Self.reach - Sign.over)
        }
    }
}

/// The tile is one thing to VoiceOver, so it says itself that it opens.
private struct MarksUp: ViewModifier {
    let store: ChatStore, place: String, file: WaitingFile
    func body(content: Content) -> some View {
        if file.canMarkUp {
            content.accessibilityAddTraits(.isButton).accessibilityHint("Marks it up").accessibilityAction { store.markUp(file, in: place) }
                .accessibilityActions { if file.isMarked { Button("Remove Marks") { store.removeMarks(from: file, in: place) } } }
        } else { content }
    }
}

private struct WaitingTile: View {
    @Environment(\.theme) private var theme
    let store: ChatStore, place: String, file: WaitingFile, height: CGFloat, remove: () -> Void

    var body: some View {
        Group {
            if file.canMarkUp {
                Button { store.markUp(file, in: place) } label: { content }.buttonStyle(PressFeedback())
                    .contextMenu {
                        Button("Mark Up", systemImage: "pencil.tip.crop.circle") { store.markUp(file, in: place) }
                        if file.isMarked { Button("Remove Marks", systemImage: "eraser") { store.removeMarks(from: file, in: place) } }
                        Button("Remove", systemImage: "trash", role: .destructive, action: remove)
                    }
                    .help("Mark Up \(file.name.printable())")
            } else { content.help(file.name.printable()) }
        }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityElement(children: .ignore).accessibilityLabel(file.width == nil ? file.name.printable() : "Picture, \(file.name.printable())")
            .modifier(MarksUp(store: store, place: place, file: file))
            // It is one picture. While it's away, its place here is empty.
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { store.files.tiles[file.id] = $0 }
            .opacity(store.marking?.file?.id == file.id ? 0 : 1)
            // Says that the picture can be pressed. The picture is the button.
            .overlay(alignment: .bottomLeading) { if file.canMarkUp { Sign(symbol: "pencil").offset(x: -Sign.over, y: Sign.over).allowsHitTesting(false).accessibilityHidden(true) } }
            .modifier(Cross(label: "Remove \(file.name.printable())", help: "Remove", press: remove))
            .task { await store.files.show(file, at: store.place(file)) }
            .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var content: some View {
        let shape = file.attachment.shape
        if shape.width > 0 {
            Color(theme.code).overlay {
                if let image = store.files.images[file.id] { Image(decorative: image, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: .fill) }
            }
            .frame(width: min(max(height * shape.width / shape.height, 48), height * 2), height: height)
            .clipped()
            // A cropped picture still counts at its full size otherwise, and VoiceOver outlines that.
            .contentShape([.interaction, .accessibility], Rectangle())
            .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color(theme.ink).opacity(0.08)) }
        } else {
            HStack(spacing: 8) {
                Image(systemName: file.attachment.symbol).font(theme.type.toolSymbol).imageScale(.large).foregroundStyle(Color(theme.accent)).frame(width: 24).dynamicTypeSize(...DynamicTypeSize.large)
                VStack(alignment: .leading, spacing: 2) {
                    Text(file.name.printable()).font(theme.type.secondaryText.weight(.medium)).foregroundStyle(Color(theme.ink)).truncationMode(.middle)
                    Text(file.attachment.sizeText).font(theme.type.detail).foregroundStyle(Color(theme.secondary))
                }.lineLimit(1).frame(maxWidth: height * 140 / 64, alignment: .leading)
            }
            .padding(.leading, 12).padding(.trailing, 16).frame(height: height).background(Color(theme.code))
        }
    }
}

/// The page behind a link, as it will go.
private struct PageTile: View {
    @Environment(\.theme) private var theme
    let store: ChatStore, page: LinkPreview, height: CGFloat, remove: () -> Void
    var body: some View {
        HStack(spacing: 0) {
            if let picture = page.picture {
                Color(theme.control).overlay {
                    if let image = store.files.images[picture.id] { Image(decorative: image, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: .fill) }
                }
                .overlay { if page.plays != nil { PlayMark(size: 28) } }
                .frame(width: height, height: height).clipped()
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(page.title ?? page.host ?? page.url).font(theme.type.secondaryText.weight(.medium)).foregroundStyle(Color(theme.ink)).lineLimit(2)
                if page.title != nil, let host = page.host { Text(host).font(theme.type.detail).foregroundStyle(Color(theme.secondary)).lineLimit(1) }
            }
            .frame(maxWidth: height * 200 / 64, alignment: .leading).padding(.leading, 12).padding(.trailing, 16)
        }
        .frame(height: height).background(Color(theme.code)).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .help(page.url)
        .accessibilityElement(children: .ignore).accessibilityLabel(page.spoken)
        .modifier(Cross(label: "Remove Preview", help: "Remove Preview", press: remove))
        .accessibilityElement(children: .contain)
    }
}

/// Opens the file browser.
struct AttachButton: View {
    @Environment(\.theme) private var theme
    let store: ChatStore, place: String
    var body: some View {
        ToolButton("Attach Files", symbol: "plus") { store.attaching = place }
            .background(Color(theme.control), in: Circle())
            .fileImporter(isPresented: Binding { store.attaching == place } set: { if !$0, store.attaching == place { store.attaching = nil } }, allowedContentTypes: [.item, .folder], allowsMultipleSelection: true) { chosen in
                if case .success(let urls) = chosen { store.attach(urls.map(Incoming.file), in: ChatStore.parts(place).thread) }
            }
    }
}
