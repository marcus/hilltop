#if os(macOS)
import AppKit
import SwiftUI

/// The system's scroll view, so pinching, scrolling and bouncing feel as they do everywhere else.
final class MarkupScroll: NSScrollView, NSTextViewDelegate {
    let editor: MarkupEditor, stage: MarkupStage
    var insets = EdgeInsets()
    private let paper = Paper()
    private var words: NSTextView?

    init(_ editor: MarkupEditor) {
        self.editor = editor
        stage = MarkupStage(editor.picture, editor.size)
        super.init(frame: .zero)
        contentView = Middle()
        drawsBackground = false; allowsMagnification = true; maxMagnification = 8; minMagnification = 1
        hasVerticalScroller = true; hasHorizontalScroller = true; autohidesScrollers = true; scrollerStyle = .overlay
        automaticallyAdjustsContentInsets = false
        // Every step of a fast stroke, not one for each frame.
        paper.layer?.addSublayer(stage.layer); paper.layer?.addSublayer(stage.handles)
        documentView = paper
        editor.redraw = { [weak self] in self?.refresh() }
        editor.snapped = { [weak self] drawn, clean in
            guard let self else { return }
            stage.snap(drawn, clean)
            Self.tap()
        }
        NotificationCenter.default.addObserver(self, selector: #selector(looked), name: NSView.boundsDidChangeNotification, object: contentView)
        contentView.postsBoundsChangedNotifications = true
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { nil }
    private static func tap() { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }

    override var acceptsFirstResponder: Bool { false }
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    /// The whole space takes presses, because a handle can reach past the edge of the picture.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return hit is NSScroller || words.map { hit.isDescendant(of: $0) } == true ? hit : self
    }

    override func layout() { super.layout(); refresh() }
    @objc private func looked() { refresh() }

    // MARK: Showing

    func refresh() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        if let to = stage.rest(editor, in: bounds.size, insets) { rest(to) }
        stage.update(editor, zoom: magnification)
        editor.pictureFrame = convert(paper.bounds, from: paper)
        editor.visible = stage.toPixels(contentView.convert(contentView.bounds, to: paper).intersection(paper.bounds))
        write()
        window?.invalidateCursorRects(for: self)
        paper.setAccessibilityChildren(MarkElement.all(editor, in: paper, frame: stage.onPaper))
    }

    /// Back to all of it, after the window or the crop changed.
    private func rest(_ to: CGRect) {
        magnification = 1
        (contentView as! Middle).insets = insets
        paper.setFrameSize(to.size)
        contentView.setBoundsOrigin(contentView.constrainBoundsRect(contentView.bounds).origin)
        reflectScrolledClipView(contentView)
    }

    // MARK: The pointer

    private func touch(_ e: NSEvent) -> MarkupEditor.Touch {
        let at = stage.toPixels(paper.convert(e.locationInWindow, from: nil))
        return .init(at: at, pressure: e.subtype == .tabletPoint ? Double(e.pressure) : nil, straight: e.modifierFlags.contains(.shift))
    }
    override func mouseDown(with event: NSEvent) {
        NSEvent.isMouseCoalescingEnabled = false
        editor.press(touch(event), reach: 9 / stage.scale)
        refresh()
    }
    override func mouseDragged(with event: NSEvent) { editor.drag([touch(event)]) }
    override func mouseUp(with event: NSEvent) { NSEvent.isMouseCoalescingEnabled = true; editor.lift() }

    override func resetCursorRects() {
        let around = convert(paper.bounds, from: paper).intersection(bounds)
        guard !around.isEmpty else { return }
        addCursorRect(around, cursor: editor.tool == .text ? .iBeam : .crosshair)
    }

    // MARK: Words

