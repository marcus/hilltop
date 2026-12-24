import AppKit
import SwiftUI
import XCTest
@testable import HilltopMeet

/// The canvas in a window that never shows, with the pointer's own events.
@MainActor final class MarkupCanvasTests: XCTestCase {
    private let insets = EdgeInsets(top: 20, leading: 24, bottom: 88, trailing: 24), space = CGSize(width: 900, height: 640)
    private var window: NSWindow!

    private func open(_ w: Int, _ h: Int, _ markup: Markup = .init()) async throws -> (MarkupEditor, MarkupScroll) {
        let c = CGContext(data: nil, width: 60, height: 40, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(srgbRed: 0.5, green: 0.7, blue: 0.4, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 60, height: 40))
        let e = MarkupEditor(picture: c.makeImage()!, size: CGSize(width: w, height: h), markup: markup)
        let host = NSHostingView(rootView: MarkupCanvas(editor: e, insets: insets).frame(width: space.width, height: space.height))
        window = NSWindow(contentRect: CGRect(origin: .zero, size: space), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(50))
        func find(_ v: NSView) -> MarkupScroll? { v as? MarkupScroll ?? v.subviews.lazy.compactMap(find).first }
        return (e, try XCTUnwrap(find(host)))
    }
    override func tearDown() async throws { window?.contentView = nil; window = nil }

