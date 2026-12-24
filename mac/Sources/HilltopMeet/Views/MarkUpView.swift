import SwiftUI

/// Draws on a picture. It grows out of the message box, or from where it was being looked at, and goes back into the message box.
struct MarkUpView: View {
    @Environment(\.theme) private var theme
    @Environment(\.motion) private var motion
    let store: ChatStore, marking: MarkingUp
    /// Grown from its place.
    @State private var open = false
    /// It has stopped moving, so there can be drawing.
    @State private var settled = false
    /// Where the picture was when it set off for home, zoom included.
    @State private var left: CGRect?
    @State private var inks = false
    /// Counts the ways in and out, because one can be interrupted by the next.
    @State private var way = 0

    var body: some View {
        GeometryReader { keyed in GeometryReader { safe in
            GeometryReader { window in
                let insets = self.insets(safe.safeAreaInsets), origin = window.frame(in: .global).origin
                let target = MarkupCanvas.restingFrame(for: marking.shape, in: window.size, insets: insets), home = self.home?.offsetBy(dx: -origin.x, dy: -origin.y)
                let frame = open ? left ?? target : home ?? target
                ZStack(alignment: .topLeading) {
                    // The large picture on an iPhone sits on a page, so it goes from one color to the other.
                    if stays { Color(theme.page) }
                    Color(theme.sidebar).opacity(open ? 1 : 0).accessibilityHidden(true)
                    let drawing = settled && marking.editor != nil
                    Color(theme.code).overlay {
                        if let still = marking.still { Image(decorative: still, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: .fill).transition(.identity) }
                    }
                    // Never a fade from the picture without its marks, which would show for a moment what was hidden.
                    .transaction(value: marking.still.map(ObjectIdentifier.init)) { $0.animation = nil }
                    .clipShape(RoundedRectangle(cornerRadius: open || stays ? 0 : 12, style: .continuous))
                    .frame(width: frame.width, height: frame.height).offset(x: frame.minX, y: frame.minY)
                    // Its place can move while it is on its way there, as when the message box grows for a list.
                    .animation(motion.grow, value: home)
                    // With nowhere to go back to, it fades where it is.
                    .opacity(open || home != nil ? 1 : 0)
                    // It and the one being drawn on change places at once, because they are the same picture.
                    .modifier(Shown(shown: !drawing)).allowsHitTesting(false).accessibilityHidden(true)
                    // Whatever is under it is out of reach until it has gone, or a second press on Done could land there.
                    Color.clear.contentShape(Rectangle()).accessibilityHidden(true)
                    // It goes at once. Kept for the length of the movement, it would still be drawn on.
                    ZStack { if drawing, let editor = marking.editor { MarkupCanvas(editor: editor, insets: insets).transition(.identity) } }
                        .transaction { $0.animation = nil }
                    if let problem = marking.problem { note(problem).frame(maxWidth: .infinity, maxHeight: .infinity) }
                    // The keyboard only moves it while words are written on the picture, not when the message box gets it back.
                    let lift = marking.editor?.isTyping == true ? keyed.safeAreaInsets.bottom - safe.safeAreaInsets.bottom : 0
                    VStack(spacing: Self.air) {
                        if let unkept = marking.unkept { note(unkept).modifier(Arrives(shown: open)).allowsHitTesting(false) }
                        bar
                    }
                    .padding(.bottom, insets.bottom - barHeight - Self.air + (lift > 0 ? lift + 10 : 0)).padding(.horizontal, 12)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                }
            }
            .ignoresSafeArea()
        }.ignoresSafeArea(.keyboard) }
        .background { if let editor = marking.editor { MarkUpKeys(editor: editor, isTyping: editor.isTyping || marking.leaving, close: close) } }
        .onAppear { grow() }
        .onChange(of: marking.editor?.markup) { store.marked(marking) }
        // Words are kept while they are being written, not only once they are done.
        .task(id: marking.editor?.isTyping) {
            repeat { store.marked(marking); try? await Task.sleep(for: .milliseconds(500)) } while !Task.isCancelled && marking.editor?.isTyping == true
        }
        .accessibilityElement(children: .contain).accessibilityAddTraits(.isModal).accessibilityAction(.escape, close)
    }

    private struct Shown: ViewModifier {
        let shown: Bool
        func body(content: Content) -> some View { content.opacity(shown ? 1 : 0).transaction(value: shown) { $0.animation = nil } }
    }

    /// What went wrong. On its own background, because any picture can be under it.
    private func note(_ words: String) -> some View {
        Text(words).font(theme.type.control).foregroundStyle(Color(theme.ink)).multilineTextAlignment(.center).padding(.horizontal, 16).padding(.vertical, 10)
            .background(Color(theme.field), in: RoundedRectangle(cornerRadius: 20, style: .continuous)).padding(.horizontal, 12)
    }

