import SwiftUI
import UIKit

/// The system's text view, showing formatting as it's typed. `Written` knows what the words are. This tells it what iOS did,
/// shows what it says, and otherwise leaves the view alone, so typing, swiping, dictation and autocorrect are the system's own.
final class WritingView: UITextView, UITextViewDelegate {
    private(set) var written = Written()
    private(set) var look = WritingLook(theme: .light, fonts: .init(for: .current))
    var theme = Theme.light { didSet { if theme.page != oldValue.page { dressAgain() } } }
    private var needsDressing = false
    private func dressAgain() {
        look = WritingLook(theme: theme, fonts: .init(for: traitCollection))
        tintColor = UIColor(Color(theme.accent))
        // Don't replace marked text attributes. Recolor the whole draft when the IME commits.
        if isComposing { needsDressing = true; return }
        font = look.fonts.message
        render(all: true)
    }
    /// The words changed, or the insertion point moved.
    var onChange: () -> Void = {}
    var onSend: () -> Void = {}, onFocus: (Bool) -> Void = { _ in }
    /// ↑ and Esc on a keyboard that is attached. ↑ returns true if it was used.
    var onUp: () -> Bool = { false }, onCancel: () -> Void = {}
    /// Asks for an address, starting from the one already there.
    var onLink: () -> Void = {}
    /// Files and pictures are offered first. Returns true if there were any.
    var onPaste: () -> Bool = { false }, takesPaste: () -> Bool = { false }
    /// Takes the keyboard as it comes on screen.
    var takesKeyboard = false

    /// The view is being changed from here, not by iOS.
    private var changing = false
    private let backs = Backs()
    private lazy var undoing = Undoing(self)

