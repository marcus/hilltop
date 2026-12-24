import CoreGraphics

/// A place on a mark, or on the edge of a crop, that can be pulled.
struct Grip: Equatable {
    enum Kind: Equatable { case start, end, bend, corner(Int), side(Int) }
    var kind: Kind, at: CGPoint
    /// Points across.
    #if os(macOS)
    static let size = 10.0
    #else
    static let size = 14.0
    #endif

    /// The end of an arrow is held a little `beyond` its tip, so the head can be seen.
    static func all(_ m: Mark, beyond: Double) -> [Grip] {
        switch m.kind {
        case .line, .arrow:
            // The middle comes last, so that both ends of a short one win.
            let tip = m.points[1], from = MarkShape.along(m, 0.9), out = m.kind == .arrow ? beyond / max(from.distance(to: tip), 1e-6) : 0
            return [Grip(kind: .start, at: m.points[0]), Grip(kind: .end, at: from.toward(tip, 1 + out)), Grip(kind: .bend, at: MarkShape.middle(m))]
        case .box, .oval, .hide: return around(CGRect(m.points[0], m.points[1]))
        case .pen, .number, .text: return []
        }
    }
    /// Corners go around from the top left, and so do sides from the top.
    static func around(_ r: CGRect, edges: Bool = false) -> [Grip] {
        let c = [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)]
        return c.enumerated().map { Grip(kind: .corner($0), at: $1) } + (edges ? (0..<4).map { Grip(kind: .side($0), at: c[$0].toward(c[($0 + 1) % 4], 0.5)) } : [])
    }
    static func nearest(to p: CGPoint, in all: [Grip], within reach: Double) -> Grip? {
        all.filter { $0.at.distance(to: p) <= reach }.min { $0.at.distance(to: p) < $1.at.distance(to: p) }
    }

    func shaped(_ m: Mark, to p: CGPoint, straight: Bool) -> Mark {
        var m = m
        switch kind {
        case .start: m.points[0] = straight ? m.points[1].level(with: p) : p
        case .end: m.points[1] = straight ? m.points[0].level(with: p) : p
        case .bend:
            let pull = p.offset(from: m.points[0], to: m.points[1])
            // Close to straight is straight.
            m.bend = abs(pull.y) < 0.035 ? nil : CGPoint(x: min(max(pull.x - 0.5, -0.4), 0.4), y: min(max(pull.y, -1.5), 1.5))
        case .corner(let i):
            let r = CGRect(m.points[0], m.points[1]), far = Grip.around(r)[(i + 2) % 4].at
            m.points = [far, straight ? far.square(to: p) : p]
        case .side: break
        }
        return m
    }

    func edges(of r: CGRect, to p: CGPoint, least: Double) -> CGRect {
        var l = r.minX, t = r.minY, right = r.maxX, b = r.maxY
        let (left, top, east, south): (Bool, Bool, Bool, Bool) = switch kind {
        case .corner(let i): (i == 0 || i == 3, i < 2, i == 1 || i == 2, i > 1)
        case .side(let i): (i == 3, i == 0, i == 1, i == 2)
        default: (false, false, false, false)
        }
        if left { l = min(p.x, right - least) }
        if east { right = max(p.x, l + least) }
        if top { t = min(p.y, b - least) }
        if south { b = max(p.y, t + least) }
        return CGRect(x: l, y: t, width: right - l, height: b - t)
    }
}