    @ViewBuilder private var bar: some View {
        if let editor = marking.editor { tools(editor).modifier(Arrives(shown: open)) }
        else if marking.problem != nil { Button("Done", action: close).buttonStyle(ActionButton()).modifier(Arrives(shown: open)) }
    }

    #if os(macOS)
    private func tools(_ editor: MarkupEditor) -> some View { MarkUpBar(editor: editor, inks: $inks, done: close) }
    #else
    private func tools(_ editor: MarkupEditor) -> some View { MarkUpBar(editor: editor, inks: $inks, done: close, inOneRow: inOneRow) }
    @Environment(\.verticalSizeClass) private var tall
    @Environment(\.horizontalSizeClass) private var wide
    private var inOneRow: Bool { tall == .compact || wide == .regular }
    #endif

    /// Glass doesn't fade in or out by itself. It comes when the message box is no longer behind it, and goes at once.
    private struct Arrives: ViewModifier {
        let shown: Bool
        @Environment(\.motion) private var motion
        @State private var here = false
        func body(content: Content) -> some View {
            content.opacity(here ? 1 : 0).offset(y: here || motion.reduced ? 0 : 7).allowsHitTesting(shown).accessibilityHidden(!shown)
                .onChange(of: shown, initial: true) { withAnimation(shown ? motion.slide?.delay(0.12) : motion.quick) { here = shown } }
        }
    }

    /// Where it goes back to: its place in the message box, which may have moved, or where it was being looked at.
    private var home: CGRect? {
        if let file = marking.file, store.waiting(in: marking.place).contains(where: { $0.id == file.id }) {
            // It has yet to leave for a message box it only just joined.
            return store.files.tiles[file.id] ?? (left == nil ? marking.from : nil)
        }
        return marking.from
    }

    /// On an iPhone the large picture this came from has already gone, so nothing else may show until it is back.
    private var stays: Bool {
        #if os(iOS)
        marking.sent != nil && !marking.isMarked
        #else
        false
        #endif
    }

    // MARK: In and out

    #if os(macOS)
    /// Between the picture and the bar, and between the bar and the edge.
    private static let air: CGFloat = 16
    private let barHeight = MarkUpBar.height
    private func insets(_ safe: EdgeInsets) -> EdgeInsets { EdgeInsets(top: 52, leading: 24, bottom: barHeight + 2 * Self.air, trailing: 24) }
    #else
    private static let air: CGFloat = 12
    private var barHeight: CGFloat { inOneRow ? MarkUpBar.height : MarkUpBar.height + MarkUpBar.gap + MarkUpBar.row }
    private func insets(_ safe: EdgeInsets) -> EdgeInsets {
        EdgeInsets(top: safe.top + 8, leading: max(safe.leading, 8), bottom: barHeight + Self.air + max(safe.bottom, Self.air), trailing: max(safe.trailing, 8))
    }
    #endif

    private func grow() {
        way += 1
        let mine = way
        guard marking.from != nil, let move = motion.grow else { open = true; settled = true; left = nil; return }
        withAnimation(move) { open = true; left = nil } completion: { if way == mine { settled = true } }
    }

    private func close() {
        guard open else { return }
        // What couldn't be kept stays here, where it can be seen and tried again.
        guard store.settleMarkUp() else { return AccessibilityNotification.Announcement(marking.unkept ?? "").post() }
        way += 1; inks = false
        let mine = way
        if settled, let now = marking.editor?.pictureFrame, now.width > 0 { left = now }
        // What was drawn on a sent picture goes into a reply, so that is where you end up.
        let joins = marking.sent != nil && marking.isMarked
        if joins, let thread = ChatStore.parts(marking.place).thread {
            store.viewing = nil
            #if os(macOS)
            store.replying = thread
            #endif
            store.openThread(thread)
        }
        settled = false
        let go = {
            guard way == mine else { return }
            // The keyboard sets off with it.
            marking.leaving = true
            guard let move = motion.grow else { return land() }
            withAnimation(move) { open = false } completion: { if way == mine { land() } }
        }
        guard joins, let id = marking.file?.id else { return go() }
        Task {
            // Its place in the thread isn't there until the thread is.
            for _ in 0..<20 where store.files.tiles[id] == nil { try? await Task.sleep(for: .milliseconds(16)) }
            go()
        }
    }

    private func land() {
        #if os(iOS)
        let mine = way
        // Back to looking at it. It comes up under this one, which then goes.
        if stays, let sent = marking.sent {
            var still = Transaction(); still.disablesAnimations = true
            withTransaction(still) { store.viewing = sent }
        }
        Task {
            // The message box has to see it leave, also when nothing moves.
            try? await Task.sleep(for: .milliseconds(store.viewing == nil ? 30 : 120))
            if way == mine { store.closeMarkUp() }
        }
        #else
        store.closeMarkUp()
        #endif
    }
}
