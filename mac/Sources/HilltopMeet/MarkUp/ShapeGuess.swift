import CoreGraphics

/// Finds the clean shape in a rough one. Only when it is sure, because the drawing is what someone meant until then.
enum ShapeGuess {
    static func clean(_ drawn: Mark) -> Mark? {
        guard drawn.kind == .pen else { return nil }
        let p = evenly(drawn.points, 96)
        guard p.count > 8 else { return nil }
        let box = CGRect(around: p), size = hypot(box.width, box.height), length = zip(p, p.dropFirst()).reduce(0) { $0 + $1.0.distance(to: $1.1) }
        guard size > 16 * drawn.unit else { return nil }
        var made = drawn
        made.pressure = nil
        if let (a, b) = line(p, length) { made.kind = .line; made.points = [a, b]; return made }
        if let (a, b, bend) = arrow(p) { made.kind = .arrow; made.points = [a, b]; made.bend = bend; return made }
        if let (kind, area) = round(p, box, size, length) {
            made.kind = kind; made.points = [area.origin, CGPoint(x: area.maxX, y: area.maxY)]; return made
        }
        return nil
    }

    private static func line(_ p: [CGPoint], _ length: Double) -> (CGPoint, CGPoint)? {
        let a = p[0], b = p[p.count - 1], gap = a.distance(to: b)
        guard gap > 0.95 * length, p.allSatisfy({ abs($0.offset(from: a, to: b).y) < 0.05 }) else { return nil }
        return (a, level(a, b))
    }

    /// Almost level or upright is meant to be.
    private static func level(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
        let dx = abs(b.x - a.x), dy = abs(b.y - a.y)
        return dy < 0.06 * dx ? CGPoint(x: b.x, y: a.y) : dx < 0.06 * dy ? CGPoint(x: a.x, y: b.y) : b
    }

    /// A shaft that ends in a head, in one go: out to the tip, then back on both sides of it.
    private static func arrow(_ p: [CGPoint]) -> (CGPoint, CGPoint, CGPoint?)? {
        let a = p[0], tip = tip(p), b = p[tip]
        let shaft = p[...tip], head = p[tip...].map { $0.offset(from: a, to: b) }
        guard shaft.count > p.count / 4, head.count > 4 else { return nil }
        // Behind the tip, on both sides, and close to it.
        guard head.allSatisfy({ $0.x > 0.45 && $0.x < 1.03 && abs($0.y) < 0.5 }), head.contains(where: { $0.y > 0.05 && $0.x < 0.96 }), head.contains(where: { $0.y < -0.05 && $0.x < 0.96 }) else { return nil }
        let out = shaft.map { $0.offset(from: a, to: b) }
        guard zip(out, out.dropFirst()).allSatisfy({ $1.x - $0.x > -0.02 }) else { return nil }
        let middle = out.min { abs($0.x - 0.5) < abs($1.x - 0.5) }!, pull = middle.y
        // Straight, or one smooth bow.
        guard abs(pull) < 0.4, out.allSatisfy({ abs($0.y - 4 * pull * $0.x * (1 - $0.x)) < 0.06 }) else { return nil }
        return abs(pull) < 0.05 ? (a, level(a, b), nil) : (a, b, CGPoint(x: 0, y: pull))
    }

    /// The first time it is as far out as it gets. Drawing a head often comes back to the same place.
    static func tip(_ p: [CGPoint]) -> Int {
        let out = p.map { $0.distance(to: p[0]) }, most = out.max() ?? 0
        var i = out.firstIndex { $0 >= 0.95 * most } ?? 0
        while i + 1 < out.count, out[i + 1] > out[i] { i += 1 }
        return i
    }

