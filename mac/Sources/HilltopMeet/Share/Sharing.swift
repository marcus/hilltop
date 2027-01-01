import Foundation
import Observation

/// Something from another app on its way into a chat: what it is, the words with it, and where it goes.
/// It has a message box like the ones in Hilltop, so pictures are kept, shown and marked up the same way.
@MainActor @Observable public final class Sharing {
    enum Phase: Equatable { case loading, ready, nowhere, failed(String) }
    static let place = "share"
    /// More chats than this get a search field.
    static let few = 8

    let store: ChatStore
    private let source: any ShareSource
    private(set) var phase = Phase.loading
    private(set) var chats: [Chat] = []
    private var groups: [ChatGroup] = []
    /// Several groups have a General.
    func group(of chat: Chat) -> String? { groups.first { $0.id == chat.group }?.title }
    /// The addresses that go with it.
    private(set) var links: [String] = []
    var chat: Chat.ID?
    var search = ""
    private(set) var problem: String?
    private(set) var isSending = false
    /// Everything that was shared has been looked at.
    private(set) var hasAll = false
    /// The same each time you press Send, so pressing it again after trouble never sends it twice.
    private let id = Message.makeID()

    public init(source: any ShareSource) { Self.tidy(); self.source = source; store = ChatStore(source: source) }

    /// Copies left behind when the other app quit with the sheet still open. Another sheet may be open now, so only old ones go.
    private static func tidy() {
        let files = FileManager.default
        for old in (try? files.contentsOfDirectory(at: files.temporaryDirectory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] where old.lastPathComponent.hasPrefix("Hilltop-") {
            if let made = try? old.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, made.timeIntervalSinceNow < -86_400 { try? files.removeItem(at: old) }
        }
    }

    var words: String {
        get { store.keep.drafts[Self.place] ?? "" }
        set { store.keep.drafts[Self.place] = newValue.isEmpty ? nil : newValue }
    }
    var shown: [Chat] {
        let q = search.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? chats : chats.filter { c in c.title.localizedCaseInsensitiveContains(q) || group(of: c)?.localizedCaseInsensitiveContains(q) == true || c.members.contains { $0.name.localizedCaseInsensitiveContains(q) } }
    }
    /// Where it goes. Never to a chat that the search hides.
    private var to: Chat.ID? { shown.contains { $0.id == chat } ? chat : nil }
    /// What you would press and write, for a picture of it.
    public func pick(_ chat: Chat.ID, words: String) { self.chat = chat; self.words = words }
    private var isEmpty: Bool {
        links.isEmpty && words.allSatisfy(\.isWhitespace) && store.waiting(in: Self.place).isEmpty && (store.files.adding[Self.place] ?? 0) == 0
    }
    var canSend: Bool { to != nil && hasAll && !isSending && !isEmpty }

    /// Without a profile there are no chats yet, and asking for them would make one.
    public func open(hasProfile: Bool = true) async {
        guard hasProfile else { phase = .nowhere; return }
        do {
            chats = try await source.chatsByUse().filter(\.isActive)
            groups = (try? await source.groups()) ?? []
            // With one chat there is nothing to pick.
            if chats.count == 1 { chat = chats[0].id }
            phase = chats.isEmpty ? .nowhere : .ready
        } catch {
            let problem = ChatProblem.of(error)
            // The command is there, but a Mac's sandbox opens it only in the Applications folder.
            phase = .failed(problem.code == "no_command" ? "To share with Hilltop, drag it to the Applications folder in Finder." : problem.message)
        }
    }

    public func take(_ items: [NSExtensionItem]) async { take(await Shared.all(in: items)) }
    func take(_ all: [Shared]) {
        var files: [Incoming] = [], said: [String] = []
        for one in all {
            switch one {
            case .item(let file): files.append(file)
            case .link(let address): if !links.contains(address) { links.append(address) }
            case .words(let text): if !said.contains(text) { said.append(text) }
            }
        }
        if !said.isEmpty { words = ([words] + said).filter { !$0.isEmpty }.joined(separator: "\n\n") }
        if !files.isEmpty { store.take(files, into: Self.place) { [weak self] in self?.problem = $0 } }
        hasAll = true
        store.sharedLinks = links
        Task { await store.lookForPreview(in: Self.place, typing: false) }
        if all.isEmpty { problem = "Hilltop can’t read what was shared." }
    }

    /// Gives the message to Hilltop, which keeps it from then on, with copies of its files. Nil if that couldn't be, and then everything is still here.
    public func send() async -> Message? {
        guard canSend, let to else { return nil }
        isSending = true; problem = nil; store.problem = nil
        defer { isSending = false }
        // If something turns out not to come along, the rest waits and you decide.
        let refused = store.files.refused[Self.place]
        await store.files.copying[Self.place]?.value
        guard store.files.refused[Self.place] == refused else { return nil }
        guard await store.finishMarks(in: Self.place) else { problem = store.problem; return nil }
        let words = NumberedList.sent(words, at: store.keep.lists[Self.place]).trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            return try await source.send(([words] + links).filter { !$0.isEmpty }.joined(separator: "\n"), files: store.waiting(in: Self.place).map(store.place), to: to, replyingTo: nil, alsoToChat: false, id: id, preview: !store.goesWithoutPreview(in: Self.place), frames: nil)
        } catch { problem = ChatProblem.of(error).message; return nil }
    }

    /// Sends it on, as long as there is time. The message is safe already: whatever is left goes when Hilltop runs next.
    /// `waits` hears once that it didn't go right away. It gives back whether it has gone, or why it never will.
    public func finish(_ message: Message, waits: @MainActor () -> Void = {}) async -> (gone: Bool, why: String?) {
        var pause = 1.0
        while !Task.isCancelled {
            let now = (try? await source.carryOn(message)) ?? message
            if now.pos != nil { return (true, nil) }
            if let why = now.failed, !why.isEmpty { return (false, why) }
            if pause == 1 { waits() }
            try? await Task.sleep(for: .seconds(pause), tolerance: .milliseconds(100))
            pause = min(pause * 2, 15)
        }
        return (false, nil)
    }

    /// The name of the chat it goes to, for telling you about it.
    public func title(of message: Message) -> String { chats.first { $0.id == message.chat }?.title ?? "Hilltop" }

    /// Takes away the copies made for the sheet.
    public func clear() {
        store.stopAdding(to: Self.place)
        store.drop(store.waiting(in: Self.place))
        try? FileManager.default.removeItem(at: store.room.deletingLastPathComponent())
    }
}
