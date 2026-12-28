import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import HilltopMeet

@MainActor final class PictureMarksTests: XCTestCase {
    private var folder: URL!
    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("hilltop-markup-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    // MARK: The list

    private let ids = (0..<4).map { _ in UUID() }

    private func follow(_ draft: String, at: Int? = 0, _ old: ArraySlice<UUID>, _ new: ArraySlice<UUID>) -> String { NumberedList.follow(draft, at: at, from: Array(old), to: Array(new)).draft }

    func testNumbersGetAList() {
        XCTAssertEqual(follow("", at: nil, [], ids[..<3]), "1. \n2. \n3. ")
        XCTAssertEqual(follow("Look at **these**", at: nil, [], ids[..<2]), "Look at **these**\n1. \n2. ")
        XCTAssertEqual(follow("Look:\n", at: nil, [], ids[..<1]), "Look:\n1. ")
        XCTAssertEqual(follow("1. drift\n2. camber", ids[..<2], ids[..<3]), "1. drift\n2. camber\n3. ")
        XCTAssertEqual(follow("1. drift\n2. camber\n\nWhat do you think?", ids[..<2], ids[..<3]), "1. drift\n2. camber\n3. \n\nWhat do you think?")
    }
    func testTakingANumberAwayKeepsItsWords() {
        XCTAssertEqual(follow("1. drift\n2. \n3. camber", ids[..<3], [ids[0], ids[2]]), "1. drift\n2. camber")
        XCTAssertEqual(follow("1. drift\n2. the *kerb*\n3. camber", ids[..<3], [ids[0], ids[2]]), "1. drift\n2. camber\n\nthe *kerb*")
        XCTAssertEqual(follow("Look:\n1. drift\n2. ", at: 1, ids[..<2], []), "Look:\ndrift")
        XCTAssertEqual(follow("1. \n2. ", ids[..<2], []), "")
        XCTAssertEqual(follow("1. drift\n  - more grip\n2. ", ids[..<2], ids[1..<2]), "1. \n\ndrift\n  - more grip")
    }
    /// A list someone wrote for another reason stays as they wrote it.
    func testSomeonesOwnListIsLeftAlone() {
        let own = "1. milk\n2. eggs"
        // Below ours, as long as ours.
        XCTAssertEqual(follow("1. drift\n2. camber\n\n" + own, ids[..<2], ids[..<1]), "1. drift\n\ncamber\n\n" + own)
        // Written before the numbers. With as many it may be about them, and either way it isn't ours to change.
        XCTAssertEqual(follow(own, at: nil, [], ids[..<2]), own)
        XCTAssertEqual(follow(own, at: nil, ids[..<2], ids[..<1]), own)
        XCTAssertEqual(follow(own, at: nil, [], ids[..<3]), own + "\n\n1. \n2. \n3. ")
        // Ours with an item taken out by hand no longer says which number is which.
        XCTAssertEqual(follow("1. drift\n2. camber", ids[..<3], ids[1..<3]), "1. drift\n2. camber")
    }
    func testOurListIsKnownWhileSomeoneWrites() {
        var kept = Keepsake()
        func write(_ words: String) -> Int? { kept.drafts["kart"] = words; return kept.lists["kart"] }
        kept.drafts["kart"] = "1. \n2. "; kept.lists["kart"] = 0
        XCTAssertEqual(write("1. d\n2. "), 0)
        XCTAssertEqual(write("1. d\n2. c"), 0)
        XCTAssertEqual(write("Look:\n1. d\n2. c"), 1)
        XCTAssertEqual(write("Look:\n1. d\n2. c\n\n1. milk\n2. eggs"), 1)
        // Taken out by hand. The one that is left is theirs.
        XCTAssertNil(write("Look:\n1. milk\n2. eggs"))
        XCTAssertEqual(follow(kept.drafts["kart"]!, at: kept.lists["kart"], ids[..<2], ids[..<1]), "Look:\n1. milk\n2. eggs")
    }
    func testAListNobodyWroteInIsNotSent() {
        XCTAssertEqual(NumberedList.sent("Look:\n1. \n2. ", at: 1), "Look:")
        XCTAssertEqual(NumberedList.sent("1. \n2. ", at: 0), "")
        XCTAssertEqual(NumberedList.sent("1. drift\n2. ", at: 0), "1. drift\n2. ")
        XCTAssertEqual(NumberedList.sent("1. ", at: nil), "1. ")
    }
    func testWritingGoesOnAtTheFirstEmptyNumberOfANewList() {
        let draft = "Look:\n1. drift\n2. \n3. "
        var written = Written()
        written.show(draft, at: NumberedList.blank(in: draft, at: 1))
        written.took((written.text.string as NSString).replacingCharacters(in: written.selection, with: "camber"), selection: NSRange(location: written.selection.location + 6, length: 0))
        XCTAssertEqual(written.markdown(), "Look:\n1. drift\n2. camber\n3. ")
        // Any other time it is the end.
        written.show(draft)
        XCTAssertEqual(written.selection.location, written.text.length)
    }

    // MARK: The picture

    private func picture(_ name: String, _ type: UTType = .png) throws -> URL {
        let c = CGContext(data: nil, width: 400, height: 300, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 400, height: 300))
        let url = folder.appendingPathComponent(name), out = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(out, c.makeImage()!, nil); XCTAssertTrue(CGImageDestinationFinalize(out))
        return url
    }
    /// The green in one pixel, from the top left.
    private func green(_ url: URL, _ x: Int, _ y: Int) throws -> Int {
        let image = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        var pixel = [UInt8](repeating: 0, count: 4)
        let c = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.draw(image, in: CGRect(x: -x, y: y - image.height + 1, width: image.width, height: image.height))
        return Int(pixel[1])
    }
    private func ready() async -> ChatStore {
        let store = ChatStore(source: Sample.source(), file: folder.appendingPathComponent("app/window.json"))
        await store.load()
        return store
    }
    private func open(_ i: Int, in store: ChatStore) async throws -> MarkupEditor {
        store.markUp(store.waiting(in: "kart")[i], in: "kart")
        for _ in 0..<400 where store.marking?.editor == nil { try await Task.sleep(for: .milliseconds(5)) }
        return try XCTUnwrap(store.marking?.editor)
    }
    private func drag(_ editor: MarkupEditor, _ tool: MarkTool, _ a: CGPoint, _ b: CGPoint) {
        if editor.tool != tool { editor.pick(tool) }
        editor.press(.init(at: a), reach: 4); editor.drag([.init(at: b)]); editor.lift()
    }
    private func number(_ editor: MarkupEditor, _ x: CGFloat, _ y: CGFloat) {
        if editor.tool != .number { editor.pick(.number) }
        editor.press(.init(at: CGPoint(x: x, y: y)), reach: 4); editor.lift()
    }

