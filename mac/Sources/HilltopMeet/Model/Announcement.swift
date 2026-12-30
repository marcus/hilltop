import Foundation

extension Message {
    /// It shows as a card in place of its words.
    var isCard: Bool { question != nil || announcement != nil || invitation != nil }
    /// What it asks someone into, and who asks.
    var askedInto: String { invitation.flatMap { $0.title.isEmpty ? nil : $0.title } ?? "a chat" }
    func asks(in chat: Chat) -> String {
        from?.isMe == true ? "You invited \(chat.others.first { $0.kind == .person }?.name ?? "someone")" : "\(from?.name ?? "Someone") invited you"
    }
    /// What VoiceOver says of its card.
    func introduced(in chat: Chat) -> String? { question?.introduced ?? announcement?.introduced ?? (invitation == nil ? nil : "\(asks(in: chat)) to \(askedInto)") }
}

/// The way into a group, sent to one person in the chat you have with them.
public struct GroupInvitation: Codable, Equatable, Sendable {
    public var title: String, group: ChatGroup.ID, url: String
    /// Its first chat, once you're in it.
    public var chat: Chat.ID?
}

/// News on a card: a picture, a headline, a few words and one button. The message's text says the same in words.
public struct Announcement: Codable, Equatable, Sendable {
    /// Opens a page, and nothing else.
    public struct Link: Codable, Equatable, Sendable {
        public var text: String, url: String
        /// The site it really leads to.
        public var host: String
        var page: URL? { URL(string: url).flatMap { ["http", "https"].contains($0.scheme?.lowercased()) ? $0 : nil } }
    }
    public var title: String
    /// Markdown.
    public var body: String?
    /// One of the message's files.
    public var picture: Attachment.ID?
    public var button: Link?
    public init(title: String, body: String? = nil, picture: Attachment.ID? = nil, button: Link? = nil) { self.title = title; self.body = body; self.picture = picture; self.button = button }

    /// What VoiceOver says of it.
    var introduced: String { [title, body.map(MessageBlock.spoken)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ". ") }
    var printable: Announcement {
        Announcement(title: title.printable(), body: body?.printable(lines: true), picture: picture, button: button.map { Link(text: $0.text.printable(), url: $0.url.printable(), host: $0.host.printable()) })
    }
}
