import CoreGraphics
import CoreText
import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// What a mark looks like. The canvas, the still picture and the file that is sent all draw these same parts.
enum MarkShape {
    struct Part {
        var path: CGPath
        var color: UInt32
        /// Of the line along the path, or nothing.
        var line = 0.0
        var filled = false
        /// Emoji have colors of their own.
        var picture: (image: CGImage, at: CGRect)?
    }

    /// `label` is what a number says.
    static func parts(_ m: Mark, label: Int = 1) -> [Part] {
        var all = inks(m, m.color.edge, grown: edge(m)) + inks(m, m.kind == .hide ? hidden : m.color.hex)
        if m.kind == .number { all += numeral(label, m) }
        if m.kind == .text { all += Lettering(m).parts }
        return all
    }
    /// A label without its words, while a text field shows them.
    static func blank(_ m: Mark) -> [Part] { inks(m, m.color.edge, grown: edge(m)) + inks(m, m.color.hex) }
    /// Around a chosen mark.
    static func halo(_ m: Mark, _ color: UInt32, by wide: Double) -> [Part] { inks(m, color, grown: edge(m) + wide) }

    private static let hidden: UInt32 = 0x101418
    /// The light or dark line that keeps a mark readable on any picture.
    private static func edge(_ m: Mark) -> Double { m.unit * (m.kind == .number ? 1.6 : 1.2) }

    /// The colored part, or something larger behind it.
    private static func inks(_ m: Mark, _ color: UInt32, grown: Double = 0) -> [Part] {
        let line = m.width.line * m.unit
        switch m.kind {
        case .pen:
            if let pressure = m.pressure, pressure.count == m.points.count { return pressed(m.points, pressure, line, grown).map { Part(path: $0, color: color, filled: true) } }
            return [Part(path: smooth(m.points), color: color, line: line + 2 * grown)]
        case .line: return [Part(path: shaft(m, to: 1), color: color, line: line + 2 * grown)]
        case .arrow:
            let (head, joint, end) = head(m)
            return [Part(path: shaft(m, to: end), color: color, line: line + 2 * grown), Part(path: head, color: color, line: joint + 2 * grown, filled: true)]
        case .box:
            let r = CGRect(m.points[0], m.points[1]), corner = min(line * 0.9, r.width / 2, r.height / 2)
            return [Part(path: CGPath(roundedRect: r, cornerWidth: corner, cornerHeight: corner, transform: nil), color: color, line: line + 2 * grown)]
        case .oval: return [Part(path: CGPath(ellipseIn: CGRect(m.points[0], m.points[1]), transform: nil), color: color, line: line + 2 * grown)]
        // Square corners on whole pixels, so that nothing under it shows through.
        case .hide: return [Part(path: CGPath(rect: CGRect(m.points[0], m.points[1]).integral, transform: nil), color: color, line: 2 * grown, filled: true)]
        case .number:
            let r = m.width.number * m.unit + grown
            return [Part(path: CGPath(ellipseIn: CGRect(x: m.points[0].x - r, y: m.points[0].y - r, width: 2 * r, height: 2 * r), transform: nil), color: color, filled: true)]
        case .text:
            let words = Lettering(m), corner = words.size * 0.42
            return [Part(path: CGPath(roundedRect: words.box, cornerWidth: corner, cornerHeight: corner, transform: nil), color: color, line: 2 * grown, filled: true)]
        }
    }

    // MARK: Pen