    /// What was hidden is in nothing that can be sent, however soon after it someone presses Send.
    func testWhatGoesShowsTheMarks() async throws {
        let store = await ready()
        store.attach([.file(try picture("corner.png"))]); await store.attached()
        let editor = try await open(0, in: store)
        drag(editor, .hide, CGPoint(x: 100, y: 100), CGPoint(x: 200, y: 200))
        store.marked(store.marking!)
        XCTAssertEqual(store.waiting(in: "kart")[0].marks?.drawn, false)
        store.closeMarkUp()
        let done = await store.finishMarks(in: "kart"), file = store.waiting(in: "kart")[0]
        XCTAssertTrue(done)
        XCTAssertLessThan(try green(store.place(file), 150, 150), 60)
        XCTAssertGreaterThan(try green(store.place(file), 20, 20), 200)

        // Marked again: the hidden part can be taken off, because the picture itself was kept.
        let again = try await open(0, in: store)
        XCTAssertEqual(again.markup.marks.count, 1)
        again.choose(again.markup.marks[0].id); again.deleteChosen()
        store.closeMarkUp()
        XCTAssertNil(store.waiting(in: "kart")[0].marks)
        XCTAssertGreaterThan(try green(store.place(store.waiting(in: "kart")[0]), 150, 150), 200)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.place(file).deletingLastPathComponent().path), ["corner.png"])
    }

    /// If the marks can't be drawn, the picture stays, because it would go with everything showing.
    func testAPictureWithoutItsMarksIsNotSent() async throws {
        let store = await ready()
        store.attach([.file(try picture("corner.png"))]); await store.attached()
        drag(try await open(0, in: store), .hide, CGPoint(x: 100, y: 100), CGPoint(x: 200, y: 200))
        store.marked(store.marking!)
        try FileManager.default.removeItem(at: store.place(store.waiting(in: "kart")[0]).deletingLastPathComponent().appendingPathComponent("original"))
        store.closeMarkUp()
        let before = store.messages["kart"]?.count
        await store.send()
        XCTAssertEqual(store.messages["kart"]?.count, before)
        XCTAssertEqual(store.waiting(in: "kart").count, 1)
        XCTAssertNotNil(store.problem)
    }

    /// A disk with no room. Nothing can be written where the marks go.
    private func block(_ file: WaitingFile, in store: ChatStore) throws -> URL {
        let marks = store.place(file).deletingLastPathComponent().appendingPathComponent("marks.json")
        try? FileManager.default.removeItem(at: marks)
        try FileManager.default.createDirectory(at: marks.appendingPathComponent("full"), withIntermediateDirectories: true)
        return marks
    }
    func testMarksThatCannotBeKeptHoldThePicture() async throws {
        let store = await ready()
        store.attach([.file(try picture("corner.png"))]); await store.attached()
        let full = try block(store.waiting(in: "kart")[0], in: store), before = store.messages["kart"]?.count
        drag(try await open(0, in: store), .hide, CGPoint(x: 100, y: 100), CGPoint(x: 200, y: 200))
        // Done stays where the marks are, and says why.
        XCTAssertFalse(store.settleMarkUp())
        XCTAssertNotNil(store.marking?.unkept)
        // Going to another chat closes it. It is said where the picture is.
        store.show("Mika")
        XCTAssertNil(store.marking); XCTAssertNil(store.problem)
        store.show("kart")
        XCTAssertNotNil(store.problem)
        await store.send()
        XCTAssertEqual(store.messages["kart"]?.count, before)
        XCTAssertEqual(store.waiting(in: "kart").count, 1)
        // They are still on it, and kept as soon as there is room.
        let again = try await open(0, in: store)
        XCTAssertEqual(again.markup.marks.count, 1)
        try FileManager.default.removeItem(at: full)
        XCTAssertTrue(store.settleMarkUp()); XCTAssertNil(store.marking?.unkept)
        store.closeMarkUp()
        let done = await store.finishMarks(in: "kart")
        XCTAssertTrue(done)
        XCTAssertLessThan(try green(store.place(store.waiting(in: "kart")[0]), 150, 150), 60)
    }
    /// The copy that goes was drawn before the last thing was hidden.
    func testAnOlderCopyDoesNotGoInstead() async throws {
        let store = await ready()
        store.attach([.file(try picture("corner.png"))]); await store.attached()
        let editor = try await open(0, in: store), before = store.messages["kart"]?.count
        drag(editor, .hide, CGPoint(x: 10, y: 10), CGPoint(x: 60, y: 60))
        XCTAssertTrue(store.settleMarkUp())
        let first = await store.finishMarks(in: "kart")
        XCTAssertTrue(first)
        _ = try block(store.waiting(in: "kart")[0], in: store)
        drag(editor, .hide, CGPoint(x: 100, y: 100), CGPoint(x: 200, y: 200))
        store.closeMarkUp()
        XCTAssertNotNil(store.problem)
        await store.send()
        XCTAssertEqual(store.messages["kart"]?.count, before)
        XCTAssertEqual(store.waiting(in: "kart").count, 1)
    }
    /// Send was pressed first, and waits for another photo.
    func testAPictureBeingMarkedIsNotSent() async throws {
        let store = await ready()
        store.attach([.file(try picture("corner.png"))]); await store.attached()
        let slow = try picture("slow.png"), before = store.messages["kart"]?.count
        store.attach([.later {
            try await Task.sleep(for: .milliseconds(400))
            let own = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: slow, to: own.appendingPathComponent("slow.png"))
            return own.appendingPathComponent("slow.png")
        }])
        let sending = Task { await store.send() }
        let editor = try await open(0, in: store)
        drag(editor, .hide, CGPoint(x: 100, y: 100), CGPoint(x: 200, y: 200)); store.marked(store.marking!)
        await sending.value
        XCTAssertEqual(store.messages["kart"]?.count, before)
        XCTAssertEqual(store.waiting(in: "kart").count, 2)
        XCTAssertEqual(store.marking?.editor?.markup.marks.count, 1)
    }
    /// The first mark is written down with the picture at once, so a crash can't leave it looking plain.
    func testACrashAfterTheFirstMark() async throws {
        let store = await ready()
        store.attach([.file(try picture("corner.png"))]); await store.attached()
        XCTAssertTrue(store.saveNow())
        drag(try await open(0, in: store), .hide, CGPoint(x: 100, y: 100), CGPoint(x: 200, y: 200))
        store.marked(store.marking!)
        let window = folder.appendingPathComponent("app/window.json")
        XCTAssertNotNil(Keepsake.load(window).files["kart"]?[0].marks)

        // If that can't be written, the mark isn't kept either.
        store.closeMarkUp(); store.removeMarks(from: store.waiting(in: "kart")[0], in: "kart")
        try FileManager.default.removeItem(at: window)
        try FileManager.default.createDirectory(at: window.appendingPathComponent("full"), withIntermediateDirectories: true)
        drag(try await open(0, in: store), .hide, CGPoint(x: 100, y: 100), CGPoint(x: 200, y: 200))
        XCTAssertFalse(store.settleMarkUp())
        XCTAssertNil(store.waiting(in: "kart")[0].marks); XCTAssertNotNil(store.waiting(in: "kart")[0].unkept)
    }

    func testMarksSurviveAQuit() async throws {
        let store = await ready()
        store.attach([.file(try picture("photo.jpg", .jpeg))]); await store.attached()
        let editor = try await open(0, in: store)
        number(editor, 60, 60); number(editor, 300, 200)
        // Quit in the middle of it. A real quit ends the drawing too, but here it would go on in the folder the next one draws in.
        store.stop()
        for file in store.waiting(in: "kart") { await store.files.drawing[file.id]?.value }
        let again = await ready()
        XCTAssertEqual(again.keep.drafts["kart"], "1. \n2. ")
        let after = try await open(0, in: again)
        XCTAssertEqual(after.markup, editor.markup)
        let done = await again.finishMarks(in: "kart")
        XCTAssertTrue(done)
    }

    /// A drawing that can't be read is never opened as an empty one, written over or sent.
    func testMarksItCannotReadAreLeftAlone() async throws {
        let store = await ready()
        store.attach([.file(try picture("corner.png"))]); await store.attached()
        drag(try await open(0, in: store), .hide, CGPoint(x: 100, y: 100), CGPoint(x: 200, y: 200))
        store.closeMarkUp()
        let marks = store.place(store.waiting(in: "kart")[0]).deletingLastPathComponent().appendingPathComponent("marks.json")
        let newer = Data(try String(contentsOf: marks, encoding: .utf8).replacingOccurrences(of: "\"hide\"", with: "\"blur\"").utf8)
        try newer.write(to: marks)
        store.stop()
        let again = await ready()
        again.markUp(again.waiting(in: "kart")[0], in: "kart")
        for _ in 0..<400 where again.marking?.problem == nil { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertNotNil(again.marking?.problem); XCTAssertNil(again.marking?.editor)
        again.closeMarkUp()
        await again.send()
        XCTAssertEqual(again.waiting(in: "kart").count, 1)
        XCTAssertEqual(try Data(contentsOf: marks), newer)
        // The way out: without marks it is the picture as it came.
        again.removeMarks(from: again.waiting(in: "kart")[0], in: "kart")
        let done = await again.finishMarks(in: "kart")
        XCTAssertTrue(done)
    }

    func testWordsAreKeptWhileTheyAreWritten() async throws {
        let store = await ready()
        store.attach([.file(try picture("corner.png"))]); await store.attached()
        let editor = try await open(0, in: store)
        editor.pick(.text); editor.press(.init(at: CGPoint(x: 80, y: 80)), reach: 4); editor.lift(); editor.type("too wi")
        store.marked(store.marking!)
        XCTAssertTrue(editor.isTyping)
        let marks = store.place(store.waiting(in: "kart")[0]).deletingLastPathComponent().appendingPathComponent("marks.json")
        XCTAssertEqual(try JSONDecoder().decode(Markup.self, from: Data(contentsOf: marks)).marks.map(\.text), ["too wi"])
    }

    /// Numbers carry on from one picture to the next, and close up when one goes.
    func testNumbersMeanOneThing() async throws {
        let store = await ready()
        store.attach([.file(try picture("a.png")), .file(try picture("b.png"))]); await store.attached()
        number(try await open(0, in: store), 60, 60); store.closeMarkUp()
        let second = try await open(1, in: store)
        XCTAssertEqual(second.firstNumber, 2)
        number(second, 60, 60); number(second, 200, 200); store.closeMarkUp()
        XCTAssertEqual(store.keep.drafts["kart"], "1. \n2. \n3. ")
        XCTAssertEqual(store.goOn(in: "kart"), 0); XCTAssertNil(store.goOn(in: "kart"))
        store.keep.drafts["kart"] = "1. drift\n2. \n3. "; store.keep.drafts["kart"] = "1. drift\n2. camber\n3. "
        store.detach(store.waiting(in: "kart")[0], from: "kart")
        XCTAssertEqual(store.keep.drafts["kart"], "1. camber\n2. \n\ndrift")
        let done = await store.finishMarks(in: "kart")
        XCTAssertTrue(done)
        XCTAssertEqual(store.waiting(in: "kart")[0].marks?.first, 1)
    }

    func testTheOneSomebodySentStays() async throws {
        let sent = Sample.Drawing(name: "wider.png", url: try picture("wider.png"), width: 400, height: 300)
        let store = ChatStore(source: Sample.sharing(corner: sent, three: [sent, sent, sent]), file: folder.appendingPathComponent("app/window.json"))
        await store.load()
        for _ in 0..<400 where store.gallery(in: nil).isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        let (message, file) = store.gallery(in: nil)[0], place = ChatStore.place("kart", message.threadID)
        func opened() async throws -> MarkupEditor {
            store.markUp(file, of: message)
            for _ in 0..<400 where store.marking?.editor == nil { try await Task.sleep(for: .milliseconds(5)) }
            return try XCTUnwrap(store.marking?.editor)
        }
        // Looking and leaving adds nothing.
        _ = try await opened(); store.closeMarkUp()
        XCTAssertTrue(store.waiting(in: place).isEmpty)
        number(try await opened(), 60, 60); store.closeMarkUp()
        XCTAssertEqual(store.waiting(in: place).map(\.name), ["wider.png"])
        XCTAssertEqual(store.keep.drafts[place], "1. ")
        XCTAssertGreaterThan(try green(sent.url, 60, 60), 200)
    }
}
