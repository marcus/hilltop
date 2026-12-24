#if os(iOS)
import SwiftUI
import UIKit

/// The system's scroll view, so two fingers move and zoom the way Photos does. One finger, or a Pencil, draws.
final class MarkupScroll: UIScrollView, UIScrollViewDelegate, UITextViewDelegate {
    let editor: MarkupEditor, stage: MarkupStage
    var insets = EdgeInsets()
    private let paper = Paper()
    private var words: UITextView?
    private var shown = CGRect.zero, space = CGSize.zero, rested = EdgeInsets(), wasCropping = false
    private var keyboard = CGRect.zero
    private weak var finger: UITouch?

    init(_ editor: MarkupEditor) {
        self.editor = editor
        stage = MarkupStage(editor.picture, editor.size)
        super.init(frame: .zero)
        delegate = self; contentInsetAdjustmentBehavior = .never; clipsToBounds = false
        showsVerticalScrollIndicator = false; showsHorizontalScrollIndicator = false; decelerationRate = .fast; maximumZoomScale = 8
        for edge in [topEdgeEffect, bottomEdgeEffect, leftEdgeEffect, rightEdgeEffect] { edge.isHidden = true }
        delaysContentTouches = false; isMultipleTouchEnabled = true
        paper.layer.addSublayer(stage.layer); paper.layer.addSublayer(stage.handles)
        addSubview(paper)
        editor.redraw = { [weak self] in self?.refresh() }
        editor.snapped = { [weak self] drawn, clean in
            guard let self else { return }
            stage.snap(drawn, clean)
            UIImpactFeedbackGenerator(style: .light, view: self).impactOccurred()
        }
        editor.caught = { [weak self] in if let self { UISelectionFeedbackGenerator(view: self).selectionChanged() } }
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(keyboardMoved), name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        center.addObserver(self, selector: #selector(keyboardMoved), name: UIResponder.keyboardWillHideNotification, object: nil)
        fingers()
        center.addObserver(self, selector: #selector(fingers), name: UIScene.didActivateNotification, object: nil)
    }
    required init?(coder: NSCoder) { nil }

    /// Someone who chose “Only Draw with Apple Pencil” moves the picture with one finger.
    @objc private func fingers() { panGestureRecognizer.minimumNumberOfTouches = UIPencilInteraction.prefersPencilOnlyDrawing ? 1 : 2 }

    // MARK: Showing

    override func layoutSubviews() {
        super.layoutSubviews()
        if space != bounds.size { refresh() }
    }

    func refresh() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let cropping = editor.tool == .crop
        // Crop starts from all of it, because its edges have to be in reach.
        let again = cropping && !wasCropping
        // Known before it moves, because moving comes back here.
        wasCropping = cropping
        if shown != editor.shown || space != bounds.size || rested != insets || again { rest() }
        stage.scale = paper.bounds.width / shown.width * zoomScale
        stage.update(editor)
        looked()
        write()
        paper.accessibilityElements = MarkElement.all(editor, in: paper) { [unowned self] in frame(of: $0) }
    }
    private func looked() {
        let origin = bounds.origin
        editor.pictureFrame = paper.frame.offsetBy(dx: -origin.x, dy: -origin.y)
        editor.visible = toPixels(convert(bounds, to: paper).intersection(paper.bounds))
    }

    /// Back to all of it, after the screen or the crop changed.
    private func rest() {
        let from = shown, cropped = from != .zero && from != editor.shown && space == bounds.size
        let was = editor.pictureFrame
        shown = editor.shown; space = bounds.size; rested = insets
        let to = MarkupCanvas.restingFrame(for: shown.size, in: space, insets: insets)
        zoomScale = 1
        paper.frame = CGRect(origin: .zero, size: to.size); contentSize = to.size
        let scale = to.width / shown.width
        for l in [stage.layer, stage.handles] { l.bounds = shown; l.setAffineTransform(.init(scaleX: scale, y: scale)) }
        center()
        contentOffset = CGPoint(x: -contentInset.left, y: -contentInset.top)
        guard cropped, stage.moves, was.width > 0 else { return }
        // The kept part grows into place, or the rest comes back around it.
        let k = was.width / from.width
        for l in [stage.layer, stage.handles] {
            let place = CABasicAnimation(keyPath: "position"), size = CABasicAnimation(keyPath: "transform"), part = CABasicAnimation(keyPath: "bounds")
            place.fromValue = CGPoint(x: was.minX - to.minX, y: was.minY - to.minY)
            size.fromValue = CATransform3DMakeScale(k, k, 1)
            part.fromValue = from
            for a in [place, size, part] { a.duration = 0.24; a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut); l.add(a, forKey: a.keyPath) }
        }
    }