    /// A curve through the middle of every step. Each point leans on its neighbors, which takes out the shake of a hand and leaves the ends alone.
    private static func smooth(_ points: [CGPoint]) -> CGPath {
        let path = CGMutablePath(), p = calm(points)
        path.move(to: p[0])
        if p.count > 2 { for i in 1..<(p.count - 1) { path.addQuadCurve(to: p[i].toward(p[i + 1], 0.5), control: p[i]) } }
        path.addLine(to: p[p.count - 1])
        return path
    }
    static func calm(_ points: [CGPoint]) -> [CGPoint] { settled(points) { a, b, c in CGPoint(x: (a.x + 2 * b.x + c.x) / 4, y: (a.y + 2 * b.y + c.y) / 4) } }
    private static func settled<T>(_ all: [T], _ blend: (T, T, T) -> T) -> [T] {
        guard all.count > 2 else { return all }
        var all = all
        for _ in 0..<2 {
            let was = all
            for i in 1..<(was.count - 1) { all[i] = blend(was[i - 1], was[i], was[i + 1]) }
        }
        return all
    }

    /// Wider where the Pencil pressed harder: a round end at every step, and the skin between each two.
    /// In short pieces, because one long outline that crosses itself this often is slow to fill. They overlap where they meet, so a color here has to be solid.
    private static func pressed(_ points: [CGPoint], _ pressure: [Double], _ line: Double, _ grown: Double) -> [CGPath] {
        let p = calm(points)
        let radius = settled(pressure) { ($0 + 2 * $1 + $2) / 4 }.map { line / 2 * (0.55 + 1.35 * pow($0, 0.8)) + grown }
        return stride(from: 0, to: max(p.count - 1, 1), by: 64).map { first in
            let path = CGMutablePath()
            for i in first...min(first + 64, p.count - 1) {
                path.addEllipse(in: CGRect(x: p[i].x - radius[i], y: p[i].y - radius[i], width: 2 * radius[i], height: 2 * radius[i]))
                guard i > first, p[i - 1] != p[i] else { continue }
                let a = p[i - 1], b = p[i], long = a.distance(to: b), nx = (b.y - a.y) / long, ny = (a.x - b.x) / long, r = radius[i - 1], s = radius[i]
                // The same way around as the circles, so that overlaps add up and leave no holes.
                path.addLines(between: [a.moved(-nx * r, -ny * r), a.moved(nx * r, ny * r), b.moved(nx * s, ny * s), b.moved(-nx * s, -ny * s)])
                path.closeSubpath()
            }
            return path
        }
    }

    // MARK: Lines and arrows

    /// Where a line or arrow is, from 0 at its start to 1 at its end.
    static func along(_ m: Mark, _ t: Double) -> CGPoint {
        let a = m.points[0], b = m.points[1], c = pull(m)
        return a.toward(c, t).toward(c.toward(b, t), t)
    }
    static func middle(_ m: Mark) -> CGPoint { along(m, 0.5) }
    /// The point a bent line leans toward, twice as far out as its middle.
    private static func pull(_ m: Mark) -> CGPoint {
        let a = m.points[0], b = m.points[1], bend = m.bend ?? .zero, dx = b.x - a.x, dy = b.y - a.y
        return a.toward(b, 0.5).moved(2 * (bend.x * dx - bend.y * dy), 2 * (bend.x * dy + bend.y * dx))
    }
    private static func shaft(_ m: Mark, to t: Double) -> CGPath {
        let path = CGMutablePath(), a = m.points[0]
        path.move(to: a)
        if m.bend == nil { path.addLine(to: along(m, t)) } else { path.addQuadCurve(to: along(m, t), control: a.toward(pull(m), t)) }
        return path
    }
    /// The head follows the last part of the bend. The shaft stops inside it.
    private static func head(_ m: Mark) -> (CGPath, joint: Double, shaftEnd: Double) {
        let line = m.width.line * m.unit, tip = m.points[1], steps = stride(from: 1.0, through: 0, by: -1 / 64)
        let long = zip(steps, steps.dropFirst()).reduce(0) { $0 + along(m, $1.0).distance(to: along(m, $1.1)) }
        let size = min(3.3 * line + 5 * m.unit, 0.6 * long), joint = min(0.7 * line, size * 0.3)
        let back = steps.first { along(m, $0).distance(to: tip) >= size } ?? 0
        let from = along(m, back), turn = atan2(tip.y - from.y, tip.x - from.x)
        func at(_ x: Double, _ y: Double) -> CGPoint { tip.moved(cos(turn) * x - sin(turn) * y, sin(turn) * x + cos(turn) * y) }
        let path = CGMutablePath(), half = 0.52 * size - joint / 2
        path.addLines(between: [at(-joint / 2, 0), at(-size, half), at(-size * 0.8, 0), at(-size, -half)])
        path.closeSubpath()
        return (path, joint, steps.first { along(m, $0).distance(to: tip) >= size * 0.62 } ?? 0)
    }