    private func pointer(_ type: NSEvent.EventType, _ p: CGPoint) {
        let event = NSEvent.mouseEvent(with: type, location: CGPoint(x: p.x, y: space.height - p.y), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        // A window that isn't on screen gets no events, so they go to the view it would have chosen.
        if type == .leftMouseDown { pressed = window.contentView?.superview?.hitTest(event.locationInWindow) }
        switch type {
        case .leftMouseDown: pressed?.mouseDown(with: event)
        case .leftMouseDragged: pressed?.mouseDragged(with: event)
        default: pressed?.mouseUp(with: event)
        }
    }
    private var pressed: NSView?
    private func drag(_ points: [CGPoint]) {
        pointer(.leftMouseDown, points[0])
        for p in points.dropFirst() { pointer(.leftMouseDragged, p) }
        pointer(.leftMouseUp, points.last!)
    }

    /// A still flies to this place before the canvas is there, so the two may not differ.
    func testRestsWhereItSaidItWould() async throws {
        for (w, h) in [(1600, 1000), (900, 3600), (64, 64)] {
            let (e, _) = try await open(w, h), at = MarkupCanvas.restingFrame(for: e.size, in: space, insets: insets)
            for (a, b) in [(at.minX, e.pictureFrame.minX), (at.minY, e.pictureFrame.minY), (at.width, e.pictureFrame.width), (at.height, e.pictureFrame.height)] { XCTAssertEqual(a, b, accuracy: 0.5, "\(w) by \(h)") }
        }
    }

    /// Ink lands under the pointer, also close up and on a cropped picture.
    func testDrawsUnderThePointer() async throws {
        let (e, scroll) = try await open(1600, 1000, Markup(crop: CGRect(x: 400, y: 200, width: 800, height: 600)))
        func pixel(_ p: CGPoint) -> CGPoint { CGPoint(x: 400 + (p.x - e.pictureFrame.minX) / e.pictureFrame.width * 800, y: 200 + (p.y - e.pictureFrame.minY) / e.pictureFrame.height * 600) }
        e.pick(.arrow)
        for zoom in [1.0, 3.0] {
            scroll.setMagnification(zoom, centeredAt: scroll.documentView!.bounds.middle)
            let a = CGPoint(x: 330, y: 150), b = CGPoint(x: 560, y: 260), from = pixel(a), to = pixel(b)
            e.choose(nil); drag([a, a.toward(b, 0.5), b])
            let m = try XCTUnwrap(e.markup.marks.last)
            XCTAssertEqual(m.points[0].distance(to: from), 0, accuracy: 1, "at \(zoom)"); XCTAssertEqual(m.points[1].distance(to: to), 0, accuracy: 1, "at \(zoom)")
            e.undo()
        }
        // Crop goes back to all of the picture, so its edges are in reach.
        scroll.magnification = 3
        e.pick(.crop); XCTAssertEqual(scroll.magnification, 1)
        let whole = MarkupCanvas.restingFrame(for: e.size, in: space, insets: insets)
        XCTAssertEqual(e.pictureFrame.width, whole.width, accuracy: 0.5); XCTAssertEqual(e.pictureFrame.minX, whole.minX, accuracy: 0.5)
        e.pick(.arrow)
        // Around the picture there is nothing to draw on.
        scroll.magnification = 1
        drag([CGPoint(x: 5, y: 300), CGPoint(x: 90, y: 300)]); XCTAssertTrue(e.markup.marks.isEmpty)
    }

    func testVoiceOverFindsMarks() async throws {
        let (e, scroll) = try await open(1600, 1000)
        e.speaks = true
        e.place(.arrow); e.place(.number)
        let found = try XCTUnwrap(scroll.documentView?.accessibilityChildren() as? [NSAccessibilityElement])
        XCTAssertEqual(found.map { $0.accessibilityLabel() }, ["Red arrow pointing up and right, in the middle", "Number 1, in the middle"])
        let move = try XCTUnwrap(found[1].accessibilityCustomActions()?.first { $0.name == "Move Right" }), was = e.markup.marks[1].points[0].x
        XCTAssertTrue(move.handler?() == true); XCTAssertGreaterThan(e.markup.marks[1].points[0].x, was)
        XCTAssertTrue(found[0].accessibilityPerformDelete()); XCTAssertEqual(e.markup.marks.map(\.kind), [.number])
    }

    /// Words don't move when typing ends. Looks at the leftmost and rightmost ink, in pixels.
    func testWordsStayWhereTheyWereTyped() async throws {
        let (e, scroll) = try await open(1600, 1000)
        e.pick(.text); e.place(.text)
        let words = try XCTUnwrap(scroll.documentView?.subviews.compactMap { $0 as? NSTextView }.first)
        words.insertText("Too wide here", replacementRange: NSRange(location: 0, length: 0))
        XCTAssertEqual(e.mark(e.typing)?.text, "Too wide here")
        func ink() -> CGRect {
            let view = window.contentView!, rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(space.width) * 2, pixelsHigh: Int(space.height) * 2, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            rep.size = space; view.cacheDisplay(in: view.bounds, to: rep)
            if let to = ProcessInfo.processInfo.environment["MARKUP_SHOTS"] { try? rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: to).appendingPathComponent(e.isTyping ? "typing.png" : "typed.png")) }
            // Only inside the label, so its light edge doesn't count.
            let box = Lettering(e.mark(e.chosen)!).inner, k = e.pictureFrame.width / 1600 * 2, at = e.pictureFrame.origin
            var found: [CGPoint] = []
            for y in Int(box.minY * k + at.y * 2)..<Int(box.maxY * k + at.y * 2) { for x in Int(box.minX * k + at.x * 2) - 4..<Int(box.maxX * k + at.x * 2) + 4 where rep.bitmapData![y * rep.bytesPerRow + x * 4 + 1] > 153 { found.append(CGPoint(x: x, y: y)) } }
            return CGRect(around: found)
        }
        words.insertionPointColor = .clear
        let typing = ink(); e.finishTyping(); let typed = ink()
        XCTAssertGreaterThan(typed.width, 100)
        for (a, b) in [(typing.minX, typed.minX), (typing.maxX, typed.maxX), (typing.minY, typed.minY), (typing.maxY, typed.maxY)] { XCTAssertEqual(a, b, accuracy: 2, "typing \(typing), typed \(typed)") }
    }

    /// A long label breaks its lines in the same places while it is typed as when it is done.
    func testLongWordsWrapTheSame() async throws {
        let (e, scroll) = try await open(1600, 1000)
        e.pick(.text); e.place(.text)
        let field = try XCTUnwrap(scroll.documentView?.subviews.compactMap { $0 as? NSTextView }.first)
        let layout = try XCTUnwrap(field.textLayoutManager)
        let words = "the kart slides wide on that last corner so raise grip a bit and try again Friday, Zürich 🏁 I-beam well-known (maybe) https://example.org/a".split(separator: " ")
        var seed: UInt64 = 7
        for n in 0..<400 {
            let text = (0..<(6 + n % 20)).map { _ in seed = seed &* 6364136223846793005 &+ 1442695040888963407; return words[Int(seed >> 33) % words.count] }.joined(separator: " ")
            field.string = text; e.type(text)
            var typed: [Int] = []
            layout.enumerateTextLayoutFragments(from: nil, options: [.ensuresLayout]) { typed += $0.textLineFragments.map(\.characterRange.location); return true }
            var at = 0
            let done = Lettering(e.live!).lines.map { line in defer { at += CTLineGetStringRange(line).length }; return at }
            XCTAssertEqual(typed, done, text)
        }
    }

    /// Crop without a change, then a closer look, then Crop again.
    func testCropAgainAfterZooming() async throws {
        let (e, scroll) = try await open(1600, 1000)
        for _ in 0..<2 { scroll.magnification = 3; e.pick(.crop); XCTAssertEqual(scroll.magnification, 1); e.pick(.pen) }
    }
}