    /// In the middle of what the bar leaves. A close look may go under it, and can be pulled clear of it.
    private func center() {
        let size = paper.frame.size
        let free = CGSize(width: bounds.width - insets.leading - insets.trailing, height: bounds.height - insets.top - max(insets.bottom, covered))
        let x = max((free.width - size.width) / 2, 0), y = max((free.height - size.height) / 2, 0)
        contentInset = UIEdgeInsets(top: insets.top + y, left: insets.leading + x, bottom: max(insets.bottom, covered) + y, right: insets.trailing + x)
    }
    func viewForZooming(in scrollView: UIScrollView) -> UIView? { paper }
    func scrollViewDidZoom(_ scrollView: UIScrollView) { center(); refresh() }
    func scrollViewDidScroll(_ scrollView: UIScrollView) { looked() }

    private func toPixels(_ r: CGRect) -> CGRect {
        let k = shown.width / max(paper.bounds.width, 1)
        return CGRect(x: shown.minX + r.minX * k, y: shown.minY + r.minY * k, width: r.width * k, height: r.height * k)
    }
    private func frame(of r: CGRect) -> CGRect {
        let k = paper.bounds.width / shown.width
        return CGRect(x: (r.minX - shown.minX) * k, y: (r.minY - shown.minY) * k, width: r.width * k, height: r.height * k)
    }

