import SwiftUI

/// Under a message with replies: who wrote them, how many there are and when the last one came. Also whether one of yours couldn't be sent.
struct ThreadSummary: View {
    @Environment(\.theme) private var theme
    let chat: Chat, replies: Replies, now: Date
    let open: () -> Void

    var body: some View { Button(action: open) { line }.buttonStyle(.plain).help("Open Thread") }

    /// Where there's little room the count stays, or that one wasn't sent.
    private var line: some View {
        ViewThatFits(in: .horizontal) { row(faces: true, time: true); row(faces: true, time: false); row(faces: false, time: false); row(faces: false, time: false, count: !replies.hasFailed) }
            .frame(minHeight: 24).contentShape(Rectangle())
    }

    private func row(faces: Bool, time: Bool, count: Bool = true) -> some View {
        HStack(spacing: 6) {
            if faces, replies.count > 0 { ThreadFaces(authors: replies.from, chat: chat) }
            if count, replies.count > 0 { Text(replies.label).font(theme.type.secondaryText.weight(replies.isUnread ? .semibold : .medium)).foregroundStyle(Color(theme.accent)) }
            if replies.hasFailed { Text(replies.notSent).font(theme.type.secondaryText.weight(.medium)).foregroundStyle(Color(theme.alert)) }
            if time { Text(ChatTime.brief(Date(milliseconds: replies.lastAt), now: now)).font(theme.type.detail).foregroundStyle(Color(theme.secondary)) }
            if replies.isUnread { Circle().fill(Color(theme.accent)).frame(width: 8, height: 8) }
        }
        .lineLimit(1).fixedSize()
    }
}

/// At the end of the chat, so that nobody misses an answer because it went in a thread.
struct NewReplies: View {
    @Environment(\.theme) private var theme
    /// The thread's first message.
    let first: Message
    let chat: Chat, now: Date, open: () -> Void
    #if os(macOS)
    private static let height: CGFloat = 24
    #else
    private static let height: CGFloat = 44
    #endif

    var body: some View {
        Button(action: open) {
            // Where there's little room, what's new stays.
            ViewThatFits(in: .horizontal) { row(words, faces: true, rest: true); row(words, faces: true); row(news) }
                .lineLimit(1).frame(minHeight: Self.height).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help("Open Thread").accessibilityLabel("\(words), \(first.text.isEmpty ? first.gist : MessageBlock.spoken(first.text))").accessibilityHint("Opens the thread")
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ text: String, faces: Bool = false, rest: Bool = false) -> some View {
        HStack(spacing: 6) {
            if faces { ThreadFaces(authors: others, chat: chat) }
            Text(text).font(theme.type.secondaryText.weight(.semibold)).foregroundStyle(Color(theme.accent)).layoutPriority(1)
            if rest {
                Text(first.gist).font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary)).frame(minWidth: 60, idealWidth: 60, alignment: .leading)
                Text(ChatTime.brief(Date(milliseconds: first.replies?.lastAt ?? first.at), now: now)).font(theme.type.detail).foregroundStyle(Color(theme.secondary)).fixedSize()
            }
            Circle().fill(Color(theme.accent)).frame(width: 8, height: 8)
        }
    }

    private var others: [Author] { (first.replies?.from ?? []).filter { !$0.isMe } }
    private var news: String {
        let new = first.replies?.unread ?? 1
        return new == 1 ? (others.first?.name ?? "Someone") + " replied" : "\(new) new replies"
    }
    var words: String {
        // Someone going on in a thread of their own. Its first words come next.
        if first.replies?.unread ?? 1 == 1, let one = others.first, one.id == first.from?.id { return news }
        return news + " to " + (first.from?.isMe == true ? "you" : first.from?.name ?? "a message")
    }
}

private struct ThreadFaces: View {
    let authors: [Author], chat: Chat
    var body: some View { HStack(spacing: 3) { ForEach(atOnce: authors) { MemberIcon(author: $0, in: chat, size: 16) } } }
}

extension MemberIcon {
    /// What someone has now, or the icon they left with.
    init(author: Author?, in chat: Chat?, size: CGFloat) {
        self.init(name: author.flatMap { chat?.icons[$0.id] ?? $0.icon } ?? "", kind: author?.agent == nil ? .person : .agent, size: size,
                  picture: author.flatMap { one in chat?.members.first { $0.id == one.id }?.picture })
    }
}
