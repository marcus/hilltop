import SwiftUI

/// Things in the sky, drawn in a 100 by 100 square.
enum SkyArt: String, CaseIterable {
    case sun, moon, planet, star, comet, cloud, rainbow, kite, balloon, constellation

    func paint(_ ctx: GraphicsContext, top: UInt32, bottom: UInt32, accent: UInt32) {
        ctx.fill(Path(CGRect(x: 0, y: 0, width: 100, height: 100)), with: .linearGradient(
            Gradient(colors: [Color(top), Color(bottom)]), startPoint: CGPoint(x: 50, y: 0), endPoint: CGPoint(x: 50, y: 110)))
        let p = Pen(ctx: ctx), cream = Color(0xFFFBF0), accentColor = Color(accent)
        switch self {
        case .sun:
            for i in 0..<8 { p.oval(50, 21, 4.4, 8, cream, turn: Double(i) * 45, about: CGPoint(x: 50, y: 50)) }
            p.dot(50, 50, 17, accentColor)
        case .moon:
            p.fill("M60 15 C36 18 21 37 24 57 C27 77 50 89 74 76 C56 74 45 61 45 45 C45 32 51 21 60 15 Z", cream)
            p.dot(70, 39, 5.5, accentColor)
        case .planet:
            let ring = "M16 62 C10 72 34 68 56 55 C78 42 94 28 84 26"
            p.line("M84 26 C76 22 58 30 44 38 C28 47 18 56 16 62", accentColor, 6)
            p.dot(50, 46, 22, cream)
            p.line(ring, accentColor, 6)
        case .star:
            var d = ""
            for i in 0..<10 {
                let r = i % 2 == 0 ? 33.0 : 16.0, a = Double(i) * .pi / 5 - .pi / 2
                d += "\(i == 0 ? "M" : "L")\(50 + r * cos(a)) \(52 + r * sin(a)) "
            }
            p.soft(d + "Z", accentColor, 8)
        case .comet:
            p.line("M56 46 L20 80", cream, 9); p.line("M52 31 L27 53", cream.opacity(0.75), 6); p.line("M70 51 L50 77", cream.opacity(0.75), 6)
            p.dot(66, 36, 17, accentColor)
        case .cloud:
            p.dot(64, 37, 17, accentColor)
            p.dot(34, 60, 15, cream); p.dot(52, 52, 19, cream); p.dot(69, 62, 13, cream); p.box(30, 58, 42, 17, cream, r: 8)
        case .rainbow:
            func arch(_ r: CGFloat, _ c: Color) { p.line("M\(50 - r) 70 C\(50 - r) \(70 - r * 1.34) \(50 + r) \(70 - r * 1.34) \(50 + r) 70", c, 9.5) }
            arch(34, cream); arch(22.5, accentColor); arch(11, cream)
        case .kite:
            p.line("M42 66 C34 74 46 80 34 88", cream, 3.5)
            p.soft("M58 14 L80 38 L42 66 L32 30 Z", cream, 4)
            p.fill("M58 14 L80 38 L50 36 Z", accentColor); p.fill("M50 36 L42 66 L32 30 Z", accentColor)
        case .balloon:
            p.line("M41 66 L44 76 M59 66 L56 76", cream, 2.5)
            p.fill("M50 12 C71 12 80 26 78 41 C76 54 63 60 58 68 L42 68 C37 60 24 54 22 41 C20 26 29 12 50 12 Z", cream)
            p.fill("M50 12 C62 18 64 50 54 68 L46 68 C36 50 38 18 50 12 Z", accentColor)
            p.box(42, 75, 16, 12, accentColor, r: 3)
        case .constellation:
            p.line("M18 34 L36 28 L48 41 L60 49 L56 69 L79 73 L83 52 L60 49", cream.opacity(0.8), 3.4)
            for (x, y) in [(18, 34), (36, 28), (48, 41), (56, 69), (79, 73), (83, 52)] { p.dot(CGFloat(x), CGFloat(y), 5.6, cream) }
            p.dot(60, 49, 8, accentColor)
        }
    }
}