    // MARK: Words

    private static func numeral(_ n: Int, _ m: Mark) -> [Part] {
        let r = m.width.number * m.unit, font = Lettering.font(r * (n > 99 ? 0.8 : n > 9 ? 1.05 : 1.3), round: true)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: String(n), attributes: [.font: font]))
        let wide = CTLineGetTypographicBounds(line, nil, nil, nil)
        return Lettering.parts(of: line, at: CGPoint(x: m.points[0].x - wide / 2, y: m.points[0].y + font.capHeight / 2), m.color.edge)
    }

    // MARK: Finding marks

    static func bounds(_ m: Mark) -> CGRect {
        switch m.kind {
        case .text: return Lettering(m).box
        case .number:
            let r = m.width.number * m.unit
            return CGRect(x: m.points[0].x - r, y: m.points[0].y - r, width: 2 * r, height: 2 * r)
        case .line, .arrow: return CGRect(around: way(m))
        default: return CGRect(around: m.points)
        }
    }

    /// The topmost mark under a press. What is chosen goes first, and its inside counts.
    static func hit(_ marks: [Mark], _ p: CGPoint, reach: Double, chosen: Mark.ID?) -> Mark.ID? {
        if let m = marks.first(where: { $0.id == chosen }), isOn(m, p, reach) || [.box, .oval].contains(m.kind) && bounds(m).contains(p) { return m.id }
        return marks.last { isOn($0, p, reach) }?.id
    }
    private static func isOn(_ m: Mark, _ p: CGPoint, _ reach: Double) -> Bool {
        let box = bounds(m)
        switch m.kind {
        case .hide, .text: return box.insetBy(dx: -reach / 2, dy: -reach / 2).contains(p)
        case .number: return box.middle.distance(to: p) <= box.width / 2 + reach / 2
        default:
            let near = reach + m.width.line * m.unit / 2
            guard box.insetBy(dx: -near, dy: -near).contains(p) else { return false }
            let way = way(m)
            return zip(way, way.count > 1 ? Array(way.dropFirst()) : way).contains { a, b in
                let t = min(max(p.offset(from: a, to: b).x, 0), 1)
                return a.toward(b, t).distance(to: p) <= near
            }
        }
    }
    /// Its line, as points.
    static func way(_ m: Mark) -> [CGPoint] {
        switch m.kind {
        case .line, .arrow: return m.bend == nil ? m.points : (0...24).map { along(m, Double($0) / 24) }
        case .box:
            let c = Grip.around(CGRect(m.points[0], m.points[1])).map(\.at)
            return c + [c[0]]
        case .oval:
            let r = CGRect(m.points[0], m.points[1])
            return (0...48).map { let t = Double($0) / 24 * .pi; return CGPoint(x: r.midX + cos(t) * r.width / 2, y: r.midY + sin(t) * r.height / 2) }
        default: return m.points
        }
    }
}

/// The words of a text mark, on a label in its color.
struct Lettering {
    let size: Double
    /// Of the label, and of the words in it.
    let box: CGRect, inner: CGRect
    let lines: [CTLine]
    private let step: Double, rise: Double, color: UInt32

