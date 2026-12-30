import ImageIO
import SwiftUI

/// A member's icon, or the picture they have in its place. A circle is a person and a four-lobed tile is an agent, whatever is inside.
struct MemberIcon: View {
    @Environment(\.theme) private var theme
    let name: String
    let kind: Member.Kind
    let size: CGFloat
    /// Where the picture is. The icon is drawn until there is one.
    let picture: String?

    init(_ member: Member, in chat: Chat, size: CGFloat) {
        self.init(name: member.icon ?? chat.icons[member.id] ?? "", kind: member.kind, size: size, picture: member.picture)
    }
    init(name: String, kind: Member.Kind, size: CGFloat, picture: String? = nil) { self.name = name; self.kind = kind; self.size = size; self.picture = picture }

    var body: some View {
        if let picture, let image = Portraits.at(picture, size: size) {
            Image(decorative: image, scale: 1).resizable().interpolation(.high).scaledToFill()
                .frame(width: size, height: size)
                .modifier(PictureEdge(shape: MemberOutline(kind: kind), size: size)).accessibilityHidden(true)
        } else { drawn }
    }

    private var drawn: some View {
        Canvas { ctx, s in
            ctx.scaleBy(x: s.width / 100, y: s.height / 100)
            ctx.clip(to: MemberOutline(kind: kind).path(in: CGRect(x: 0, y: 0, width: 100, height: 100)))
            IconCatalog.paint(name, in: ctx)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The pictures people and agents have, ready to draw. A file never changes, so neither does what it's kept under.
@MainActor enum Portraits {
    private static let kept: NSCache<NSString, CGImage> = { let all = NSCache<NSString, CGImage>(); all.totalCostLimit = 32_000_000; return all }()

    /// Small ones come from a smaller copy, which looks better and takes less room.
    static func at(_ path: String, size: CGFloat) -> CGImage? {
        guard !path.isEmpty else { return nil }
        let side = size <= 42 ? 128 : 512, key = "\(side) \(path)" as NSString
        if let image = kept.object(forKey: key) { return image }
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceShouldCacheImmediately: true,
                                                                          kCGImageSourceThumbnailMaxPixelSize: side] as [CFString: Any] as CFDictionary) else { return nil }
        kept.setObject(image, forKey: key, cost: image.bytesPerRow * image.height)
        return image
    }
}

/// A dark photo has an edge on a dark page, and a bright one on a bright page. Half of the line is cut off.
struct PictureEdge<Outline: Shape>: ViewModifier {
    @Environment(\.theme) private var theme
    let shape: Outline, size: CGFloat
    func body(content: Content) -> some View { content.overlay { shape.stroke(Color(theme.ink).opacity(0.22), lineWidth: size < 28 ? 1.5 : 2) }.clipShape(shape) }
}

/// What an icon is seen in: a circle for a person, a rounded square for a group.
struct IconShape: InsettableShape {
    static let person = IconShape(isSquare: false), group = IconShape(isSquare: true)
    let isSquare: Bool
    private var inset: CGFloat = 0
    private init(isSquare: Bool) { self.isSquare = isSquare }

    func path(in rect: CGRect) -> Path {
        let inside = rect.insetBy(dx: inset, dy: inset)
        return isSquare ? RoundedRectangle(cornerRadius: max(rect.width * 0.28 - inset, 0), style: .continuous).path(in: inside) : Path(ellipseIn: inside)
    }
    func inset(by amount: CGFloat) -> IconShape { var shape = self; shape.inset += amount; return shape }
}

struct MemberOutline: Shape {
    let kind: Member.Kind

    func path(in rect: CGRect) -> Path {
        (kind == .person ? Self.circle : Self.lobes).applying(CGAffineTransform(translationX: rect.minX, y: rect.minY).scaledBy(x: rect.width / 100, y: rect.height / 100))
    }

    private static let circle = Path(ellipseIn: CGRect(x: 1, y: 1, width: 98, height: 98))
    /// One line around all four, for a picture's edge.
    private static let lobes: Path = {
        var p = Path(CGRect(x: 28.5, y: 14, width: 43, height: 72)).union(Path(CGRect(x: 14, y: 28.5, width: 72, height: 43)))
        for x in [28.5, 71.5] { for y in [28.5, 71.5] { p = p.union(Path(ellipseIn: CGRect(x: x - 27.5, y: y - 27.5, width: 55, height: 55))) } }
        return p
    }()
}

/// One icon for a chat with one other member, two overlapping for more.
struct ChatIcon: View {
    let chat: Chat
    /// The color behind it, used to keep a gap between the two shapes.
    let behind: Color
    var size: CGFloat = 42
    /// Only these, instead of the first in the chat.
    var faces: [Member]?

    var body: some View {
        let faces = faces ?? chat.faces, k = size / 42
        ZStack {
            if faces.count > 1 {
                MemberIcon(faces[1], in: chat, size: 27 * k).offset(x: 7.5 * k, y: 7.5 * k)
                MemberIcon(faces[0], in: chat, size: 27 * k)
                    .background { MemberOutline(kind: faces[0].kind).fill(behind).frame(width: 31 * k, height: 31 * k) }
                    .offset(x: -7.5 * k, y: -7.5 * k)
            } else if let only = faces.first { MemberIcon(only, in: chat, size: 40 * k) }
        }
        .frame(width: size, height: size)
    }
}
