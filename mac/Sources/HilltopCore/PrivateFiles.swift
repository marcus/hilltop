import Foundation
import UniformTypeIdentifiers

/// Small private files a person hands to Hilltop: an invitation someone sent them, or the
/// mailbox file a mailbox operator gave a sender. Read with a size cap, never logged, and passed to
/// the helper on stdin only.
public enum PrivateFile {
    public enum Kind: Sendable {
        case invitation, invitationLink, mailboxGrant

        /// Invitations are about 1 KiB; grants are similar. Anything far larger isn't ours.
        var limit: Int { self == .invitationLink ? 16384 : 8192 }

        var unreadable: String {
            switch self {
            case .invitationLink: return "Hilltop couldn’t read that invitation link. Try copying it again."
            case .invitation: return "This file isn't a Hilltop invitation, or it's damaged."
            case .mailboxGrant: return "This file isn't a Hilltop mailbox file, or it's damaged."
            }
        }
    }

    public enum ReadError: Error, Equatable, LocalizedError {
        case unreadable(String)
        public var errorDescription: String? {
            if case .unreadable(let m) = self { return m }
            return nil
        }
    }

    /// The invitation document type. Declared by the app bundle; outside a bundle (tests,
    /// `swift run`) it resolves to a dynamic type with the same extension.
    public static let invitationType = UTType("com.opentangle.hilltop.invitation")
        ?? UTType(filenameExtension: "hilltop", conformingTo: .json)
        ?? .json
    public static let invitationExtension = "hilltop"
    public static let suggestedInvitationName = "Hilltop invitation.hilltop"

    /// Whether Finder (or a drop) handed us something that looks like an invitation. Older
    /// builds saved invitations as `.json`, so those still count.
    public static func looksLikeInvitation(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        let ext = url.pathExtension.lowercased()
        return ext == invitationExtension || ext == "json"
    }

    /// Reads a regular file of at most `kind.limit` bytes. Refuses folders, links to devices and
    /// oversized files without reading them whole.
    public static func read(_ url: URL, kind: Kind) throws -> Data {
        guard url.isFileURL,
              let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true else {
            throw ReadError.unreadable(kind.unreadable)
        }
        if let size = values.fileSize, size > kind.limit { throw ReadError.unreadable(kind.unreadable) }
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            throw ReadError.unreadable("Hilltop couldn't open that file.")
        }
        defer { try? handle.close() }
        let data = (try? handle.read(upToCount: kind.limit + 1)) ?? Data()
        guard !data.isEmpty, data.count <= kind.limit else { throw ReadError.unreadable(kind.unreadable) }
        return data
    }
}

/// An invitation the person opened from Finder, a drop or the Open panel, waiting for the
/// invitation sheet. Only its contents travel on; nothing is sent until the person chooses Connect.
public struct OpenedInvitation: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let data: Data

    public init(data: Data) {
        self.id = UUID()
        self.data = data
    }
}
