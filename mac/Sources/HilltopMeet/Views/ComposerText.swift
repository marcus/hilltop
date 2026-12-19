#if os(macOS)
import AppKit
import SwiftUI

/// The text area of the composer. Return sends, Shift-Return or Option-Return starts a new line.
struct ComposerText: NSViewRepresentable {
    @Binding var text: String
    @Binding var height: CGFloat
    var label: String
    var ink: NSColor
    /// What follows an @ at the insertion point, or nil.
    @Binding var mention: String?
    /// Set to finish the mention being typed.
    @Binding var completion: String?
    /// The text area takes the keyboard when it appears and when this changes, unless it's nil.
    var focusToken: AnyHashable?
    var onSend: () -> Void
    /// Offered Up, Down, Return, Tab and Escape first while names are showing. Returns true if it used the key.
    var onMenuKey: (MenuKey) -> Bool
    var onCancel: () -> Void
    /// Offered a paste first, or asked if it would take it. Returns true if it does.
    var onPaste: (NSPasteboard, _ doIt: Bool) -> Bool = { _, _ in false }
    var onFocus: () -> Void = {}

    enum MenuKey { case up, down, accept, cancel }
    static let font = NSFont.message

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = FocusingTextView.scrollableTextView(), view = scroll.documentView as! NSTextView
        scroll.drawsBackground = false; scroll.hasVerticalScroller = false; scroll.borderType = .noBorder
        view.delegate = context.coordinator
        view.drawsBackground = false; view.isRichText = false; view.allowsUndo = true; view.font = Self.font
        view.textContainerInset = NSSize(width: 0, height: 9); view.textContainer?.lineFragmentPadding = 0
        view.isAutomaticQuoteSubstitutionEnabled = false; view.isAutomaticDashSubstitutionEnabled = false
        view.setAccessibilityLabel(label)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let view = scroll.documentView as! NSTextView, c = context.coordinator
        c.parent = self
        (view as? FocusingTextView)?.onPaste = onPaste; (view as? FocusingTextView)?.onFocus = onFocus
        view.textColor = ink; view.insertionPointColor = ink
        if view.string != text, !view.hasMarkedText() {
            view.string = text
            // What was typed before is gone, so there is nothing to undo into.
            view.breakUndoCoalescing(); c.undo.removeAllActions()
            view.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        }
        if let name = completion { DispatchQueue.main.async { c.complete(name, in: view) } }
        if c.focused != focusToken {
            c.focused = focusToken
            (view as? FocusingTextView)?.wantsFocus = focusToken != nil
        }
        DispatchQueue.main.async { c.measure(view) }
    }

    /// A new chat brings a new text area, which isn't in the window yet when it is first asked to take the keyboard.
    final class FocusingTextView: NSTextView {
        var wantsFocus = false { didSet { claim() } }
        var onPaste: (NSPasteboard, Bool) -> Bool = { _, _ in false }
        var onFocus: () -> Void = {}
        override func becomeFirstResponder() -> Bool { let took = super.becomeFirstResponder(); if took { onFocus() }; return took }
        var board = NSPasteboard.general
        override func paste(_ sender: Any?) { if !onPaste(board, true) { super.paste(sender) } }
        override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
            item.action == #selector(paste(_:)) && onPaste(board, false) || super.validateUserInterfaceItem(item)
        }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); claim() }
        private func claim() {
            guard wantsFocus, window != nil else { return }
            wantsFocus = false
            DispatchQueue.main.async { [weak self] in if let self { self.window?.makeFirstResponder(self) } }
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ComposerText
        var focused: AnyHashable?
        let undo = UndoManager()
        init(_ parent: ComposerText) { self.parent = parent }
        func undoManager(for view: NSTextView) -> UndoManager? { undo }

        func textDidChange(_ note: Notification) {
            guard let view = note.object as? NSTextView else { return }
            parent.text = view.string
            measure(view); look(view)
        }
        func textViewDidChangeSelection(_ note: Notification) { if let view = note.object as? NSTextView { look(view) } }

        func measure(_ view: NSTextView) {
            guard let manager = view.layoutManager, let container = view.textContainer else { return }
            manager.ensureLayout(for: container)
            let h = min(max(manager.usedRect(for: container).height + 18, 34), 180)
            if abs(parent.height - h) > 0.5 { parent.height = h }
        }

        /// The range of an unfinished @name ending at the insertion point.
        private func mentionRange(_ view: NSTextView) -> NSRange? {
            let sel = view.selectedRange(), s = view.string as NSString
            guard sel.length == 0, !view.hasMarkedText() else { return nil }
            let at = s.range(of: "@", options: .backwards, range: NSRange(location: 0, length: sel.location))
            guard at.location != NSNotFound, sel.location - at.location <= 40 else { return nil }
            if at.location > 0, let before = UnicodeScalar(s.character(at: at.location - 1)), CharacterSet.alphanumerics.contains(before) { return nil }
            let typed = s.substring(with: NSRange(location: at.location + 1, length: sel.location - at.location - 1))
            return typed.contains("\n") ? nil : NSRange(location: at.location, length: sel.location - at.location)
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
            switch command {
            case #selector(NSResponder.insertNewline(_:)):
                if parent.onMenuKey(.accept) { return true }
                if NSApp.currentEvent?.modifierFlags.contains(.shift) == true { view.insertNewlineIgnoringFieldEditor(nil) } else { parent.onSend() }
                return true
            case #selector(NSResponder.insertTab(_:)):
                if !parent.onMenuKey(.accept) { view.window?.selectNextKeyView(nil) }
                return true
            case #selector(NSResponder.insertBacktab(_:)): view.window?.selectPreviousKeyView(nil); return true
            case #selector(NSResponder.moveUp(_:)): return parent.onMenuKey(.up)
            case #selector(NSResponder.moveDown(_:)): return parent.onMenuKey(.down)
            case #selector(NSResponder.cancelOperation(_:)):
                if !parent.onMenuKey(.cancel) { parent.onCancel() }
                return true
            default: return false
            }
        }
    }
}
#endif
