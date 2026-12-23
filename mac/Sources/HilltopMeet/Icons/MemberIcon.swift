import SwiftUI

/// A member's icon. A circle is a person and a four-lobed tile is an agent, whatever is drawn inside.
struct MemberIcon: View {
    let name: String
    let kind: Member.Kind
    let size: CGFloat

    init(_ member: Member, in chat: Chat, size: CGFloat) {
        self.init(name: member.icon ?? chat.icons[member.id] ?? "", kind: member.kind, size: size)
    }
    init(name: String, kind: Member.Kind, size: CGFloat) { self.name = name; self.kind = kind; self.size = size }

    var body: some View {
        Canvas { ctx, s in
            ctx.scaleBy(x: s.width / 100, y: s.height / 100)
            ctx.clip(to: MemberOutline(kind: kind).path(in: CGRect(x: 0, y: 0, width: 100, height: 100)))
            IconCatalog.paint(name, in: ctx)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct MemberOutline: Shape {
    let kind: Member.Kind

    func path(in rect: CGRect) -> Path {
        var p = Path()
        switch kind {
        case .person: p.addEllipse(in: CGRect(x: 1, y: 1, width: 98, height: 98))
        case .agent:
            for x in [28.5, 71.5] { for y in [28.5, 71.5] { p.addEllipse(in: CGRect(x: x - 27.5, y: y - 27.5, width: 55, height: 55)) } }
            p.addRect(CGRect(x: 28.5, y: 14, width: 43, height: 72))
            p.addRect(CGRect(x: 14, y: 28.5, width: 72, height: 43))
        }
        return p.applying(CGAffineTransform(translationX: rect.minX, y: rect.minY).scaledBy(x: rect.width / 100, y: rect.height / 100))
    }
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
