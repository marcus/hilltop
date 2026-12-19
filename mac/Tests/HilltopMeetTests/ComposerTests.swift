import SwiftUI
import XCTest
@testable import HilltopMeet

@MainActor final class ComposerTests: XCTestCase {
    /// Sending empties the box. Undo must not reach for words that are no longer there.
    func testUndoAfterSending() throws {
        var text = ""
        func view() -> ComposerText {
            ComposerText(text: Binding { text } set: { text = $0 }, height: .constant(34), label: "Message", theme: .light, writing: Writing(), mention: .constant(nil),
                         completion: .constant(nil), focusToken: nil, onSend: {}, onMenuKey: { _ in false }, onCancel: {})
        }
        let host = NSHostingView(rootView: view())
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        func find(_ v: NSView) -> NSTextView? { v as? NSTextView ?? v.subviews.lazy.compactMap(find).first }
        let box = try XCTUnwrap(find(host))
        box.insertText("The kart drifts now!", replacementRange: NSRange(location: 0, length: 0))
        XCTAssertEqual(text, "The kart drifts now!")
        XCTAssertEqual(box.undoManager?.canUndo, true)
        text = ""
        host.rootView = view()
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(box.string, "")
        XCTAssertEqual(box.undoManager?.canUndo, false)
        box.undoManager?.undo()
        XCTAssertEqual(box.string, "")
    }

