import SwiftUI

/// The website's valley on a clear morning, drawn as vectors. At night the windows are lit.
struct Valley: View {
    /// Top, middle and horizon.
    static let daySky: [UInt32] = [0xC6E5FF, 0xE9F5FF, 0xFFF6DD], nightSky: [UInt32] = [0x141C2E, 0x1D2A46, 0x3A4A70]

    let dark: Bool
    /// Where the land begins, as a fraction of the height.
    var horizon: CGFloat = 0.5

    var body: some View {
        Canvas { ctx, s in
            let w = s.width, h = s.height, top = h * horizon, land = h - top
            let sky = (dark ? Self.nightSky : Self.daySky).map { Color($0) }
            ctx.fill(Path(CGRect(origin: .zero, size: s)), with: .linearGradient(Gradient(colors: sky), startPoint: .zero, endPoint: CGPoint(x: 0, y: top + land * 0.25)))

            let sun = CGPoint(x: w * 0.66, y: top - land * 0.02), r = land * 0.12
            ctx.fill(Path(ellipseIn: CGRect(x: sun.x - r * 4, y: sun.y - r * 4, width: r * 8, height: r * 8)),
                     with: .radialGradient(Gradient(colors: [Color(dark ? 0xFFF3CF : 0xFFD968, dark ? 0.22 : 0.5), Color(0xFFE9A8, 0)]), center: sun, startRadius: r * 0.8, endRadius: r * 4))
            ctx.fill(Path(ellipseIn: CGRect(x: sun.x - r, y: sun.y - r, width: r * 2, height: r * 2)), with: .color(Color(dark ? 0xFFF3CF : 0xFFCB45)))

            /// A ridge through evenly spaced heights, 0 at the horizon and 1 at the bottom.
            func ridge(_ ys: [CGFloat], _ day: (UInt32, UInt32), _ night: (UInt32, UInt32), stretch: CGFloat = 1) {
                let pts = ys.enumerated().map { CGPoint(x: w * (0.5 + (CGFloat($0.offset) / CGFloat(ys.count - 1) - 0.5) * stretch), y: top + land * $0.element) }
                var p = Path(); p.move(to: pts[0])
                for i in 1..<pts.count {
                    let dx = (pts[i].x - pts[i - 1].x) * 0.45
                    p.addCurve(to: pts[i], control1: CGPoint(x: pts[i - 1].x + dx, y: pts[i - 1].y), control2: CGPoint(x: pts[i].x - dx, y: pts[i].y))
                }
                p.addLine(to: CGPoint(x: pts.last!.x, y: h)); p.addLine(to: CGPoint(x: pts[0].x, y: h)); p.closeSubpath()
                let c = dark ? night : day, y0 = top + land * ys.min()!
                ctx.fill(p, with: .linearGradient(Gradient(colors: [Color(c.0), Color(c.1)]), startPoint: CGPoint(x: 0, y: y0), endPoint: CGPoint(x: 0, y: y0 + land * 0.4)))
            }
            // A narrow view crops the distance instead of squeezing it.
            let far: CGFloat = w > h ? 1 : 1.9
            ridge([0.10, 0.02, 0.12, 0.05, 0.13, 0.04, 0.10], (0xB9DDF2, 0xE6F4F8), (0x34476D, 0x3C5278), stretch: far)
            ridge([0.14, 0.20, 0.11, 0.21, 0.13, 0.20, 0.12], (0x94D0E0, 0xD3EFEE), (0x2B4264, 0x335070), stretch: far)
            ridge([0.22, 0.27, 0.33, 0.24, 0.32, 0.27, 0.20], (0x74CBC4, 0xC3EBDD), (0x25445E, 0x2B5468), stretch: far)
            ridge([0.30, 0.36, 0.45, 0.42, 0.44, 0.35, 0.30], (0x6CCFA6, 0xA9E3BE), (0x21495A, 0x265860), stretch: far)

            func tree(_ x: CGFloat, _ y: CGFloat, _ t: CGFloat) {
                var p = Path(); p.move(to: CGPoint(x: x, y: y - t))
                p.addCurve(to: CGPoint(x: x, y: y), control1: CGPoint(x: x + t * 0.2, y: y - t * 0.55), control2: CGPoint(x: x + t * 0.24, y: y))
                p.addCurve(to: CGPoint(x: x, y: y - t), control1: CGPoint(x: x - t * 0.24, y: y), control2: CGPoint(x: x - t * 0.2, y: y - t * 0.55))
                ctx.fill(p, with: .color(Color(dark ? 0x17403F : 0x2A9A7C)))
            }
            func cottage(_ x: CGFloat, _ y: CGFloat, _ u: CGFloat, flip: Bool) {
                var c = ctx
                c.translateBy(x: x, y: y); c.scaleBy(x: (flip ? -u : u) / 100, y: u / 100)
                let p = Pen(ctx: c), wall = Color(dark ? 0xB9C3D6 : 0xFFFDF7), side = Color(dark ? 0x8E9BB5 : 0xE9EEF0)
                let roof = Color(dark ? 0xB4553F : 0xF0704C), eave = Color(dark ? 0x8F4032 : 0xD95A38), lit = Color(0xFFD25C), door = Color(dark ? 0x22405F : 0x2A7FA8)
                p.box(-38, -84, 11, 26, wall)
                p.fill("M-60 -38 L2 -38 L2 0 L-60 0 Z", side)
                p.fill("M-68 -36 L-44 -74 L26 -74 L2 -36 Z", roof)
                p.fill("M0 0 L0 -40 L27 -74 L54 -40 L54 0 Z", wall)
                p.line("M-3 -35 L27 -74 L57 -35", eave, 6)
                p.fill("M18 0 L18 -20 C18 -33 36 -33 36 -20 L36 0 Z", door)
                p.box(-46, -27, 12, 13, lit, r: 1); p.box(-24, -27, 12, 13, lit, r: 1); p.dot(27, -49, 5.5, lit)
            }
            let u = min(land * 0.36, w * 0.19), ground = top + land * 0.50
            let left = w * 0.19, right = w * 0.82
            tree(left - u * 0.62, ground + 6, u * 1.2); tree(left - u * 0.86, ground + 6, u * 0.85)
            tree(right + u * 0.60, ground + 6, u * 1.1); tree(right + u * 0.82, ground + 6, u * 0.75)
            cottage(left, ground + 4, u, flip: false)
            cottage(right, ground + 4, u * 0.92, flip: true)
            ridge([0.505, 0.50, 0.50, 0.57, 0.64, 0.57, 0.50, 0.50, 0.505], (0x5CC795, 0x8BDCA6), (0x1D4E54, 0x1F5A58))

            /// A path that widens as it comes closer. Both lead to the same place.
            func path(_ a: CGPoint, _ c1: CGPoint, _ c2: CGPoint, _ b: CGPoint) {
                var l: [CGPoint] = [], r: [CGPoint] = []
                for i in 0...60 {
                    let t = CGFloat(i) / 60, q = 1 - t
                    let x = q * q * q * a.x + 3 * q * q * t * c1.x + 3 * q * t * t * c2.x + t * t * t * b.x
                    let y = q * q * q * a.y + 3 * q * q * t * c1.y + 3 * q * t * t * c2.y + t * t * t * b.y
                    let half = u * (0.05 + 0.20 * t * t)
                    l.append(CGPoint(x: x - half, y: y)); r.append(CGPoint(x: x + half, y: y))
                }
                var p = Path(); p.addLines(l + r.reversed()); p.closeSubpath()
                ctx.fill(p, with: .color(Color(dark ? 0x7D9499 : 0xFFF6DF)))
            }
            func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: w * x, y: top + land * y) }
            let meet = at(0.5, 1.02)
            path(CGPoint(x: left + u * 0.27, y: ground + 3), at(0.17, 0.74), at(0.56, 0.70), meet)
            path(CGPoint(x: right - u * 0.25, y: ground + 3), at(0.90, 0.72), at(0.50, 0.74), meet)
            ridge([0.80, 0.86, 1.0, 1.1, 1.1, 1.1, 1.0, 0.84, 0.78], (0x3FB58A, 0x46BC8C), (0x194549, 0x183F44))
        }
        .accessibilityHidden(true)
    }
}
