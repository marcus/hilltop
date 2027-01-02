import Foundation

/// What a search found in the messages on this device, newest first.
public struct Found: Decodable, Equatable, Sendable {
    public var messages: [FoundMessage]
    /// There are older ones.
    public var more: Bool
}

public struct FoundMessage: Decodable, Identifiable, Equatable, Sendable {
    public struct Part: Decodable, Equatable, Sendable {
        public var text: String
        public var match: Bool?
    }
    public var chat: Chat.ID, title: String
    public var id: Message.ID
    public var pos: Int64?, at: Int64
    public var from: Author
    public var thread: Message.ID?
    public var inChat: Bool
    /// One line around the first match.
    public var words: [Part]
    /// The names of the files that match.
    public var files: [String]?

    var date: Date { Date(milliseconds: at) }
    var line: String { words.map(\.text).joined() }
    var printable: FoundMessage {
        var m = self
        m.title = title.printable(); m.from = from.printable; m.files = files?.map { $0.printable() }
        m.words = words.map { .init(text: $0.text.printable(), match: $0.match) }
        return m
    }
}

/// Something in the list of results that can be gone to.
enum Pick: Hashable { case chat(Chat.ID), message(Message.ID) }

extension ChatStore {
    var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }
    var isSearching: Bool { !query.isEmpty }

    /// Everything the arrow keys go through, from top to bottom.
    var picks: [Pick] { visibleChats.map { .chat($0.id) } + (isSearching ? found?.messages ?? [] : []).map { .message($0.id) } }
    /// Where Return goes. The first one, until you choose another.
    var pick: Pick? {
        let picks = picks
        return picked.flatMap { picks.contains($0) ? $0 : nil } ?? (isSearching ? picks.first : nil)
    }
    /// Whom a search found in a chat, if it wasn't the title.
    func who(in chat: Chat) -> String? {
        guard isSearching, let who = matches(chat, query), !who.isEmpty else { return nil }
        return who.map { $0.isMe ? "You" : $0.name }.joined(separator: ", ")
    }
    func movePick(_ by: Int) {
        let picks = picks
        guard !picks.isEmpty else { return }
        let at = pick.flatMap(picks.firstIndex(of:)) ?? (by > 0 ? -1 : picks.count)
        picked = picks[min(max(at + by, 0), picks.count - 1)]
    }
    func openPick() {
        switch pick {
        case .chat(let id): openFound(chat: id)
        case .message(let id): if let m = found?.messages.first(where: { $0.id == id }) { openFound(message: m) }
        case nil: break
        }
    }

    /// ⌘F and ⌘K. The field takes the keyboard, and shows itself if only the icons did.
    public func beginSearch() {
        guard phase == .ready, !isNew, joining == nil else { return }
        viewing = nil; browsing = true; wantsSearch = true
        if keep.sidebarCollapsed { keep.sidebarCollapsed = false; unfoldedToSearch = true }
    }
    /// Clears the field. The keyboard goes back to the message box.
    func endSearch() {
        search = ""; picked = nil; showsDrafts = false; browsing = false
        if unfoldedToSearch { unfoldedToSearch = false; keep.sidebarCollapsed = true }
    }

    /// A chat is what you were looking for, so the search is over.
    func openFound(chat id: Chat.ID) { endSearch(); openFromList(id) }
    /// The question a chat opens at, unless you see all of it at the end anyway. Anything else that is new comes first.
    func opensAt(_ id: Chat.ID) -> WaitingQuestion? {
        guard let chat = chats.first(where: { $0.id == id }), let question = WaitingQuestion(in: chat), !chat.isUnread || chat.last?.id == question.id else { return nil }
        return question
    }
    func openFromList(_ id: Chat.ID, browsing: Bool = false) {
        if id != selection, let question = opensAt(id) { go(to: question, asked: true, browsing: browsing) } else { show(id, browsing: browsing) }
    }
    /// The results stay, since the next one may be the right one.
    func openFound(message m: FoundMessage) {
        picked = .message(m.id)
        let words = m.words.first { $0.match == true }?.text
        go(to: m) { it in words.flatMap { SoughtPart.of($0, in: it.text) } ?? (m.files == nil ? nil : .files) }
    }
    /// Asks once typing rests for a moment. What was found stays until the next answer, so the list doesn't blink.
    func lookFor(_ words: String) {
        finding?.cancel(); picked = nil
        guard !words.isEmpty else { found = nil; searchProblem = nil; return }
        finding = Task { [source] in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            do {
                let now = try await source.search(words)
                if !Task.isCancelled { found = now; searchProblem = nil }
            } catch { if !Task.isCancelled { found = nil; searchProblem = ChatProblem.of(error).message } }
        }
    }
}

extension ChatStore {
    /// Nil when nothing matches. Otherwise who does, or nobody when it is the title or the group.
    func matches(_ chat: Chat, _ query: String) -> [Member]? {
        if chat.title.localizedStandardContains(query) { return [] }
        let group = group(of: chat)
        if group?.title.localizedStandardContains(query) == true { return [] }
        // Much the same people are in every open chat of a group. Its first one is enough to find them by.
        if group != nil, chat.listed == true, chat.id != group?.general { return nil }
        let who = chat.members.filter { $0.name.localizedStandardContains(query) }
        return who.isEmpty ? nil : who
    }
}
