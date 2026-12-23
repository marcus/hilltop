import SwiftUI

/// Someone has a reply on its way. It is laid out like the message that will take its place: the icon and name stay where they are, and words come where the dots were.
struct ReplyingRow: View {
    @Environment(\.theme) private var theme
    @Environment(\.motion) private var motion
    @Environment(\.offscreen) private var offscreen
    @Environment(\.dynamicTypeSize) private var type
    let chat: Chat, members: [Member]
    let iconSize: CGFloat
    /// The color behind it, used to keep a gap between two icons.
    let behind: Color
    #if os(macOS)
    private static let spacing: CGFloat = 4
    #else
    private static let spacing: CGFloat = 2
    #endif

    var body: some View {
        Group {
            if stacks {
                // The same as a message in very large text.
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .top, spacing: Metrics.gutter) {
                        face
                        VStack(alignment: .leading, spacing: 2) { name(names); if let ownership { quiet(ownership) }; quiet(verb) }
                    }
                    dots
                }
            } else {
                HStack(alignment: .top, spacing: Metrics.gutter) {
                    face
                    VStack(alignment: .leading, spacing: Self.spacing) {
                        ViewThatFits(in: .horizontal) { byline(names, ownership); byline(names); byline(members[0].name, members.count > 1 ? "+\(members.count - 1)" : nil) }.lineLimit(1)
                        dots
                    }.frame(maxWidth: Metrics.measure, alignment: .leading)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // One thing that never changes while the dots move.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.names(members.map(\.label)) + " " + verb).accessibilityAddTraits(.isStaticText)
    }

    private var stacks: Bool {
        #if os(macOS)
        false
        #else
        type.isAccessibilitySize
        #endif
    }
    private var verb: String { members.count == 1 ? "is replying" : "are replying" }
    private var names: String { Self.names(members.map(\.name)) }
    private var ownership: String? { members.count == 1 ? members[0].ownership : nil }

    @ViewBuilder private var face: some View {
        if members.count == 1 { MemberIcon(members[0], in: chat, size: iconSize) } else { ChatIcon(chat: chat, behind: behind, size: iconSize, faces: members) }
    }
    private func byline(_ who: String, _ more: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            name(who)
            // Only a name gets shorter.
            Group { if let more { quiet(more) }; quiet(verb) }.layoutPriority(1)
        }
    }
    private func name(_ who: String) -> some View { Text(who).font(theme.type.name).foregroundStyle(Color(theme.ink)) }
    private func quiet(_ words: String) -> some View { Text(words).font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary)) }

    /// As tall as a line of words.
    private var dots: some View {
        Text(" ").font(theme.type.message).overlay(alignment: .leading) {
            Image(systemName: "ellipsis").font(theme.type.panelTitle).foregroundStyle(Color(theme.secondary)).fixedSize()
                .symbolEffect(.variableColor.iterative, options: .repeating, isActive: !motion.reduced && !offscreen)
        }
    }

    /// Two names and how many more, however many there are.
    static func names(_ all: [String]) -> String {
        let more = all.count - 2
        return more > 0 ? all.prefix(2).joined(separator: ", ") + " and \(more) " + (more == 1 ? "other" : "others") : all.formatted(.list(type: .and))
    }
}
