import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// The pictures in a chat or a thread, one at a time and as large as the screen allows.
/// Swipe for the next one, pinch or double-tap to look closer, tap to see only the picture, and pull it down to go back.
struct PhonePictures: View {
    struct Page: Hashable { let message: Message.ID, file: Attachment.ID }
    @Environment(\.theme) private var theme
    @Environment(\.motion) private var motion
    let store: ChatStore
    let thread: Message.ID?
    @State private var page: Page?
    /// Only the picture, without its name and buttons.
    @State private var bare = false

    init(store: ChatStore, thread: Message.ID?) {
        self.store = store; self.thread = thread
        _page = State(initialValue: store.viewing.map { Page(message: $0.message, file: $0.file) })
    }

    private var all: [(page: Page, message: Message, file: Attachment)] { store.gallery(in: thread).map { (Page(message: $0.message.id, file: $0.file.id), $0.message, $0.file) } }

    var body: some View {
        let all = all, shown = all.first { $0.page == page }
        NavigationStack {
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(all, id: \.page) { one in
                        OnePicture(store: store, message: one.message, file: one.file, isShown: one.page == page, bare: $bare).containerRelativeFrame([.horizontal, .vertical])
                    }
                }.scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging).scrollPosition(id: $page).scrollIndicators(.never).scrollEdgeEffectHidden(true)
            .ignoresSafeArea().background(Color(theme.page).ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    if let shown {
                        VStack(spacing: 0) {
                            Text(shown.file.name).font(.heading).foregroundStyle(Color(theme.ink)).truncationMode(.middle)
                            Text([shown.message.from?.isMe == true ? "You" : shown.message.from?.name, ChatTime.brief(shown.message.date, now: store.now())].compactMap { $0 }.joined(separator: ", "))
                                .font(.detail).foregroundStyle(Color(theme.secondary))
                        }.lineLimit(1).accessibilityElement(children: .combine)
                    }
                }
                ToolbarItem(placement: .topBarLeading) {
                    if let shown { Button("Share", systemImage: "square.and.arrow.up") { store.share(shown.file, of: shown.message) }.tint(Color(theme.ink)) }
                }
                ToolbarItem(placement: .topBarTrailing) { Button("Close", systemImage: "xmark", role: .close) { store.viewing = nil }.tint(Color(theme.ink)) }
            }
            .toolbarVisibility(bare ? .hidden : .visible, for: .navigationBar)
        }
        .statusBarHidden(bare).animation(motion.quick, value: bare)
        .onChange(of: page) { if let page, store.viewing != nil { store.viewing = Viewing(message: page.message, file: page.file, thread: thread) } }
        .onChange(of: all.isEmpty) { _, none in if none { store.viewing = nil } }
        .onDisappear { store.files.lookAway() }
    }
}

private struct OnePicture: View {
    @Environment(\.theme) private var theme
    @Environment(\.scenePhase) private var phase
    let store: ChatStore, message: Message, file: Attachment, isShown: Bool
    @Binding var bare: Bool
    @State private var large: CGImage?
    @State private var problem: String?

    /// The small copy stands in until the large one is here. One that was cropped for the chat can't.
    private var image: CGImage? {
        let shape = file.shape
        return large ?? (max(shape.width / shape.height, shape.height / shape.width) > Mosaic.stretch ? nil : store.files.images[file.id])
    }

    var body: some View {
        ZStack {
            if let image { ZoomingPicture(image: image, shape: file.shape, isShown: isShown, bare: $bare) }
            else if let problem { Text(problem).font(.secondaryText).foregroundStyle(Color(theme.secondary)).multilineTextAlignment(.center).padding(32) }
            else { Wait(fraction: loaded, show: isShown) }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(["Picture", file.name, problem].compactMap { $0 }.joined(separator: ", ")).accessibilityAddTraits(.isImage)
        .accessibilityHidden(!isShown)
        // A large copy takes a lot of memory, so only the one on screen has it, and only while there is a screen.
        .task(id: needsLarge) {
            guard needsLarge else { large = nil; return }
            problem = nil
            store.files.lookClosely(at: file, of: message)
            do { let close = try await store.files.large(file, of: message); if !Task.isCancelled { large = close } } catch { if !Task.isCancelled, image == nil { problem = ChatProblem.of(error).message } }
        }
    }
    private var needsLarge: Bool { isShown && phase != .background }
    private var loaded: Double? { if case .loading(let done) = store.files.states[file.id] { return done }; return nil }
}

/// The system's scroll view, which pinches and moves the way Photos does.
private struct ZoomingPicture: UIViewRepresentable {
    let image: CGImage, shape: CGSize, isShown: Bool
    @Binding var bare: Bool

    func makeUIView(context: Context) -> Scroll { Scroll() }
    func updateUIView(_ view: Scroll, context: Context) {
        view.bare = { if bare != $0 { bare = $0 } }; view.toggle = { bare.toggle() }
        view.show(image, shape)
        if !isShown { view.zoomScale = 1 }
    }

    final class Scroll: UIScrollView, UIScrollViewDelegate {
        private let picture = UIImageView()
        private var shape = CGSize.zero, laidOut = CGSize.zero
        var bare: (Bool) -> Void = { _ in }, toggle: () -> Void = {}

