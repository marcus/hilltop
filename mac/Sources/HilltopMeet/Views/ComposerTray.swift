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
        let waiting = store.waiting(in: place), adding = (store.files.adding[place] ?? 0) > 0
        if !waiting.isEmpty || adding {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(waiting) { file in
                        WaitingTile(store: store, file: file, height: height) { store.detach(file, from: place) }.transition(motion.rise)
                    }
                    if adding { Adding(height: height) { store.stopAdding(to: place) }.transition(motion.rise) }
                }
                .padding(.top, 16).padding(.bottom, 4)
            }
            // More than fit run off under the edge of the box, not short of it.
            .contentMargins(.horizontal, 16, for: .scrollContent)
            .scrollIndicators(.never).scrollBounceBehavior(.basedOnSize)
            .animation(motion.quick, value: waiting)
            .accessibilityElement(children: .contain).accessibilityLabel("Files to send")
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

/// Takes something out of the message box, from its corner.
private struct Cross: ViewModifier {
    @Environment(\.theme) private var theme
    let label: String, help: String, press: () -> Void
    #if os(iOS)
    // Large enough for a finger, with the cross in the corner.
    private static let size: CGFloat = 22, reach: CGFloat = 11
    #else
    private static let size: CGFloat = 18, reach: CGFloat = 4
    #endif

    func body(content: Content) -> some View {
        content.overlay(alignment: .topTrailing) {
            Button(action: press) {
                Image(systemName: "xmark").font(theme.type.smallSymbol.weight(.bold)).foregroundStyle(Color(theme.page)).dynamicTypeSize(...DynamicTypeSize.large)
                    .frame(width: Self.size, height: Self.size).background(Color(theme.secondary), in: Circle())
                    .overlay { Circle().strokeBorder(Color(theme.page), lineWidth: 1.5).padding(-1.5) }
                    .padding(Self.reach).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help(help).accessibilityLabel(label).offset(x: Self.reach + 4, y: -Self.reach - 4)
        }
    }
}

private struct WaitingTile: View {
    @Environment(\.theme) private var theme
    let store: ChatStore, file: WaitingFile, height: CGFloat, remove: () -> Void

    var body: some View {
        content
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityElement(children: .ignore).accessibilityLabel(file.width == nil ? file.name.printable() : "Picture, \(file.name.printable())")
            .modifier(Cross(label: "Remove \(file.name.printable())", help: "Remove", press: remove))
            .help(file.name.printable())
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
