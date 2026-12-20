import SwiftUI
import UIKit

// Writes in the iPhone's message box the way the system does: keys, autocorrect, an input method, dictation, pasting and undo.
// It is the real text view, run for this Mac (Mac Catalyst) without a window. A keyboard on the screen needs a simulator.
// `scripts/ios-writing-check.sh` builds and runs it.

var failed = 0
@MainActor func same<T: Equatable>(_ a: T, _ b: T, _ what: String) { if a != b { failed += 1; print("FAILED \(what): \(a) is not \(b)") } }
@MainActor func turn() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.005)) }
@MainActor final class Hand {
    let v = WritingView.make(); var shown = ""
    init(_ markdown: String = "") { v.frame = CGRect(x: 0, y: 0, width: 300, height: 200); v.onChange = { [weak self] in if let self { shown = v.markdown } }; v.show(markdown) }
    func type(_ s: String) { for c in s { v.insertText(String(c)); turn(); ok("typing \(c)") } }
    func delete(_ n: Int = 1) { for _ in 0..<n { v.deleteBackward(); turn(); ok("deleting") } }
    func range(_ r: NSRange) -> UITextRange { let a = v.position(from: v.beginningOfDocument, offset: r.location)!; return v.textRange(from: a, to: v.position(from: a, offset: r.length)!)! }
    /// As the keyboard does it.
    func correct(_ old: String, _ new: String) {
        let at = v.selectedRange.location + (new as NSString).length - (old as NSString).length
        v.replace(range((v.text as NSString).range(of: old, options: .backwards)), withText: new); v.selectedRange = NSRange(location: at, length: 0); turn(); ok("correcting")
    }
    /// What shows is what is written, every letter looks like what it is, and the next one will too.
    func ok(_ what: String) {
        same(v.text, v.written.text.string, "the words after \(what)"); same(v.selectedRange, v.written.selection, "the place after \(what)")
        v.written.text.enumerateAttributes(in: NSRange(location: 0, length: v.written.text.length)) { a, r, _ in
            v.textStorage.enumerateAttributes(in: r) { b, part, _ in
                for key in [NSAttributedString.Key.richStyle, .richBlock] { if (a[key] as? Int) != (b[key] as? Int) { failed += 1; print("FAILED \(key.rawValue) at \(part) after \(what)") } }
                if b[.font] == nil { failed += 1; print("FAILED no font at \(part) after \(what)") }
            }
        }
        same(v.typingAttributes[.richStyle] as? Int ?? 0, v.written.next.style.rawValue, "what comes next after \(what)")
    }
}
/// The message box in SwiftUI, with a store that has it drawn again just before it takes the words, as happens while something scrolls.
@MainActor final class Box {
    var text = "", told = 0, host: UIHostingController<GrowingText>!
    let reach = GrowingText.Box(), writing = Writing()
    init() { host = UIHostingController(rootView: view()); draw() }
    /// Without a window, SwiftUI draws when it's asked how large it would be.
    func draw() { host.rootView = view(); _ = host.sizeThatFits(in: CGSize(width: 300, height: 200)) }
    func view() -> GrowingText {
        GrowingText(text: Binding { self.text } set: { self.told += 1; self.draw(); self.text = $0 }, now: { self.text }, mention: .constant(nil), completion: .constant(nil),
                    label: "Message \(told)", theme: .light, writing: writing, box: reach, onSend: {}, onPaste: { _, _ in false }, onFocus: { _ in }, onLink: { _ in })
    }
}
MainActor.assumeIsolated {
    // UIKit wants an application. This one never shows in the Dock or comes to the front.
    let app = (NSClassFromString("NSApplication") as! NSObject.Type).perform(NSSelectorFromString("sharedApplication")).takeUnretainedValue() as! NSObject
    app.setValue(2, forKey: "activationPolicy")
    var h = Hand(); same(h.v.textLayoutManager != nil, true, "the new text system")
    for (keys, sent) in [("The **kart** slides", "The **kart** slides"), ("- one\ntwo\n\nafter", "- one\n- two\nafter"), ("> said\n\nme", "> said\nme"), ("```let a\n  b\n\n\nafter", "```\nlet a\n  b\n```\nafter"), ("## Plan\nfirst", "## Plan\nfirst"), ("3. a\nb", "3. a\n4. b"), ("see [it](example.com) now", "see [it](https://example.com) now"), ("a `b` c", "a `b` c")] {
        h = Hand(); h.type(keys); same(h.v.markdown, sent, keys); same(h.shown, sent, "what it said after \(keys)")
    }
    // Every key is undone as the words and their formatting, and done again.
    h = Hand(); h.type("a **b**"); let undo = h.v.undoManager!
    same(undo.canUndo, true, "there is something to undo"); undo.undo(); turn(); h.ok("undo"); same(h.v.text, "a **b**", "the symbols come back"); undo.undo(); turn(); same(h.v.text, "", "then nothing"); same(undo.canUndo, false, "and no more")
    undo.redo(); undo.redo(); turn(); h.ok("redo"); same(h.v.markdown, "a **b**", "it's back")
    // Autocorrect in bold words.
    h = Hand("**a recieve b**"); h.correct("recieve", "receive"); same(h.v.markdown, "**a receive b**", "autocorrect keeps bold"); h.type(" c"); same(h.v.markdown, "**a receive b c**", "and so does what follows")
    // A letter typed while the conversation scrolls stays, and the store is told again so that Send is drawn with it.
    let box = Box()
    if let view = box.reach.view {
        view.insertText("Q"); same(view.text, "Q", "a letter typed while something scrolls"); same(box.text, "Q", "the store has it"); same(box.told, 1, "told")
        for _ in 0..<5 { turn() }; same(view.text, "Q", "it stays"); same(box.told, 2, "told again, once")
        box.text = ""; box.draw(); same(view.text, "", "sent, and the box is empty")
        view.apply(.bold); view.apply(.bullets); view.insertText("one"); turn(); same(box.writing.on, [.bold, .bullets], "the buttons that are on")
        box.text = ""; box.draw(); turn(); same(view.text, "", "sent again"); same(box.writing.on, [], "nothing is on in an empty box"); same(box.writing.inBlock, false, "and it says what it's for")
        // A picture goes with a bullet that has nothing in it. There are no words to change.
        view.apply(.bullets); turn(); same(box.text, "", "nothing to send"); same(box.writing.inBlock, true, "a bullet"); box.writing.clear(); turn(); same(view.text, "", "gone with the picture"); same(box.writing.on, [], "and off")
        same(view.inlinePredictionType, .no, "a word that is only predicted isn't written")
    } else { failed += 1; print("FAILED there is no message box") }
    // Changing appearance recolors the whole draft, even when the keyboard has a word in progress.
    h = Hand("> A quote\nA `lap`\nOne\nTwo\nThree")
    h.v.selectedRange = NSRange(location: h.v.textStorage.length, length: 0)
    h.v.setMarkedText("に", selectedRange: NSRange(location: 1, length: 0)); turn()
    h.v.theme = .dark; turn()
    same(h.v.isComposing, true, "the keyboard keeps the marked word")
    h.v.unmarkText(); turn()
    for theme in [Theme.dark, .light] {
        h.v.theme = theme; turn()
        let t = h.v.textStorage
        func color(_ key: NSAttributedString.Key, _ word: String) -> UIColor? {
            t.attribute(key, at: (t.string as NSString).range(of: word).location, effectiveRange: nil) as? UIColor
        }
        same(color(.foregroundColor, "quote"), UIColor(Color(theme.secondary)), "quote")
        same(color(.backgroundColor, "lap"), UIColor(Color(theme.code)), "inline code")
        same(color(.foregroundColor, "One"), UIColor(Color(theme.ink)), "draft")
        same(h.v.tintColor, UIColor(Color(theme.accent)), "cursor")
        same(h.v.typingAttributes[.foregroundColor] as? UIColor, UIColor(Color(theme.ink)), "next letter")
    }
    // Japanese. Nothing is touched until it is done.
    h = Hand("**速い** - "); h.v.selectedRange = NSRange(location: 2, length: 0); turn()
    for s in ["に", "にほ", "にほん", "日本"] { h.v.setMarkedText(s, selectedRange: NSRange(location: (s as NSString).length, length: 0)); turn(); same(h.v.isComposing, true, "still composing"); same(h.shown, "**速い\(s)** - ", "what would go now") }
    h.v.unmarkText(); turn(); h.ok("composing"); same(h.v.isComposing, false, "done"); same(h.v.markdown, "**速い日本** - ", "Japanese in bold")
    h.v.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0)); turn(); h.v.setMarkedText("", selectedRange: NSRange(location: 0, length: 0)); h.v.unmarkText(); turn(); h.ok("giving up"); same(h.v.markdown, "**速い日本** - ", "nothing is left of what wasn't kept")
    undo.undo(); h.v.undoManager!.undo(); turn(); h.ok("undoing Japanese"); same(h.v.markdown, "**速い** - ", "undone as one")
    // A button keeps the word that was being composed.
    h.v.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0)); turn(); h.v.apply(.bullets); turn(); h.ok("a button while composing"); same(h.v.isComposing, false, "decided"); same(h.v.markdown, "- **速いか** - ", "a list, with the word")
    // Sent while composing: the box is emptied.
    h.v.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0)); h.v.show(""); turn(); h.ok("sending"); same(h.v.text, "", "empty"); h.type("ok"); same(h.v.markdown, "ok", "and goes on")
    // Dictation brings words, thinks again, and ends.
    h = Hand("- "); for s in ["buy", "buy the", "by the last", "Buy the lasagna."] { h.v.replace(h.range(NSRange(location: 2, length: (h.v.text as NSString).length - 2)), withText: s); turn(); h.ok("dictating") }
    same(h.v.markdown, "- Buy the lasagna.", "dictation in a list")
    // A word put in its own place comes without its look.
    h = Hand("a **fast** kart"); h.v.replace(h.range(NSRange(location: 2, length: 4)), withText: "fast"); turn(); h.ok("the same word again"); same(h.v.markdown, "a **fast** kart", "still bold")
    // With the line above a list gone, the insertion point is after the bullet. A correction leaves the buttons alone.
    h = Hand("one\n- two"); h.v.selectedRange = NSRange(location: 0, length: 4); turn(); h.delete(); h.type("No "); same(h.v.markdown, "- No two", "deleting the line above a list")
    h = Hand("1. a\n2. b"); h.v.selectedRange = NSRange(location: 0, length: (h.v.text as NSString).length); turn(); h.type("1 kart"); same(h.v.markdown, "1 kart", "typing over a list")
    h = Hand(); h.v.apply(.bold); h.type("teh"); h.v.apply(.bold); h.correct("teh", "the"); h.type(" end"); same(h.v.markdown, "**the** end", "a correction after a button")
    // Deleting over a bullet, and the insertion point beside it.
    h = Hand("a\n- b"); h.delete(2); same(h.v.text, "a\n", "the bullet goes as one"); h.delete(2); same(h.v.text, "", "and the rest")
    h = Hand("- b"); h.v.selectedRange = NSRange(location: 1, length: 0); turn(); h.ok("tapping the bullet"); same(h.v.selectedRange.location, 2, "after the bullet")
    // Buttons.
    h = Hand(); h.v.apply(.bold); h.ok("Bold"); h.type("a"); h.v.apply(.bold); h.ok("not bold"); h.type("b"); h.v.apply(.numbers); h.ok("a list"); same(h.v.markdown, "1. **a**b", "buttons")
    h = Hand(); h.v.apply(.codeBlock); h.type("x = 1\ny"); same(h.v.markdown, "```\nx = 1\ny\n```", "a code block"); h.v.apply(.codeBlock); h.type("z"); same(h.v.markdown, "```\nx = 1\n```\nyz", "ended")
    // Copying and pasting, on a clipboard of its own. The real one is someone's.
    Clipboard.board = .withUniqueName(); let board = Clipboard.board; defer { UIPasteboard.remove(withName: board.name) }
    h = Hand("- one\n- **two** three"); h.v.selectedRange = NSRange(location: 8, length: 3); turn(); h.v.copy(nil); same(board.string, "- two", "copied words"); same(board.data(forPasteboardType: CopiedText.kind).map { String(decoding: $0, as: UTF8.self) }, "- **two**", "copied formatting")
    h.v.cut(nil); h.ok("cutting"); same(h.v.markdown, "- one\n-  three", "cut"); h.v.paste(nil); h.ok("pasting it back"); same(h.v.markdown, "- one\n- **two** three", "pasted back")
    board.string = "# Plan\n- a\n- **b**"; h = Hand(); h.v.paste(nil); h.ok("pasting Markdown"); same(h.v.markdown, "# Plan\n- a\n- **b**", "Markdown"); h.v.undoManager!.undo(); h.ok("undoing it"); same(h.v.text, "# Plan\n- a\n- **b**", "as it came")
    h = Hand("see this"); h.v.selectedRange = NSRange(location: 4, length: 4); board.string = "https://example.com/a"; h.v.paste(nil); h.ok("an address over words"); same(h.v.markdown, "see [this](https://example.com/a)", "a link")
    h = Hand("```\na\n```"); h.v.selectedRange = NSRange(location: 1, length: 0); turn(); board.string = "\n**b**"; h.v.paste(nil); h.ok("pasting in code"); same(h.v.text.hasPrefix("a\n**b**"), true, "code is as it is")
    let rtf = NSMutableAttributedString(string: "plain ", attributes: [.font: UIFont.systemFont(ofSize: 12)]); rtf.append(.init(string: "bold", attributes: [.font: UIFont.boldSystemFont(ofSize: 12)]))
    board.items = [["public.utf8-plain-text": "plain bold", "public.rtf": try! rtf.data(from: NSRange(location: 0, length: rtf.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])]]
    h = Hand(); h.v.paste(nil); h.ok("pasting from another app"); same(h.v.markdown, "plain **bold**", "its bold")
    print(failed == 0 ? "ok: writing with the system's text view" : "\(failed) failed")
    exit(failed == 0 ? 0 : 1)
}
