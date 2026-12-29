#if os(macOS)
import AppKit
import SwiftUI

/// The text area of the composer. Return sends, Shift-Return or Option-Return starts a new line. In a block of code
/// Return starts a new line too, and Command-Return sends from anywhere. The text is Markdown, which nobody sees.
struct ComposerText: NSViewRepresentable {
    static let tallest: CGFloat = 220
    @Binding var text: String
    /// The words as they are now. While SwiftUI updates the view, `text` can be older.
    var now: () -> String
    /// The line to go on from, when a list in it has just changed. Otherwise that is the end.
    var goesOn: () -> Int? = { nil }
    @Binding var height: CGFloat
    var label: String
    var theme: Theme
    var writing: Writing
    /// What follows an @ at the insertion point, or nil.
    @Binding var mention: String?
    /// Set to finish the mention being typed.
    @Binding var completion: String?
    /// The text area takes the keyboard when it appears and when this changes, unless it's nil.
    var focusToken: AnyHashable?
    /// Another number brings it into view where it is in a conversation, and leaves the keyboard where it is.
    var comes = 0
    var onSend: () -> Void
    /// Offered Up, Down, Return, Tab and Escape first while names are showing. Returns true if it used the key.
    var onMenuKey: (MenuKey) -> Bool
    var onCancel: () -> Void
    /// Page Up, Page Down, Home and End.
    var onTurn: (ChatStore.Turn) -> Void = { _ in }
    var onFocus: (Bool) -> Void = { _ in }
    /// It is in a conversation that scrolls, and comes into view with this much below it.
    var foot: CGFloat?
    /// Offered a paste first, or asked if it would take it. Returns true if it does.
    var onPaste: (NSPasteboard, _ doIt: Bool) -> Bool = { _, _ in false }