    init(_ m: Mark) {
        let size = m.width.text * m.unit, font = Self.font(size), dx = size * 0.46, dy = size * 0.24
        let room = Self.room(size)
        self.size = size; color = m.color.edge; step = Self.step(size); rise = (step - font.ascender + font.descender) / 2 + font.ascender
        var lines: [CTLine] = [], wide = 0.0
        // An empty last line counts, because that is where the next word goes.
        for part in (m.text ?? "").split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let words = NSAttributedString(string: String(part), attributes: [.font: font]), breaks = CTTypesetterCreateWithAttributedString(words)
            var at = 0
            repeat {
                let count = words.length == 0 ? 0 : max(CTTypesetterSuggestLineBreak(breaks, at, room), 1)
                let line = CTTypesetterCreateLine(breaks, CFRange(location: at, length: count))
                if count > 0 { wide = max(wide, CTLineGetTypographicBounds(line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(line)) }
                lines.append(line); at += count
            } while at < words.length
        }
        self.lines = lines
        inner = CGRect(x: m.points[0].x + dx, y: m.points[0].y + dy, width: max(wide, size * 0.3), height: Double(max(lines.count, 1)) * step)
        box = inner.insetBy(dx: -dx, dy: -dy)
    }

    /// Where words wrap, here and while they are typed.
    static func room(_ size: Double) -> Double { size * 14 }
    static func step(_ size: Double) -> Double { size * 1.22 }
    static func font(_ size: Double, round: Bool = false) -> WritingFont {
        let font = WritingFont.systemFont(ofSize: size, weight: round ? .bold : .semibold)
        #if os(macOS)
        return round ? font.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? font : font
        #else
        return round ? font.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: size) } ?? font : font
        #endif
    }

    var parts: [MarkShape.Part] { lines.enumerated().flatMap { Self.parts(of: $1, at: CGPoint(x: inner.minX, y: inner.minY + Double($0) * step + rise), color) } }

    /// Letters as outlines, which stay sharp at any size. Emoji as the pictures they are.
    static func parts(of line: CTLine, at origin: CGPoint, _ color: UInt32) -> [MarkShape.Part] {
        let letters = CGMutablePath()
        var all: [MarkShape.Part] = []
        for run in CTLineGetGlyphRuns(line) as! [CTRun] {
            let font = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont, count = CTRunGetGlyphCount(run)
            var glyphs = [CGGlyph](repeating: 0, count: count), places = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(), &glyphs); CTRunGetPositions(run, CFRange(), &places)
            for (glyph, place) in zip(glyphs, places) {
                let at = origin.moved(place.x, -place.y)
                if CTFontGetSymbolicTraits(font).contains(.traitColorGlyphs) {
                    if let emoji = emoji(glyph, font, at) { all.append(emoji) }
                } else {
                    var flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: at.x, ty: at.y)
                    if let path = CTFontCreatePathForGlyph(font, glyph, &flip) { letters.addPath(path) }
                }
            }
        }
        return all + [MarkShape.Part(path: letters, color: color, filled: true)]
    }

    private static func emoji(_ glyph: CGGlyph, _ font: CTFont, _ at: CGPoint) -> MarkShape.Part? {
        var glyph = glyph, box = CGRect.zero
        CTFontGetBoundingRectsForGlyphs(font, .horizontal, &glyph, &box, 1)
        // As many pixels as the system has for one.
        let scale = 160 / CTFontGetSize(font), w = Int((box.width * scale).rounded(.up)), h = Int((box.height * scale).rounded(.up))
        guard w > 0, h > 0, let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.scaleBy(x: scale, y: scale)
        var start = CGPoint(x: -box.minX, y: -box.minY)
        CTFontDrawGlyphs(font, &glyph, &start, 1, c)
        guard let image = c.makeImage() else { return nil }
        return MarkShape.Part(path: CGMutablePath(), color: 0, picture: (image, CGRect(x: at.x + box.minX, y: at.y - box.maxY, width: box.width, height: box.height)))
    }
}