    // MARK: Fingers and Pencil

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let hit = super.hitTest(point, with: event) else { return nil }
        return words.map { hit.isDescendant(of: $0) } == true ? hit : self
    }
    private func touch(_ t: UITouch) -> MarkupEditor.Touch {
        let at = toPixels(CGRect(origin: t.preciseLocation(in: paper), size: .zero)).origin
        return .init(at: at, pressure: t.type == .pencil && t.maximumPossibleForce > 0 ? t.force / t.maximumPossibleForce : nil)
    }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = touches.first else { return }
        if finger != nil {
            // A palm beside a Pencil means nothing. A second finger means moving the picture.
            if finger?.type != .pencil { finger = nil; editor.cancel() }
            return
        }
        if UIPencilInteraction.prefersPencilOnlyDrawing, t.type == .direct { return }
        finger = t
        editor.press(touch(t), reach: (t.type == .pencil ? 12 : 22) / stage.scale)
        refresh()
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let finger, touches.contains(finger) else { return }
        editor.drag((event?.coalescedTouches(for: finger) ?? [finger]).map(touch))
        // Where the hand is about to be, so ink keeps up with it.
        stage.ahead(editor, (event?.predictedTouches(for: finger) ?? []).map { touch($0) })
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let finger, touches.contains(finger) else { return }
        self.finger = nil; editor.lift()
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let finger, touches.contains(finger) else { return }
        self.finger = nil; editor.cancel()
    }

    // MARK: Words

    private func write() {
        guard let m = editor.mark(editor.typing) else {
            if let was = words { words = nil; was.resignFirstResponder(); was.removeFromSuperview() }
            return
        }
        let look = Lettering(m), text: UITextView, new = words == nil
        if let words { text = words } else {
            text = UITextView()
            text.delegate = self; text.backgroundColor = nil; text.isScrollEnabled = false
            text.textContainerInset = .zero; text.textContainer.lineFragmentPadding = 0
            text.accessibilityLabel = "Text on the Picture"
            text.text = m.text
            words = text; paper.addSubview(text)
        }
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = Lettering.step(look.size); style.maximumLineHeight = style.minimumLineHeight
        let color = UIColor(cgColor: .hex(m.color.edge)), about: [NSAttributedString.Key: Any] = [.font: Lettering.font(look.size), .foregroundColor: color, .paragraphStyle: style]
        text.typingAttributes = about; text.tintColor = color
        if text.markedTextRange == nil { text.textStorage.setAttributes(about, range: NSRange(location: 0, length: text.textStorage.length)) }
        // Laid out at the size it has in the picture and shown smaller, so letters stay where they are when typing ends.
        let k = paper.bounds.width / shown.width, size = CGSize(width: look.inner.width + look.size * 0.4, height: look.inner.height)
        text.transform = .identity
        text.bounds = CGRect(origin: .zero, size: size)
        text.transform = CGAffineTransform(scaleX: k, y: k)
        let at = frame(of: CGRect(origin: look.inner.origin, size: size))
        text.center = at.middle
        if new { text.becomeFirstResponder() }
        reveal()
    }
    func textViewDidChange(_ view: UITextView) { editor.type(view.text) }
    func textViewDidEndEditing(_ view: UITextView) { if words != nil { editor.finishTyping() } }

    private var covered: CGFloat { max(keyboard.isEmpty ? 0 : bounds.maxY - convert(keyboard, from: nil).minY, 0) }
    @objc private func keyboardMoved(_ note: Notification) {
        keyboard = note.name == UIResponder.keyboardWillHideNotification ? .zero : note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect ?? .zero
        guard window != nil, words != nil || keyboard.isEmpty else { return }
        center(); reveal()
    }
    /// The words being written stay above the keyboard.
    private func reveal() {
        guard let words, !keyboard.isEmpty else { return }
        scrollRectToVisible(words.frame.insetBy(dx: -16, dy: -16), animated: stage.moves)
    }

    private final class Paper: UIView { override var isAccessibilityElement: Bool { get { false } set {} } }
}

/// One mark, as VoiceOver finds it.
private final class MarkElement: UIAccessibilityElement {
    private var press: () -> Void = {}

    static func all(_ e: MarkupEditor, in view: UIView, frame: (CGRect) -> CGRect) -> [Any] {
        guard UIAccessibility.isVoiceOverRunning || e.speaks, !e.isDrawing, !e.isTyping else { return view.subviews }
        let whole = UIAccessibilityElement(accessibilityContainer: view)
        whole.accessibilityLabel = "Picture to Mark Up"; whole.accessibilityTraits = .image; whole.accessibilityFrameInContainerSpace = view.bounds
        return [whole] + e.current.map { m in
            let one = MarkElement(accessibilityContainer: view), id = m.id
            one.accessibilityLabel = e.name(of: m); one.accessibilityFrameInContainerSpace = frame(MarkShape.bounds(m))
            one.accessibilityTraits = e.chosen == id ? [.button, .selected] : .button
            one.press = { [weak e] in if e?.chosen == id { e?.editText(id) } else { e?.choose(id) } }
            let step = 0.05 * min(e.area.width, e.area.height) / m.unit
            one.accessibilityCustomActions = [("Move Left", -step, 0), ("Move Right", step, 0), ("Move Up", 0, -step), ("Move Down", 0, step)].map { name, x, y in
                UIAccessibilityCustomAction(name: name) { [weak e] _ in e?.choose(id); e?.nudge(x, y); return true }
            } + [UIAccessibilityCustomAction(name: "Delete") { [weak e] _ in e?.delete(id); return true }]
            return one
        }
    }
    override func accessibilityActivate() -> Bool { press(); return true }
}
#endif
