import SwiftUI
import UIKit

/// The text view, which grows with its words. Return starts a new line. With a keyboard attached, Return sends and Shift-Return
/// starts a new line. The text is Markdown, which nobody sees.
struct GrowingText: UIViewRepresentable {
    static let inset: CGFloat = 12
    /// Reaches the text view from the buttons around it.
    @MainActor final class Box {
        weak var view: WritingView?
        /// As tall as it gets. There may be more words then than it shows.
        fileprivate(set) var most = CGFloat.infinity
    }
    @Binding var text: String
    /// The words as they are now. While SwiftUI updates the view, `text` can be older.
    var now: () -> String
    /// The line to go on from, when a list in it has just changed. Otherwise that is the end.
    var goesOn: () -> Int? = { nil }
    /// What follows an @ at the insertion point, or nil.
    @Binding var mention: String?
    /// Set to finish the mention being typed.
    @Binding var completion: String?
    var label = "Message"
    /// Takes the keyboard as it comes on screen.
    var takesKeyboard = false
    /// A row of buttons is between it and the keyboard.
    var hasRow = false
    var theme: Theme
    var writing: Writing
    var box: Box
    var onSend: () -> Void
    /// Offered a paste first, or asked if it would take it. Returns true if it does.
    var onPaste: (UIPasteboard, _ doIt: Bool) -> Bool
    var onFocus: (Bool) -> Void
    var onLink: (LinkRow.Ask) -> Void
    /// ↑ and Esc on a keyboard that is attached. ↑ returns true if it was used.
    var onUp: () -> Bool = { false }, onCancel: () -> Void = {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WritingView {
        let view = WritingView.make(), c = context.coordinator
        view.textContainerInset = UIEdgeInsets(top: Self.inset, left: 0, bottom: Self.inset, right: 0)
        view.accessibilityLabel = label; view.accessibilityIdentifier = label.lowercased(); view.takesKeyboard = takesKeyboard
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.onChange = { [weak view] in if let view { c.changed(view) } }
        view.onFocus = { now in DispatchQueue.main.async { c.parent.onFocus(now) } }
        view.onLink = { [weak view] in if let view { c.parent.onLink(.init(address: view.written.linkHere?.address ?? "", exists: view.written.linkHere != nil)) } }
        view.takesPaste = { c.parent.onPaste(Clipboard.board, false) }
        view.onPaste = { c.parent.onPaste(Clipboard.board, true) }
        view.onSend = { c.parent.onSend() }
        view.onUp = { c.parent.onUp() }; view.onCancel = { c.parent.onCancel() }
        view.theme = theme; view.show(text, at: goesOn()); c.shown = text
        return view
    }

    func updateUIView(_ view: WritingView, context: Context) {
        let c = context.coordinator
        c.parent = self; box.view = view
        view.theme = theme; view.accessibilityLabel = label
        writing.apply = { [weak view] in view?.apply($0) }
        writing.clear = { [weak view] in if let view { c.shown = ""; view.show(""); c.report(view) } }
        // Words still being composed, as in Japanese, are left alone until they have been sent.
        let words = now()
        if !c.isTelling, c.shown != words, !view.isComposing || words.isEmpty { c.shown = words; view.show(words, at: goesOn()); c.report(view) }
        if let name = completion { DispatchQueue.main.async { c.complete(name, in: view) } }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView view: WritingView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0, width < .infinity else { return nil }
        let line = view.look.fonts.message.lineHeight + 3
        // A phone on its side, or very large text, has room for little more than the keyboard. With both, or a row of buttons, for one line.
        // The newest message stays in view above it.
        let onItsSide = view.traitCollection.verticalSizeClass == .compact, large = view.traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        let short = (view.window?.bounds.height ?? .infinity) < 700
        let lines: CGFloat = onItsSide ? (large || hasRow ? 1 : 3) : large ? (short ? 2 : 3) : 7
        let wanted = ceil(view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height)
        box.most = line * lines + Self.inset * 2
        return CGSize(width: width, height: min(wanted, box.most))
    }

    @MainActor final class Coordinator {
        var parent: GrowingText
        /// The Markdown in the text view now, so only someone else's change replaces it.
        var shown = ""
        init(_ parent: GrowingText) { self.parent = parent }

        /// SwiftUI can draw the box while what was typed is on its way to the store, which still has the words from before.
        /// The box keeps what it shows then. Everything else that goes by those words was drawn too early, so the store is told again.
        private var telling = false, early = false
        var isTelling: Bool { if telling { early = true }; return telling }
        private func tell(_ words: String) {
            telling = true; parent.text = words; telling = false
            if early { early = false; DispatchQueue.main.async { self.parent.text = self.parent.now() } }
        }
        func changed(_ view: WritingView) {
            let words = view.markdown
            if words != shown { shown = words; tell(words) }
            report(view)
            let found = range(view).map { String((view.text as NSString).substring(with: $0).dropFirst()) }
            if found != parent.mention { DispatchQueue.main.async { self.parent.mention = found } }
        }
        /// Tells the buttons what is on where you're writing. This can come while SwiftUI is updating the view.
        func report(_ view: WritingView) {
            guard view.written.formats != parent.writing.on else { return }
            DispatchQueue.main.async { if self.parent.writing.on != view.written.formats { self.parent.writing.on = view.written.formats } }
        }
        /// The range of an unfinished @name ending at the insertion point.
        private func range(_ view: WritingView) -> NSRange? {
            let at = view.selectedRange, s = view.text as NSString
            guard at.length == 0, !view.isComposing, view.isFirstResponder, !view.written.isInCode else { return nil }
            let found = s.range(of: "@", options: .backwards, range: NSRange(location: 0, length: at.location))
            guard found.location != NSNotFound, at.location - found.location <= 40 else { return nil }
            if found.location > 0, let before = UnicodeScalar(s.character(at: found.location - 1)), CharacterSet.alphanumerics.contains(before) { return nil }
            let typed = NSRange(location: found.location, length: at.location - found.location)
            return s.substring(with: typed).contains("\n") ? nil : typed
        }
        func complete(_ name: String, in view: WritingView) {
            parent.completion = nil
            if let range = range(view) { view.insert("@\(name) ", over: range) }
        }
    }
}