    /// An input method has the keyboard until it's done, so ⌘Return doesn't send half of what's there.
    func testCommandReturnWaitsForAnInputMethod() throws {
        var sent = 0
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ComposerText(text: .constant(""), height: .constant(34), label: "Message", theme: .light, writing: Writing(), mention: .constant(nil),
                                                                  completion: .constant(nil), focusToken: nil, onSend: { sent += 1 }, onMenuKey: { _ in false }, onCancel: {}))
        window.layoutIfNeeded()
        func find(_ v: NSView) -> RichTextView? { v as? RichTextView ?? v.subviews.lazy.compactMap(find).first }
        let box = try XCTUnwrap(find(window.contentView!)); window.makeFirstResponder(box)
        let key = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        box.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        _ = box.performKeyEquivalent(with: key); XCTAssertEqual(sent, 0)
        box.unmarkText(); _ = box.performKeyEquivalent(with: key); XCTAssertEqual(sent, 1)
    }

    /// Anyone can send a huge table or list. It mustn't hold up the app, or stop it.
    /// Some machines draw text ten times slower than others, so each is measured against the same words as plain text you can select.
    func testHugeMessagesAreStillDrawn() {
        func cpu() -> Double { Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)) / 1e9 }
        func draw(_ view: some View) -> Double {
            let start = cpu(), host = NSHostingView(rootView: view.frame(width: 600).fixedSize(horizontal: false, vertical: true).modifier(Themed()))
            host.frame = NSRect(x: 0, y: 0, width: 600, height: 800); host.layoutSubtreeIfNeeded(); XCTAssertGreaterThan(host.fittingSize.height, 800)
            return cpu() - start
        }
        let row = "|" + String(repeating: "ab|", count: 30), table = ([row, "|" + String(repeating: "--|", count: 30)] + Array(repeating: row, count: 1000)).joined(separator: "\n")
        func plainly(_ text: String) -> Double { draw(Text(text).fixedSize(horizontal: false, vertical: true).font(.message).textSelection(.enabled)) }
        _ = plainly(table) // The first one also loads the fonts.
        for (name, text) in [("table", table), ("list", String(repeating: "- a\n", count: 5000)), ("headings", String(repeating: "# a\n", count: 5000)), ("small tables", String(repeating: "|a|b|\n|-|-|\n|c|d|\n\n", count: 1000))] {
            let plain = plainly(text), took = draw(MessageText(text: text, names: ["Robin"]))
            print("drawing a huge \(name): \(took) seconds, and \(plain) plainly"); XCTAssertLessThan(took, 3 * plain, name)
        }
    }

    private struct Growing: View {
        @State private var text = ""
        @State private var height: CGFloat = 34
        var body: some View {
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                ComposerText(text: $text, height: $height, label: "Message", theme: .light, writing: Writing(), mention: .constant(nil),
                             completion: .constant(nil), focusToken: nil, onSend: {}, onMenuKey: { _ in false }, onCancel: {}).frame(height: height)
            }
        }
    }
    /// The box grows with what's in it, so until it's full the first line stays where it is.
    func testEveryLineShowsWhileThereIsRoom() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = NSHostingView(rootView: Growing()); window.layoutIfNeeded()
        func find(_ v: NSView) -> RichTextView? { v as? RichTextView ?? v.subviews.lazy.compactMap(find).first }
        let box = try XCTUnwrap(find(window.contentView!)), clip = try XCTUnwrap(box.superview as? NSClipView)
        func turn() { for _ in 0..<3 { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)); window.layoutIfNeeded() } }
        for n in 1...20 {
            if n > 1 { box.newLine() }
            box.insertText("line \(n)", replacementRange: NSRange(location: NSNotFound, length: 0)); turn()
            if clip.frame.height < 219 { XCTAssertEqual(clip.bounds.minY, 0, accuracy: 0.5, "\(n) lines"); XCTAssertEqual(box.frame.height, clip.frame.height, accuracy: 0.5, "\(n) lines") }
        }
        XCTAssertGreaterThan(clip.bounds.minY, 0, "a full box follows the insertion point")
        for _ in 1...15 { box.setSelectedRange(NSRange(location: (box.string as NSString).range(of: "\n", options: .backwards).location, length: (box.string as NSString).length - (box.string as NSString).range(of: "\n", options: .backwards).location)); box.insertText("", replacementRange: box.selectedRange()); turn() }
        XCTAssertEqual(clip.bounds.minY, 0, accuracy: 0.5, "and comes back when there's room again")
        box.show("this:\n```\none\ntwo\nthree\n```"); box.setSelectedRange(NSRange(location: (box.string as NSString).length, length: 0)); turn()
        box.newLine(); turn(); box.insertText("four", replacementRange: box.selectedRange()); turn()
        XCTAssertTrue(box.leaveCode(down: true)); turn(); box.insertText("ok?", replacementRange: box.selectedRange()); turn()
        XCTAssertEqual(clip.bounds.minY, 0, accuracy: 0.5, "with code too"); XCTAssertEqual(box.frame.height, clip.frame.height, accuracy: 0.5)
    }

    /// Files waiting, agents paused and long drafts in the smallest window, alone, beside Chat Info and beside a thread with as much in its own box.
    func testTheSmallestWindowHoldsEverything() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("hilltop-room-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: folder) }
        let notes = folder.appendingPathComponent("drift notes.txt"); try Data("Raise the grip".utf8).write(to: notes)
        let store = ChatStore(source: Sample.source(), file: folder.appendingPathComponent("app/window.json"))
        await store.load()
        for place in ["kart", "kart/k1"] { store.keep.drafts[place] = (1...14).map { "\($0). Lap \($0) slides **wide**" }.joined(separator: "\n") }
        let smallest = NSSize(width: 760, height: 520), host = NSHostingView(rootView: MainWindow(store: store).environment(\.offscreen, true).frame(width: smallest.width, height: smallest.height))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: smallest), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host
        func boxes(_ v: NSView) -> [RichTextView] { (v as? RichTextView).map { [$0] } ?? v.subviews.flatMap(boxes) }
        func settle() async throws { for _ in 0..<6 { window.layoutIfNeeded(); try await Task.sleep(for: .milliseconds(60)) } }
        /// How tall the words are in each box, left to right.
        func room(_ what: String, _ count: Int) async throws -> [CGFloat] {
            for _ in 0..<400 where boxes(host).count != count { window.layoutIfNeeded(); try await Task.sleep(for: .milliseconds(5)) }
            try await settle()
            let least = NSHostingController(rootView: MainWindow(store: store)).sizeThatFits(in: smallest)
            XCTAssertLessThanOrEqual(least.width, 760, what); XCTAssertLessThanOrEqual(least.height, 520, what)
            let all = boxes(host).sorted { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }
            XCTAssertEqual(all.count, count, what)
            for box in all {
                let scroll = try XCTUnwrap(box.enclosingScrollView), place = scroll.convert(scroll.bounds, to: nil)
                XCTAssertGreaterThanOrEqual(place.minX, 264, what); XCTAssertLessThanOrEqual(place.maxX, 760, what)
                if window.firstResponder === box { XCTAssertTrue(box.visibleRect.intersects(try XCTUnwrap(box.layoutManager).lastLine(in: box)), "\(what): the insertion point shows") }
            }
            return all.compactMap { $0.enclosingScrollView?.frame.height }
        }
        func everywhere(_ what: String) async throws -> [CGFloat] {
            store.closePanel(); let alone = try await room(what, 1)
            store.showsInfo = true; let info = try await room(what + ", beside Chat Info", 1)
            store.reply(to: "k1"); let thread = try await room(what + ", beside a thread", 2)
            return alone + info + thread
        }
        let box = try await { () async throws -> RichTextView in try await settle(); return try XCTUnwrap(boxes(host).first) }()
        window.makeFirstResponder(box); box.scrollRangeToVisible(box.selectedRange())
        for tall in try await everywhere("long drafts") { XCTAssertGreaterThan(tall, 120) }
        store.setPaused("kart", true); store.attach([.file(notes)]); store.attach([.file(notes)], in: "k1"); await store.attached(); await store.load()
        for tall in try await everywhere("everything") { XCTAssertGreaterThan(tall, 55, "three lines"); XCTAssertLessThan(tall, 130, "the conversation keeps about half") }
    }

    /// The chat's message box and a thread's, side by side. The Format menu and the shortcuts follow the keyboard.
    func testFormattingGoesWhereTheKeyboardIs() async throws {
        let store = ChatStore(source: Sample.source()); await store.load()
        store.reply(to: "k1")
        let host = NSHostingView(rootView: MainWindow(store: store)), places = ["kart", "kart/k1"]
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 520), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host
        func all(_ v: NSView) -> [RichTextView] { (v as? RichTextView).map { [$0] } ?? v.subviews.flatMap(all) }
        func until(_ what: String, _ done: () -> Bool) async throws { for _ in 0..<400 where !done() { window.layoutIfNeeded(); try await Task.sleep(for: .milliseconds(5)) }; XCTAssertTrue(done(), what) }
        try await until("both are there") { all(host).count == 2 && store.formatting != nil }
        let boxes = all(host).sorted { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }
        // Each asks for the keyboard as it opens. That settles before anyone types.
        for _ in 0..<20 { window.layoutIfNeeded(); try await Task.sleep(for: .milliseconds(10)) }
        var seen: [Writing] = []
        for (i, box) in boxes.enumerated() {
            window.makeFirstResponder(nil); try await until("the menu is off with no box to write in") { store.formatting == nil }
            window.makeFirstResponder(box); try await until("box \(i) has the menu") { store.formatting != nil }
            let writing = try XCTUnwrap(store.formatting); XCTAssertFalse(seen.contains { $0 === writing }, "a menu of its own"); seen.append(writing)
            writing.apply(.bold); box.insertText("wide", replacementRange: NSRange(location: NSNotFound, length: 0))
            try await until("box \(i) shows bold") { writing.on.contains(.bold) && store.keep.drafts[places[i]] == "**wide**" }
        }
        XCTAssertEqual(store.keep.drafts[places[0]], "**wide**", "and the other box is left alone")
        // A button in the first box brings the keyboard back to it.
        seen[0].apply(.italic); try await until("the first box again") { window.firstResponder === boxes[0] && store.formatting === seen[0] }
    }
}

private extension NSLayoutManager {
    /// Where the last line is.
    func lastLine(in view: NSTextView) -> NSRect {
        let last = lineFragmentRect(forGlyphAt: max(numberOfGlyphs - 1, 0), effectiveRange: nil)
        return last.offsetBy(dx: view.textContainerOrigin.x, dy: view.textContainerOrigin.y).insetBy(dx: 0, dy: 4)
    }
}