    private static func round(_ p: [CGPoint], _ box: CGRect, _ size: Double, _ length: Double) -> (Mark.Kind, CGRect)? {
        let around = 2 * (box.width + box.height)
        guard p[0].distance(to: p[p.count - 1]) < 0.22 * size, min(box.width, box.height) > 0.12 * size, length > 0.72 * around, length < 1.18 * around else { return nil }
        // Once around, and not a figure of eight.
        let middle = CGPoint(x: box.midX, y: box.midY)
        let turn = zip(p, p.dropFirst()).reduce(0.0) { sum, step in
            let from = atan2(step.0.y - middle.y, step.0.x - middle.x), to = atan2(step.1.y - middle.y, step.1.x - middle.x)
            return sum + remainder(to - from, 2 * .pi)
        }
        guard abs(abs(turn) - 2 * .pi) < 0.9 else { return nil }
        var oval = (sum: 0.0, most: 0.0), square = (sum: 0.0, most: 0.0)
        for q in p {
            let x = abs(q.x - box.midX) * 2 / box.width, y = abs(q.y - box.midY) * 2 / box.height
            let o = abs(hypot(x, y) - 1), s = abs(max(x, y) - 1)
            oval = (oval.sum + o, max(oval.most, o)); square = (square.sum + s, max(square.most, s))
        }
        let best = min(oval.sum, square.sum) / Double(p.count)
        guard best < 0.1, (oval.sum < square.sum ? oval.most : square.most) < 0.32 else { return nil }
        var area = box
        if abs(box.width - box.height) < 0.14 * max(box.width, box.height) {
            let side = (box.width + box.height) / 2
            area = CGRect(x: box.midX - side / 2, y: box.midY - side / 2, width: side, height: side)
        }
        return (oval.sum < square.sum ? .oval : .box, area)
    }

    /// The same way in `count` equal steps.
    static func evenly(_ points: [CGPoint], _ count: Int) -> [CGPoint] {
        guard points.count > 1 else { return points }
        let length = zip(points, points.dropFirst()).reduce(0) { $0 + $1.0.distance(to: $1.1) }
        guard length > 0 else { return [points[0]] }
        let step = length / Double(count - 1)
        var made = [points[0]], left = step
        for (a, b) in zip(points, points.dropFirst()) {
            let d = a.distance(to: b)
            var at = left
            while at <= d, d > 0 { made.append(a.toward(b, at / d)); at += step }
            left = at - d
        }
        if made.count < count { made.append(points[points.count - 1]) }
        return made
    }
}

extension CGPoint {
    func distance(to p: CGPoint) -> Double { hypot(p.x - x, p.y - y) }
    func toward(_ p: CGPoint, _ t: Double) -> CGPoint { CGPoint(x: x + (p.x - x) * t, y: y + (p.y - y) * t) }
    func moved(_ dx: Double, _ dy: Double) -> CGPoint { CGPoint(x: x + dx, y: y + dy) }
    /// The end of a line from here that is level, upright or halfway between.
    func level(with b: CGPoint) -> CGPoint {
        let turn = (atan2(b.y - y, b.x - x) / (.pi / 4)).rounded() * .pi / 4, long = distance(to: b)
        return moved(cos(turn) * long, sin(turn) * long)
    }
    /// The far corner of a square from here.
    func square(to b: CGPoint) -> CGPoint {
        let side = max(abs(b.x - x), abs(b.y - y))
        return moved(b.x < x ? -side : side, b.y < y ? -side : side)
    }
    /// How far along a line this is, and how far beside it, as parts of its length.
    func offset(from a: CGPoint, to b: CGPoint) -> CGPoint {
        let dx = b.x - a.x, dy = b.y - a.y, long = max(dx * dx + dy * dy, 1e-9), px = x - a.x, py = y - a.y
        return CGPoint(x: (px * dx + py * dy) / long, y: (py * dx - px * dy) / long)
    }
}

extension CGRect {
    init(around points: [CGPoint]) {
        guard let first = points.first else { self = .zero; return }
        var l = first.x, r = first.x, t = first.y, b = first.y
        for p in points { l = min(l, p.x); r = max(r, p.x); t = min(t, p.y); b = max(b, p.y) }
        self.init(x: l, y: t, width: r - l, height: b - t)
    }
    init(_ a: CGPoint, _ b: CGPoint) { self.init(around: [a, b]) }
    var middle: CGPoint { CGPoint(x: midX, y: midY) }
    func holding(_ p: CGPoint) -> CGPoint { CGPoint(x: min(max(p.x, minX), maxX), y: min(max(p.y, minY), maxY)) }
}
