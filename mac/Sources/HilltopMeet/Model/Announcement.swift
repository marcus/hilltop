import Foundation

extension Message {
    /// It shows as a card in place of its words.
    var isCard: Bool { question != nil || announcement != nil }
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
