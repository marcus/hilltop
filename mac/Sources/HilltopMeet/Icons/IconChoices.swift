import SwiftUI

/// What there is to choose from besides a picture.
enum IconChoices {
    /// Drawn ones for a person. Others in the chat already have the `taken` ones, and none is current while there is a picture in its place.
    case drawn(taken: Set<String> = [], current: String?)
    /// A group's letters on every color.
    case letters(ChatGroup)

    static func own(in room: Chat) -> IconChoices { .drawn(taken: Set(room.others.compactMap(\.icon)), current: room.me?.picture == nil ? room.me?.icon : nil) }
    var shape: IconShape { if case .letters = self { .group } else { .person } }
}

@MainActor extension ChatGroup {
    /// As VoiceOver says it.
    var iconName: String { icon?.picture == nil ? colorName.capitalized : "Picture" }
    var colorName: String { icon?.color ?? Theme.tileNames[Theme.tiles.firstIndex(of: LetterTile.color(of: self)) ?? 0] }
}

/// One button for each, for a grid.
struct IconChoiceButtons: View {
    @Environment(\.theme) private var theme
    let choices: IconChoices, size: CGFloat
    let choose: (String) -> Void
    var body: some View {
        switch choices {
        case .drawn(let taken, let current):
            ForEach(IconCatalog.all.filter { $0.kind == .person && !taken.contains($0.name) }) { e in
                button(e.name, says: e.description, current: e.name == current) { MemberIcon(name: e.name, kind: e.kind, size: size) }
            }
        case .letters(let group):
            ForEach(Array(zip(Theme.tileNames, Theme.tiles)), id: \.0) { name, color in
                button(name, says: name.capitalized, current: group.icon?.picture == nil && name == group.colorName) { LetterTile(group.title, size: size, color: color) }
            }
        }
    }
    private func button(_ name: String, says: String, current: Bool, @ViewBuilder icon: () -> some View) -> some View {
        Button { choose(name) } label: {
            icon().padding(ring + 1).overlay { if current { choices.shape.strokeBorder(Color(theme.accent), lineWidth: ring) } }.contentShape(choices.shape)
        }
        .buttonStyle(.plain).accessibilityLabel(says).accessibilityAddTraits(current ? .isSelected : [])
    }
    #if os(macOS)
    private var ring: CGFloat { 2.5 }
    #else
    private var ring: CGFloat { 3 }
    #endif
}
