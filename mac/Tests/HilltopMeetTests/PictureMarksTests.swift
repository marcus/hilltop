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

    func testNumbersGetAList() {
        XCTAssertEqual(NumberedList.follow("", from: [], to: Array(ids[..<3])), "1. \n2. \n3. ")
        XCTAssertEqual(NumberedList.follow("Look at **these**", from: [], to: Array(ids[..<2])), "Look at **these**\n1. \n2. ")
        XCTAssertEqual(NumberedList.follow("Look:\n", from: [], to: [ids[0]]), "Look:\n1. ")
        XCTAssertEqual(NumberedList.follow("1. drift\n2. camber", from: Array(ids[..<2]), to: Array(ids[..<3])), "1. drift\n2. camber\n3. ")
        XCTAssertEqual(NumberedList.follow("1. drift\n2. camber\n\nWhat do you think?", from: Array(ids[..<2]), to: Array(ids[..<3])), "1. drift\n2. camber\n3. \n\nWhat do you think?")
    }
    func testAListWrittenFirstIsUsed() {
        XCTAssertEqual(NumberedList.follow("1. drift\n2. camber", from: [], to: Array(ids[..<2])), "1. drift\n2. camber")
        XCTAssertEqual(NumberedList.follow("1. drift\n2. camber", from: [], to: Array(ids[..<3])), "1. drift\n2. camber\n3. ")
        // A longer one is about something else.
        XCTAssertEqual(NumberedList.follow("1. a\n2. b\n3. c", from: [], to: [ids[0]]), "1. a\n2. b\n3. c\n\n1. ")
    }
    func testTakingANumberAwayKeepsItsWords() {
        XCTAssertEqual(NumberedList.follow("1. drift\n2. \n3. camber", from: Array(ids[..<3]), to: [ids[0], ids[2]]), "1. drift\n2. camber")
        XCTAssertEqual(NumberedList.follow("1. drift\n2. the *kerb*\n3. camber", from: Array(ids[..<3]), to: [ids[0], ids[2]]), "1. drift\n2. camber\n\nthe *kerb*")
        XCTAssertEqual(NumberedList.follow("Look:\n1. drift\n2. ", from: Array(ids[..<2]), to: []), "Look:\ndrift")
        XCTAssertEqual(NumberedList.follow("1. \n2. ", from: Array(ids[..<2]), to: []), "")
        XCTAssertEqual(NumberedList.follow("1. drift\n  - more grip\n2. ", from: Array(ids[..<2]), to: [ids[1]]), "1. \n\ndrift\n  - more grip")
        // Someone took the list out by hand, and nothing about the numbers changed.
        XCTAssertEqual(NumberedList.follow("Never mind", from: ids, to: ids), "Never mind")
    }
    func testAListNobodyWroteInIsNotSent() {
        XCTAssertEqual(NumberedList.sent("Look:\n1. \n2. ", numbers: 2), "Look:")
        XCTAssertEqual(NumberedList.sent("1. \n2. ", numbers: 2), "")
        XCTAssertEqual(NumberedList.sent("1. drift\n2. ", numbers: 2), "1. drift\n2. ")
        XCTAssertEqual(NumberedList.sent("1. ", numbers: 0), "1. ")
    }
    func testWritingGoesOnAtTheFirstEmptyNumber() {
        var written = Written()
        written.show("Look:\n1. drift\n2. \n3. ")
        written.took((written.text.string as NSString).replacingCharacters(in: written.selection, with: "camber"), selection: NSRange(location: written.selection.location + 6, length: 0))
        XCTAssertEqual(written.markdown(), "Look:\n1. drift\n2. camber\n3. ")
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

    func testMarksSurviveAQuit() async throws {
        let store = await ready()
        store.attach([.file(try picture("photo.jpg", .jpeg))]); await store.attached()
        let editor = try await open(0, in: store)
        number(editor, 60, 60); number(editor, 300, 200)
        // Quit in the middle of it.
        store.stop()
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
        store.keep.drafts["kart"] = "1. drift\n2. camber\n3. "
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
