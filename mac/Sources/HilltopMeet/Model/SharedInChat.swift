import Foundation

/// What Chat Info lists apart from people: everything shared in a chat and its threads, newest first.
public enum SharedKind: String, CaseIterable, Sendable {
    case pictures, files, links
    var title: String { rawValue.capitalized }
}

/// The messages with each, as the command gives them.
public struct SharedMessages: Decodable, Equatable, Sendable {
    public var pictures: [Message], files: [Message], links: [Message]
    subscript(kind: SharedKind) -> [Message] { switch kind { case .pictures: pictures; case .files: files; case .links: links } }
    var printable: SharedMessages { .init(pictures: pictures.map(\.printable), files: files.map(\.printable), links: links.map(\.printable)) }
}

/// One picture, file or link, and the message to go to.
struct SharedItem: Identifiable, Equatable, Sendable {
    enum What: Equatable, Sendable { case file(Attachment), link(NamedLink) }
    let message: Message, what: What
    var id: String { switch what { case .file(let file): message.id + "/" + file.id; case .link(let link): message.id + "/" + link.url.absoluteString } }

    /// Where it is in its message.
    func spot(in m: Message) -> SoughtPart? { switch what { case .file: .files; case .link(let link): SoughtPart.of(link.words, in: m.text) } }

    static func all(_ kind: SharedKind, in messages: [Message]) -> [SharedItem] {
        messages.flatMap { m in
            switch kind {
            case .pictures: m.pictures.map { SharedItem(message: m, what: .file($0)) }
            case .files: (m.files ?? []).filter { !$0.isPicture }.map { SharedItem(message: m, what: .file($0)) }
            // A mail address is someone, not something shared.
            case .links: NamedLink.all(in: m.text).filter { $0.url.scheme?.lowercased() != "mailto" }.map { SharedItem(message: m, what: .link($0)) }
            }
        }
    }
}

/// As much of it as has been read.
struct SharedList: Equatable, Sendable {
    struct Part: Equatable, Sendable {
        var items: [SharedItem] = []
        /// How many messages those are from.
        var read = 0
        /// Older ones come before this position. Nil when there are none.
        var before: Int64?
    }
    static let page = 60
    /// The chat when this was read. Its end isn't enough to go by, since a message further up can be edited or deleted.
    var changed: Int64
    var parts: [SharedKind: Part]
    var kinds: [SharedKind] { SharedKind.allCases.filter { parts[$0]?.items.isEmpty == false } }
    /// “Pictures, Files and Links”, or those there are.
    var title: String {
        let names = kinds.map(\.title)
        return names.count > 1 ? names.dropLast().joined(separator: ", ") + " and " + names.last! : names.first ?? ""
    }

    static func mark(of chat: Chat) -> Int64 { chat.changed ?? chat.head }
    /// The newest of each, away from the main thread. As many as were read before, so that a list someone has gone down stays as long.
    static func newest(in chat: Chat, _ had: SharedList?, from source: any ChatSource) async throws -> SharedList {
        let limit = min(max(page, had?.parts.values.map(\.read).max() ?? 0), 1000)
        let all = try await source.shared(in: chat.id, nil, before: nil, limit: limit)
        var out = SharedList(changed: mark(of: chat), parts: [:])
        for kind in SharedKind.allCases { out.parts[kind] = try await part(kind, all[kind], limit, in: chat.id, from: source) }
        return out
    }
    static func older(_ kind: SharedKind, before: Int64, in chat: Chat.ID, from source: any ChatSource) async throws -> Part {
        try await part(kind, source.shared(in: chat, kind, before: before, limit: page)[kind], page, in: chat, from: source)
    }
    /// The command finds what looks like a link, and some of it is code. So it reads on until there is something to show.
    private static func part(_ kind: SharedKind, _ first: [Message], _ limit: Int, in chat: Chat.ID, from source: any ChatSource) async throws -> Part {
        var messages = first, limit = limit, out = Part()
        while true {
            out.items += SharedItem.all(kind, in: messages); out.read += messages.count
            out.before = messages.count < limit ? nil : messages.last?.pos
            guard out.items.isEmpty, let before = out.before else { return out }
            limit = page
            messages = try await source.shared(in: chat, kind, before: before, limit: limit)[kind]
        }
    }
}

/// A message to go to, wherever it was found.
protocol Destination: Sendable {
    var chat: Chat.ID { get }
    var id: Message.ID { get }
    var pos: Int64? { get }
    var thread: Message.ID? { get }
    var showsInChat: Bool { get }
}
extension Message: Destination {}
extension FoundMessage: Destination { var showsInChat: Bool { inChat } }
/// The question that waits for you in a chat.
struct WaitingQuestion: Destination {
    let chat: Chat.ID, id: Message.ID, pos: Int64?, thread: Message.ID?
    var showsInChat: Bool { thread == nil }
    init?(in c: Chat) {
        guard c.isActive, let asks = c.asks else { return nil }
        chat = c.id; id = asks.message; pos = asks.pos; thread = asks.thread
    }
}

extension ChatStore {
    /// Reads it again when the chat has changed since.
    func refreshShared() {
        guard showsInfo, let chat = selected, !readingShared.contains(chat.id), shared[chat.id]?.changed != SharedList.mark(of: chat) else { return }
        readingShared.insert(chat.id)
        Task { [source] in
            let fresh = try? await SharedList.newest(in: chat, shared[chat.id], from: source)
            readingShared.remove(chat.id)
            guard let fresh, chats.contains(where: { $0.id == chat.id }) else { return }
            shared[chat.id] = fresh
            // Something may have been said meanwhile.
            refreshShared()
        }
    }
    /// On from the oldest one that is listed.
    func loadOlderShared(_ kind: SharedKind, in chat: Chat.ID) {
        guard !readingShared.contains(chat), let before = shared[chat]?.parts[kind]?.before else { return }
        readingShared.insert(chat)
        Task { [source] in
            let more = try? await SharedList.older(kind, before: before, in: chat, from: source)
            readingShared.remove(chat)
            if let more, var part = shared[chat]?.parts[kind], part.before == before {
                part.items += more.items; part.read += more.read; part.before = more.before
                shared[chat]?.parts[kind] = part
            }
            refreshShared()
        }
    }
}
