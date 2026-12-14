import Foundation

/// App-only state: drafts and the last open conversation. Never contains the example
/// conversation, invitations, words or anything the service stores.
public struct UIState: Codable, Equatable, Sendable {
    public var version = 1
    public var drafts: [String: String] = [:]
    public var selected: String?

    public init(drafts: [String: String] = [:], selected: String? = nil) {
        self.drafts = drafts
        self.selected = selected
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
