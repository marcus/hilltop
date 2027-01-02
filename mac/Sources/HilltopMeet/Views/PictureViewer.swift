#if os(macOS)
import AppKit
import SwiftUI

/// One picture, as large as the window allows. The arrow keys go to the next, and Esc goes back.
struct PictureViewer: View {
    @Environment(\.theme) private var theme
    @Environment(\.motion) private var motion
    @Bindable var store: ChatStore
    let message: Message, file: Attachment
    @State private var large: CGImage?
    @State private var problem: String?
    /// Grown from its place in the chat.
    @State private var open = false
    @State private var settled = false
    @FocusState private var focused: Bool
    private static let edge = EdgeInsets(top: 64, leading: 72, bottom: 32, trailing: 72)
    /// The choice of a question it belongs to, and room under it to choose it.
    private var choice: Int? { store.viewing?.among == true ? store.choice(with: file, of: message, part) : nil }
    private var part: Int? { store.viewing?.part }
    private var foot: CGFloat { choice != nil && store.chat(message.chat).map(message.canAnswer) == true ? 68 : 0 }

    var body: some View {
        GeometryReader { window in
            let target = fitted(in: window.size), origin = window.frame(in: .global).origin
            let from = store.viewing?.from?.offsetBy(dx: -origin.x, dy: -origin.y)
            let frame = open ? target : from ?? target
            let all = CGRect(origin: .zero, size: window.size), shown = open ? all : store.viewing?.within?.offsetBy(dx: -origin.x, dy: -origin.y) ?? all
            ZStack(alignment: .topLeading) {
                Color(theme.page).opacity(open ? 1 : 0).contentShape(Rectangle()).onTapGesture(perform: close)
                // While it is being drawn on it isn't here.
                Group { if settled, let image {
                    ZoomingPicture(image: image, fit: target.size, pixels: file.shape, onBackdrop: close)
                        .padding(.top, 56).padding(.bottom, foot).accessibilityElement().accessibilityLabel("Picture, \(file.name)").accessibilityAddTraits(.isImage)
                } else {
                    Color(theme.code).overlay {
                        if let image { Image(decorative: image, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: .fill) }
                        else if let problem { Text(problem).font(theme.type.control).foregroundStyle(Color(theme.secondary)).padding() }
                        else { Wait(fraction: nil, show: true) }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: open ? 0 : 12, style: .continuous))
                    .frame(width: frame.width, height: frame.height).offset(x: frame.minX, y: frame.minY)
                    // It comes out from under the header, and goes back there.
                    .frame(width: all.width, height: all.height, alignment: .topLeading)
                    .mask(alignment: .topLeading) { Rectangle().frame(width: shown.width, height: shown.height).offset(x: shown.minX, y: shown.minY) }
                    .allowsHitTesting(false)
                } }.opacity(store.marking == nil ? 1 : 0)
                controls.opacity(open ? 1 : 0)
            }
        }
        .onGeometryChange(for: CGRect.self) { window in let at = window.frame(in: .global).origin; return fitted(in: window.size).offsetBy(dx: at.x, dy: at.y) } action: { store.files.seen = $0 }
        .onChange(of: store.marking == nil) { _, none in if none { focused = true } }
        .focusable().focused($focused).focusEffectDisabled()
        .onKeyPress(.leftArrow) { store.viewNext(-1); return .handled }
        .onKeyPress(.rightArrow) { store.viewNext(1); return .handled }
        .onKeyPress(.escape) { close(); return .handled }
        .onKeyPress(.space) { close(); return .handled }
        .onCopyCommand { store.files.copyInHand(file).flatMap { NSItemProvider(contentsOf: $0) }.map { [$0] } ?? [] }
        .onAppear {
            focused = true
            guard store.viewing?.from != nil, motion.slide != nil else { open = true; settled = true; return }
            withAnimation(motion.slide) { open = true } completion: { settled = true }
        }
        .task(id: file.id) {
            large = nil; problem = nil
            store.files.lookClosely(at: file, of: message)
            do { large = try await store.files.large(file, of: message) } catch { if !Task.isCancelled, image == nil { problem = ChatProblem.of(error).message } }
        }
        .onDisappear { store.files.lookAway(); store.files.seen = nil }
        .accessibilityElement(children: .contain).accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, close)
    }

    /// The small copy stands in until the large one is here. One that was cropped for the chat can't.
    private var image: CGImage? {
        if let large { return large }
        let shape = file.shape, long = max(shape.width / shape.height, shape.height / shape.width)
        return long > Mosaic.stretch ? nil : store.files.images[file.id]
    }

    private func fitted(in window: CGSize) -> CGRect {
        let room = CGSize(width: max(window.width - Self.edge.leading - Self.edge.trailing, 40), height: max(window.height - Self.edge.top - max(Self.edge.bottom, foot), 40))
        let scale = min(1, room.width / file.shape.width, room.height / file.shape.height)
        let size = CGSize(width: max(file.shape.width * scale, 1), height: max(file.shape.height * scale, 1))
        // Centered in what is left under the buttons, where the zooming view puts it too.
        return CGRect(x: (window.width - size.width) / 2, y: 56 + (window.height - 56 - foot - size.height) / 2, width: size.width, height: size.height)
    }

    private func close() {
        // Back to where it came from, if it is still there.
        guard store.viewing?.from != nil, motion.slide != nil else { store.viewing = nil; return }
        settled = false
        withAnimation(motion.slide) { open = false } completion: { store.viewing = nil }
    }

    /// Goes on from the picture as it shows.
    private func markUp() { store.markUp(file, of: message, showing: image) }

    private var controls: some View {
        ZStack {
            VStack(spacing: 1) {
                Text(choice.map { message.question!.part(part).options[$0].name } ?? file.name).font(theme.type.button).foregroundStyle(Color(theme.ink)).truncationMode(.middle)
                Text(choice.map { place($0) } ?? [message.from?.isMe == true ? "You" : message.from?.name, ChatTime.brief(message.date, now: store.now())].compactMap { $0 }.joined(separator: ", "))
                    .font(theme.type.detail).foregroundStyle(Color(theme.secondary))
            }
            .lineLimit(1).padding(.horizontal, 188).frame(height: 56).frame(maxHeight: .infinity, alignment: .top)
            HStack(spacing: 4) {
                if store.canMakeReaction(file, of: message) {
                    ToolButton("Make Reaction", symbol: "face.smiling") { store.makeReaction(file, of: message, in: store.viewing?.thread) }
                }
                if store.canMarkUp(file, of: message) { ToolButton("Mark Up", symbol: "pencil.tip.crop.circle", action: markUp) }
                ToolButton("Copy", symbol: "doc.on.doc") { store.copy(file, of: message) }
                SaveButton(store: store, file: file, message: message)
                ToolButton("Close", symbol: "xmark", action: close)
            }
            .padding(.trailing, 16).frame(height: 56).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            HStack {
                step(-1, "Previous Picture", "chevron.left")
                Spacer()
                step(1, "Next Picture", "chevron.right")
            }.padding(.horizontal, 16)
            if let choice, foot > 0 {
                ChoosePicture(store: store, message: message, part: part, choice: choice, done: close).keyboardShortcut(.defaultAction)
                    .frame(height: foot).frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
    }
    private func place(_ choice: Int) -> String { message.place(of: choice, part, among: store.gallery.count, at: store.gallery.firstIndex { $0.file.id == file.id } ?? 0) }

    @ViewBuilder private func step(_ by: Int, _ label: String, _ symbol: String) -> some View {
        let all = store.gallery
        if let i = all.firstIndex(where: { $0.file.id == file.id && $0.message.id == message.id }), all.indices.contains(i + by) {
            Button { store.viewNext(by) } label: { Image(systemName: symbol).font(theme.type.toolSymbol.weight(.semibold)).frame(width: 16, height: 16) }
                .controlSize(.large).modifier(FloatingButton(round: true)).help(label).accessibilityLabel(label)
        }
    }
}

/// Pinch, scroll or double-click to look closer.
private struct ZoomingPicture: NSViewRepresentable {
    let image: CGImage, fit: CGSize, pixels: CGSize
    let onBackdrop: () -> Void

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = Scroll()
        scroll.contentView = Centered()
        scroll.drawsBackground = false; scroll.allowsMagnification = true
        scroll.hasVerticalScroller = true; scroll.hasHorizontalScroller = true; scroll.autohidesScrollers = true; scroll.scrollerStyle = .overlay
        scroll.documentView = Canvas()
        return scroll
    }

    func updateNSView(_ view: NSScrollView, context: Context) {
        guard let scroll = view as? Scroll, let canvas = view.documentView as? Canvas else { return }
        canvas.layer?.contents = image
        canvas.closer = max(pixels.width / max(fit.width, 1), 1) > 1.2 ? pixels.width / max(fit.width, 1) : 2
        scroll.onBackdrop = onBackdrop
        scroll.minMagnification = 1; scroll.maxMagnification = max(canvas.closer * 2, 4)
        if canvas.frame.size != fit { scroll.magnification = 1; canvas.frame.size = fit }
    }

    final class Scroll: NSScrollView {
        var onBackdrop: () -> Void = {}
        override var acceptsFirstResponder: Bool { false }
        override func mouseDown(with event: NSEvent) { onBackdrop() }
    }
    /// Keeps a picture smaller than the window in the middle.
    final class Centered: NSClipView {
        override init(frame: NSRect) { super.init(frame: frame); drawsBackground = false }
        required init?(coder: NSCoder) { nil }
        override func constrainBoundsRect(_ proposed: NSRect) -> NSRect {
            var r = super.constrainBoundsRect(proposed)
            guard let document = documentView?.frame else { return r }
            if r.width > document.width { r.origin.x = (document.width - r.width) / 2 }
            if r.height > document.height { r.origin.y = (document.height - r.height) / 2 }
            return r
        }
    }
    final class Canvas: NSView {
        var closer: CGFloat = 2
        override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true; layer?.contentsGravity = .resize; layer?.minificationFilter = .trilinear }
        required init?(coder: NSCoder) { nil }
        override func mouseDown(with event: NSEvent) {
            guard event.clickCount == 2, let scroll = enclosingScrollView else { return }
            scroll.animator().setMagnification(scroll.magnification > 1.01 ? 1 : closer, centeredAt: convert(event.locationInWindow, from: nil))
        }
    }
}
#endif
