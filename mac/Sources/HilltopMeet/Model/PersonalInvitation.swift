import Foundation

/// Someone asks you into a group, or into a chat by itself, by your username.
public struct PersonalInvitation: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    /// What it is called.
    public var groupTitle: String?
    /// Who asks, by name and by username.
    public var from, username: String?
    public var server: String?
    public var at, expires: Int64?
    /// Only of one that is over: “gone”.
    public var state: String?

    /// Answered, also on another of your devices, or ended.
    var isGone: Bool { state == "gone" }
    var title: String { groupTitle.flatMap { $0.isEmpty ? nil : $0 } ?? "A chat" }
    /// Anyone can call themselves Robin. The username is only theirs.
    var line: String {
        let handle = username.map { "@" + $0 }
        return ([from, from == nil ? handle : handle.map { "(\($0))" }].compactMap { $0 }.joined(separator: " ")) + " invited you"
    }
    var printable: PersonalInvitation { var i = self; i.groupTitle = groupTitle?.printable(); i.from = from?.printable(); i.username = username?.printable(); return i }
}
