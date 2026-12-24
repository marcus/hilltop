import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import HilltopMeet

@MainActor final class MarkupTests: XCTestCase {
    private var folder: URL!
    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("hilltop-markup-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    private struct Pixels {
        let bytes: [UInt8], width: Int, height: Int
        init(_ image: CGImage) {
            width = image.width; height = image.height
            var made = [UInt8](repeating: 0, count: image.width * image.height * 4)
            made.withUnsafeMutableBytes {
                let c = CGContext(data: $0.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                c.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            }
            bytes = made
        }
        /// From the top left.
        subscript(x: Int, y: Int) -> [Int] { (0..<3).map { Int(bytes[(y * width + x) * 4 + $0]) } }
    }
    private func read(_ url: URL) throws -> CGImage { try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }) }

    /// Green, with a red patch that must never be seen.
    private func secret(_ w: Int = 400, _ h: Int = 300, patch: CGRect = CGRect(x: 100, y: 80, width: 120, height: 60)) -> CGImage {
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(srgbRed: 0, green: 0.6, blue: 0, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        c.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)); c.fill(CGRect(x: patch.minX, y: CGFloat(h) - patch.maxY, width: patch.width, height: patch.height))
        return c.makeImage()!
    }
    private func write(_ image: CGImage, _ name: String, _ type: UTType, _ about: [CFString: Any] = [:]) throws -> URL {
        let url = folder.appendingPathComponent(name), d = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(d, image, about as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(d))
        return url
    }
    private func editor(_ w: Int = 1200, _ h: Int = 900) -> MarkupEditor { MarkupEditor(picture: secret(40, 30), size: CGSize(width: w, height: h)) }
    private func at(_ x: Double, _ y: Double) -> MarkupEditor.Touch { .init(at: CGPoint(x: x, y: y)) }
    private func stroke(_ e: MarkupEditor, _ points: [CGPoint], lift: Bool = true) {
        e.press(.init(at: points[0]), reach: 8)
        e.drag(points.dropFirst().map { .init(at: $0) })
        if lift { e.lift() }
    }
    /// By hand: a little off everywhere, the same way each time.
    private func shaky(_ points: [CGPoint], by: Double = 3) -> [CGPoint] {
        points.enumerated().map { CGPoint(x: $1.x + sin(Double($0) * 0.9) * by, y: $1.y + cos(Double($0) * 1.3) * by) }
    }
    private func path(_ corners: [CGPoint]) -> [CGPoint] { zip(corners, corners.dropFirst()).flatMap { a, b in (0..<24).map { a.toward(b, Double($0) / 24) } } + [corners.last!] }
    private func ring(_ x: Double, _ y: Double, _ rx: Double, _ ry: Double, turn: Double = 2 * .pi) -> [CGPoint] {
        (0...60).map { let t = 0.4 + Double($0) / 60 * turn; return CGPoint(x: x + cos(t) * rx, y: y + sin(t) * ry) }
    }

    // MARK: What is sent

    /// The pixels under Hide are gone from the file, up to the last row, also when it lies between pixels.
    func testHideDestroysPixels() async throws {
        for (name, type) in [("a.png", UTType.png), ("a.jpg", .jpeg)] {
            let from = try write(secret(), name, type)
            let hide = Mark(.hide, unit: 1, points: [CGPoint(x: 219.6, y: 139.7), CGPoint(x: 100.4, y: 80.3)])
            let flat = try await MarkupPicture.flatten(from, Markup(marks: [hide]), to: folder.appendingPathComponent("out-" + name))
            let p = Pixels(try read(flat.file))
            XCTAssertEqual([p.width, p.height, flat.width, flat.height], [400, 300, 400, 300])
            // A JPEG mixes neighbors, so its edges are checked for red and not for black.
            for y in 0..<300 { for x in 0..<400 where p[x, y][0] > p[x, y][1] + 40 { return XCTFail("\(name) shows what was hidden at \(x), \(y): \(p[x, y])") } }
            if type == .png { for y in 80..<140 { for x in 100..<220 { XCTAssertEqual(p[x, y], [0x10, 0x14, 0x18]) } } }
            XCTAssertEqual(p[20, 20][0], 0, accuracy: 3); XCTAssertEqual(p[20, 20][1], 153, accuracy: 3)
        }
    }

    /// Cameras keep a small copy inside the photo, with a place and a time. Only the time goes along.
    func testNothingElseComesAlong() async throws {
        let from = try write(secret(1600, 1200), "IMG_1.jpg", .jpeg, [
            kCGImageDestinationEmbedThumbnail: true, kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 12.5, kCGImagePropertyGPSLatitudeRef: "N"],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2026:12:19 09:50:00", kCGImagePropertyExifUserComment: "secret"],
        ])
        // Every JPEG starts the same way, also one inside another.
        func pictures(_ url: URL) throws -> Int { let d = try Data(contentsOf: url); return d.indices.dropLast(2).filter { d[$0] == 0xFF && d[$0 + 1] == 0xD8 && d[$0 + 2] == 0xFF }.count }
        XCTAssertEqual(try pictures(from), 2, "the photo came with a small copy")
        let flat = try await MarkupPicture.flatten(from, Markup(marks: [Mark(.hide, unit: 1, points: [.zero, CGPoint(x: 900, y: 900)])]), to: folder.appendingPathComponent("out.jpg"))
        XCTAssertEqual(try pictures(flat.file), 1)
        let about = CGImageSourceCopyPropertiesAtIndex(CGImageSourceCreateWithURL(flat.file as CFURL, nil)!, 0, nil) as! [CFString: Any], exif = about[kCGImagePropertyExifDictionary] as? [CFString: Any]
        XCTAssertNil(about[kCGImagePropertyGPSDictionary]); XCTAssertNil(exif?[kCGImagePropertyExifUserComment])
        XCTAssertEqual(exif?[kCGImagePropertyExifDateTimeOriginal] as? String, "2026:12:19 09:50:00")
    }

    /// A photo taken sideways is marked the way it is seen, and what was cut away is not in the file.
    func testSidewaysPhotoAndCrop() async throws {
        let from = try write(secret(), "side.jpg", .jpeg, [kCGImagePropertyOrientation: 6]), e = try await MarkupPicture.open(from)
        XCTAssertEqual(e.size, CGSize(width: 300, height: 400))
        // Turned right, the patch is at x 160 to 220 and y 100 to 220.
        let flat = try await MarkupPicture.flatten(from, Markup(crop: CGRect(x: 160, y: 100, width: 60, height: 50)), to: folder.appendingPathComponent("cut.jpg"))
        XCTAssertEqual([flat.width, flat.height], [60, 50])
        XCTAssertGreaterThan(Pixels(try read(flat.file))[30, 25][0], 240)
        let gif = try write(secret(), "a.gif", .gif), png = try await MarkupPicture.flatten(gif, Markup(), to: folder.appendingPathComponent("a-flat.gif"))
        XCTAssertEqual(png.file.lastPathComponent, "a-flat.png")
    }

    /// The still that flies between the chat and the canvas is what gets sent, only smaller.
    func testMarksKeepTheirLookAtAnySize() {
        for size in [CGSize(width: 320, height: 200), CGSize(width: 8064, height: 6048)] {
            let u = Mark.unit(for: size), wide = Mark(.arrow, unit: u, points: [.zero, .zero]).width.line * u
            let shown = min(1, 900 / size.width, 640 / size.height)
            XCTAssertEqual(wide * shown, 4.5, accuracy: 1, "\(size)")
        }
    }

    // MARK: Rough shapes

    func testRoughShapesBecomeClean() throws {
        func clean(_ p: [CGPoint]) -> Mark? { ShapeGuess.clean(Mark(.pen, unit: 1.4, points: p)) }
        XCTAssertEqual(clean(shaky(ring(400, 300, 120, 115)))?.kind, .oval)
        let circle = try XCTUnwrap(clean(shaky(ring(400, 300, 120, 112)))), area = CGRect(circle.points[0], circle.points[1])
        XCTAssertEqual(area.width, area.height, accuracy: 0.01, "almost round is round")
        XCTAssertEqual(clean(shaky(ring(400, 300, 200, 90, turn: -6.1)))?.kind, .oval)
        let c = [CGPoint(x: 100, y: 100), CGPoint(x: 420, y: 108), CGPoint(x: 412, y: 300), CGPoint(x: 106, y: 292), CGPoint(x: 104, y: 112)]
        XCTAssertEqual(clean(shaky(path(c)))?.kind, .box)
        let line = try XCTUnwrap(clean(shaky(path([CGPoint(x: 100, y: 200), CGPoint(x: 500, y: 208)]))))
        XCTAssertEqual(line.kind, .line); XCTAssertEqual(line.points[0].y, line.points[1].y, "almost level is level")
        for head in [[CGPoint(x: 330, y: 250), CGPoint(x: 398, y: 302), CGPoint(x: 340, y: 345)], [CGPoint(x: 330, y: 250), CGPoint(x: 340, y: 345), CGPoint(x: 398, y: 302)]] {
            let arrow = try XCTUnwrap(clean(shaky(path([CGPoint(x: 100, y: 295), CGPoint(x: 400, y: 300)] + head), by: 2)))
            XCTAssertEqual(arrow.kind, .arrow); XCTAssertEqual(arrow.points[1].x, 400, accuracy: 8); XCTAssertNil(arrow.bend)
        }
    }

    /// Anything else stays as it was drawn.
    func testDrawingsStayDrawings() {
        func clean(_ p: [CGPoint]) -> Mark.Kind? { ShapeGuess.clean(Mark(.pen, unit: 1.4, points: p))?.kind }
        XCTAssertNil(clean(path([CGPoint(x: 100, y: 300), CGPoint(x: 250, y: 100), CGPoint(x: 400, y: 300), CGPoint(x: 100, y: 300)])), "triangle")
        XCTAssertNil(clean(path([CGPoint(x: 100, y: 200), CGPoint(x: 160, y: 280), CGPoint(x: 320, y: 60)])), "check mark")
        XCTAssertNil(clean((0...80).map { let t = Double($0) / 80 * 2 * .pi; return CGPoint(x: 300 + sin(t) * 150, y: 300 + sin(2 * t) * 80) }), "figure of eight")
        XCTAssertNil(clean((0...90).map { CGPoint(x: 100 + Double($0) * 4, y: 300 + sin(Double($0) / 5) * 50) }), "wave")
        XCTAssertNil(clean(path([CGPoint(x: 100, y: 100), CGPoint(x: 100, y: 300), CGPoint(x: 300, y: 300)])), "corner")
        XCTAssertNil(clean(ring(300, 300, 100, 100, turn: 4.2)), "open ring")
        XCTAssertNil(clean(ring(300, 300, 5, 5)), "a dot")
    }

    /// Undo after a snap gives back the drawing, and then takes that away too.
    func testUndoGivesBackWhatWasDrawn() throws {
        let e = editor(), drawn = shaky(ring(400, 300, 120, 118))
        stroke(e, drawn, lift: false)
        e.heldStill()
        XCTAssertEqual(e.live?.kind, .oval); XCTAssertTrue(e.markup.isEmpty, "not until the hand lifts")
        e.lift()
        XCTAssertEqual(e.markup.marks.map(\.kind), [.oval]); XCTAssertEqual(e.chosen, e.markup.marks[0].id)
        e.undo(); XCTAssertEqual(e.markup.marks.map(\.kind), [.pen])
        XCTAssertGreaterThan(e.markup.marks[0].points.count, 40)
        e.undo(); XCTAssertTrue(e.markup.isEmpty); XCTAssertFalse(e.canUndo)
        e.redo(); e.redo(); XCTAssertEqual(e.markup.marks.map(\.kind), [.oval]); XCTAssertFalse(e.canRedo)
    }

    // MARK: The hand

    func testOnePressForEverything() throws {
        let e = editor()
        e.pick(.arrow); stroke(e, [CGPoint(x: 200, y: 200), CGPoint(x: 500, y: 200)])
        let id = try XCTUnwrap(e.chosen), m = { e.markup.marks[0] }
        // By its middle, it bends. Back to almost straight is straight.
        stroke(e, [CGPoint(x: 350, y: 200), CGPoint(x: 350, y: 260)])
        XCTAssertEqual(MarkShape.middle(m()).y, 260, accuracy: 1)
        stroke(e, [CGPoint(x: 350, y: 260), CGPoint(x: 350, y: 204)]); XCTAssertNil(m().bend)
        stroke(e, [CGPoint(x: 500, y: 200), CGPoint(x: 500, y: 400)]); XCTAssertEqual(m().points[1], CGPoint(x: 500, y: 400))
        // Anywhere else on it, it moves. Off it, a new one starts and the tool stays.
        stroke(e, [CGPoint(x: 260, y: 240), CGPoint(x: 270, y: 260)]); XCTAssertEqual(m().points[0], CGPoint(x: 210, y: 220))
        stroke(e, [CGPoint(x: 800, y: 600), CGPoint(x: 900, y: 700)])
        XCTAssertEqual(e.markup.marks.count, 2); XCTAssertEqual(e.tool, .arrow); XCTAssertNotEqual(e.chosen, id)
        stroke(e, [CGPoint(x: 100, y: 800)]); XCTAssertNil(e.chosen); XCTAssertEqual(e.markup.marks.count, 2)
        // Color follows what is chosen, and changes only that.
        e.choose(id); e.color = .blue; XCTAssertEqual(e.markup.marks.map(\.color), [.blue, .red])
        e.chooseNext(1); XCTAssertEqual(e.color, .red)
        // A second finger takes back a stroke that had begun.
        e.press(at(100, 700), reach: 8); e.drag([at(300, 700)]); e.cancel(); XCTAssertEqual(e.markup.marks.count, 2); XCTAssertFalse(e.isDrawing)
    }

    /// Crossing a t draws a line and doesn't move the t.
    func testPenWritesOverItself() {
        let e = editor()
        stroke(e, path([CGPoint(x: 300, y: 200), CGPoint(x: 300, y: 400)])); stroke(e, path([CGPoint(x: 300, y: 260), CGPoint(x: 360, y: 260)]))
        XCTAssertEqual(e.markup.marks.count, 2); XCTAssertEqual(e.markup.marks[0].points[0], CGPoint(x: 300, y: 200))
        stroke(e, [CGPoint(x: 300, y: 380)]); XCTAssertEqual(e.chosen, e.markup.marks[0].id, "a tap chooses")
        stroke(e, [CGPoint(x: 300, y: 380), CGPoint(x: 340, y: 380)]); XCTAssertEqual(e.markup.marks[0].points[0].x, 340, accuracy: 0.01)
    }

    func testNumbersCloseTheGap() {
        let e = editor(); e.pick(.number)
        for x in [100.0, 300, 500] { stroke(e, [CGPoint(x: x, y: 100)]) }
        XCTAssertEqual(e.numbers.count, 3)
        e.choose(e.numbers[1]); e.deleteChosen(); e.firstNumber = 4
        XCTAssertEqual(e.markup.marks.map { e.name(of: $0) }, ["Number 4, top left", "Number 5, top"])
    }

    func testWords() {
        let e = editor(); e.pick(.text)
        stroke(e, [CGPoint(x: 300, y: 300)]); XCTAssertTrue(e.isTyping); XCTAssertTrue(e.markup.isEmpty)
        e.type("Too wide"); e.press(at(900, 800), reach: 8); e.lift()
        XCTAssertFalse(e.isTyping); XCTAssertEqual(e.markup.marks.map(\.text), ["Too wide"], "pressing elsewhere only finishes")
        stroke(e, [MarkShape.bounds(e.markup.marks[0]).middle]); XCTAssertTrue(e.isTyping, "pressing it writes in it again")
        e.type("  "); XCTAssertTrue(e.escape()); XCTAssertTrue(e.markup.isEmpty)
        e.undo(); XCTAssertEqual(e.markup.marks.map(\.text), ["Too wide"])
    }

    func testCropAndEscape() {
        let e = editor(); e.pick(.arrow); stroke(e, [CGPoint(x: 200, y: 200), CGPoint(x: 500, y: 200)]); e.pick(.crop)
        stroke(e, [CGPoint(x: 0, y: 0), CGPoint(x: 100.4, y: 50)]); XCTAssertEqual(e.markup.crop, CGRect(x: 100, y: 50, width: 1100, height: 850))
        stroke(e, [CGPoint(x: 600, y: 400), CGPoint(x: 0, y: 0)]); XCTAssertEqual(e.markup.crop?.origin, .zero, "it moves, and stays on the picture")
        XCTAssertTrue(e.escape()); XCTAssertEqual(e.tool, .arrow); XCTAssertEqual(e.shown, e.area); XCTAssertEqual(e.still(maxPixels: 550)?.width, 550)
        e.undo(); e.undo(); XCTAssertNil(e.markup.crop); XCTAssertFalse(e.escape())
        e.pick(.shape); e.pick(.shape); stroke(e, [CGPoint(x: 700, y: 500), CGPoint(x: 900, y: 600)]); XCTAssertEqual(e.markup.marks.last?.kind, .oval)
        e.pick(.shape); XCTAssertEqual(e.markup.marks.last?.kind, .box)
        e.nudge(1, 0); e.nudge(1, 0); let x = e.markup.marks.last!.points[0].x
        e.undo(); XCTAssertEqual(x - e.markup.marks.last!.points[0].x, 2 * e.unit, accuracy: 0.01, "nudges are undone together")
        e.press(at(100, 700), reach: 8); e.drag([at(300, 800)]); e.settle(); XCTAssertEqual(e.markup.marks.count, 3); XCTAssertFalse(e.isDrawing)
    }

    /// A draft comes back as it was, and stays small.
    func testMarksSurviveADraft() throws {
        let e = editor(); stroke(e, shaky(ring(400, 300, 120, 118))); e.place(.text); e.type("Räder 🏁"); e.settle(); e.place(.hide)
        let kept = try JSONEncoder().encode(e.markup)
        XCTAssertEqual(try JSONDecoder().decode(Markup.self, from: kept), e.markup)
        XCTAssertEqual(e.markup.marks.count, 3)
    }
}
