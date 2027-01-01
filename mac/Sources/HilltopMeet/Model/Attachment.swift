import Foundation

/// A file in a message. The command has already made its name safe to show and to write.
public struct Attachment: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var type: String?
    public var size: Int64
    /// Something to show rather than a row with a name. Its shape is known before it arrives.
    public var picture: Bool?
    public var video: Bool?
    public var frame: VideoFrame?
    public var width: Int?
    public var height: Int?
    /// The copy on this device, once there is one.
    public var path: String?
    /// The server has let go of it, and there is no copy here.
    public var gone: Bool?
    /// Too large for the server to keep. It comes from a computer that has it.
    public var straight: Bool?
    /// It shows on the message's card, where the asker put it.
    public var placed: Bool?

    public var isPicture: Bool { picture == true && shape.width > 0 && shape.height > 0 }
    var shape: CGSize { CGSize(width: width ?? 0, height: height ?? 0) }
    var sizeText: String { Self.sizeText(size) }
    /// The way the Finder writes it.
    static func sizeText(_ size: Int64) -> String { ByteCountFormatter.string(fromByteCount: size, countStyle: .file) }

    /// Its size, and where it comes from when that isn't the server.
    func about(in message: Message) -> String {
        let mine = message.from?.mine == true
        if straight != true || message.isPlaceholder || path != nil && !mine { return sizeText }
        return path != nil ? "\(sizeText), goes while Hilltop is open" : "\(sizeText), straight from \(mine ? "where you sent it" : message.from?.name ?? "them")"
    }

    /// Larger pictures wait until someone asks for them.
    static let loadsItself: Int64 = 20_000_000
    var waitsToBeAsked: Bool { size > Self.loadsItself && path == nil }

    /// A drawing for its row, by what it is.
    var symbol: String {
        let ending = (name as NSString).pathExtension.lowercased()
        if isPicture || ["png", "jpg", "jpeg", "gif", "webp", "heic", "tif", "tiff", "psd", "svg", "bmp"].contains(ending) { return "photo" }
        switch type?.split(separator: "/").first {
        case "video": return "film"
        case "audio": return "waveform"
        default: break
        }
        switch ending {
        case "zip", "gz", "tgz", "7z", "rar", "xz", "dmg", "pkg": return "doc.zipper"
        case "blend", "stl", "obj", "fbx", "glb", "gltf", "usdz", "step", "3mf", "ply": return "cube"
        case "swift", "go", "py", "js", "ts", "c", "h", "cpp", "rs", "rb", "lua", "gd", "sh", "json", "html", "css": return "chevron.left.forwardslash.chevron.right"
        case "csv", "xlsx", "numbers": return "tablecells"
        case "pdf", "txt", "md", "rtf", "doc", "docx", "pages": return "doc.text"
        default: return "doc"
        }
    }
}

extension Message {
    var pictures: [Attachment] { (files ?? []).filter(\.isPicture) }
    var otherFiles: [Attachment] { (files ?? []).filter { !$0.isPicture } }

    /// What it says in one line, or what it carries when it says nothing.
    var gist: String {
        deleted == true ? Self.gone : question?.title ?? announcement?.title ?? (invitation == nil ? MessageBlock.gist(text, summary: summary) : "Join \(askedInto)")
    }

    /// The same words the command uses, for a message it hasn't seen yet.
    static func summary(_ files: [Attachment]) -> String? {
        let pictures = files.filter(\.isPicture).count
        if files.count < 2 { return pictures == 1 ? "Picture" : files.first?.name }
        return pictures == files.count ? "\(pictures) pictures" : "\(files.count) files"
    }
}

/// A picture can point back into a video, even when the message with that video isn't on screen.
public struct VideoFrame: Codable, Equatable, Sendable {
    let message: Message.ID, file: Attachment.ID
    let ms: Int
    /// Fractions of the upright picture from its top left.
    let x, y: Double

    static func time(_ ms: Int) -> String {
        String(format: "%d:%02d.%03d", ms / 60000, ms / 1000 % 60, ms % 1000)
    }
}

/// How much of a file has gone.
public struct FileProgress: Codable, Equatable, Sendable {
    public var message: Message.ID
    public var file: Attachment.ID
    public var done: Int64
    public var total: Int64
    var fraction: Double { total > 0 ? min(max(Double(done) / Double(total), 0), 1) : 1 }
}

