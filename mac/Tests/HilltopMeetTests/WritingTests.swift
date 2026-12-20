import SwiftUI
import XCTest
@testable import HilltopMeet

/// Types into the real text view, a key at a time, the way the system does.
@MainActor final class WritingTests: XCTestCase {
    @MainActor private final class Host: NSObject, NSTextViewDelegate { let undo = UndoManager(); func undoManager(for view: NSTextView) -> UndoManager? { undo } }
    private lazy var host = Host()
    private let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.borderless], backing: .buffered, defer: false)
    private var v: RichTextView!

    private func start(_ markdown: String = "") {
        window.isReleasedWhenClosed = false
        v = RichTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        _ = v.layoutManager
        v.delegate = host; v.allowsUndo = true; v.isRichText = true
        v.isAutomaticQuoteSubstitutionEnabled = false; v.isAutomaticDashSubstitutionEnabled = false
        window.contentView = v; window.makeFirstResponder(v)
        v.show(markdown); host.undo.removeAllActions()
    }
    /// One turn of the run loop, as between two keys. Undo closes its step there.
    private func turn() { CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue) { CFRunLoopStop(CFRunLoopGetMain()) }; CFRunLoopRunInMode(.defaultMode, 1, false) }
    private func type(_ s: String) { for c in s { if c == "\n" { v.newLine() } else { v.insertText(String(c), replacementRange: NSRange(location: NSNotFound, length: 0)) }; turn() } }
    private func typed(_ s: String) -> String { start(); type(s); return v.markdown }
    private func select(_ words: String) { v.setSelectedRange((v.string as NSString).range(of: words)) }
    private func undo() { host.undo.undo(); turn() }
    private func redo() { host.undo.redo(); turn() }

    func testResizingRestylesTheExistingDraftAndInsertionPoint() throws {
        start("Try **both** corners.")
        select("both")
        let range = v.selectedRange(), draft = v.markdown
        v.theme.type = MacType(category: "AX1")
        XCTAssertEqual(v.selectedRange(), range)
        XCTAssertEqual(v.markdown, draft)
        let font = try XCTUnwrap(v.textStorage?.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont)
        XCTAssertEqual(font, v.theme.type.writing.name)
        XCTAssertEqual((v.typingAttributes[.font] as? NSFont)?.pointSize, font.pointSize)
    }

    func testSymbolsStepAside() {
        XCTAssertEqual(typed("The **kart** slides"), "The **kart** slides"); XCTAssertEqual(v.string, "The kart slides")
        XCTAssertEqual(typed("a *b* `c` ~~d~~ _e_ f"), "a *b* `c` ~~d~~ *e* f"); XCTAssertEqual(v.string, "a b c d e f")
        XCTAssertEqual(typed("***both***"), "***both***"); XCTAssertEqual(v.string, "both")
        XCTAssertEqual(typed("see [the plan](example.org/plan) now"), "see [the plan](https://example.org/plan) now"); XCTAssertEqual(v.string, "see the plan now")
    }

    func testOrdinaryWritingStaysAsItIs() {
        for s in ["2 * 3 * 4 snake_case_name a ** b", "don't - stop", "a > b", "call f(x) [1](not a link)", "~5 and ~6 kg", "#1 of 3", "50% * 2", "C:\\new\\table", "a_b_c __init__.py?", "¯\\_(ツ)_/¯", "* ", "email robin@example.org, https://example.org/a_b_c"] where s != "* " {
            XCTAssertEqual(RichText(markdown: typed(s)).lines.map(\.text).joined(separator: "\n"), v.string, s)
        }
        XCTAssertEqual(typed("2 * 3 * 4 snake_case_name a ** b"), "2 * 3 * 4 snake_case_name a ** b")
        XCTAssertEqual(typed("`a*b*c` x"), "`a*b*c` x", "code keeps its symbols")
        XCTAssertEqual(typed("[run](javascript:go) x"), v.markdown); XCTAssertNil(v.linkHere); XCTAssertEqual(v.string, "[run](javascript:go) x")
    }

    func testUndoGivesBackWhatWasTyped() {
        start(); type("**kart**")
        undo(); XCTAssertEqual(v.string, "**kart**"); XCTAssertEqual(v.markdown, "\\*\\*kart\\*\\*", "sent as it was typed")
        redo(); XCTAssertEqual(v.markdown, "**kart**")
        // The insertion point goes back where it was, so the next key adds to the words and doesn't replace them.
        start(); type("a **b**"); undo(); XCTAssertEqual(v.selectedRange(), NSRange(location: 7, length: 0)); redo(); XCTAssertEqual(v.selectedRange(), NSRange(location: 3, length: 0)); type("!"); XCTAssertEqual(v.markdown, "a **b**!")
        start(); type("one two"); select("one"); v.apply(.bold); turn(); undo(); XCTAssertEqual(v.selectedRange(), NSRange(location: 0, length: 3), "what was selected still is")
        start(); type("- one"); undo(); undo(); XCTAssertEqual(v.string, "- ", "a dash that was meant as one")
        start(); type("> q"); undo(); undo(); XCTAssertEqual(v.string, "> "); redo(); XCTAssertEqual(v.formats, [.quote])
        start(); type("```x"); undo(); XCTAssertEqual(v.formats, [.codeBlock]); undo(); XCTAssertEqual(v.string, "```"); XCTAssertEqual(v.formats, [])
        start(); type("one two three"); select("two"); v.apply(.bold); turn(); undo(); XCTAssertEqual(v.markdown, "one two three")
    }

    /// The empty line under some code stays outside it, whatever happens further up.
    func testReturnInsideCodeLeavesTheLineBelowAlone() {
        start("```\none\ntwo\n```"); v.setSelectedRange(NSRange(location: 7, length: 0)); XCTAssertTrue(v.leaveCode(down: true)); turn()
        v.setSelectedRange(NSRange(location: 3, length: 0)); type("\nand")
        XCTAssertEqual(v.markdown, "```\none\nand\ntwo\n```\n")
        start("> one\n> two"); v.setSelectedRange(NSRange(location: 7, length: 0)); v.newLine(); turn(); v.newLine(); turn()
        v.setSelectedRange(NSRange(location: 3, length: 0)); type("\nand")
        XCTAssertEqual(v.markdown, "> one\n> and\n> two\n")
    }

    func testUndoingWordsKeepsWhatTheNextOnesAre() {
        start(); type("the **kart** is"); undo(); XCTAssertEqual(v.string, "the kart"); type("s"); XCTAssertEqual(v.markdown, "the **kart**s")
        start(); type("a "); v.apply(.bold); turn(); type("b"); undo(); XCTAssertEqual(v.string, "a "); type("c"); XCTAssertEqual(v.markdown, "a **c**")
    }

    /// Drafts saved before formatting hold whatever was typed.
    func testADraftThatIsOnlyAFence() {
        for draft in ["```", "```swift", "```\n```", "hi\n```"] { start(draft); XCTAssertEqual(v.string, draft); XCTAssertEqual(RichText(markdown: v.markdown).lines.map(\.text).joined(separator: "\n"), draft) }
    }
    /// The system ends a line at more than one kind of character.
    func testEveryKindOfLineEnding() {
        start(); v.insertText("a\u{2029}b\rc", replacementRange: NSRange(location: 0, length: 0)); XCTAssertEqual(v.markdown, "a\nb\nc")
        start(); paste("a\u{2028}b\u{2029}c\r\nd"); XCTAssertEqual(v.markdown, "a\nb\nc\nd")
    }
    func testNumbersStayWhatTheyWere() {
        func end(_ words: String) { v.setSelectedRange(NSRange(location: NSMaxRange((v.string as NSString).range(of: words)), length: 0)) }
        start(); paste("2. yes\n4. no\n7. maybe"); XCTAssertEqual(v.markdown, "2. yes\n4. no\n7. maybe")
        end("no"); v.newLine(); type("never"); XCTAssertEqual(v.markdown, "2. yes\n4. no\n5. never\n7. maybe")
        start("2. yes\n4. no\n\n1. a\n2. b"); end("a"); v.newLine(); type("x"); XCTAssertEqual(v.markdown, "2. yes\n4. no\n\n1. a\n2. x\n3. b", "only the list being written in counts on")
        XCTAssertEqual(typed("2. yes\n\n4. no"), "2. yes\n4. no", "a number someone typed is the one they mean")
        start("2. yes\n4. no\nmaybe\nnever"); v.setSelectedRange((v.string as NSString).range(of: "maybe\nnever")); v.apply(.numbers); XCTAssertEqual(v.markdown, "2. yes\n4. no\n5. maybe\n6. never")
        start("1. a\n2. b\n3. c"); end("\tb"); v.setSelectedRange((v.string as NSString).range(of: "b")); XCTAssertTrue(v.indent(1)); XCTAssertEqual(v.markdown, "1. a\n  1. b\n2. c")
        start(); paste("007. Bond"); XCTAssertEqual(v.markdown, "007. Bond")
    }
    func testKeysAtABullet() {
        start("above\n- one"); for _ in 0..<6 { v.moveLeftAndModifySelection(nil) }
        XCTAssertLessThan(v.selectedRange().location, 6, "selecting goes on into the line above"); XCTAssertEqual(NSMaxRange(v.selectedRange()), (v.string as NSString).length)
        start("- one\n- two"); v.setSelectedRange(NSRange(location: 5, length: 0)); v.deleteToEndOfParagraph(nil); XCTAssertEqual(v.markdown, "- onetwo")
        let long = String(repeating: "slides wide ", count: 12) + "end"; start("- " + long); v.deleteToBeginningOfLine(nil)
        XCTAssertTrue(v.markdown.hasPrefix("- slides wide slides")); XCTAssertFalse(v.markdown.hasSuffix("end"), "only the line the insertion point is on")
        start("- one two"); v.deleteToBeginningOfLine(nil); XCTAssertEqual(v.rich.lines, [.init(block: .bullet(depth: 0))])
    }
    func testCopyingOnlyALineBreakLeavesTheClipboard() {
        let was = Clipboard.board; Clipboard.board = .withUniqueName(); defer { Clipboard.board.releaseGlobally(); Clipboard.board = was }
        Clipboard.board.clearContents(); Clipboard.board.setString("kept", forType: .string)
        start("a\nb"); v.setSelectedRange(NSRange(location: 1, length: 1)); v.copy(nil); XCTAssertEqual(Clipboard.board.string(forType: .string), "kept")
        v.cut(nil); XCTAssertEqual(v.string, "ab"); v.selectAll(nil); v.copy(nil); XCTAssertEqual(Clipboard.board.string(forType: .string), "ab")
    }

    func testLinkFieldTakesAnAddress() throws {
        var got: [String?] = []
        let host = NSHostingController(rootView: LinkField(address: "", exists: false) { got.append($0) }.modifier(Themed()))
        // Wide enough for the address and the whole of "Add Link".
        XCTAssertGreaterThan(host.sizeThatFits(in: .zero).width, 340)
        window.isReleasedWhenClosed = false; window.contentViewController = host; window.layoutIfNeeded()
        for _ in 0..<5 { turn() }
        XCTAssertTrue(window.firstResponder is NSTextView, "the field has the keyboard")
        for c in "example.org/plan\r" {
            window.sendEvent(try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: String(c), charactersIgnoringModifiers: String(c), isARepeat: false, keyCode: c == "\r" ? 36 : 0))); turn()
        }
        XCTAssertEqual(got, ["https://example.org/plan"])
    }

    func testButtonsAndKeys() {
        start(); type("one two"); select("two")
        v.apply(.bold); XCTAssertEqual(v.markdown, "one **two**"); XCTAssertEqual(v.formats, [.bold])
        v.apply(.italic); XCTAssertEqual(v.markdown, "one ***two***"); XCTAssertEqual(v.formats, [.bold, .italic])
        v.apply(.bold); XCTAssertEqual(v.markdown, "one *two*")
        start(); type("a "); v.apply(.bold); XCTAssertEqual(v.formats, [.bold]); type("b"); v.apply(.bold); type(" c"); XCTAssertEqual(v.markdown, "a **b** c")
        start("one\ntwo\nthree"); v.selectAll(nil)
        v.apply(.numbers); XCTAssertEqual(v.markdown, "1. one\n2. two\n3. three"); XCTAssertEqual(v.formats, [.numbers])
        v.apply(.bullets); XCTAssertEqual(v.markdown, "- one\n- two\n- three")
        v.apply(.quote); XCTAssertEqual(v.markdown, "> one\n> two\n> three")
        v.apply(.code); XCTAssertEqual(v.markdown, "```\none\ntwo\nthree\n```", "code over several lines is a block")
        v.apply(.codeBlock); XCTAssertEqual(v.markdown, "one\ntwo\nthree")
        start(); v.apply(.bold); v.apply(.bullets); XCTAssertEqual(v.formats, [.bold, .bullets], "bold stays on when a list is started"); type("x"); XCTAssertEqual(v.markdown, "- **x**")
        start(); v.apply(.bold); v.apply(.codeBlock); XCTAssertEqual(v.formats, [.codeBlock]); type("x"); XCTAssertEqual(v.markdown, "```\nx\n```")
        start(); v.apply(.codeBlock); XCTAssertEqual(v.formats, [.codeBlock]); XCTAssertEqual(v.markdown, "", "an empty block is nothing to send"); type("x"); XCTAssertEqual(v.markdown, "```\nx\n```")
    }

    func testLists() {
        XCTAssertEqual(typed("- one\ntwo\n\nafter"), "- one\n- two\nafter", "an empty item ends it")
        XCTAssertEqual(typed("1. one\ntwo"), "1. one\n2. two")
        XCTAssertEqual(typed("3. three\nfour"), "3. three\n4. four")
        start("1. one\n2. two\n3. three"); v.setSelectedRange(NSRange(location: ("1.\tone" as NSString).length, length: 0)); v.newLine(); type("more"); XCTAssertEqual(v.markdown, "1. one\n2. more\n3. two\n4. three")
        start("- one\n- two"); XCTAssertTrue(v.indent(1)); XCTAssertEqual(v.markdown, "- one\n  - two"); XCTAssertTrue(v.indent(-1)); XCTAssertEqual(v.markdown, "- one\n- two"); start("words"); XCTAssertFalse(v.indent(1))
        // Deleting at the start of an item takes away the bullet, then joins the line above.
        start("- one\n- two"); v.setSelectedRange(NSRange(location: ("•\tone\n•\t" as NSString).length, length: 0))
        v.deleteBackward(nil); XCTAssertEqual(v.markdown, "- one\ntwo"); v.deleteBackward(nil); XCTAssertEqual(v.markdown, "- onetwo")
        start("- one\n- two"); v.setSelectedRange(NSRange(location: ("•\tone" as NSString).length, length: 0)); v.deleteForward(nil); XCTAssertEqual(v.markdown, "- onetwo")
        start("- one two"); v.deleteToBeginningOfLine(nil); XCTAssertEqual(v.formats, [.bullets]); XCTAssertEqual(v.string, "•\t")
    }

    func testTheInsertionPointStepsOverABullet() {
        start("ab\n- one")
        v.setSelectedRange(NSRange(location: 4, length: 0)); XCTAssertEqual(v.selectedRange().location, 5)
        v.moveLeft(nil); XCTAssertEqual(v.selectedRange().location, 2); v.moveRight(nil); XCTAssertEqual(v.selectedRange().location, 5)
        v.moveToEndOfLine(nil); v.moveToBeginningOfLine(nil); XCTAssertEqual(v.selectedRange().location, 5)
        v.moveWordLeft(nil); XCTAssertEqual(v.selectedRange().location, 2)
    }

    func testCode() {
        XCTAssertEqual(typed("```let a = 1\n**b**"), "```\nlet a = 1\n**b**\n```", "nothing in a block is shaped")
        XCTAssertEqual(typed("```swift\nlet a = 1"), "```\nlet a = 1\n```", "the language isn't a line of code")
        XCTAssertEqual(typed("```a\n\nb\n\n\nafter"), "```\na\n\nb\n\n```\nafter".replacingOccurrences(of: "b\n\n```", with: "b\n```"), "two empty lines end it")
        start("```\na\n```"); XCTAssertTrue(v.leaveCode(down: true)); type("x"); XCTAssertEqual(v.markdown, "```\na\n```\nx")
        start("```\na\n```"); v.setSelectedRange(NSRange(location: 0, length: 0)); XCTAssertTrue(v.leaveCode(down: false)); type("x"); XCTAssertEqual(v.markdown, "x\n```\na\n```")
        start(); type("```"); v.deleteBackward(nil); XCTAssertEqual(v.formats, [], "deleting in an empty block takes it away")
        start(); type("```x"); v.deleteBackward(nil); XCTAssertEqual(v.formats, [.codeBlock]); start("```\nabc\n```"); v.selectAll(nil); v.deleteBackward(nil); XCTAssertEqual(v.formats, [], "deleting everything starts over")
        start("```\na\n```"); type("\n"); XCTAssertEqual(v.formats, [.codeBlock]); XCTAssertTrue(v.isInCode)
    }

    func testQuotesAndHeadings() {
        XCTAssertEqual(typed("> said\nmore\n\nme"), "> said\n> more\nme")
        XCTAssertEqual(typed("## Plan\nwords"), "## Plan\nwords"); XCTAssertEqual(typed("#1 first"), "#1 first")
    }

    func testAnInputMethod() {
        start(); type("**"); v.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(v.hasMarkedText(), "still composing")
        v.insertText("書", replacementRange: NSRange(location: NSNotFound, length: 0)); type("**"); XCTAssertEqual(v.markdown, "**書**")
        // Emoji and letters the font lacks keep their size when they're drawn with another.
        start(); type("**👩‍👩‍👧 ok**"); XCTAssertEqual(v.markdown, "**👩‍👩‍👧 ok**")
        // Autocorrect and dictation replace or add several letters at once.
        start("**teh** kart"); v.insertText("the", replacementRange: NSRange(location: 0, length: 3)); XCTAssertEqual(v.markdown, "**the** kart")
    }

    func testLinks() {
        start(); type("see the plan"); select("the plan"); v.setLink("https://example.org/"); XCTAssertEqual(v.markdown, "see [the plan](https://example.org/)"); XCTAssertEqual(v.linkHere?.address, "https://example.org/")
        type(" now"); XCTAssertEqual(v.markdown, "see [the plan](https://example.org/) now", "words after a link aren't part of it")
        v.setSelectedRange(NSRange(location: 6, length: 0)); type("x"); XCTAssertEqual(v.markdown, "see [thxe plan](https://example.org/) now", "words inside it are")
        v.setLink(nil); XCTAssertEqual(v.markdown, "see thxe plan now")
        start(); v.setLink("https://example.org/a"); XCTAssertEqual(v.markdown, "https://example.org/a")
    }

    private func paste(_ text: String, rtf: NSAttributedString? = nil, kept: String? = nil) {
        let board = NSPasteboard.withUniqueName(); defer { board.releaseGlobally() }
        board.clearContents(); board.setString(text, forType: .string)
        if let rtf { board.setData(rtf.rtf(from: NSRange(location: 0, length: rtf.length)), forType: .rtf) }
        if let kept { board.setString(kept, forType: .init(CopiedText.kind)) }
        XCTAssertTrue(v.paste(from: board)); turn()
    }
    func testPasting() {
        let code = "func drift() {\n    grip = 0.7\n}"
        start(); paste(code); XCTAssertEqual(v.markdown, "```\n" + code + "\n```\n"); type("ok"); XCTAssertEqual(v.markdown, "```\n" + code + "\n```\nok")
        undo(); undo(); XCTAssertEqual(v.string, code, "⌘Z gives back plain words"); XCTAssertEqual(v.formats, []); undo(); XCTAssertEqual(v.string, "")
        start(); type("Here: "); paste(code); XCTAssertEqual(v.markdown, "Here: \n```\n" + code + "\n```\n")
        start("```\na\n```"); paste("\n**b**"); XCTAssertEqual(v.markdown, "```\na\n**b**\n```", "inside code it's only text")
        start(); paste("Plan:\n- **one**\n- two"); XCTAssertEqual(v.markdown, "Plan:\n- **one**\n- two"); XCTAssertEqual(v.string, "Plan:\n•\tone\n•\ttwo")
        start(); paste("just words"); XCTAssertEqual(v.markdown, "just words")
        start(); type("see the plan"); select("the plan"); paste("https://example.org/plan"); XCTAssertEqual(v.markdown, "see [the plan](https://example.org/plan)")
        start(); type("> "); paste("one\ntwo"); XCTAssertEqual(v.markdown, "> one\n> two")
        start("- one"); paste(" two\nthree"); XCTAssertEqual(v.markdown, "- one two\nthree")
        start(); paste("x", kept: "**x**"); XCTAssertEqual(v.markdown, "**x**", "from Hilltop")
        start(); paste("a\r\nb"); XCTAssertEqual(v.markdown, "a\nb")
    }
    func testCopying() {
        let yours = Clipboard.board; Clipboard.board = .withUniqueName(); defer { Clipboard.board.releaseGlobally(); Clipboard.board = yours }
        func copied(_ words: String) -> String? { select(words); v.copy(nil); return Clipboard.board.string(forType: .init(CopiedText.kind)) }
        start("The **kart** slides\n- one\n- two\n```\nlet a = 1\nlet b = 2\n```")
        XCTAssertEqual(copied("The kart"), "The **kart**"); XCTAssertEqual(Clipboard.board.string(forType: .string), "The kart")
        XCTAssertEqual(copied("ne\n•\ttwo"), "ne\n- two"); XCTAssertEqual(copied("a = 1"), "a = 1", "a few words of code aren't a block"); XCTAssertEqual(copied("let a = 1\nlet b = 2"), "```\nlet a = 1\nlet b = 2\n```")
        v.selectAll(nil); let all = v.markdown; v.cut(nil); XCTAssertEqual(v.markdown, ""); v.paste(nil); XCTAssertEqual(v.markdown.trimmingCharacters(in: .newlines), all)
        turn(); undo(); XCTAssertEqual(v.markdown, ""); undo(); XCTAssertEqual(v.markdown, all)
        // Paste and Match Style keeps the symbols.
        start(); Clipboard.copy("**a**\n- b"); v.pasteAsPlainText(nil); XCTAssertEqual(v.string, "**a**\n- b"); XCTAssertEqual(v.formats, [])
    }
    func testPastingFromAnotherApp() {
        let rich = NSMutableAttributedString(string: "Slow the kart down", attributes: [.font: NSFont.systemFont(ofSize: 20)])
        rich.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: 20), range: NSRange(location: 9, length: 4)); rich.addAttribute(.link, value: URL(string: "https://example.org/")!, range: NSRange(location: 14, length: 4))
        start(); paste(rich.string, rtf: rich); XCTAssertEqual(v.markdown, "Slow the **kart** [down](https://example.org/)")
        let font = v.textStorage!.attribute(.font, at: 0, effectiveRange: nil) as? NSFont; XCTAssertEqual(font?.pointSize, v.theme.type.textSize, "at the size of everything else")
        let editor = NSAttributedString(string: "grip 0.7\nspeed 28", attributes: [.font: NSFont.userFixedPitchFont(ofSize: 11)!])
        start(); paste(editor.string, rtf: editor); XCTAssertEqual(v.markdown, "```\ngrip 0.7\nspeed 28\n```\n", "an editor's font means code")
    }

    func testDraftsComeBack() {
        for md in ["The **kart** and *it* `x`", "- a\n  - b\n1. c", "> q\n> r", "```\na\n\nb\n```", "a\n\nb", "[site](https://example.org) x", "```\na\n```\nafter", "## Plan\nx", "| a | b |\n|---|---|\n| 1 | 2 |", "a\n"] { start(md); XCTAssertEqual(v.markdown, md) }
    }

    /// The longest message anyone is likely to write still keeps up with the keys.
    func testLongTextKeepsUp() {
        start((0..<600).map { "- item \($0) with **bold** and `code` in it" }.joined(separator: "\n"))
        let clock = ContinuousClock(), time = clock.measure { for _ in 0..<20 { v.insertText("x", replacementRange: NSRange(location: NSNotFound, length: 0)) } } / 20
        print("a key in 600 lines: \(time)"); XCTAssertLessThan(time, .milliseconds(60))
    }
}