    enum MenuKey { case up, down, accept, cancel }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = FocusingTextView.scrollableTextView(), view = scroll.documentView as! FocusingTextView
        scroll.drawsBackground = false; scroll.hasVerticalScroller = false; scroll.borderType = .noBorder
        view.delegate = context.coordinator
        view.drawsBackground = false; view.isRichText = true; view.importsGraphics = false; view.usesFontPanel = false; view.allowsUndo = true; view.font = theme.type.writing.message
        view.textContainerInset = NSSize(width: 0, height: 10); view.textContainer?.lineFragmentPadding = 0
        view.isAutomaticQuoteSubstitutionEnabled = false; view.isAutomaticDashSubstitutionEnabled = false; view.isAutomaticLinkDetectionEnabled = false
        if #available(macOS 15, *) { view.allowedWritingToolsResultOptions = .plainText }
        view.theme = theme; view.insertionPointColor = NSColor(Color(theme.ink))
        let c = context.coordinator
        view.onResize = { [weak view] in
            DispatchQueue.main.async { if let view { c.measure(view) } }
        }
        view.onFormats = { [weak view] in if let view { c.report(view) } }
        view.onLink = { [weak view] in if let view { c.askForLink(view) } }
        view.onSend = { c.parent.onSend() }
        view.onFocus = { now in DispatchQueue.main.async { c.parent.onFocus(now) } }
        view.setAccessibilityLabel(label)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let view = scroll.documentView as! FocusingTextView, c = context.coordinator
        c.parent = self; c.textStep = context.environment.textStep
        view.onPaste = onPaste
        view.theme = theme; view.foot = foot
        writing.apply = { [weak view] format in
            guard let view else { return }
            view.window?.makeFirstResponder(view); view.apply(format)
        }
        writing.clear = { [weak view] in if let view { c.show("", in: view) } }
        let words = now()
        if !c.isTelling, c.shown != words, !view.hasMarkedText() { c.show(words, in: view) }
        if let name = completion { DispatchQueue.main.async { c.complete(name, in: view) } }
        if c.focused != focusToken {
            c.focused = focusToken
            view.wantsFocus = focusToken != nil
        }
        if c.came != comes { c.came = comes; view.reveal(anyway: true) }
        DispatchQueue.main.async { c.measure(view) }
    }

    /// A new chat brings a new text area, which isn't in the window yet when it is first asked to take the keyboard.
    final class FocusingTextView: RichTextView {
        var onResize: () -> Void = {}, onSend: () -> Void = {}, onFocus: (Bool) -> Void = { _ in }
        override func becomeFirstResponder() -> Bool { let took = super.becomeFirstResponder(); if took { onFocus(true) }; return took }
        override func resignFirstResponder() -> Bool { let gave = super.resignFirstResponder(); if gave { onFocus(false) }; return gave }
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard window?.firstResponder === self, !hasMarkedText(), event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command, event.charactersIgnoringModifiers == "\r" else { return super.performKeyEquivalent(with: event) }
            onSend()
            return true
        }
        /// A little more room above the words than below, where the buttons are.
        override var textContainerOrigin: NSPoint { NSPoint(x: 0, y: 12) }
        /// The box grows just after the words do. What scrolled away to show the last line comes back.
        override func resize(withOldSuperviewSize old: NSSize) {
            super.resize(withOldSuperviewSize: old)
            guard let clip = superview as? NSClipView else { return }
            if clip.frame.height > old.height { reveal() }
            if clip.frame.width != old.width { onResize() }
            // With less room it is first made no taller than that, which leaves nowhere to scroll to.
            if clip.frame.height < old.height { sizeToFit() }
            let origin = clip.constrainBoundsRect(clip.bounds).origin
            if origin != clip.bounds.origin { clip.scroll(to: origin); enclosingScrollView?.reflectScrolledClipView(clip) }
            // Files, a thread or Chat Info can take some of its room.
            if clip.frame.height < old.height || clip.frame.width != old.width, window?.firstResponder === self { scrollRangeToVisible(selectedRange()) }
        }
        var wantsFocus = false { didSet { claim() } }
        var onPaste: (NSPasteboard, Bool) -> Bool = { _, _ in false }
        override func paste(_ sender: Any?) { if !onPaste(Clipboard.board, true) { super.paste(sender) } }
        override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
            item.action == #selector(paste(_:)) && onPaste(Clipboard.board, false) || super.validateUserInterfaceItem(item)
        }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); claim() }
        private func claim() {
            guard wantsFocus, window != nil else { return }
            wantsFocus = false
            // A long draft opens where you'd go on writing.
            DispatchQueue.main.async { [weak self] in if let self { self.window?.makeFirstResponder(self); self.scrollRangeToVisible(self.selectedRange()); self.reveal() } }
        }
        var foot: CGFloat?
        /// Once the conversation has made room for it.
        func reveal(anyway: Bool = false) {
            guard foot != nil else { return }
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(50))
                guard let self, let foot, anyway || window?.firstResponder === self, let box = enclosingScrollView else { return }
                box.scrollToVisible(box.isFlipped ? NSRect(x: 0, y: 0, width: box.bounds.width, height: box.bounds.height + foot) : NSRect(x: 0, y: -foot, width: box.bounds.width, height: box.bounds.height + foot))
            }
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ComposerText
        /// The link's own window doesn't get this from here by itself.
        var textStep = 0
        var focused: AnyHashable?, came = 0
        /// The Markdown in the text area now, so only someone else's change replaces it.
        var shown = ""
        /// SwiftUI can draw the box while what was typed is on its way to the store, which still has the words from before.
        /// The box keeps what it shows then. Everything else that goes by those words was drawn too early, so the store is told again.
        private var telling = false, early = false
        var isTelling: Bool { if telling { early = true }; return telling }
        func tell(_ words: String) {
            telling = true; parent.text = words; telling = false
            if early { early = false; DispatchQueue.main.async { self.parent.text = self.parent.now() } }
        }
        func show(_ words: String, in view: RichTextView) {
            shown = words
            view.show(words, at: parent.goesOn())
            // What was typed before is gone, so there is nothing to undo into.
            view.breakUndoCoalescing(); undo.removeAllActions()
        }
        private var popover: NSPopover?
        let undo = UndoManager()
        init(_ parent: ComposerText) { self.parent = parent }
        func undoManager(for view: NSTextView) -> UndoManager? { undo }

        func textDidChange(_ note: Notification) {
            guard let view = note.object as? RichTextView else { return }
            shown = view.markdown
            tell(shown)
            measure(view); look(view)
        }
        func textViewDidChangeSelection(_ note: Notification) { if let view = note.object as? NSTextView { look(view) } }

        @MainActor func report(_ view: RichTextView) {
            let selects = view.selectedRange().length > 0
            if parent.writing.selects != selects { DispatchQueue.main.async { self.parent.writing.selects = selects } }
            guard parent.writing.on != view.formats else { return }
            // This can come while SwiftUI is updating the view.
            DispatchQueue.main.async { [weak view] in if let view, self.parent.writing.on != view.formats { self.parent.writing.on = view.formats } }
        }

        @MainActor func askForLink(_ view: RichTextView) {
            guard let window = view.window else { return }
            let here = view.linkHere, range = view.linkTarget, spot = view.convert(window.convertFromScreen(view.firstRect(forCharacterRange: range, actualRange: nil)), from: nil)
            let popover = NSPopover()
            popover.behavior = .transient
            popover.contentViewController = NSHostingController(rootView: LinkField(address: here?.address ?? "", exists: here != nil) { [weak view, weak popover] address in
                popover?.close()
                guard let view else { return }
                view.window?.makeFirstResponder(view); view.setLink(address)
            }.modifier(Themed()).environment(\.textStep, textStep))
            popover.show(relativeTo: spot.width < 1 ? spot.insetBy(dx: -1, dy: 0) : spot, of: view, preferredEdge: .maxY)
            self.popover = popover
        }

        func measure(_ view: NSTextView) {
            guard let manager = view.layoutManager, let container = view.textContainer else { return }
            manager.ensureLayout(for: container)
            let line = manager.defaultLineHeight(for: parent.theme.type.writing.message)
            let h = min(ceil(max(manager.usedRect(for: container).height, line) + 2 * view.textContainerInset.height), ComposerText.tallest)
            if abs(parent.height - h) > 0.5 { parent.height = h }
        }

        /// The range of an unfinished @name ending at the insertion point.
        private func mentionRange(_ view: NSTextView) -> NSRange? {
            let sel = view.selectedRange()
            guard sel.length == 0, !view.hasMarkedText(), (view as? RichTextView)?.isInCode != true else { return nil }
            return Mention.range(in: view.string as NSString, before: sel.location)
        }
        func look(_ view: NSTextView) {
            let found = mentionRange(view).map { String((view.string as NSString).substring(with: $0).dropFirst()) }
            if found != parent.mention { DispatchQueue.main.async { self.parent.mention = found } }
        }
        func complete(_ name: String, in view: NSTextView) {
            parent.completion = nil
            guard let range = mentionRange(view) else { return }
            view.insertText("@\(name) ", replacementRange: range)
            view.window?.makeFirstResponder(view)
        }

        func textView(_ view: NSTextView, doCommandBy command: Selector) -> Bool {
            guard let view = view as? RichTextView else { return false }
            switch command {
            case #selector(NSResponder.insertNewline(_:)):
                if parent.onMenuKey(.accept) { return true }
                let key = NSApp.currentEvent
                if key?.modifierFlags.contains(.shift) == true || view.isInCode { view.newLine() }
                // Held down, it was meant for something else, such as Done in Mark Up.
                else if key?.type != .keyDown || key?.isARepeat != true { parent.onSend() }
                return true
            case #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)), #selector(NSResponder.insertLineBreak(_:)): view.newLine(); return true
            case #selector(NSResponder.insertTab(_:)):
                if !parent.onMenuKey(.accept), !view.indent(1) { view.window?.selectNextKeyView(nil) }
                return true
            case #selector(NSResponder.insertBacktab(_:)):
                if !view.indent(-1) { view.window?.selectPreviousKeyView(nil) }
                return true
            case #selector(NSResponder.moveUp(_:)): return parent.onMenuKey(.up) || view.leaveCode(down: false)
            case #selector(NSResponder.moveDown(_:)): return parent.onMenuKey(.down) || view.leaveCode(down: true)
            case #selector(NSResponder.scrollPageUp(_:)): parent.onTurn(.up); return true
            case #selector(NSResponder.scrollPageDown(_:)): parent.onTurn(.down); return true
            case #selector(NSResponder.scrollToBeginningOfDocument(_:)): parent.onTurn(.start); return true
            case #selector(NSResponder.scrollToEndOfDocument(_:)): parent.onTurn(.end); return true
            case #selector(NSResponder.cancelOperation(_:)):
                if !parent.onMenuKey(.cancel) { parent.onCancel() }
                return true
            default: return false
            }
        }
    }
}
#endif
