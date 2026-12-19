import AppKit
import XCTest
@testable import HilltopMeet

/// Writing on an iPhone, where the system only says what the words are now. `Keys` changes them the way iOS does, and drops the formatting as it does.
@MainActor final class WrittenTests: XCTestCase {
    private struct Keys {
        var w = Written()
        var words: String { w.text.string }
        private mutating func change(_ range: NSRange, _ new: String, at: Int? = nil) {
            let all = NSMutableString(string: words); all.replaceCharacters(in: range, with: new)
            w.took(all as String, selection: NSRange(location: at ?? range.location + (new as NSString).length, length: 0))
        }
        mutating func type(_ s: String) { for c in s { if c == "\n" { w.newLine() } else { change(w.selection, String(c)) } } }
        mutating func delete(_ n: Int = 1) {
            for _ in 0..<n where !w.unformats() {
                if w.selection.length > 0 { change(w.selection, "") } else if w.selection.location > 0 { change((words as NSString).rangeOfComposedCharacterSequence(at: w.selection.location - 1), "") }
            }
        }
        /// Autocorrect, and what dictation thinks better of. The insertion point stays after it all.
        mutating func correct(_ old: String, _ new: String) {
            let range = (words as NSString).range(of: old, options: .backwards)
            change(range, new, at: w.selection.location + (new as NSString).length - range.length)
        }
        /// A whole word or more at once: swiping, dictation, an input method that is done.
        mutating func say(_ s: String) { change(w.selection, s) }
        mutating func select(_ s: String) { w.moved(to: (words as NSString).range(of: s)) }
        mutating func go(_ at: Int) { w.moved(to: NSRange(location: at, length: 0)) }
        var sent: String { mutating get { w.markdown() } }
    }
    private func written(_ markdown: String = "") -> Keys { var k = Keys(); k.w.show(markdown); return k }

