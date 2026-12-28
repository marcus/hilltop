import SwiftUI

/// Something that happened, in a few words. When someone started an open chat, its name leads there.
struct EventLine: View {
    @Environment(\.theme) private var theme
    let message: Message
    let visit: (Message.Opened) -> Void

    var body: some View {
        if let opened = message.opened, let name = message.text.range(of: opened.title, options: .backwards), name.upperBound == message.text.endIndex {
            Button { visit(opened) } label: {
                Text("\(Text(message.text[..<name.lowerBound]).foregroundStyle(Color(theme.secondary)))\(Text(opened.title).fontWeight(.medium).foregroundStyle(Color(theme.accent)))")
                    .font(theme.type.secondaryText).multilineTextAlignment(.leading)
                    #if os(iOS)
                    .padding(.vertical, 12)
                    #endif
                    .contentShape(Rectangle())
                    #if os(iOS)
                    .padding(.vertical, -12)
                    #endif
            }
            .buttonStyle(.plain).accessibilityHint("Looks inside")
        } else { Text(message.text).font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary)) }
    }
}

/// Beside a name to complete. Everyone together has a symbol of their own.
struct MentionIcon: View {
    @Environment(\.theme) private var theme
    let member: Member, chat: Chat, size: CGFloat
    var body: some View {
        if member.isEveryone { Image(systemName: "person.2.fill").font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary)).frame(width: size, height: size).accessibilityHidden(true) }
        else { MemberIcon(member, in: chat, size: size) }
    }
}
