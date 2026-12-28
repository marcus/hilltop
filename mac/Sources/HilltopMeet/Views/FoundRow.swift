import SwiftUI

/// A message that a search found: who, when, where, and the words around the match.
struct FoundRow: View {
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var size
    let found: FoundMessage
    /// The chat it is in, for the icon someone has there.
    let chat: Chat?
    var group: String?
    let now: Date

    #if os(macOS)
    private static let icon: CGFloat = 28, gap: CGFloat = 10
    private var stacks: Bool { theme.type.chrome > 1.3 }
    #else
    private static let icon: CGFloat = 36, gap: CGFloat = 12
    private var stacks: Bool { size.isAccessibilitySize }
    #endif

    var body: some View {
        HStack(alignment: .top, spacing: Self.gap) {
            MemberIcon(name: chat?.icons[found.from.id] ?? found.from.icon ?? "", kind: found.from.agent == nil ? .person : .agent, size: Self.icon).padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                if stacks { name; time } else { HStack(alignment: .firstTextBaseline, spacing: 6) { name; Spacer(minLength: 0); time.layoutPriority(1) } }
                Text(place).font(theme.type.detail).foregroundStyle(Color(theme.secondary)).lineLimit(stacks ? 3 : 1)
                if !found.words.isEmpty { Text(words).font(theme.type.secondaryText).lineLimit(stacks ? 5 : 3).fixedSize(horizontal: false, vertical: true) }
                ForEach(found.files ?? [], id: \.self) { file in
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Image(systemName: "paperclip").font(theme.type.smallSymbol).foregroundStyle(Color(theme.secondary))
                        Text(file).font(theme.type.secondaryText.weight(.semibold)).foregroundStyle(Color(theme.ink)).lineLimit(stacks ? 3 : 1).truncationMode(.middle)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(([found.from.isMe ? "You" : found.from.label, place, ChatTime.brief(found.date, now: now), found.line] + (found.files ?? [])).filter { !$0.isEmpty }.joined(separator: ", "))
    }

    private var name: some View {
        Text(found.from.isMe ? "You" : found.from.name).font(theme.type.control.weight(.semibold)).foregroundStyle(Color(theme.ink)).lineLimit(1)
    }
    private var time: some View {
        Text(ChatTime.brief(found.date, now: now)).font(theme.type.detail).foregroundStyle(Color(theme.secondary)).lineLimit(1).fixedSize()
    }
    private var place: String { [chat?.title ?? found.title, group].compactMap { $0 }.joined(separator: ", ") + (found.inChat ? "" : ", in a thread") }
    /// What was found stands out by weight and ink.
    private var words: AttributedString {
        found.words.reduce(into: AttributedString()) { out, part in
            var s = AttributedString(part.text)
            s.foregroundColor = Color(part.match == true ? theme.ink : theme.secondary)
            if part.match == true { s.font = theme.type.secondaryText.weight(.semibold) }
            out += s
        }
    }
}

/// What to say below the chats, when there is something to say about messages.
struct FoundNote: View {
    @Environment(\.theme) private var theme
    let store: ChatStore
    var body: some View {
        if let text { Text(text).font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary)).multilineTextAlignment(.center).frame(maxWidth: .infinity) }
    }
    private var text: String? {
        if let problem = store.searchProblem { return problem }
        guard let found = store.found else { return nil }
        if found.messages.isEmpty { return store.visibleChats.isEmpty ? "Nothing found for “\(store.query)”." : nil }
        return found.more ? "These are the newest. Add a word to find older ones." : nil
    }
}
