import SwiftUI

/// What goes with the message being written, above its words. Nothing is drawn while there is nothing.
struct ComposerTray: View {
    @Environment(\.motion) private var motion
    @Bindable var store: ChatStore
    let place: String
    static let height: CGFloat = 64

    var body: some View {
        let waiting = store.waiting(in: place), adding = (store.files.adding[place] ?? 0) > 0
        if !waiting.isEmpty || adding {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(waiting) { file in
                        WaitingTile(store: store, file: file) { store.detach(file, from: place) }.transition(motion.rise)
                    }
                    if adding { Adding() }
                }
                .padding(.top, 12).padding(.bottom, 8)
            }
            // More than fit run off under the edge of the box, not short of it.
            .contentMargins(.horizontal, 13, for: .scrollContent).padding(.horizontal, 1)
            .scrollIndicators(.never).scrollBounceBehavior(.basedOnSize)
            .animation(motion.quick, value: waiting)
            .accessibilityElement(children: .contain).accessibilityLabel("Files to send")
        }
    }

    /// Shown only if a copy is slow.
    private struct Adding: View {
        @Environment(\.theme) private var theme
        @State private var slow = false
        var body: some View {
            ZStack {
                if slow { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(theme.code)).overlay { ProgressView().controlSize(.small) } }
            }
            .frame(width: slow ? ComposerTray.height : 1, height: ComposerTray.height)
            .task { try? await Task.sleep(for: .milliseconds(400)); slow = true }
            .accessibilityLabel("Adding")
        }
    }
}

private struct WaitingTile: View {
    @Environment(\.theme) private var theme
    let store: ChatStore, file: WaitingFile, remove: () -> Void

    var body: some View {
        content
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(alignment: .topTrailing) {
                Button(action: remove) {
                    Image(systemName: "xmark").font(.smallSymbol.weight(.bold)).foregroundStyle(Color(theme.page))
                        .frame(width: 18, height: 18).background(Color(theme.secondary), in: Circle())
                        .overlay { Circle().strokeBorder(Color(theme.page), lineWidth: 1.5).padding(-1.5) }
                        .padding(4).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("Remove").accessibilityLabel("Remove \(file.name.printable())").offset(x: 8, y: -8)
            }
            .help(file.name.printable())
            .task { await store.files.show(file, at: store.place(file)) }
            .accessibilityElement(children: .contain).accessibilityLabel(file.width == nil ? file.name.printable() : "Picture, \(file.name.printable())")
    }

    @ViewBuilder private var content: some View {
        let shape = file.attachment.shape
        if shape.width > 0 {
            Color(theme.code).overlay {
                if let image = store.files.images[file.id] { Image(decorative: image, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: .fill) }
            }
            .frame(width: min(max(ComposerTray.height * shape.width / shape.height, 48), 128), height: ComposerTray.height)
            .clipped()
            // A cropped picture still counts at its full size otherwise, and VoiceOver outlines that.
            .contentShape([.interaction, .accessibility], Rectangle())
            .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color(theme.ink).opacity(0.08)) }
        } else {
            HStack(spacing: 8) {
                Image(systemName: file.attachment.symbol).font(.toolSymbol).imageScale(.large).foregroundStyle(Color(theme.accent)).frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(file.name.printable()).font(.secondaryText.weight(.medium)).foregroundStyle(Color(theme.ink)).truncationMode(.middle)
                    Text(file.attachment.sizeText).font(.detail).foregroundStyle(Color(theme.secondary))
                }.lineLimit(1).frame(maxWidth: 140, alignment: .leading)
            }
            .padding(.leading, 12).padding(.trailing, 16).frame(height: ComposerTray.height).background(Color(theme.code))
        }
    }
}

/// Opens the file browser.
struct AttachButton: View {
    let store: ChatStore, place: String
    var body: some View {
        ToolButton("Attach Files", symbol: "plus") { store.attaching = place }
            .fileImporter(isPresented: Binding { store.attaching == place } set: { if !$0, store.attaching == place { store.attaching = nil } }, allowedContentTypes: [.item, .folder], allowsMultipleSelection: true) { chosen in
                if case .success(let urls) = chosen { store.attach(urls.map(Incoming.file), in: ChatStore.parts(place).thread) }
            }
    }
}
