#if os(macOS)
import AppKit
import SwiftUI

/// macOS's own emoji, opened where this is. They type into whatever has the keyboard, so this takes it until one is chosen
/// and gives it back. Anything typed meanwhile goes where it would have gone.
struct SystemEmoji: NSViewRepresentable {
    static let isThere = true
    /// Nil when nothing was chosen.
    let chose: (String?) -> Void

    func makeNSView(context: Context) -> Catcher {
        let view = Catcher(frame: NSRect(x: 0, y: 0, width: 28, height: 28))
        view.drawsBackground = false; view.insertionPointColor = .clear; view.isRichText = false
        view.setAccessibilityElement(false); view.chose = chose
        return view
    }
    func updateNSView(_ view: Catcher, context: Context) { view.chose = chose }
    static func dismantleNSView(_ view: Catcher, coordinator: ()) { view.end(nil) }

    final class Catcher: NSTextView {
        var chose: (String?) -> Void = { _ in }
        /// What had the keyboard. A text field lends it to an editor of the window's, and takes it back itself.
        private weak var before: NSResponder?
        private var began = false, ended = false
        /// Tests have nobody to show it to.
        var open: (Catcher) -> Void = { NSApp.orderFrontCharacterPalette($0) }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // The menu or popover it was chosen from closes first.
            DispatchQueue.main.async { [weak self] in self?.begin() }
        }
        func begin() {
            guard let window, !began, !ended else { return }
            began = true
            let now = window.firstResponder
            before = (now as? NSTextView).flatMap { $0.isFieldEditor ? $0.delegate as? NSResponder : nil } ?? now
            if window.makeFirstResponder(self) { open(self) } else { end(nil) }
        }
        func end(_ emoji: String?) {
            guard !ended else { return }
            ended = true
            if let window, window.firstResponder === self { window.makeFirstResponder(before) }
            // Not while SwiftUI is drawing.
            DispatchQueue.main.async { [chose] in chose(emoji) }
        }

        // Words can arrive here too, dictated. Those are nothing chosen.
        override func insertText(_ string: Any, replacementRange: NSRange) { end((string as? String ?? (string as? NSAttributedString)?.string)?.chosenEmoji) }
        // Something pasted is nothing chosen too, and it is pasted where the keyboard was. That reads what was copied itself, and none of it is read here.
        override func paste(_ sender: Any?) { handBack(#selector(NSText.paste(_:)), sender) }
        override func pasteAsPlainText(_ sender: Any?) { handBack(#selector(NSTextView.pasteAsPlainText(_:)), sender) }
        private func handBack(_ action: Selector, _ sender: Any?) {
            let window = window
            end(nil)
            if let next = window?.firstResponder, next !== self { next.tryToPerform(action, with: sender) }
        }
        override func keyDown(with event: NSEvent) {
            let window = window
            end(nil)
            // Esc only takes this back.
            if event.keyCode != 53, let next = window?.firstResponder, next !== self { next.keyDown(with: event) }
        }
        override func resignFirstResponder() -> Bool {
            DispatchQueue.main.async { [weak self] in self?.end(nil) }
            return super.resignFirstResponder()
        }
    }
}
#endif
