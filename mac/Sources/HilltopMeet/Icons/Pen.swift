import SwiftUI

extension Color {
    init(_ hex: UInt32, _ alpha: Double = 1) {
        self.init(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255,
                  blue: Double(hex & 255) / 255, opacity: alpha)
    }
}

/// Draws in a 100 by 100 square so every icon is plain vector data that another platform can copy.
struct Pen {
    var ctx: GraphicsContext

    /// Absolute M, L, C, Q and Z only.
    static func path(_ d: String) -> Path {
        var p = Path(), nums: [CGFloat] = [], op: Character = " "
        func flush() {
            func pt(_ i: Int) -> CGPoint { CGPoint(x: nums[i], y: nums[i + 1]) }
            switch op {
            case "M": p.move(to: pt(0))
            case "L": for i in stride(from: 0, to: nums.count, by: 2) { p.addLine(to: pt(i)) }
            case "Q": for i in stride(from: 0, to: nums.count, by: 4) { p.addQuadCurve(to: pt(i + 2), control: pt(i)) }
            case "C": for i in stride(from: 0, to: nums.count, by: 6) { p.addCurve(to: pt(i + 4), control1: pt(i), control2: pt(i + 2)) }
            case "Z": p.closeSubpath()
            default: break
            }
            nums = []
        }
        var word = ""
        for c in d + " " {
            if c.isLetter || c == " " {
                if !word.isEmpty { nums.append(CGFloat(Double(word)!)); word = "" }
                if c.isLetter { flush(); op = c }
            } else { word.append(c) }
        }
        flush()
        return p
    }

    func fill(_ d: String, _ c: Color) { ctx.fill(Self.path(d), with: .color(c)) }
    /// A filled shape with its corners softened.
    func soft(_ d: String, _ c: Color, _ r: CGFloat = 4) {
        fill(d, c); line(d, c, r)
    }
    func line(_ d: String, _ c: Color, _ w: CGFloat) {
        ctx.stroke(Self.path(d), with: .color(c), style: StrokeStyle(lineWidth: w, lineCap: .round, lineJoin: .round))
    }
    func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ c: Color) { oval(x, y, r, r, c) }
    func oval(_ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat, _ c: Color, turn: Double = 0, about: CGPoint? = nil) {
        let o = about ?? CGPoint(x: x, y: y)
        let t = CGAffineTransform(translationX: o.x, y: o.y).rotated(by: turn * .pi / 180).translatedBy(x: -o.x, y: -o.y)
        ctx.fill(Path(ellipseIn: CGRect(x: x - rx, y: y - ry, width: rx * 2, height: ry * 2)).applying(t), with: .color(c))
    }
    func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ c: Color, r: CGFloat = 0) {
        ctx.fill(Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: r), with: .color(c))
    }
}
