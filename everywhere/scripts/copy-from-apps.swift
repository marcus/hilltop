import Foundation

// Stands in for the parts of SwiftUI that the icons are drawn with, and writes SVG instead of drawing.
// The files beside it are the Mac app's own.

struct Color {
    let hex: String, alpha: Double
    init(_ hex: UInt32, _ alpha: Double = 1) { self.hex = String(format: "#%06x", hex); self.alpha = alpha }
    private init(hex: String, alpha: Double) { self.hex = hex; self.alpha = alpha }
    func opacity(_ a: Double) -> Color { Color(hex: hex, alpha: alpha * a) }
    func paint(_ what: String) -> String { "\(what)=\"\(hex)\"" + (alpha < 1 ? " \(what)-opacity=\"\(n(alpha))\"" : "") }
}
struct Gradient { let colors: [Color] }
struct Path { let rect: CGRect; init(_ rect: CGRect) { self.rect = rect } }
enum Shading { case color(Color), linearGradient(Gradient, startPoint: CGPoint, endPoint: CGPoint) }
final class GraphicsContext {
    var svg = ""
    func fill(_ path: Path, with shading: Shading) {
        let r = path.rect, box = "<path d=\"M\(n(r.minX)) \(n(r.minY))H\(n(r.maxX))V\(n(r.maxY))H\(n(r.minX))Z\""
        switch shading {
        case .color(let c): svg += "\(box) \(c.paint("fill"))/>"
        case .linearGradient(let g, let a, let b):
            let stops = g.colors.enumerated().map { "<stop offset=\"\(n(Double($0) / Double(max(1, g.colors.count - 1))))\" \($1.paint("stop-color"))/>" }.joined()
            svg += "<linearGradient id=\"g\" gradientUnits=\"userSpaceOnUse\" x1=\"\(n(a.x))\" y1=\"\(n(a.y))\" x2=\"\(n(b.x))\" y2=\"\(n(b.y))\">\(stops)</linearGradient>\(box) fill=\"url(#g)\"/>"
        }
    }
}
struct Pen {
    let ctx: GraphicsContext
    func fill(_ d: String, _ c: Color) { ctx.svg += "<path d=\"\(short(d))\" \(c.paint("fill"))/>" }
    func line(_ d: String, _ c: Color, _ w: CGFloat) { ctx.svg += "<path d=\"\(short(d))\" fill=\"none\" \(c.paint("stroke")) stroke-width=\"\(n(w))\" stroke-linecap=\"round\" stroke-linejoin=\"round\"/>" }
    func soft(_ d: String, _ c: Color, _ r: CGFloat = 4) { fill(d, c); line(d, c, r) }
    func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ c: Color) { ctx.svg += "<circle cx=\"\(n(x))\" cy=\"\(n(y))\" r=\"\(n(r))\" \(c.paint("fill"))/>" }
    func oval(_ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat, _ c: Color, turn: Double = 0, about: CGPoint? = nil) {
        let o = about ?? CGPoint(x: x, y: y)
        ctx.svg += "<ellipse cx=\"\(n(x))\" cy=\"\(n(y))\" rx=\"\(n(rx))\" ry=\"\(n(ry))\" \(c.paint("fill"))" + (turn == 0 ? "" : " transform=\"rotate(\(n(turn)) \(n(o.x)) \(n(o.y)))\"") + "/>"
    }
    func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ c: Color, r: CGFloat = 0) {
        ctx.svg += "<rect x=\"\(n(x))\" y=\"\(n(y))\" width=\"\(n(w))\" height=\"\(n(h))\"" + (r > 0 ? " rx=\"\(n(r))\"" : "") + " \(c.paint("fill"))/>"
    }
}
public struct Member { public enum Kind: String, Sendable { case person, agent } }

func n(_ x: Double) -> String { let s = String(format: "%.2f", x); return s.contains(".") ? String(s.reversed().drop { $0 == "0" }.drop { $0 == "." }.reversed()) : s }
func short(_ d: String) -> String {
    d.split(separator: " ").map { word in
        let letter = word.first!.isLetter ? String(word.first!) : "", rest = word.dropFirst(letter.count)
        return letter + (rest.isEmpty ? "" : n(Double(rest)!))
    }.joined(separator: " ")
}

