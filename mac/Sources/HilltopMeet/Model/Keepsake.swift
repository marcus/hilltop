import Foundation

/// What the app remembers between launches: unsent words and files, the open chat and thread, and your usual icon.
/// Everything else lives in the command's profile.
public struct Keepsake: Codable, Equatable, Sendable {
    public var selection: Chat.ID?
    /// By chat, or by `ChatStore.place` for a thread.
    public var drafts: [String: String] = [:] {
        didSet {
            for (place, at) in lists where drafts[place] != oldValue[place] { lists[place] = NumberedList.moved(at, from: oldValue[place], to: drafts[place]) }
            for (place, name) in named where !name.isEmpty && drafts[place]?.hasPrefix(name) != true { named[place] = "" }
        }
    }
    /// The line in a draft where the list that goes with its pictures begins. It is forgotten as soon as it could be someone's own.
    var lists: [String: Int] = [:]
    /// The arrival whose greeting you took, even if you cleared the draft.
    var greeted: [Chat.ID: Message.ID] = [:]
    /// The agent's name a thread's box began with. Empty once you've taken it out, and gone once you've sent something.
    var named: [String: String] = [:]
    /// New words for messages you have sent, not saved yet.
    public var edits: [String: Edit] = [:]
    /// Those you left for another message's, until you go back to them.
    var unsaved: [String: [Edit]] = [:]
    /// What you have marked or written on a question's card, by its message.
    var answering: [Message.ID: Answering] = [:]
    /// By place, files that wait with those words.
    public var files: [String: [WaitingFile]] = [:]
    /// The same way, links whose preview was taken off.
    var noPreview: [String: String] = [:]
    /// Written in a notification and not sent yet.
    var answers: [Answer] = []
    /// Replies begun in a version before threads, until they have been moved to theirs.
    var replies: [Chat.ID: Message.ID] = [:]
    /// The thread open in each chat.
    public var threads: [Chat.ID: Message.ID] = [:]
    /// The preferred width on Mac, before fitting it to the window.
    public var threadWidth: CGFloat?
    /// Whether the Mac sidebar is collapsed to its narrow icon rail.
    public var sidebarCollapsed = false
    /// Steps from the usual text size on the Mac.
    public var textStep = 0
    /// Threads where your next reply goes to the chat too.
    public var alsoToChat: Set<String> = []
    public var icon: String?
    public var name = ""
    /// A new group, and a new chat in each group, until they are started.
    var newGroup = NewGroup()
    var newChats: [String: NewChat] = [:]
    /// Groups that hide their chats, but for what is unread.
    var folded: Set<ChatGroup.ID> = []
    /// The group you were in last, for the next new chat.
    var lastGroup: ChatGroup.ID?
    public var appearance = Appearance.auto
    public var notificationSound = NotificationSound.system
    /// A new name for yourself, while you're still typing it in Settings.
    public var myName: String?
    var statusDrafts: [Chat.ID: String] = [:]
    var nameDrafts: [Chat.ID: String] = [:]
    public init() {}

    /// Takes whatever it can read. A newer Hilltop may keep more than the one that wrote this, and that must not cost anyone their drafts.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys) -> T? { try? c.decodeIfPresent(T.self, forKey: key) }
        selection = read(.selection); icon = read(.icon)
        statusDrafts = read(.statusDrafts) ?? [:]
        nameDrafts = read(.nameDrafts) ?? [:]
        greeted = read(.greeted) ?? [:]
        drafts = read(.drafts) ?? [:]; lists = read(.lists) ?? [:]; named = read(.named) ?? [:]; edits = read(.edits) ?? [:]; unsaved = read(.unsaved) ?? [:]; answering = read(.answering) ?? [:]; replies = read(.replies) ?? [:]; answers = read(.answers) ?? []; noPreview = read(.noPreview) ?? [:]; files = read(.files) ?? [:]
        threadWidth = read(.threadWidth)
        sidebarCollapsed = read(.sidebarCollapsed) ?? false; textStep = read(.textStep) ?? 0
        threads = read(.threads) ?? [:]; alsoToChat = read(.alsoToChat) ?? []
        notificationSound = read(.notificationSound) ?? .system
        appearance = read(.appearance) ?? .auto; myName = read(.myName)
        newChats = read(.newChats) ?? [:]; folded = read(.folded) ?? []; lastGroup = read(.lastGroup)
        name = read(.name) ?? ""; newGroup = read(.newGroup) ?? NewGroup()
    }

    public static func load(_ file: URL?) -> Keepsake {
        guard let file, let data = try? Data(contentsOf: file) else { return Keepsake() }
        return (try? JSONDecoder().decode(Keepsake.self, from: data)) ?? Keepsake()
    }

    /// Readable only by this user, because drafts are private.
    @discardableResult public func save(_ file: URL?) -> Bool {
        guard let file else { return true }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try JSONEncoder().encode(self).write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            return true
        } catch { return false }
    }
}