    static func make() -> WritingView {
        // `init(usingTextLayoutManager:)` leaves out what is set up here. This has the same text system without it.
        let view = WritingView(frame: .zero, textContainer: nil)
        view.delegate = view
        view.backgroundColor = .clear; view.textContainer.lineFragmentPadding = 0; view.showsVerticalScrollIndicator = false
        view.allowsEditingTextAttributes = false; view.allowedWritingToolsResultOptions = .plainText
        // iOS writes the gray word it predicts into the text, where it was sent as if you had typed it. What's above the keyboard stays.
        view.inlinePredictionType = .no
        view.backs.view = view; view.insertSubview(view.backs, at: 0)
        view.registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitLegibilityWeight.self]) { (view: WritingView, _) in view.dressAgain() }
        view.dressAgain()
        return view
    }

    /// Brings it into view where it is in a conversation, with this much below it.
    func reveal(foot: CGFloat, anyway: Bool = false) {
        DispatchQueue.main.async { [self] in
            guard anyway || isFirstResponder, let page = sequence(first: self as UIView, next: \.superview).dropFirst().lazy.compactMap({ $0 as? UIScrollView }).first else { return }
            var frame = convert(bounds, to: page); frame.size.height += foot
            page.scrollRectToVisible(frame, animated: !UIAccessibility.isReduceMotionEnabled)
        }
    }

    /// An input method is still deciding what the letters are.
    var isComposing: Bool { markedTextRange != nil }
    /// The words as they are saved and sent, with what is still being composed.
    var markdown: String {
        guard isComposing || text != written.text.string else { return written.markdown() }
        var soon = written
        soon.took(text, selection: selectedRange)
        return soon.markdown()
    }

    func show(_ markdown: String, at line: Int? = nil) {
        if isComposing { changing = true; unmarkText(); changing = false }
        written.show(markdown, at: line); render(all: true)
    }

    // MARK: What iOS did

    func textViewDidChange(_ view: UITextView) {
        guard !changing else { return }
        // A word put in its own place, as dictation does, comes without its look.
        if !isComposing { let same = text == written.text.string; catchUp(); render(all: same) }
        onChange()
    }
    func textViewDidChangeSelection(_ view: UITextView) {
        // While the words are changing, what comes next is `textViewDidChange`.
        guard !changing, !isComposing, text == written.text.string else { return }
        written.moved(to: selectedRange)
        if written.selection != selectedRange { changing = true; selectedRange = written.selection; changing = false }
        settle(); onChange()
    }
    func textViewDidBeginEditing(_ view: UITextView) { onFocus(true); onChange() }
    func textViewDidEndEditing(_ view: UITextView) { onFocus(false); onChange() }
    private func catchUp() { written.took(text, selection: selectedRange) }

    // MARK: Showing it

    private func render(all: Bool = false) {
        changing = true; defer { changing = false }
        let want = written.text.string
        if text != want {
            let old = text as NSString, new = want as NSString, most = min(old.length, new.length)
            var head = 0, foot = 0
            while head < most, old.character(at: head) == new.character(at: head) { head += 1 }
            while foot < most - head, old.character(at: old.length - 1 - foot) == new.character(at: new.length - 1 - foot) { foot += 1 }
            // Never through the middle of an emoji.
            if head > 0, UTF16.isLeadSurrogate(old.character(at: head - 1)) { head -= 1 }
            if foot > 0, UTF16.isTrailSurrogate(old.character(at: old.length - foot)) { foot -= 1 }
            // Through the view, so the keyboard hears about it and goes on from the right words.
            if let from = position(from: beginningOfDocument, offset: head), let to = position(from: from, offset: old.length - head - foot), let range = textRange(from: from, to: to) {
                replace(range, withText: new.substring(with: NSRange(location: head, length: new.length - head - foot)))
            }
        }
        let edited = written.shown()
        if text == want {
            let range = all || needsDressing ? NSRange(location: 0, length: textStorage.length) : edited ?? NSRange(location: 0, length: 0)
            look.dress(textStorage, as: written.text, written.rows, in: range)
            needsDressing = false
        }
        if selectedRange != written.selection { selectedRange = written.selection }
        settle()
        invalidateIntrinsicContentSize()
    }
    /// What the next letter will be. iOS forgets it with every key.
    private func settle() {
        let next = written.next, i = Typing.place(written.selection.location, in: written.rows).line
        typingAttributes = look.attributes(next.style, link: next.link, row: written.rows[i], paragraph: look.paragraph(i, in: written.rows))
        backs.setNeedsDisplay()
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        backs.frame = CGRect(origin: contentOffset, size: bounds.size); backs.setNeedsDisplay()
    }

    // MARK: Changing it

    /// A change of ours: caught up with iOS first, and shown after.
    private func edit(_ change: (inout Written) -> Void) {
        guard !isComposing else { return }
        if text != written.text.string { catchUp() } else { written.moved(to: selectedRange) }
        change(&written)
        render(); onChange()
        if isFirstResponder { scrollRangeToVisible(selectedRange) }
    }
    func apply(_ format: Format) {
        if !isFirstResponder { becomeFirstResponder() }
        // Keeps the word an input method was still deciding, as tapping anywhere else does.
        if isComposing { unmarkText() }
        if format == .link { onLink() } else { edit { $0.apply(format) } }
    }
    func setLink(_ address: String?) { edit { $0.setLink(address) }; becomeFirstResponder() }
    func insert(_ words: String, over range: NSRange) { edit { $0.insert(words, over: range) } }

    override func insertText(_ words: String) {
        // A list, a quote and code say what a new line is.
        if words == "\n", !isComposing, written.isInBlock { edit { $0.newLine() } } else { super.insertText(words) }
    }
    override func deleteBackward() {
        var done = false
        if !isComposing, text == written.text.string { var after = written; after.moved(to: selectedRange); done = after.unformats() }
        if done { edit { _ = $0.unformats() } } else { super.deleteBackward() }
    }

    // MARK: Copying and pasting

    private var board: UIPasteboard { Clipboard.board }
    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(paste(_:)), takesPaste() || board.hasStrings { return isEditable }
        return super.canPerformAction(action, withSender: sender)
    }
    override func copy(_ sender: Any?) { let words = written.selectedMarkdown; if !words.isEmpty { Clipboard.copy(markdown: words) } }
    override func cut(_ sender: Any?) {
        guard selectedRange.length > 0, !isComposing else { return super.cut(sender) }
        copy(sender); edit { $0.insert("") }
    }
    override func paste(_ sender: Any?) {
        if onPaste() { return }
        guard !isComposing, let words = board.string else { return super.paste(sender) }
        let kept = board.data(forPasteboardType: CopiedText.kind).flatMap { String(data: $0, encoding: .utf8) }
        let rtf = board.data(forPasteboardType: "public.rtf").flatMap { try? NSAttributedString(data: $0, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil) }
        edit { $0.paste(words, kept: kept, rtf: rtf) }
    }
    override func pasteAndMatchStyle(_ sender: Any?) {
        guard !isComposing, let words = board.string else { return super.pasteAndMatchStyle(sender) }
        edit { $0.paste(plain: words) }
    }

    // MARK: Undoing

    /// Undo and Redo come from the system, with a shake, three fingers or ⌘Z. What they do is kept in `Written`, because the
    /// system's own steps would bring back words without their formatting.
    private final class Undoing: UndoManager {
        private weak var view: WritingView?
        init(_ view: WritingView) { self.view = view; super.init(); disableUndoRegistration() }
        private var ready: WritingView? { view.flatMap { $0.isComposing ? nil : $0 } }
        override var canUndo: Bool { ready?.written.canUndo == true }
        override var canRedo: Bool { ready?.written.canRedo == true }
        override func undo() { ready?.edit { $0.undo() } }
        override func redo() { ready?.edit { $0.redo() } }
    }
    override var undoManager: UndoManager? { undoing }

    // MARK: A keyboard that is attached

    override var keyCommands: [UIKeyCommand]? {
        // With no words selected, ⌘K goes to Search.
        let linking = selectedRange.length > 0 || written.formats.contains(.link)
        let formats = Format.allCases.filter { $0 != .link || linking }.map { format in
            var keys: UIKeyModifierFlags = .command
            if format.key.shift { keys.insert(.shift) }
            if format.key.option { keys.insert(.alternate) }
            return UIKeyCommand(title: format.name, action: #selector(format(_:)), input: String(format.key.0), modifierFlags: keys, propertyList: format.rawValue)
        }
        let tabs = [UIKeyModifierFlags(), .shift].map { UIKeyCommand(title: "", action: #selector(tab(_:)), input: "\t", modifierFlags: $0) }
        for key in formats + tabs { key.wantsPriorityOverSystemBehavior = true }
        return (super.keyCommands ?? []) + formats + (written.isInBlock ? tabs : [])
    }
    @objc private func format(_ key: UIKeyCommand) { if let format = (key.propertyList as? String).flatMap(Format.init) { apply(format) } }
    @objc private func tab(_ key: UIKeyCommand) { edit { _ = $0.indent(key.modifierFlags.contains(.shift) ? -1 : 1) } }
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let key = presses.lazy.compactMap(\.key).first { $0.keyCode == .keyboardReturnOrEnter }
        if !isComposing, let other = presses.lazy.compactMap(\.key).first, other.modifierFlags.isDisjoint(with: [.shift, .alternate, .command, .control]) {
            if other.keyCode == .keyboardUpArrow, onUp() { return }
            if other.keyCode == .keyboardEscape { return onCancel() }
        }
        // Return sends. In code it makes a new line, and ⌘Return sends from anywhere.
        guard let key, !isComposing, key.modifierFlags.contains(.command) || (key.modifierFlags.isDisjoint(with: [.shift, .alternate]) && !written.isInCode) else { return super.pressesBegan(presses, with: event) }
        onSend()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if takesKeyboard, window != nil { takesKeyboard = false; becomeFirstResponder() }
    }
}

/// One background behind a whole block of code, and an opening mark beside a quote.
private final class Backs: UIView {
    weak var view: WritingView?
    override init(frame: CGRect) { super.init(frame: frame); isOpaque = false; backgroundColor = .clear; isUserInteractionEnabled = false; contentMode = .redraw }
    required init?(coder: NSCoder) { nil }

    override func draw(_ rect: CGRect) {
        guard let view else { return }
        let rows = view.written.rows, look = view.look
        guard view.text == view.written.text.string else { return }
        var i = 0
        while i < rows.count {
            guard rows[i].block == .code || rows[i].block == .quote else { i += 1; continue }
            let first = i, kind = rows[i].block
            while i + 1 < rows.count, rows[i + 1].block == kind { i += 1 }
            defer { i += 1 }
            guard let top = line(rows[first].range.location), let end = line(rows[i].end) else { continue }
            if kind == .code {
                UIColor(Color(look.theme.code)).setFill()
                UIBezierPath(roundedRect: CGRect(x: 0, y: top.minY - 6, width: bounds.width, height: end.maxY - top.minY + 12), cornerRadius: 10).fill()
            } else {
                NSAttributedString(string: "“", attributes: [.font: look.fonts.quoteMark, .foregroundColor: UIColor(Color(look.theme.secondary))]).draw(at: CGPoint(x: 0, y: top.minY - 1))
            }
        }
    }
    /// Where the line with this letter is, in what shows now.
    private func line(_ at: Int) -> CGRect? {
        guard let view, let place = view.position(from: view.beginningOfDocument, offset: at) else { return nil }
        let caret = view.caretRect(for: place)
        return caret.isNull || caret.isInfinite ? nil : caret.offsetBy(dx: 0, dy: -view.contentOffset.y)
    }
}
