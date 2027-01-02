import SwiftUI
import UIKit

/// The pictures in a chat or a thread, one at a time and as large as the screen allows.
/// Swipe for the next one, pinch or double-tap to look closer, tap to see only the picture, and pull it down to go back.
struct PhonePictures: View {
    typealias Page = PicturePage
    @Environment(\.theme) private var theme
    @Environment(\.motion) private var motion
    let store: ChatStore
    let thread: Message.ID?
    @State private var page: Page?
    /// Only the picture, without its name and buttons.
    @State private var bare = false
    /// The question whose choices these are, when one was opened from it.
    @State private var question: Message.ID?
    @State private var part: Int?

    init(store: ChatStore, thread: Message.ID?) {
        self.store = store; self.thread = thread
        _page = State(initialValue: store.viewing.map { Page(message: $0.message, file: $0.file) })
        _question = State(initialValue: store.viewing.flatMap { $0.among ? $0.message : nil })
        _part = State(initialValue: store.viewing?.part)
    }

    private var all: [(page: Page, message: Message, file: Attachment)] { (question.map { store.choices(of: $0, part) } ?? store.gallery(in: thread)).map { (Page(message: $0.message.id, file: $0.file.id), $0.message, $0.file) } }

    var body: some View {
        let all = all, at = all.firstIndex { $0.page == page }, shown = at.map { all[$0] }
        let choice = question == nil ? nil : shown.flatMap { store.choice(with: $0.file, of: $0.message, part) }
        let chooses = question != nil && (all.first.flatMap { one in store.chat(one.message.chat).map(one.message.canAnswer) } ?? false)
        NavigationStack {
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(all, id: \.page) { one in
                        OnePicture(store: store, message: one.message, file: one.file, isShown: one.page == page, foot: chooses ? 66 : 0, bare: $bare).containerRelativeFrame([.horizontal, .vertical])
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
                            Text(choice.map { shown.message.question!.part(part).options[$0].name } ?? shown.file.name).font(.heading).foregroundStyle(Color(theme.ink)).truncationMode(.middle)
                            Text(choice.map { shown.message.place(of: $0, part, among: all.count, at: at ?? 0) } ?? [shown.message.from?.isMe == true ? "You" : shown.message.from?.name, ChatTime.brief(shown.message.date, now: store.now())].compactMap { $0 }.joined(separator: ", "))
                                .font(.detail).foregroundStyle(Color(theme.secondary))
                        }.lineLimit(1).accessibilityElement(children: .combine)
                    }
                }
                ToolbarItem(placement: .topBarLeading) {
                    if let shown { Button("Share", systemImage: "square.and.arrow.up") { store.share(shown.file, of: shown.message) }.tint(Color(theme.ink)) }
                }
                if let shown, store.canMakeReaction(shown.file, of: shown.message) {
                    ToolbarItem(placement: question == nil ? .bottomBar : .topBarLeading) {
                        Button("Make Reaction", systemImage: "face.smiling") { store.makeReaction(shown.file, of: shown.message, in: thread) }.tint(Color(theme.ink))
                    }
                }
                if let shown, store.canMarkUp(shown.file, of: shown.message) {
                    // Under a choice is where you choose it.
                    if question == nil { ToolbarSpacer(.flexible, placement: .bottomBar) }
                    ToolbarItem(placement: question == nil ? .bottomBar : .topBarLeading) { Button("Mark Up", systemImage: "pencil.tip.crop.circle") { markUp(shown.file, of: shown.message) }.tint(Color(theme.ink)) }
                }
                ToolbarItem(placement: .topBarTrailing) { Button("Close", systemImage: "xmark", role: .close) { store.viewing = nil }.tint(Color(theme.ink)) }
            }
            .overlay(alignment: .bottom) {
                if chooses, let shown, let choice, !bare { ChoosePicture(store: store, message: shown.message, part: part, choice: choice) { store.viewing = nil }.padding(.bottom, 8).transition(.opacity) }
            }
            .toolbarVisibility(bare ? .hidden : .visible, for: .navigationBar, .bottomBar)
        }
        .fullScreenCover(item: Bindable(store).makingReaction) { PictureCrop(store: store, draft: $0).modifier(Themed()) }
        .statusBarHidden(bare).animation(motion.quick, value: bare)
        .onChange(of: page) { if let page, store.viewing != nil { store.viewing = Viewing(message: page.message, file: page.file, thread: thread, among: question != nil, part: part) } }
        .onChange(of: all.isEmpty) { _, none in if none { store.viewing = nil } }
        .onDisappear { store.files.lookAway() }
    }
}

extension PhonePictures {
    /// This one goes and the same picture is there to draw on, in the same place.
    fileprivate func markUp(_ file: Attachment, of message: Message) {
        store.markUp(file, of: message)
        var still = Transaction(); still.disablesAnimations = true
        withTransaction(still) { store.viewing = nil }
    }
}

private struct OnePicture: View {
    @Environment(\.theme) private var theme
    @Environment(\.scenePhase) private var phase
    let store: ChatStore, message: Message, file: Attachment, isShown: Bool, foot: CGFloat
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
            if let image { ZoomingPicture(image: image, shape: file.shape, isShown: isShown, foot: foot, bare: $bare) { store.files.seen = $0 } }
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
    let image: CGImage, shape: CGSize, isShown: Bool, foot: CGFloat
    @Binding var bare: Bool
    /// Where it is on the screen.
    let onPlace: (CGRect) -> Void

    func makeUIView(context: Context) -> Scroll { Scroll() }
    func updateUIView(_ view: Scroll, context: Context) {
        view.bare = { if bare != $0 { bare = $0 } }; view.toggle = { bare.toggle() }
        view.foot = foot; view.show(image, shape)
        view.onPlace = isShown ? onPlace : { _ in }; view.place()
        if !isShown { view.zoomScale = 1 }
    }

    final class Scroll: UIScrollView, UIScrollViewDelegate {
        private let picture = UIImageView()
        private var shape = CGSize.zero, laidOut = CGSize.zero
        /// Room for a button under it.
        var foot: CGFloat = 0
        var bare: (Bool) -> Void = { _ in }, toggle: () -> Void = {}, onPlace: (CGRect) -> Void = { _ in }
        /// The page fills the screen while it is shown, wherever it is as it comes in.
        func place() { onPlace(picture.frame.offsetBy(dx: -contentOffset.x, dy: -contentOffset.y)) }
        func scrollViewDidScroll(_ scrollView: UIScrollView) { place() }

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
            return bounds.size.applying(.identity).rect.inset(by: UIEdgeInsets(top: edge.top + 52, left: edge.left, bottom: max(edge.bottom, 16) + foot, right: edge.right))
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
            place()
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

/// Opens the pictures of a chat or a thread.
struct OpensPictures: ViewModifier {
    let store: ChatStore, thread: Message.ID?
    @Namespace private var places
    private var isOpen: Binding<Bool> { Binding { store.viewing != nil && store.viewing?.thread == thread } set: { if !$0 { store.viewing = nil } } }

    func body(content: Content) -> some View {
        content.environment(\.picturePlaces, places).environment(\.inThread, thread)
            .fullScreenCover(item: Binding {
                store.viewing == nil && store.makingReaction?.thread == thread ? store.makingReaction : nil
            } set: { store.makingReaction = $0 }) { PictureCrop(store: store, draft: $0).modifier(Themed()) }
            .fullScreenCover(isPresented: isOpen) {
                PhonePictures(store: store, thread: thread)
                    .navigationTransition(.zoom(sourceID: store.viewing.map { PhonePictures.Page(message: $0.message, file: $0.file) }, in: places))
            }
    }
}
