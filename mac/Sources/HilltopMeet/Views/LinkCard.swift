import SwiftUI

/// The page behind a link, under the words. Drawing it asks nobody: it came with the message. The site hears from this device only when someone opens it or presses play.
struct MessageLink: View {
    @Environment(\.theme) private var theme
    @Environment(\.motion) private var motion
    @Environment(\.openURL) private var openURL
    @Environment(\.inThread) private var thread
    @Environment(\.dynamicTypeSize) private var type
    @Environment(ChatStore.self) private var store: ChatStore?
    // Text grows on an iPhone, and the card with it.
    @ScaledMetric(relativeTo: .body) private var widest = 320.0
    let message: Message, preview: LinkPreview

    private var me: Playing { Playing(message: message.id, thread: thread) }
    private var isPlaying: Bool { store?.playing == me }
    private var image: CGImage? { preview.picture.flatMap { store?.files.images[$0.id] } }
    /// A small picture stays small, beside the words.
    private var isBeside: Bool { preview.plays == nil && !type.isAccessibilitySize && (preview.picture.map { $0.width < 400 } ?? false) }
    private var hasStage: Bool { !isBeside && (preview.picture != nil || preview.plays != nil) }
    /// It keeps its shape while a video plays, so nothing moves.
    private var shape: CGFloat { min(max(preview.picture?.ratio ?? 16 / 9, 1), 2.5) }

    var body: some View {
        VStack(spacing: 0) {
            if hasStage { stage.aspectRatio(shape, contentMode: .fit) }
            Button(action: open) {
                HStack(spacing: 0) {
                    if isBeside { picture.frame(width: 88).frame(maxHeight: .infinity).clipped() }
                    words
                }
                .fixedSize(horizontal: false, vertical: true).contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
        .background(Color(theme.code)).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .frame(maxWidth: widest, alignment: .leading)
        .help(preview.url).padding(.top, 4).padding(.bottom, 6)
        .modifier(OnScreen { on in
            if let file = preview.picture?.file { if on { store?.files.show(file, of: message, in: thread) } else { store?.files.hide(file, in: thread) } }
            if !on, isPlaying { store?.playing = nil }
        })
    }

    private func open() { if let page = preview.page { openURL(page) } }

    @ViewBuilder private var stage: some View {
        if isPlaying, let plays = preview.plays {
            // A site can refuse to play here. Then its page can.
            VideoPlayer(plays: plays) { store?.playing = nil; open() }
        } else {
            Button { if preview.plays != nil, let store { store.playing = me } else { open() } } label: {
                picture.overlay { if preview.plays != nil { PlayMark(size: 52) } }.contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
    }
    private var picture: some View {
        Color(theme.control)
            .overlay(alignment: (preview.picture?.ratio ?? 1) < 1 ? .top : .center) {
                if let image { Image(decorative: image, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: .fill).transition(.opacity) }
            }
            .clipped().animation(motion.quick, value: image != nil)
    }
    private var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let title = preview.title, !title.isEmpty { Text(title).font(theme.type.button).foregroundStyle(Color(theme.ink)).lineLimit(type.isAccessibilitySize ? 4 : 2) }
            if let text = preview.text, !text.isEmpty { Text(text).font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary)).lineLimit(type.isAccessibilitySize ? 2 : 1) }
            if let host = preview.host { Text(host).font(theme.type.detail).foregroundStyle(Color(theme.secondary)).lineLimit(1).truncationMode(.head) }
        }
        .multilineTextAlignment(.leading).padding(.horizontal, 12).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Says that a picture is of a video. It looks the same on any picture, light or dark.
struct PlayMark: View {
    @Environment(\.theme) private var theme
    let size: CGFloat
    var body: some View {
        Image(systemName: "play.fill").resizable().scaledToFit().foregroundStyle(Color(theme.onPicture)).frame(height: size * 0.36).offset(x: size * 0.03)
            .frame(width: size, height: size).background(Color(theme.overPicture).opacity(0.6), in: Circle()).accessibilityHidden(true)
    }
}

/// A message is one thing to VoiceOver, so its video is among its actions.
struct PlayVideo: View {
    let store: ChatStore, message: Message, thread: Message.ID?
    var body: some View {
        if message.preview?.plays != nil {
            let me = Playing(message: message.id, thread: thread), on = store.playing == me
            Button(on ? "Stop Video" : "Play Video") { store.playing = on ? nil : me }
        }
    }
}

/// Finds what is behind a link while it's being written: at once for one that was pasted, and otherwise when the typing pauses.
struct LooksAtLinks: ViewModifier {
    let store: ChatStore, place: String
    @State private var before = 0
    func body(content: Content) -> some View {
        let words = store.keep.drafts[place] ?? ""
        content.task(id: [place, words]) {
            let typing = abs(words.count - before) < 4
            before = words.count
            if typing { try? await Task.sleep(for: .milliseconds(500)) }
            if Task.isCancelled { return }
            await store.lookForPreview(in: place, typing: typing)
            // The last word is a whole address if nothing follows it for a while.
            guard typing, store.preview(in: place) == nil, (try? await Task.sleep(for: .seconds(1.5))) != nil else { return }
            await store.lookForPreview(in: place, typing: false)
        }
    }
}