    private func write() {
        guard let m = editor.mark(editor.typing) else {
            if let was = words { words = nil; was.removeFromSuperview() }
            return
        }
        let look = Lettering(m), text: NSTextView
        if let words { text = words } else {
            text = NSTextView()
            text.delegate = self; text.drawsBackground = false; text.isRichText = false; text.allowsUndo = true
            text.textContainerInset = .zero; text.textContainer?.lineFragmentPadding = 0; text.textContainer?.widthTracksTextView = false
            text.isVerticallyResizable = false; text.focusRingType = .none
            text.setAccessibilityLabel("Text on the Picture")
            text.string = m.text ?? ""
            words = text; paper.addSubview(text)
        }
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = Lettering.step(look.size); style.maximumLineHeight = style.minimumLineHeight
        let color = NSColor(cgColor: .hex(m.color.edge)) ?? .white, about: [NSAttributedString.Key: Any] = [.font: Lettering.font(look.size), .foregroundColor: color, .paragraphStyle: style]
        // Wraps where the label will, and is only as wide as its words.
        text.textContainer?.size = CGSize(width: Lettering.room(look.size), height: 1e7)
        text.typingAttributes = about; text.insertionPointColor = color
        if !text.hasMarkedText() { text.textStorage?.setAttributes(about, range: NSRange(location: 0, length: (text.string as NSString).length)) }
        // Laid out at the size it has in the picture and shown smaller, so letters stay where they are when typing ends.
        let place = stage.onPaper(CGRect(x: look.inner.minX, y: look.inner.minY, width: look.inner.width + look.size * 0.4, height: look.inner.height))
        text.frame = place
        text.setBoundsSize(CGSize(width: look.inner.width + look.size * 0.4, height: look.inner.height))
        if window?.firstResponder !== text { window?.makeFirstResponder(text) }
    }
    func textDidChange(_ notification: Notification) { if let words { editor.type(words.string) } }
    func textView(_ view: NSTextView, doCommandBy command: Selector) -> Bool {
        // Esc finishes. Return is a new line, as in any label.
        guard command == #selector(cancelOperation) else { return false }
        editor.finishTyping()
        return true
    }
    func textDidEndEditing(_ notification: Notification) { if words != nil { editor.finishTyping() } }

    // MARK: Parts

    private final class Paper: NSView {
        override var isFlipped: Bool { true }
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true; clipsToBounds = false
            setAccessibilityElement(true); setAccessibilityRole(.group); setAccessibilityLabel("Picture to Mark Up")
        }
        required init?(coder: NSCoder) { nil }
    }
    /// Keeps a picture smaller than its room in the middle of what the bar leaves.
    private final class Middle: NSClipView {
        var insets = EdgeInsets()
        override var isFlipped: Bool { true }
        override init(frame: NSRect) { super.init(frame: frame); drawsBackground = false }
        required init?(coder: NSCoder) { nil }
        override func constrainBoundsRect(_ proposed: NSRect) -> NSRect {
            var r = proposed
            guard let paper = documentView?.frame.size else { return r }
            let k = frame.width / max(r.width, 1), left = insets.leading / k, right = insets.trailing / k, top = insets.top / k, bottom = insets.bottom / k
            let w = r.width - left - right, h = r.height - top - bottom
            r.origin.x = paper.width <= w ? (paper.width - w) / 2 - left : min(max(r.minX, -left), paper.width - r.width + right)
            r.origin.y = paper.height <= h ? (paper.height - h) / 2 - top : min(max(r.minY, -top), paper.height - r.height + bottom)
            return r
        }
    }
}

/// One mark, as VoiceOver finds it.
private final class MarkElement: NSAccessibilityElement {
    private var press: () -> Void = {}, remove: () -> Void = {}

    @MainActor static func all(_ e: MarkupEditor, in view: NSView, frame: (CGRect) -> CGRect) -> [MarkElement] {
        guard NSWorkspace.shared.isVoiceOverEnabled || e.speaks, !e.isDrawing, e.tool != .crop else { return [] }
        return e.current.map { m in
            let one = MarkElement(), id = m.id
            one.setAccessibilityRole(.button); one.setAccessibilityParent(view); one.setAccessibilityLabel(e.name(of: m))
            one.setAccessibilityFrameInParentSpace(frame(MarkShape.bounds(m)))
            one.setAccessibilitySelected(e.chosen == id)
            one.press = { [weak e] in if e?.chosen == id { e?.editText(id) } else { e?.choose(id) } }
            one.remove = { [weak e] in e?.delete(id) }
            let step = 0.05 * min(e.area.width, e.area.height) / m.unit
            one.setAccessibilityCustomActions([("Move Left", -step, 0), ("Move Right", step, 0), ("Move Up", 0, -step), ("Move Down", 0, step)].map { name, x, y in
                NSAccessibilityCustomAction(name: name) { [weak e] in e?.choose(id); e?.nudge(x, y); return true }
            } + [NSAccessibilityCustomAction(name: "Delete") { [weak e] in e?.delete(id); return true }])
            return one
        }
    }
    override func accessibilityPerformPress() -> Bool { press(); return true }
    override func accessibilityPerformDelete() -> Bool { remove(); return true }
}
#endif