/// A fresh copy of a picture, made by the command and safe to draw.
public struct FreshPicture: Codable, Equatable, Sendable {
    public var path: String
    public var width: Int
    public var height: Int
    /// The file itself, for saving or opening. Nothing here draws it.
    public var original: String
}

/// Sending and getting files. The same rules as messages, in the same command.
public protocol FileSource: Sendable {
    /// Returns as soon as the command has its own copies. Progress and the end of it come as events.
    func send(_ text: String, files: [URL], to chat: Chat.ID, replyingTo: Message.ID?, alsoToChat: Bool, id: Message.ID?, preview: Bool, frames: [VideoFrame?]?) async throws -> Message
    func retry(_ message: Message.ID, in chat: Chat.ID) async throws -> Message
    /// Drops a message that hasn't gone.
    func takeBack(_ message: Message.ID, in chat: Chat.ID) async throws
    /// Gets a picture if it isn't here yet, and a fresh copy to draw.
    func picture(_ file: Attachment.ID, of message: Message.ID, in chat: Chat.ID, large: Bool, progress: @escaping @Sendable (Double) -> Void) async throws -> FreshPicture
    /// Gets a file. With a folder, a copy goes there under its own name, never over anything.
    func fetch(_ file: Attachment.ID, of message: Message.ID, in chat: Chat.ID, to folder: URL?, progress: @escaping @Sendable (Double) -> Void) async throws -> URL
}

public extension FileSource {
    func send(_ text: String, files: [URL], to chat: Chat.ID, replyingTo: Message.ID?, alsoToChat: Bool) async throws -> Message {
        try await send(text, files: files, to: chat, replyingTo: replyingTo, alsoToChat: alsoToChat, id: nil, preview: true, frames: nil)
    }
}

extension CommandSource {
    // Names and text travel on standard input. The running listener does the sending.
    public func send(_ text: String, files: [URL], to chat: Chat.ID, replyingTo: Message.ID?, alsoToChat: Bool, id: Message.ID?, preview: Bool, frames: [VideoFrame?]?) async throws -> Message {
        struct Outgoing: Encodable { var id: String?; var text: String; var files: [String]; var frames: [VideoFrame?]? }
        let input = try JSONEncoder().encode(Outgoing(id: id, text: text, files: files.map(\.path), frames: frames))
        let sent: Message = try await run(["send", chat, "--from-json", "--local"] + (replyingTo.map { ["--reply", $0] } ?? []) + (alsoToChat ? ["--also-to-chat"] : []) + (preview ? [] : ["--no-preview"]), input: String(decoding: input, as: UTF8.self))
        return sent.printable
    }
    public func retry(_ message: Message.ID, in chat: Chat.ID) async throws -> Message {
        let sent: Message = try await run(["retry", chat, message, "--local"])
        return sent.printable
    }
    public func takeBack(_ message: Message.ID, in chat: Chat.ID) async throws {
        struct Done: Decodable { var takenBack: Bool }
        let _: Done = try await run(["take-back", chat, message, "--local"])
    }
    public func picture(_ file: Attachment.ID, of message: Message.ID, in chat: Chat.ID, large: Bool, progress: @escaping @Sendable (Double) -> Void) async throws -> FreshPicture {
        try await follow(["fetch", chat, message, file, "--preview", large ? "large" : "small"], progress)
    }
    public func fetch(_ file: Attachment.ID, of message: Message.ID, in chat: Chat.ID, to folder: URL?, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let got: [Attachment] = try await follow(["fetch", chat, message, file] + (folder.map { ["--to", $0.path] } ?? []), progress)
        guard let path = got.first?.path else { throw ChatProblem(code: "unreadable", message: "Hilltop couldn’t finish that. Try again.") }
        return URL(fileURLWithPath: path)
    }

    private struct Step: Decodable { var progress: FileProgress }
    /// Runs a command that says how far it is, then answers.
    private func follow<T: Decodable>(_ arguments: [String], _ progress: @escaping @Sendable (Double) -> Void) async throws -> T {
        var answer = Data()
        for await line in runner.lines(["--json"] + arguments + ["--progress"]) {
            if let step = try? Self.decoder().decode(Step.self, from: line) { progress(step.progress.fraction) } else { answer = line }
        }
        return try Self.read(answer)
    }
}
