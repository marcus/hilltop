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
        guard isSearching, let who = chat.matches(query), !who.isEmpty else { return nil }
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
        case .message(let id): if let m = found?.messages.first(where: { $0.id == id }) { go(to: m) }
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
        search = ""; picked = nil; browsing = false
        if unfoldedToSearch { unfoldedToSearch = false; keep.sidebarCollapsed = true }
    }

    /// A chat is what you were looking for, so the search is over.
    func openFound(chat id: Chat.ID) { endSearch(); show(id) }
    /// Opens the chat at a message, or its thread. The results stay, since the next one may be the right one.
    func go(to m: FoundMessage) {
        guard chats.contains(where: { $0.id == m.chat }) else { return }
        picked = .message(m.id)
        showsInfo = false; adding = nil; viewing = nil
        show(m.chat)
        if !m.inChat, let thread = m.thread { openThread(thread) } else { closeThread() }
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

extension Chat {
    /// Nil when nothing matches. Otherwise who does, or nobody when it is the title.
    func matches(_ query: String) -> [Member]? {
        if title.localizedStandardContains(query) { return [] }
        let who = members.filter { $0.name.localizedStandardContains(query) }
        return who.isEmpty ? nil : who
    }
}