        init() {
            super.init(frame: .zero)
            delegate = self; contentInsetAdjustmentBehavior = .never; showsVerticalScrollIndicator = false; showsHorizontalScrollIndicator = false; decelerationRate = .fast
            addSubview(picture)
            let once = UITapGestureRecognizer(target: self, action: #selector(tapped)), twice = UITapGestureRecognizer(target: self, action: #selector(tappedTwice))
            twice.numberOfTapsRequired = 2; once.require(toFail: twice)
            addGestureRecognizer(once); addGestureRecognizer(twice)
        }
        required init?(coder: NSCoder) { nil }

        func show(_ image: CGImage, _ shape: CGSize) {
            if picture.image?.cgImage !== image { picture.image = UIImage(cgImage: image) }
            if self.shape != shape { self.shape = shape; laidOut = .zero; setNeedsLayout() }
        }

        /// What the name and buttons leave free. It stays the same when they go, so the picture doesn't move.
        private var free: CGRect {
            let edge = window?.safeAreaInsets ?? .zero
            return bounds.size.applying(.identity).rect.inset(by: UIEdgeInsets(top: edge.top + 52, left: edge.left, bottom: max(edge.bottom, 16), right: edge.right))
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            if laidOut != bounds.size, shape.width > 0, window != nil {
                laidOut = bounds.size
                zoomScale = 1
                let fit = min(1, free.width / shape.width, free.height / shape.height)
                picture.frame = CGRect(x: 0, y: 0, width: max(shape.width * fit, 1), height: max(shape.height * fit, 1))
                contentSize = picture.frame.size
                maximumZoomScale = max(4, 2 / fit)
            }
            center()
        }
        /// In the middle while there is room around it. A close look may use the whole screen.
        private func center() {
            let area = zoomScale > 1.01 ? bounds.size.rect : free, size = picture.frame.size
            contentInset = UIEdgeInsets(top: max(area.minY + (area.height - size.height) / 2, 0), left: max(area.minX + (area.width - size.width) / 2, 0), bottom: 0, right: 0)
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }
        func scrollViewDidZoom(_ scrollView: UIScrollView) { center() }
        func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) { bare(true) }
        func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) { bare(scale > 1.01) }

        // VoiceOver's double tap comes as a tap, and would take away the buttons it needs.
        @objc private func tapped() { if !UIAccessibility.isVoiceOverRunning { toggle() } }
        @objc private func tappedTwice(_ tap: UITapGestureRecognizer) {
            guard zoomScale <= 1.01 else { setZoomScale(1, animated: true); return bare(false) }
            let at = tap.location(in: picture), closer = min(maximumZoomScale, max(2, min(1 / max(picture.frame.width / shape.width, 0.01), 4)))
            let size = CGSize(width: bounds.width / closer, height: bounds.height / closer)
            zoom(to: CGRect(x: at.x - size.width / 2, y: at.y - size.height / 2, width: size.width, height: size.height), animated: true)
        }
    }
}

private extension CGSize { var rect: CGRect { CGRect(origin: .zero, size: self) } }

// MARK: From the chat and back

/// A picture grows out of its place in the chat, and goes back there.
private struct PicturePlaces: EnvironmentKey { static let defaultValue: Namespace.ID? = nil }
extension EnvironmentValues {
    var picturePlaces: Namespace.ID? { get { self[PicturePlaces.self] } set { self[PicturePlaces.self] = newValue } }
}

struct GrowsInto: ViewModifier {
    @Environment(\.picturePlaces) private var places
    let message: Message.ID, file: Attachment.ID
    func body(content: Content) -> some View {
        if let places { content.matchedTransitionSource(id: PhonePictures.Page(message: message, file: file), in: places) { $0.clipShape(.rect(cornerRadius: 12, style: .continuous)) } } else { content }
    }
}

/// Opens the pictures of a chat or a thread.
struct OpensPictures: ViewModifier {
    let store: ChatStore, thread: Message.ID?
    @Namespace private var places
    private var isOpen: Binding<Bool> { Binding { store.viewing != nil && store.viewing?.thread == thread } set: { if !$0 { store.viewing = nil } } }

    func body(content: Content) -> some View {
        content.environment(\.picturePlaces, places).environment(\.inThread, thread)
            .fullScreenCover(isPresented: isOpen) {
                PhonePictures(store: store, thread: thread)
                    .navigationTransition(.zoom(sourceID: store.viewing.map { PhonePictures.Page(message: $0.message, file: $0.file) }, in: places))
            }
    }
}

// MARK: Handing out

/// What can be done with a picture or a file you hold.
struct FileChoices: View {
    @Environment(\.inThread) private var thread
    let store: ChatStore, file: Attachment, message: Message
    var body: some View {
        if thread == nil, message.pos != nil, store.selected?.isActive == true {
            Button("Reply in Thread", systemImage: "arrowshape.turn.up.left") { store.reply(to: message.id) }
        }
        if message.failed?.isEmpty == false { Unsent(store: store, message: message) }
        Button("Share", systemImage: "square.and.arrow.up") { store.share(file, of: message) }
        if file.isPicture { Button("Copy", systemImage: "doc.on.doc") { store.copy(file, of: message) } }
    }
}

/// For a message that couldn't be sent.
struct Unsent: View {
    let store: ChatStore, message: Message
    var body: some View {
        Button("Try Again", systemImage: "arrow.clockwise") { store.sendAgain(message) }
        Button("Delete", systemImage: "trash", role: .destructive) { store.delete(unsent: message) }
    }
}

extension ChatStore {
    /// iOS's own sheet, which can save a picture to Photos and any file to Files.
    func share(_ file: Attachment, of message: Message) {
        Task {
            guard let url = await files.copy(file, of: message) else { return }
            let window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }?.keyWindow
            var top = window?.rootViewController
            while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
            top?.present(UIActivityViewController(activityItems: [url], applicationActivities: nil), animated: true)
        }
    }
    /// The fresh copy that is on screen, not the file someone else made. That one is for sharing.
    func copy(_ file: Attachment, of message: Message) {
        Task {
            let image = (try? await files.large(file, of: message)) ?? files.images[file.id]
            if let image { UIPasteboard.general.image = UIImage(cgImage: image) }
        }
    }
}
