import SwiftUI

/// Something that happened, in a few words. When someone started an open chat, its name leads there.
struct EventLine: View {
    @Environment(\.theme) private var theme
    let store: ChatStore, chat: Chat, message: Message, hello: Chat.Hello?

    var body: some View {
        if let hello, let member = chat.members.first(where: { $0.seat == hello.seat && $0.agent == hello.agent }) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { words; greet(member, hello) }.fixedSize()
                VStack(alignment: .leading, spacing: 4) { words; greet(member, hello) }
            }
        } else if let opened = message.opened, let name = message.text.range(of: opened.title, options: .backwards), name.upperBound == message.text.endIndex {
            Button { store.visit(opened, from: message.chat) } label: {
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
        } else { words }
    }

    private var words: some View { Text(message.text).font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary)) }

    private func greet(_ member: Member, _ hello: Chat.Hello) -> some View {
        Button { store.sayHello(hello, in: chat.id) } label: {
            HStack(spacing: 8) {
                MemberIcon(member, in: chat, size: 24)
                Text("Say Hello").font(theme.type.secondaryText.weight(.medium)).foregroundStyle(Color(theme.accent))
            }
            #if os(iOS)
            .frame(minHeight: 44)
            #endif
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel("Say Hello to \(member.name)")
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
