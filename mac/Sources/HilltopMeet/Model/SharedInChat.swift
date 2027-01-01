import Foundation

/// What Chat Info lists apart from people: everything shared in a chat and its threads, newest first.
public enum SharedKind: String, CaseIterable, Sendable {
    case pictures, files, links, decisions
    var title: String { rawValue.capitalized }
}

/// A conclusion in closing order. The position for going there is the original question’s.
struct Decision: Decodable, Identifiable, Equatable, Destination {
    let chat: Chat.ID, id: Message.ID, pos: Int64?, thread: Message.ID?, inChat: Bool
    let closedPos: Int64, at: Int64, title: String, text: String
    var showsInChat: Bool { inChat }
    var conclusion: String { MessageBlock.plainText(text) }
    func detail(_ now: Date, stacked: Bool = false) -> String {
        MessageBlock.plainText(title) + (stacked ? "\n" : " · ") + ChatTime.day(Date(milliseconds: at), now: now)
    }
}

/// The messages with each, as the command gives them.
public struct SharedMessages: Decodable, Equatable, Sendable {
    public var pictures: [Message], files: [Message], links: [Message]
    var decisions: [Decision] = []
    var printable: SharedMessages { .init(pictures: pictures.map(\.printable), files: files.map(\.printable), links: links.map(\.printable), decisions: decisions) }

    func part(_ kind: SharedKind) -> SharedList.Part {
        switch kind {
        case .pictures: return .init(pictures) { m in m.pictures.map { SharedItem(message: m, what: .file($0)) } }
        case .files: return .init(files) { m in (m.files ?? []).filter { !$0.isPicture }.map { SharedItem(message: m, what: .file($0)) } }
        case .links:
            // A mail address is someone, not something shared.
            return .init(links) { m in NamedLink.all(in: m.text).filter { $0.url.scheme?.lowercased() != "mailto" }.map { SharedItem(message: m, what: .link($0)) } }
        case .decisions: return .init(decisions: decisions)
        }
    }
}

/// One picture, file or link, and the message to go to.
struct SharedItem: Identifiable, Equatable, Sendable {
    enum What: Equatable, Sendable { case file(Attachment), link(NamedLink) }
    let message: Message, what: What
    var id: String { switch what { case .file(let file): message.id + "/" + file.id; case .link(let link): message.id + "/" + link.url.absoluteString } }

    /// Where it is in its message.
    func spot(in m: Message) -> SoughtPart? { switch what { case .file: .files; case .link(let link): SoughtPart.of(link.words, in: m.text) } }
}

/// As much of it as has been read.
struct SharedList: Equatable, Sendable {
    struct Part: Equatable, Sendable {
        var items: [SharedItem] = []
        var decisions: [Decision] = []
        var isEmpty: Bool { items.isEmpty && decisions.isEmpty }
        /// How many messages those are from.
        var read = 0
        /// Older ones come before this position. Nil when there are none.
        var before: Int64?

        init(_ messages: [Message], items: (Message) -> [SharedItem]) {
            self.items = messages.flatMap(items); read = messages.count; before = messages.last?.pos
        }
        init(decisions: [Decision] = []) {
            self.decisions = decisions; read = decisions.count; before = decisions.last?.closedPos
        }
        mutating func append(_ more: Part) {
            items += more.items; decisions += more.decisions; read += more.read; before = more.before
        }
    }
    static let page = 60
    /// The chat when this was read. Its end isn't enough to go by, since a message further up can be edited or deleted.
    var changed: Int64
    var parts: [SharedKind: Part]
    /// Only pictures, files and links share a picker.
    var kinds: [SharedKind] { SharedKind.allCases.filter { $0 != .decisions && parts[$0]?.isEmpty == false } }
    var hasDecisions: Bool { parts[.decisions]?.isEmpty == false }
    func title(for page: SharedKind?) -> String { page == .decisions ? SharedKind.decisions.title : title }
    /// “Pictures, Files and Links”, or those there are.
    var title: String {
        let names = kinds.map(\.title)
        return names.count > 1 ? names.dropLast().joined(separator: ", ") + " and " + names.last! : names.first ?? ""
    }

    static func mark(of chat: Chat) -> Int64 { chat.changed ?? chat.head }
    /// The newest of each, away from the main thread. As many as were read before, so that a list someone has gone down stays as long.
    static func newest(in chat: Chat, _ had: SharedList?, from source: any ChatSource) async throws -> SharedList {
        let limit = min(max(page, had?.parts.values.map(\.read).max() ?? 0), 1000)
        let all = try await source.shared(in: chat, nil, before: nil, limit: limit)
        var out = SharedList(changed: mark(of: chat), parts: [:])
        for kind in SharedKind.allCases { out.parts[kind] = try await part(kind, all, limit, in: chat, from: source) }
        return out
    }
    static func older(_ kind: SharedKind, before: Int64, in chat: Chat, from source: any ChatSource) async throws -> Part {
        try await part(kind, source.shared(in: chat, kind, before: before, limit: page), page, in: chat, from: source)
    }
    /// The command finds what looks like a link, and some of it is code. So it reads on until there is something to show.
    private static func part(_ kind: SharedKind, _ first: SharedMessages, _ limit: Int, in chat: Chat, from source: any ChatSource) async throws -> Part {
        var messages = first, limit = limit, out = Part()
        while true {
            let next = messages.part(kind)
            out.append(next)
            if next.read < limit { out.before = nil }
            guard out.isEmpty, let before = out.before else { return out }
            limit = page
            messages = try await source.shared(in: chat, kind, before: before, limit: limit)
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
    func forgetShared(_ id: Chat.ID) {
        shared[id] = nil
        readingShared[id] = nil
    }

    /// Reads it again when the chat has changed since.
    func refreshShared() {
        guard showsInfo || groupPage != nil, let chat = selected, readingShared[chat.id] == nil, shared[chat.id]?.changed != SharedList.mark(of: chat) else { return }
        let request = UUID(); readingShared[chat.id] = request
        Task { [source] in
            let fresh = try? await SharedList.newest(in: chat, shared[chat.id], from: source)
            guard readingShared[chat.id] == request else { return }
            readingShared[chat.id] = nil
            guard let fresh, self.chat(chat.id) != nil else { return }
            shared[chat.id] = fresh
            if selection == chat.id, let page = sharedPage, fresh.parts[page]?.isEmpty == true {
                sharedPage = page == .decisions ? nil : fresh.kinds.first
            }
            // Something may have been said meanwhile.
            refreshShared()
        }
    }
    /// On from the oldest one that is listed.
    func loadOlderShared(_ kind: SharedKind, in chat: Chat.ID) {
        guard let room = self.chat(chat), readingShared[chat] == nil, let before = shared[chat]?.parts[kind]?.before else { return }
        let request = UUID(); readingShared[chat] = request
        Task { [source] in
            let more = try? await SharedList.older(kind, before: before, in: room, from: source)
            guard readingShared[chat] == request else { return }
            readingShared[chat] = nil
            if let more, var part = shared[chat]?.parts[kind], part.before == before {
                part.append(more)
                shared[chat]?.parts[kind] = part
            }
            refreshShared()
        }
    }
}
