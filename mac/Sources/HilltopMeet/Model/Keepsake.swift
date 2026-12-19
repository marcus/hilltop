import Foundation

/// What the app remembers between launches: unsent words and files, the open chat and your usual icon.
/// Everything else lives in the command's profile.
public struct Keepsake: Codable, Equatable, Sendable {
    public var selection: Chat.ID?
    public var drafts: [Chat.ID: String] = [:]
    public var replies: [Chat.ID: Message.ID] = [:]
    public var files: [Chat.ID: [WaitingFile]] = [:]
    public var icon: String?
    public var name = ""
    public var newTitle = ""
    public var appearance = Appearance.auto
    /// A new name for yourself, while you're still typing it in Settings.
    public var myName: String?
    var nameDrafts: [Chat.ID: String] = [:]
    public init() {}

    /// Takes whatever it can read. A newer Hilltop may keep more than the one that wrote this, and that must not cost anyone their drafts.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys) -> T? { try? c.decodeIfPresent(T.self, forKey: key) }
        selection = read(.selection); icon = read(.icon)
        nameDrafts = read(.nameDrafts) ?? [:]
        drafts = read(.drafts) ?? [:]; replies = read(.replies) ?? [:]; files = read(.files) ?? [:]
        appearance = read(.appearance) ?? .auto; myName = read(.myName)
        name = read(.name) ?? ""; newTitle = read(.newTitle) ?? ""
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