/// The outline of `MemberOutline`: a circle for a person, four lobes for an agent.
let outline = [
    "person": "<circle cx=\"50\" cy=\"50\" r=\"49\"/>",
    "agent": "<circle cx=\"28.5\" cy=\"28.5\" r=\"27.5\"/><circle cx=\"71.5\" cy=\"28.5\" r=\"27.5\"/><circle cx=\"28.5\" cy=\"71.5\" r=\"27.5\"/><circle cx=\"71.5\" cy=\"71.5\" r=\"27.5\"/><path d=\"M28.5 14h43v72h-43zM14 28.5h72v43h-72z\"/>",
]

struct Drawn: Encodable { let name, kind, subject: String, hue: Int, svg: String }
struct Picked: Encodable { let kind, id: String, taken: [String], usual, icon: String }
/// Where a bird sings from, and which way.
struct Beak: Encodable { let x, y, angle: Double }
struct Icons: Encodable { let outline: [String: String], unknown: String, all: [Drawn], picks: [Picked], beaks: [String: Beak] }
func draw(_ paint: (GraphicsContext) -> Void) -> String { let ctx = GraphicsContext(); paint(ctx); return ctx.svg }

let theme = try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8), out = CommandLine.arguments[2]
let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes, .prettyPrinted]

// The palette is plain hex in the source, so it is read from there.
func palette(_ name: String) -> [String: String] {
    let start = theme.range(of: "static let \(name) = Theme(")!.upperBound, end = theme[start...].firstIndex(of: ")")!
    return Dictionary(uniqueKeysWithValues: theme[start..<end].split(separator: ",").map { part in
        let kv = part.split(separator: ":").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        return (kv[0], "#" + kv[1].dropFirst(2).lowercased())
    })
}
/// The colors behind the letters of groups, in their order.
func tiles() -> [String] {
    let start = theme.range(of: "static let tiles:")!.upperBound, open = theme[start...].range(of: "= [")!.upperBound, end = theme[open...].firstIndex(of: "]")!
    return theme[open..<end].matches(of: #/0x([0-9A-Fa-f]{6})/#).map { "#" + $0.1.lowercased() }
}
func tileNames() -> [String] {
    let start = theme.range(of: "static let tileNames = [")!.upperBound, end = theme[start...].firstIndex(of: "]")!
    return theme[start..<end].matches(of: #/"(\w+)"/#).map { String($0.1) }
}
struct Colors: Encodable { let light, dark: [String: String], tiles, tileNames: [String] }
try encoder.encode(Colors(light: palette("light"), dark: palette("dark"), tiles: tiles(), tileNames: tileNames())).write(to: URL(fileURLWithPath: out + "/clear-day.json"))

let all = IconCatalog.all.map { e in Drawn(name: e.name, kind: e.kind.rawValue, subject: e.subject, hue: e.hue.rawValue, svg: draw(e.paint)) }
// Some choices the app makes, to test that the screens make the same ones.
let picks = ["Robin", "Sam", "Lee", "Wren", "Zoë 🏎️", "s1/"].flatMap { id in
    [(Member.Kind.person, [String](), ""), (.agent, [], ""), (.person, ["bird-1", "bird-14", "sky-3"], "bird-1"), (.person, ["bird-2"], "bird-9")].map { kind, taken, usual in
        Picked(kind: kind.rawValue, id: id, taken: taken, usual: usual, icon: IconCatalog.pick(for: kind, id: id, usual: usual.isEmpty ? nil : usual, taken: taken))
    }
}
let beaks = Dictionary(uniqueKeysWithValues: BirdArt.allCases.map { ($0.rawValue, Beak(x: $0.beak.x, y: $0.beak.y, angle: $0.beak.angle)) })
try encoder.encode(Icons(outline: outline, unknown: draw { IconCatalog.paint("", in: $0) }, all: all, picks: picks, beaks: beaks)).write(to: URL(fileURLWithPath: out + "/icons.json"))
