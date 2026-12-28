import SwiftUI
import XCTest
@testable import HilltopMeet

@MainActor final class ComposerTests: XCTestCase {
    /// Sending empties the box. Undo must not reach for words that are no longer there.
    func testUndoAfterSending() throws {
        var text = ""
        func view() -> ComposerText {
            ComposerText(text: Binding { text } set: { text = $0 }, now: { text }, height: .constant(34), label: "Message", theme: .light, writing: Writing(), mention: .constant(nil),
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

    /// While the conversation scrolls, SwiftUI draws the box after a letter was typed and before the store has it.
    /// The letter stays, and the store is told again, so that Send and the rest are drawn with it.
    func testALetterTypedWhileSomethingScrollsStays() throws {
        var text = "", told = 0, host: NSHostingView<ComposerText>!
        func view() -> ComposerText {
            ComposerText(text: Binding { text } set: { new in
                told += 1; host.rootView = view(); host.layoutSubtreeIfNeeded()
                text = new
            }, now: { text }, height: .constant(34), label: "Message \(told)", theme: .light, writing: Writing(), mention: .constant(nil),
                         completion: .constant(nil), focusToken: nil, onSend: {}, onMenuKey: { _ in false }, onCancel: {})
        }
        host = NSHostingView(rootView: view())
        host.frame = NSRect(x: 0, y: 0, width: 300, height: 100); host.layoutSubtreeIfNeeded()
        func find(_ v: NSView) -> NSTextView? { v as? NSTextView ?? v.subviews.lazy.compactMap(find).first }
        let box = try XCTUnwrap(find(host))
        box.insertText("Q", replacementRange: NSRange(location: 0, length: 0))
        XCTAssertEqual(box.string, "Q"); XCTAssertEqual(text, "Q"); XCTAssertEqual(told, 1)
        for _ in 0..<5 { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
        XCTAssertEqual(box.string, "Q"); XCTAssertEqual(text, "Q"); XCTAssertEqual(told, 2, "told again, once")
    }

    /// A picture goes with a bullet that has nothing in it. No words change, so the box is told.
    func testAnEmptyBulletGoesWithAPicture() throws {
        let writing = Writing()
        let host = NSHostingView(rootView: ComposerText(text: .constant(""), now: { "" }, height: .constant(34), label: "Message", theme: .light, writing: writing, mention: .constant(nil),
                                                        completion: .constant(nil), focusToken: nil, onSend: {}, onMenuKey: { _ in false }, onCancel: {}))
        host.frame = NSRect(x: 0, y: 0, width: 300, height: 100); host.layoutSubtreeIfNeeded()
        func turn() { for _ in 0..<5 { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) } }
        writing.apply(.bullets); turn(); XCTAssertTrue(writing.inBlock)
        writing.clear(); turn(); XCTAssertFalse(writing.inBlock); XCTAssertEqual(writing.on, [])
    }

    /// An input method has the keyboard until it's done, so ⌘Return doesn't send half of what's there.
    func testCommandReturnWaitsForAnInputMethod() throws {
        var sent = 0
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ComposerText(text: .constant(""), now: { "" }, height: .constant(34), label: "Message", theme: .light, writing: Writing(), mention: .constant(nil),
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
        func plainly(_ text: String) -> Double { draw(Text(text).fixedSize(horizontal: false, vertical: true).font(MacType().message).textSelection(.enabled)) }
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
                ComposerText(text: $text, now: { text }, height: $height, label: "Message", theme: .light, writing: Writing(), mention: .constant(nil),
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

    @Observable final class Room { var size = CGSize(width: 300, height: 220) }
    private struct Squeezed: View {
        var room: Room
        @State private var text = (1...9).map { "Lap \($0) slides wide on the last corner" }.joined(separator: "\n")
        @State private var height: CGFloat = 220
        var body: some View {
            ComposerText(text: $text, now: { text }, height: $height, label: "Message", theme: .light, writing: Writing(), mention: .constant(nil),
                         completion: .constant(nil), focusToken: nil, onSend: {}, onMenuKey: { _ in false }, onCancel: {}).frame(width: room.size.width, height: room.size.height)
        }
    }
    /// Files and panels take some of the box's room. The words are at the insertion point in that same layout, not a moment later.
    func testALongDraftStaysAtTheInsertionPointWhenItsRoomShrinks() throws {
        let room = Room(), window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = NSHostingView(rootView: Squeezed(room: room)); window.layoutIfNeeded()
        func find(_ v: NSView) -> RichTextView? { v as? RichTextView ?? v.subviews.lazy.compactMap(find).first }
        let box = try XCTUnwrap(find(window.contentView!)), manager = try XCTUnwrap(box.layoutManager)
        window.makeFirstResponder(box); box.setSelectedRange(NSRange(location: (box.string as NSString).length, length: 0)); RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        for size in [CGSize(width: 300, height: 78), CGSize(width: 300, height: 220), CGSize(width: 150, height: 78), CGSize(width: 300, height: 108)] {
            room.size = size; window.layoutIfNeeded()
            XCTAssertEqual(box.enclosingScrollView?.frame.height, size.height)
            XCTAssertTrue(box.visibleRect.contains(manager.lastLine(in: box).insetBy(dx: 1, dy: 2)), "\(size): the last line is at \(manager.lastLine(in: box)), and \(box.visibleRect) shows")
        }
    }

    @Observable final class Width { var now: CGFloat = 224 }
    private struct Widening: View {
        let store: ChatStore, chat: Chat, width: Width
        var body: some View { Composer(store: store, chat: chat).frame(width: width.now).animation(.linear(duration: 0.4), value: width.now).frame(width: 480, height: 140, alignment: .bottomLeading) }
    }
    /// A closing panel gives the message box its room little by little. The buttons once took all of it at the start.
    func testTheButtonsStayClearOfSendWhileTheBoxWidens() async throws {
        let store = ChatStore(source: Sample.source()), width = Width(); await store.load()
        let host = NSHostingView(rootView: Widening(store: store, chat: Sample.kart, width: width).environment(\.offscreen, true)); host.appearance = NSAppearance(named: .aqua)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 140), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host; window.layoutIfNeeded()
        let box = try XCTUnwrap(boxes(in: window).first?.enclosingScrollView)
        /// How strongly anything stands out between these places, in the row of buttons.
        func shows(from x: CGFloat, to end: CGFloat) throws -> CGFloat {
            let area = NSRect(x: x, y: box.convert(box.bounds, to: host).maxY + 2, width: end - x, height: 20)
            let picture = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: area)); host.cacheDisplay(in: area, to: picture)
            let tones = (0..<picture.pixelsWide).flatMap { x in (0..<picture.pixelsHigh).map { picture.colorAt(x: x, y: $0)?.brightnessComponent ?? 0 } }
            return try XCTUnwrap(tones.max()) - XCTUnwrap(tones.min())
        }
        var between = 0, bold: CGFloat?
        for turn in 0..<2000 where turn == 0 || box.frame.width < 400 {
            if turn == 1 { width.now = 480 }
            window.layoutIfNeeded(); try await Task.sleep(for: .milliseconds(5))
            // The row starts with Attach and Bold. Send is 28 wide with an 8 point inset and an 8 point gap.
            let words = box.convert(box.bounds, to: host), start = words.minX - 16, edge = words.maxX + 16, at = "when the box is \(box.frame.width) wide"
            let now = try shows(from: start + 40, to: start + 64); bold = bold ?? now
            XCTAssertGreaterThan(now, 0.3, "Bold is there \(at)"); XCTAssertEqual(now, try XCTUnwrap(bold), accuracy: 0.05, "Bold is as strong as before \(at)")
            XCTAssertLessThan(try shows(from: edge - 42, to: edge - 39), 0.05, "a button is before Send \(at)")
            if edge < 470 { XCTAssertLessThan(try shows(from: edge + 2, to: 478), 0.05, "a button is past the box \(at)") }
            if box.frame.width > 150, box.frame.width < 400 { between += 1 }
        }
        XCTAssertGreaterThan(between, 0, "seen on the way")
    }

    /// The main window at its smallest, not shown. Panels open without sliding, and it doesn't work out its own least and best size after every change.
    private func smallest(_ store: ChatStore) -> NSWindow {
        let size = NSSize(width: 760, height: 520)
        let host = NSHostingView(rootView: MainWindow(store: store).environment(\.offscreen, true).frame(width: size.width, height: size.height).transaction { $0.animation = nil; $0.disablesAnimations = true })
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        host.sizingOptions = []; window.isReleasedWhenClosed = false; window.contentView = host
        return window
    }
    /// The message boxes, left to right.
    private func boxes(in window: NSWindow) -> [RichTextView] {
        func all(_ v: NSView) -> [RichTextView] { (v as? RichTextView).map { [$0] } ?? v.subviews.flatMap(all) }
        return window.contentView.map(all)?.sorted { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX } ?? []
    }
    /// Waits until this is so and the boxes have stayed put for three turns, however long that takes to begin. Returns the boxes.
    @discardableResult private func wait(for what: String, in window: NSWindow, _ done: ([RichTextView]) -> Bool) async throws -> [RichTextView] {
        var last: [NSRect] = [], same = 0, all: [RichTextView] = []
        for _ in 0..<2000 where same < 3 {
            window.layoutIfNeeded(); try await Task.sleep(for: .milliseconds(5))
            all = boxes(in: window)
            let now = all.flatMap { [$0.convert($0.bounds, to: nil), $0.visibleRect] }
            same = done(all) && now == last ? same + 1 : 0; last = now
        }
        XCTAssertTrue(same == 3, what)
        return all
    }

    /// Files waiting, agents that don’t wait and long drafts in the smallest window, alone, beside Chat Info and beside a thread with as much in its own box.
    func testTheSmallestWindowHoldsEverything() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("hilltop-room-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: folder) }
        let notes = folder.appendingPathComponent("drift notes.txt"); try Data("Raise the grip".utf8).write(to: notes)
        let store = ChatStore(source: Sample.source(), file: folder.appendingPathComponent("app/window.json"))
        await store.load()
        for place in ["kart", "kart/k1"] { store.keep.drafts[place] = (1...14).map { "\($0). Lap \($0) slides **wide**" }.joined(separator: "\n") }
        let window = smallest(store), size = window.frame.size
        /// How tall the words are in each box, left to right.
        func room(_ what: String, _ count: Int, panel: Bool = true) async throws -> [CGFloat] {
            // A panel takes its room from the chat's box.
            let all = try await wait(for: what, in: window) { $0.count == count && ($0[0].convert($0[0].bounds, to: nil).maxX < 500) == panel }
            // Kept, it would lay itself out after every change too.
            let needs = NSHostingController(rootView: MainWindow(store: store)).sizeThatFits(in: size)
            XCTAssertLessThanOrEqual(needs.width, size.width, what); XCTAssertLessThanOrEqual(needs.height, size.height, what)
            for box in all {
                let scroll = try XCTUnwrap(box.enclosingScrollView), place = scroll.convert(scroll.bounds, to: nil)
                XCTAssertGreaterThanOrEqual(place.minX, 264, what); XCTAssertLessThanOrEqual(place.maxX, 760, what)
                if window.firstResponder === box { XCTAssertTrue(box.visibleRect.intersects(try XCTUnwrap(box.layoutManager).lastLine(in: box)), "\(what): the insertion point shows") }
            }
            return all.compactMap { $0.enclosingScrollView?.frame.height }
        }
        func everywhere(_ what: String) async throws -> [CGFloat] {
            store.closePanel(); let alone = try await room(what, 1, panel: false)
            store.showsInfo = true; let info = try await room(what + ", beside Chat Info", 1)
            store.reply(to: "k1"); let thread = try await room(what + ", beside a thread", 2)
            return alone + info + thread
        }
        let first = try await wait(for: "the chat's box", in: window) { $0.count == 1 }, box = try XCTUnwrap(first.first)
        window.makeFirstResponder(box); box.scrollRangeToVisible(box.selectedRange())
        for tall in try await everywhere("long drafts") { XCTAssertGreaterThan(tall, 120) }
        store.setPaused("kart", false); store.attach([.file(notes)]); store.attach([.file(notes)], in: "k1"); await store.attached(); await store.load()
        for tall in try await everywhere("everything") { XCTAssertGreaterThan(tall, 55, "three lines"); XCTAssertLessThan(tall, 130, "the conversation keeps about half") }
    }

    /// With the keyboard alone: ↑ edits your last message where it is, Return saves it, Esc leaves it, and the message box has the keyboard again.
    /// In a thread, one press of delete takes out the name that was put there.
    func testEditingAndTheNameWithTheKeyboard() async throws {
        let store = ChatStore(source: Sample.source()); await store.load()
        let window = smallest(store)
        func press(_ key: Selector) { (window.firstResponder as? NSTextView)?.doCommand(by: key) }
        func type(_ words: String) { (window.firstResponder as? NSTextView)?.insertText(words, replacementRange: NSRange(location: NSNotFound, length: 0)) }
        func inTheMessageBox(_ all: [RichTextView]) -> Bool { all.count == 1 && window.firstResponder === all[0] && all[0].accessibilityLabel() == "Message" }
        func inTheMessage(_ all: [RichTextView]) -> Bool { all.count == 2 && all.contains { $0 === window.firstResponder && $0.accessibilityLabel() == "Edit Message" } }
        try await wait(for: "the message box", in: window, inTheMessageBox)
        press(#selector(NSResponder.moveUp(_:))); try await wait(for: "the message has the keyboard", in: window, inTheMessage)
        type(" Tonight?"); press(#selector(NSResponder.insertNewline(_:)))
        try await wait(for: "saved", in: window, inTheMessageBox)
        XCTAssertEqual(store.messages["kart"]?.last?.text, "Second one it is. @Wren, can you update the tuning? Tonight?")
        press(#selector(NSResponder.moveUp(_:))); try await wait(for: "again", in: window, inTheMessage)
        type(" Never mind"); press(#selector(NSResponder.cancelOperation(_:)))
        try await wait(for: "left as it was", in: window, inTheMessageBox)
        XCTAssertEqual(store.messages["kart"]?.last?.text, "Second one it is. @Wren, can you update the tuning? Tonight?"); XCTAssertNil(store.keep.edits["kart"])
        // Words in the box keep the arrow for themselves.
        type("Hm"); press(#selector(NSResponder.moveUp(_:))); XCTAssertNil(store.keep.edits["kart"])

        store.reply(to: "k4")
        let boxes = try await wait(for: "the thread", in: window) { $0.count == 2 && window.firstResponder === $0[1] && $0[1].string == "@Finch " }
        press(#selector(NSResponder.deleteBackward(_:)))
        try await wait(for: "all of it went", in: window) { _ in boxes[1].string.isEmpty && store.keep.drafts["kart/k4"] == nil }
        type("Good idea"); XCTAssertEqual(store.keep.drafts["kart/k4"], "Good idea")
    }

    /// The chat's message box and a thread's, side by side. The Format menu and the shortcuts follow the keyboard.
    func testFormattingGoesWhereTheKeyboardIs() async throws {
        let store = ChatStore(source: Sample.source()); await store.load()
        store.reply(to: "k1")
        let window = smallest(store), places = ["kart", "kart/k1"]
        // Each asks for the keyboard as it opens. That settles before anyone types.
        let boxes = try await wait(for: "both are there", in: window) { $0.count == 2 && store.formatting != nil }
        func until(_ what: String, _ done: () -> Bool) async throws { try await wait(for: what, in: window) { _ in done() } }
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
