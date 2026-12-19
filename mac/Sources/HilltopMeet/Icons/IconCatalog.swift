import SwiftUI

/// The one place that turns an icon's short name into a drawing.
///
/// Names travel between computers, drawings don't. To change the artwork, change the entries here.
/// `paint` gets a 100 by 100 square and can draw anything, including an image. The outline that
/// tells a person from an agent belongs to `MemberIcon`.
public enum IconCatalog {
    public struct Entry: Identifiable, Sendable {
        public let name: String
        public let kind: Member.Kind
        /// What it shows and its main color. Only used to keep members of one chat apart.
        let subject: String, hue: Hue
        let paint: @Sendable (GraphicsContext) -> Void
        public var id: String { name }
        /// For VoiceOver, such as “blue owl”.
        var description: String { "\(hue) \(subject)" }
    }

    /// In order around the wheel, so neighbors are the ones easily confused.
    enum Hue: Int, CaseIterable {
        case coral, orange, yellow, green, mint, teal, blue, navy, violet, pink

        func isNeighbor(of other: Hue) -> Bool {
            let gap = abs(rawValue - other.rawValue)
            return gap == 1 || gap == Hue.allCases.count - 1
        }
    }

    public static let all: [Entry] = birds + sky
    private static let byName = Dictionary(uniqueKeysWithValues: all.map { ($0.name, $0) })

    public static func entry(named name: String) -> Entry? { byName[name] }

    /// Draws an icon, or a plain hill for a name this version doesn't know.
    static func paint(_ name: String, in ctx: GraphicsContext) {
        if let entry = byName[name] { entry.paint(ctx) } else { paintUnknown(ctx) }
    }

    /// Chooses an icon for someone joining a chat. Keeps the one they usually have if nobody there is
    /// using it. Otherwise prefers a color and a subject nobody has. Repeats only once every icon is taken.
    public static func pick(for kind: Member.Kind, id: String, usual: String? = nil, taken: [String]) -> String {
        if let usual, entry(named: usual)?.kind == kind, !taken.contains(usual) { return usual }
        let others = taken.compactMap { byName[$0] }
        func clash(_ e: Entry) -> Int {
            others.reduce(0) { sum, other in
                sum + (other.name == e.name ? 1000 : 0) + (other.hue == e.hue ? 30 : 0) + (other.subject == e.subject ? 25 : 0)
                    + (other.hue.isNeighbor(of: e.hue) ? 4 : 0)
            }
        }
        return all.filter { $0.kind == kind }
            .min { (clash($0), stableHash(id + $0.name)) < (clash($1), stableHash(id + $1.name)) }!.name
    }

    /// For a member who has no icon. It stays the same as others come and go, unless someone has that very one.
    static func standIn(for kind: Member.Kind, id: String, taken: [String]) -> String {
        let own = pick(for: kind, id: id, taken: [])
        return taken.contains(own) ? pick(for: kind, id: id, taken: taken) : own
    }

    /// The same on every computer and in every version, unlike Swift's Hasher. FNV-1a, then Murmur3's finalizer.
    private static func stableHash(_ s: String) -> UInt64 {
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        h = (h ^ (h >> 33)) &* 0xff51afd7ed558ccd
        h = (h ^ (h >> 33)) &* 0xc4ceb9fe1a85ec53
        return h ^ (h >> 33)
    }

    private static func paintUnknown(_ ctx: GraphicsContext) {
        let p = Pen(ctx: ctx)
        p.box(0, 0, 100, 100, Color(0xC3D0DD)); p.dot(64, 38, 11, Color(0xF5F8FB))
        p.fill("M0 72 C22 50 44 52 62 66 C76 76 90 72 100 66 L100 100 L0 100 Z", Color(0x7F93A8))
    }

    // MARK: Entries

    /// Every bird in every color, ordered so that neighboring numbers share neither.
    private static let birds: [Entry] = {
        let art = BirdArt.allCases, colors: [(Hue, UInt32, [(body: UInt32, wing: UInt32, beak: UInt32)])] = [
            (.blue, 0x8CCBFF, [(0xFFF6E2, 0x2B66B8, 0xF07A2C), (0x1F7A5C, 0xD9A15C, 0xFFC94A)]),
            (.coral, 0xFFA38F, [(0x5B2E83, 0x3D1C5E, 0xFFE08A), (0xFFFBF0, 0x9E2F4B, 0x9E2F4B)]),
            (.mint, 0xA5E3CC, [(0xD8452F, 0x93261C, 0xFFA62B), (0xFFFBF0, 0x5B4FC0, 0xF07A2C)]),
            (.violet, 0xC9BBFF, [(0xFFF3C9, 0xEE8A3C, 0xE8622C), (0xD93F72, 0x8F2450, 0xFFA62B)]),
            (.yellow, 0xFFD45C, [(0x2458A6, 0x16396F, 0xC8402F), (0xC4552F, 0x7C2F1E, 0xFFF0C2)]),
            (.teal, 0x6FD0D2, [(0xFFFBF0, 0x24478F, 0xE8622C), (0xC23A63, 0x7E1F40, 0xFFD45C)]),
            (.pink, 0xFFB3CF, [(0x253A66, 0x2F86E0, 0xFFA62B), (0x1B8A80, 0x0F5C5A, 0xFFA62B)]),
            (.green, 0xB9DE8A, [(0xFFFBF0, 0xC8502F, 0xE8622C), (0x37418C, 0x232B63, 0xFFC94A)]),
            (.orange, 0xFFB76B, [(0xFFFBF0, 0x1F3B66, 0xD9482B), (0x1E6F9E, 0x124866, 0xFFF0C2)])]
        return (0..<art.count * colors.count).map { i in
            let a = art[i % art.count], (hue, background, plumages) = colors[i % colors.count], p = plumages[(i / colors.count) % plumages.count]
            return Entry(name: "bird-\(i + 1)", kind: .person, subject: a.rawValue, hue: hue) {
                a.paint($0, background: background, body: p.body, wing: p.wing, beak: p.beak)
            }
        }
    }()

    /// Things in the sky, ordered the same way.
    private static let sky: [Entry] = {
        let art = SkyArt.allCases, colors: [(Hue, UInt32, UInt32)] = [
            (.navy, 0x243273, 0x4C62C4), (.pink, 0xA5358F, 0xE77BB9), (.teal, 0x0B7F92, 0x3CC2BE), (.orange, 0xD9531F, 0xFFA23D),
            (.violet, 0x5546CF, 0x8F80F5), (.green, 0x0F7656, 0x45B683), (.coral, 0xDB4468, 0xFF9A74), (.blue, 0x1F73E0, 0x55AEFA)]
        let accents: [UInt32] = [0xFFD95E, 0xFFD95E, 0xA6F0DA, 0xFFB9CC]
        return (0..<40).map { i in
            let a = art[i % art.count], (hue, top, bottom) = colors[i % colors.count], accent = accents[(i / colors.count) % accents.count]
            return Entry(name: "sky-\(i + 1)", kind: .agent, subject: a.rawValue, hue: hue) { a.paint($0, top: top, bottom: bottom, accent: accent) }
        }
    }()
}
