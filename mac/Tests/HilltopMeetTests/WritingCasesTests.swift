import AppKit
import XCTest
@testable import HilltopMeet

/// `everywhere/ui/test/writing.json` says what typing becomes. The Linux app is held to the same file, so change it there when the
/// rules here change.
@MainActor final class WritingCasesTests: XCTestCase {
    @MainActor private final class Host: NSObject, NSTextViewDelegate { let undo = UndoManager(); func undoManager(for view: NSTextView) -> UndoManager? { undo } }

    func testTypedThisGotThat() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "../../../everywhere/ui/test/writing.json")
        let all = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]).compactMapValues { $0 as? [[String]] }
        XCTAssertGreaterThan(all.count, 5)
        for steps in all.values.joined() { follow(steps) }
    }

    /// Does the same as someone at the keyboard, in the real text view.
    private func follow(_ steps: [String]) {
        let host = Host(), window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let v = RichTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        _ = v.layoutManager
        v.delegate = host; v.allowsUndo = true; v.isRichText = true
        v.isAutomaticQuoteSubstitutionEnabled = false; v.isAutomaticDashSubstitutionEnabled = false
        window.contentView = v; window.makeFirstResponder(v); v.show("")
        /// One turn of the run loop, as between two keys. Undo closes its step there.
        func turn() { CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue) { CFRunLoopStop(CFRunLoopGetMain()) }; CFRunLoopRunInMode(.defaultMode, 1, false) }
        /// The words without bullets, and where they are with them.
        func find(_ words: String) -> NSRange {
            var shown = "", places: [Int] = []
            for row in Typing.rows(v.textStorage!, tail: nil) { for at in row.start..<NSMaxRange(row.whole) { places.append(at); shown += String(utf16CodeUnits: [(v.string as NSString).character(at: at)], count: 1) } }
            places.append((v.string as NSString).length)
            let range = (shown as NSString).range(of: words)
            guard range.location != NSNotFound else { XCTFail("no \(words) in \(shown)"); return NSRange(location: 0, length: 0) }
            return NSRange(location: places[range.location], length: places[NSMaxRange(range)] - places[range.location])
        }
        func go(_ at: Int) { v.setSelectedRange(NSRange(location: at, length: 0)) }
        let why = steps.joined(separator: " | ")
        for step in steps {
            let verb = String(step.prefix { $0 != " " }), rest = String(step.dropFirst(verb.count + 1))
            switch verb {
            case "start": v.show(rest); host.undo.removeAllActions()
            case "type": for c in rest { if c == "\n" { v.newLine() } else { v.insertText(String(c), replacementRange: NSRange(location: NSNotFound, length: 0)) }; turn() }
            case "select": v.setSelectedRange(find(rest))
            case "after": go(NSMaxRange(find(rest)))
            case "before": go(find(rest).location)
            case "all": v.selectAll(nil)
            case "press": v.apply(Format(rawValue: rest)!)
            case "link": v.setLink(rest.isEmpty ? nil : rest)
            case "paste", "pastePlain":
                let yours = Clipboard.board; Clipboard.board = .withUniqueName(); defer { Clipboard.board.releaseGlobally(); Clipboard.board = yours }
                Clipboard.board.clearContents(); Clipboard.board.setString(rest, forType: .string)
                if verb == "paste" { v.paste(nil) } else { v.pasteAsPlainText(nil) }
            case "delete": v.deleteBackward(nil)
            case "deleteForward": v.deleteForward(nil)
            case "in": XCTAssertTrue(v.indent(1), why)
            case "out": XCTAssertTrue(v.indent(-1), why)
            case "up": XCTAssertTrue(v.leaveCode(down: false), why)
            case "down": XCTAssertTrue(v.leaveCode(down: true), why)
            case "undo": host.undo.undo()
            case "redo": host.undo.redo()
            case "got": XCTAssertEqual(v.markdown, rest, why)
            case "shows": XCTAssertEqual(v.rich.lines.map(\.text).joined(separator: "\n"), rest, why)
            case "on": XCTAssertEqual(v.formats.map(\.rawValue).sorted().joined(separator: " "), rest, why)
            default: XCTFail(step)
            }
            turn()
        }
        window.contentView = nil
    }
}
