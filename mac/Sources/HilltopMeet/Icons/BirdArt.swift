import SwiftUI

/// Birds, drawn in a 100 by 100 square.
enum BirdArt: String, CaseIterable {
    case owl, songbird, duck, swallow, heron, toucan, penguin, crested, rooster, puffin, hummingbird

    var facesForward: Bool { self == .owl || self == .penguin }

    /// In the drawing's coordinates. Front-facing birds chirp out across one cheek.
    var beak: (x: CGFloat, y: CGFloat, angle: Double) {
        switch self {
        case .owl: (50, 59, 22)
        case .songbird: (92, 45, -14)
        case .duck: (92, 40, -12)
        case .swallow: (96, 51, -14)
        case .heron: (93, 28, -8)
        case .toucan: (92, 50, -8)
        case .penguin: (50, 53, 22)
        case .crested: (86, 48, -14)
        case .rooster: (91, 35, -14)
        case .puffin: (94, 42, -12)
        case .hummingbird: (96, 24, -24)
        }
    }

    func paint(_ ctx: GraphicsContext, background: UInt32, body bodyHex: UInt32, wing wingHex: UInt32, beak beakHex: UInt32) {
        ctx.fill(Path(CGRect(x: 0, y: 0, width: 100, height: 100)), with: .color(Color(background)))
        let p = Pen(ctx: ctx), ink = Color(0x18263B), cream = Color(0xFFFBF0)
        let body = Color(bodyHex), wing = Color(wingHex), beak = Color(beakHex)
        func eye(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat = 5.5) { p.dot(x, y, r, cream); p.dot(x + r * 0.15, y, r * 0.58, ink) }
        switch self {
        case .owl:
            p.fill("M26 20 C36 25 64 25 74 20 C80 40 80 54 77 66 C72 92 28 92 23 66 C20 54 20 40 26 20 Z", body)
            p.fill("M23 50 C32 56 36 72 33 84 C23 78 20 64 23 50 Z", wing); p.fill("M77 50 C68 56 64 72 67 84 C77 78 80 64 77 50 Z", wing)
            for x in [38.0, 62.0] { p.dot(x, 42, 13, wing); p.dot(x, 42, 9.5, cream); p.dot(x, 42, 5, ink) }
            p.soft("M46 51 L54 51 L50 59 Z", beak, 2)
        case .songbird:
            p.line("M46 76 L44 90 M57 76 L57 90", ink, 3.2)
            p.soft("M32 54 L9 37 L14 62 Z", wing, 4)
            p.soft("M76 38 L92 45 L76 51 Z", beak, 3)
            p.dot(54, 52, 27, body)
            p.fill("M30 50 C42 44 58 50 58 62 C50 74 32 70 30 50 Z", wing); eye(68, 43)
        case .duck:
            p.soft("M70 33 L92 37 L90 43 L70 43 Z", beak, 4)
            p.dot(61, 34, 16, body); p.fill("M12 48 C24 58 38 56 47 46 L74 40 C84 58 80 82 50 82 C26 82 12 70 12 48 Z", body)
            p.fill("M28 60 C42 54 58 56 64 62 C58 76 34 76 28 60 Z", wing); eye(66, 31)
        case .swallow:
            p.fill("M44 54 C38 38 28 24 10 16 C12 36 22 52 38 62 Z", wing); p.fill("M34 62 L6 62 L22 70 L10 86 L42 74 Z", wing)
            p.fill("M26 68 C34 48 54 38 74 38 C88 42 86 62 70 70 C54 78 38 76 26 68 Z", body)
            p.fill("M62 56 C62 36 54 18 38 6 C32 28 36 48 50 62 Z", wing)
            p.soft("M84 46 L96 51 L84 55 Z", beak, 2.5); p.dot(74, 50, 13, body); eye(77, 48, 5)
        case .heron:
            p.line("M40 74 L40 94 M50 74 L50 94", ink, 3.2)
            p.fill("M14 66 C24 46 52 46 64 56 C62 76 34 84 14 66 Z", body); p.fill("M14 66 C26 56 42 56 50 62 C42 74 26 74 14 66 Z", wing)
            p.line("M57 60 C70 50 46 40 56 26", body, 11)
            p.soft("M64 19 L93 28 L64 29 Z", beak, 2.5); p.dot(58, 24, 10.5, body); eye(61, 22, 4.4)
        case .toucan:
            p.fill("M54 22 C76 12 96 26 92 50 C84 42 70 42 56 44 Z", beak); p.fill("M92 50 C94 42 92 34 88 29 C84 32 82 38 83 43 Z", ink)
            p.fill("M58 18 C36 12 22 30 24 54 C25 70 22 80 16 92 L34 90 C56 88 66 70 62 44 Z", body)
            p.fill("M24 50 C40 50 46 66 34 88 L16 92 C22 80 25 70 24 50 Z", wing); eye(50, 32, 6.5)
        case .penguin:
            p.oval(40, 89, 9, 4.5, beak); p.oval(60, 89, 9, 4.5, beak)
            p.oval(24, 58, 6, 18, wing, turn: 18); p.oval(76, 58, 6, 18, wing, turn: -18)
            p.fill("M50 12 C68 12 73 28 74 50 C76 78 70 88 50 88 C30 88 24 78 26 50 C27 28 32 12 50 12 Z", wing)
            p.fill("M50 40 C44 26 32 30 34 44 C30 72 36 82 50 82 C64 82 70 72 66 44 C68 30 56 26 50 40 Z", body)
            p.dot(41, 40, 3.6, ink); p.dot(59, 40, 3.6, ink); p.soft("M45 46 L55 46 L50 53 Z", beak, 2)
        case .crested:
            p.soft("M68 42 L86 48 L70 56 Z", beak, 3)
            p.soft("M44 34 L27 15 L48 20 L62 26 Z", wing, 5)
            p.fill("M52 22 C72 22 80 38 76 54 C74 74 66 88 46 92 L18 96 C26 84 26 72 28 54 C29 36 38 22 52 22 Z", body)
            p.fill("M28 56 C44 54 52 66 44 82 C36 92 26 92 18 96 C26 84 26 72 28 56 Z", wing); eye(62, 42, 6)
        case .rooster:
            p.line("M28 62 C14 56 8 42 12 24 M32 58 C22 50 19 38 23 24 M36 54 C30 46 29 38 33 30", wing, 8.5)
            p.line("M44 80 L44 94 M56 80 L56 94", ink, 3.2)
            p.dot(55, 18, 6, Color(0xE0392F)); p.dot(64, 14, 7, Color(0xE0392F)); p.dot(73, 18, 6, Color(0xE0392F))
            p.fill("M50 32 C50 20 78 20 78 34 C80 48 84 58 78 70 C70 84 38 86 28 70 C22 60 26 50 32 52 C44 54 50 46 50 32 Z", body)
            p.fill("M34 62 C44 56 58 58 62 64 C56 78 38 76 34 62 Z", wing)
            p.soft("M78 30 L91 35 L78 40 Z", beak, 3); p.oval(78, 47, 4, 6, Color(0xE0392F)); eye(68, 32)
        case .puffin:
            p.oval(44, 93, 9, 4, beak); p.oval(60, 93, 9, 4, beak)
            p.fill("M48 12 C66 12 74 24 74 38 C80 56 78 90 50 91 C24 90 20 60 28 40 C30 22 36 12 48 12 Z", wing)
            p.fill("M62 48 C76 58 74 86 54 87 C44 84 44 60 62 48 Z", cream); p.oval(58, 34, 15, 14, cream)
            p.fill("M68 22 C84 20 95 32 94 44 C84 50 74 48 66 46 Z", beak); p.line("M77 25 L75 46", Color(0x2B4A78), 4); eye(56, 33)
        case .hummingbird:
            p.line("M72 34 L96 24", beak, 4)
            p.fill("M40 66 L16 92 L34 90 L48 74 Z", wing)
            p.fill("M54 24 C70 22 78 34 72 46 C66 64 52 78 34 76 C32 58 38 46 46 38 Z", body)
            p.fill("M56 58 C50 38 34 18 8 12 C10 34 26 54 50 66 Z", wing); eye(65, 34, 5)
        }
    }
}
