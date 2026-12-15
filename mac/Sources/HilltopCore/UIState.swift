import Foundation

/// App-only state: drafts and the last open conversation. Never contains the example
/// conversation, invitations, words or anything the service stores.
public struct UIState: Codable, Equatable, Sendable {
    public enum Field: String, Codable, Sendable {
        case welcomeOwner, welcomeAgent, inviteAgent, invitationFor, acceptOwner, acceptAgent
        case groupTitle, search, labelTitle, labelFor, testRelay
        case agreementPurpose, agreementInitiation, agreementReplies, agreementSuggestions, agreementApproval
    }
    public var version = 2
    public var drafts: [String: String] = [:]
    public var selected: String?
    public var invitationsExpanded = true
    public var replies: [String: String] = [:]
    public var readingAnchors: [String: String] = [:]
    public var fields: [String: String] = [:]
    public var rosterDrafts: [String: [String]] = [:]
    public var groupContacts: [String] = []

    public init(drafts: [String: String] = [:], selected: String? = nil) {
        self.drafts = drafts
        self.selected = selected
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        drafts = try c.decodeIfPresent([String: String].self, forKey: .drafts) ?? [:]
        selected = try c.decodeIfPresent(String.self, forKey: .selected)
        invitationsExpanded = try c.decodeIfPresent(Bool.self, forKey: .invitationsExpanded) ?? true
        replies = try c.decodeIfPresent([String: String].self, forKey: .replies) ?? [:]
        readingAnchors = try c.decodeIfPresent([String: String].self, forKey: .readingAnchors) ?? [:]
        // Only named, safe form fields are supported. Invitation input and matching words have
        // no persistence path. Quoted targets store IDs only, never copied message text.
        fields = (try c.decodeIfPresent([String: String].self, forKey: .fields) ?? [:])
            .filter { Field(rawValue: String($0.key.split(separator: ":", maxSplits: 1).first ?? "")) != nil }
        rosterDrafts = try c.decodeIfPresent([String: [String]].self, forKey: .rosterDrafts) ?? [:]
        groupContacts = try c.decodeIfPresent([String].self, forKey: .groupContacts) ?? []
    }

}

/// A single private JSON file in its own directory. No UserDefaults, so tests and proofs leave
/// nothing behind in ~/Library/Preferences.
public struct UIStateStore: Sendable {
    public let directory: URL
    public var file: URL { directory.appendingPathComponent("ui.json") }

    public init(directory: URL) {
        self.directory = directory
    }

    public func load() -> UIState {
        guard let data = try? Data(contentsOf: file),
              let state = try? JSONDecoder().decode(UIState.self, from: data) else { return UIState() }
        return state
    }

    public func save(_ state: UIState) throws {
        let fm = FileManager.default
        // A missing parent (such as a fresh --state directory) must also be private: the helper
        // refuses state directories other users can read.
        let parent = directory.deletingLastPathComponent()
        if !fm.fileExists(atPath: parent.path) {
            try fm.createDirectory(at: parent, withIntermediateDirectories: true,
                                   attributes: [.posixPermissions: 0o700])
        }
        if !fm.fileExists(atPath: directory.path) {
            try fm.createDirectory(at: directory, withIntermediateDirectories: false,
                                   attributes: [.posixPermissions: 0o700])
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(state)
        let temp = directory.appendingPathComponent(".ui-\(UUID().uuidString).tmp")
        guard fm.createFile(atPath: temp.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        if rename(temp.path, file.path) != 0 {
            try? fm.removeItem(at: temp)
            throw CocoaError(.fileWriteUnknown)
        }
    }
}