    /// The same keys on the Mac and on an iPhone make the same message.
    func testTheSameKeysMakeTheSameMessage() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        for keys in ["The **kart** slides", "a *b* _c_ ~~d~~ ~e~ `f` ***g*** __h__", "2 * 3 * 4 and snake_case_name", "- one\ntwo\n\nafter", "3. three\nfour\n\n\nend", "> said\nmore\n\nme", "## Plan\nfirst",
                     "```let a = \"b\"\n  c\n\n\nafter", "```swift\nlet a = 1", "see [the track](example.com/track) now", "**bold *both* bold** plain", "`**not bold**` here", "- **a** b\n- c", "  - deep\nnext", "007. no", "#no", "# ", "> - a", "\\*a\\*"] {
            let v = RichTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
            v.isRichText = true; v.isAutomaticQuoteSubstitutionEnabled = false; v.isAutomaticDashSubstitutionEnabled = false
            window.contentView = v; window.makeFirstResponder(v); v.show("")
            for c in keys { if c == "\n" { v.newLine() } else { v.insertText(String(c), replacementRange: NSRange(location: NSNotFound, length: 0)) } }
            var k = written(); k.type(keys)
            XCTAssertEqual(k.sent, v.markdown, keys); XCTAssertEqual(k.words, v.string, keys); XCTAssertEqual(k.w.formats, v.formats, keys)
            XCTAssertEqual(k.w.selection, v.selectedRange(), keys)
        }
        window.contentView = nil
    }

    /// What was selected is what goes, also when the same letter comes back, and the insertion point never ends up in front of a bullet.
    func testTypingOverWhatIsSelected() {
        var k = written("one\n- two"); k.w.moved(to: NSRange(location: 0, length: 4)); k.delete(); XCTAssertEqual(k.words, "•\ttwo"); XCTAssertEqual(k.w.selection.location, 2)
        k.type("No"); XCTAssertEqual(k.sent, "- Notwo")
        k = written("- one\n- two"); k.w.moved(to: NSRange(location: 0, length: 6)); k.delete(); k.type("No "); XCTAssertEqual(k.sent, "- No two")
        for (before, after) in [("one\n- two", "- Notwo"), ("one\n2. two", "2. Notwo")] {
            k = written(before); k.w.moved(to: NSRange(location: 0, length: 4)); k.w.insert(""); k.type("No"); XCTAssertEqual(k.sent, after, "cut")
        }
        k = written("one\n- two"); k.w.moved(to: NSRange(location: 0, length: 4)); k.w.setLink("https://example.org"); k.type("x"); XCTAssertEqual(k.words, "one\n•\txtwo", "a link over the end of a line")
        k = written("1. a\n2. b"); k.w.moved(to: NSRange(location: 0, length: (k.words as NSString).length)); k.type("1 kart, please"); XCTAssertEqual(k.sent, "1 kart, please")
        k = written("12. a"); k.w.moved(to: NSRange(location: 0, length: 5)); k.type("12"); XCTAssertEqual(k.sent, "12")
        k = written("`a"); k.select("a"); k.type("`"); XCTAssertEqual(k.words, "``")
        k = written("see `it"); k.type("x"); k.select("x"); k.type("`"); XCTAssertEqual(k.sent, "see `it`", "a symbol typed over a letter")
        k = written("**aa** b"); k.select("aa"); k.type("a"); XCTAssertEqual(k.sent, "**a** b"); k.w.undo(); XCTAssertEqual(k.sent, "**aa** b")
    }
    /// iOS corrects a word when the next key comes, after someone may have tapped a button.
    func testACorrectionLeavesTheButtonsAlone() {
        var k = written(); k.w.apply(.bold); k.type("teh"); k.w.apply(.bold); k.correct("teh", "the"); XCTAssertEqual(k.w.formats, []); k.type(" end"); XCTAssertEqual(k.sent, "**the** end")
        k = written(); k.type("teh"); k.w.apply(.bold); k.correct("teh", "the"); XCTAssertEqual(k.w.formats, [.bold]); k.type(" end"); XCTAssertEqual(k.sent, "the **end**")
        k = written(); k.w.apply(.bold); k.type("occassion"); k.w.apply(.bold); k.correct("occassion", "occasion"); k.type(" end"); XCTAssertEqual(k.sent, "**occasion** end")
        k = written(); k.type("dont"); k.w.apply(.bold); k.correct("dont", "don’t"); k.type(" go"); XCTAssertEqual(k.sent, "don’t **go**")
        k = written("```\na\n```"); k.w.apply(.bold); XCTAssertEqual(k.w.formats, [.codeBlock], "code has no bold in it"); k.type("b"); XCTAssertEqual(k.sent, "```\nab\n```")
    }

    func testWhatIOSChangesKeepsItsFormatting() {
        // Autocorrect in bold words, then a space and more of them.
        var k = written(); k.w.apply(.bold); k.type("teh"); k.correct("teh", "the"); k.type(" trakc"); k.correct("trakc", "track"); k.type(" ")
        XCTAssertEqual(k.sent, "**the track** "); XCTAssertEqual(k.w.formats, [.bold])
        // A word further back, between others that aren't bold.
        k = written("a **recieve** b"); k.correct("recieve", "receive"); XCTAssertEqual(k.sent, "a **receive** b"); XCTAssertEqual(k.w.selection.location, 11)
        // Swiping and dictation bring whole words, and dictation changes its mind.
        k = written(); k.w.apply(.bullets); k.say("by the"); k.say(" last corner"); k.correct("by", "Buy"); k.correct("last corner", "lasagna.")
        XCTAssertEqual(k.sent, "- Buy the lasagna.")
        // Symbols someone says or pastes aren't keys.
        k = written(); k.say("**loud**"); XCTAssertEqual(k.words, "**loud**")
        // An input method says what the letters are once it's done.
        k = written("**速い**"); k.say("日本"); k.say("語"); XCTAssertEqual(k.sent, "**速い日本語**")
        // The same letter twice, in front of a bold one and after it.
        k = written("**aa**b"); k.go(2); k.type("a"); XCTAssertEqual(k.sent, "**aaa**b"); k.go(0); k.type("a"); XCTAssertEqual(k.words, "aaaab"); XCTAssertEqual(k.sent, "a**aaa**b")
        // Emoji that begin with the same half.
        k = written("**a😀**"); k.correct("😀", "😁"); XCTAssertEqual(k.sent, "**a😁**"); k.delete(); XCTAssertEqual(k.sent, "**a**")
        // Return from something that only adds a line break, and a period from two spaces.
        k = written("- one"); k.say("\n"); k.type("two"); XCTAssertEqual(k.sent, "- one\n- two"); k.type("  "); k.correct("  ", ". "); XCTAssertEqual(k.sent, "- one\n- two. ")
        k = written("## Plan"); k.say("\n"); k.type("a"); XCTAssertEqual(k.sent, "## Plan\na")
    }

    func testDeletingOverABullet() {
        var k = written("a\n- b"); k.delete(); XCTAssertEqual(k.words, "a\n•\t"); k.delete(); XCTAssertEqual(k.words, "a\n"); k.delete(); XCTAssertEqual(k.words, "a")
        // Holding the key takes whole words, and can take part of the bullet with them.
        for (first, gone) in [("- one", NSRange(location: 1, length: 1)), ("- one", NSRange(location: 1, length: 4))] {
            k = written(first); let all = NSMutableString(string: k.words); all.replaceCharacters(in: gone, with: "")
            k.w.took(all as String, selection: NSRange(location: 1, length: 0)); XCTAssertEqual(k.words, gone.length == 1 ? "one" : "•\t")
        }
        // From the end of one item into the next.
        k = written("- one\n- two"); k.w.moved(to: NSRange(location: 4, length: 2)); k.delete(); XCTAssertEqual(k.sent, "- ontwo")
        // The insertion point never lands inside it.
        k.go(1); XCTAssertEqual(k.w.selection.location, 2); k.go(0); XCTAssertEqual(k.w.selection.location, 2)
        // All of it starts over.
        k = written("> said"); k.w.moved(to: NSRange(location: 0, length: 4)); k.delete(); XCTAssertEqual(k.w.formats, [])
    }

    func testUndoTakesBackOneThingAtATime() {
        var k = written(); k.type("The "); k.type("**kart**"); XCTAssertEqual(k.words, "The kart")
        k.w.undo(); XCTAssertEqual(k.words, "The **kart**"); k.w.undo(); XCTAssertEqual(k.words, ""); XCTAssertFalse(k.w.canUndo)
        k.w.redo(); k.w.redo(); XCTAssertEqual(k.sent, "The **kart**"); XCTAssertFalse(k.w.canRedo)
        // Autocorrect belongs to the typing it corrects.
        k = written(); k.type("recieve"); k.correct("recieve", "receive"); k.type(" it"); k.w.undo(); XCTAssertEqual(k.words, "")
        // Each line, each button and each paste is its own.
        k = written("a"); k.type("\nb"); k.w.apply(.bullets); k.w.paste("c\nd")
        for left in ["a\n- b", "a\nb", "a\n", "a"] { k.w.undo(); XCTAssertEqual(k.sent, left) }
        // Typing elsewhere, and deleting after typing.
        k = written(); k.type("ab"); k.go(0); k.type("cd"); k.delete(); k.w.undo(); XCTAssertEqual(k.words, "cdab"); k.w.undo(); XCTAssertEqual(k.words, "ab"); XCTAssertEqual(k.w.selection.location, 0)
    }

    func testCodeMeansWhatItSays() {
        var k = written(); k.type("```"); k.type("let a = "); k.say("“"); k.say("b"); k.say("”"); k.type("-"); k.type("-"); k.correct("-", "—"); XCTAssertEqual(k.words, "let a = \"b\"---")
        k = written(); k.say("“"); XCTAssertEqual(k.words, "“", "words keep theirs")
        k = written("`a`"); k.say("’"); XCTAssertEqual(k.sent, "`a'`")
    }

    func testButtonsLinksAndPasting() {
        var k = written("Fast kart"); k.select("kart"); k.w.apply(.bold); XCTAssertEqual(k.sent, "Fast **kart**"); XCTAssertEqual(k.w.selection, NSRange(location: 5, length: 4)); XCTAssertEqual(k.w.formats, [.bold])
        k.w.apply(.bold); XCTAssertEqual(k.sent, "Fast kart"); k.w.paste("https://example.com/a"); XCTAssertEqual(k.sent, "Fast [kart](https://example.com/a)")
        XCTAssertEqual(k.w.linkHere?.address, "https://example.com/a"); k.w.setLink(nil); XCTAssertEqual(k.sent, "Fast kart")
        k = written(); k.w.paste("- a\n- **b**"); XCTAssertEqual(k.sent, "- a\n- **b**"); XCTAssertEqual(k.words, "•\ta\n•\tb"); k.w.undo(); XCTAssertEqual(k.words, "- a\n- **b**")
        k = written(); k.w.paste(plain: "**a**"); XCTAssertEqual(k.words, "**a**")
        k = written("- one\n- **two**"); k.w.moved(to: NSRange(location: 0, length: 11)); XCTAssertEqual(k.w.selectedMarkdown, "- one\n- **two**"); k.select("wo"); XCTAssertEqual(k.w.selectedMarkdown, "**wo**", "some words out of a list are only words")
        // A button with nothing selected is for what comes next.
        k = written("a "); k.w.apply(.bold); k.type("b"); k.w.apply(.bold); k.type(" c"); XCTAssertEqual(k.sent, "a **b** c")
        k = written(); k.w.apply(.bold); k.w.apply(.bullets); XCTAssertEqual(k.w.formats, [.bold, .bullets], "bold stays on when a list is started"); k.type("x"); XCTAssertEqual(k.sent, "- **x**")
        k = written(); k.w.apply(.bold); k.w.apply(.codeBlock); XCTAssertEqual(k.w.formats, [.codeBlock]); k.type("x"); XCTAssertEqual(k.sent, "```\nx\n```")
    }
}
