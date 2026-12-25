import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A file in the message box, not sent yet. Hilltop has its own copy, so it survives a quit and whatever happens to the original.
public struct WaitingFile: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID().uuidString
    public var name: String
    public var size: Int64
    /// Of a picture, the right way up.
    public var width: Int?
    public var height: Int?
    /// What was drawn on it, if anything was.
    public var marks: Marks?
    /// Marks that couldn't be written down. It isn't sent without them, and it opens with them.
    var unkept: Markup?

    /// The marks themselves are beside the file, with the picture as it came. The file is the one that goes, with the marks drawn into it.
    public struct Marks: Codable, Equatable, Sendable {
        /// The name of the picture as it came, and its shape.
        var original: String, width: Int, height: Int
        /// Numbers placed on it, in order, and the first one's number.
        var numbers: [Mark.ID] = [], first = 1
        /// Goes up with every change.
        var version = 0
        /// The file shows the marks as they are now. Until it does, it can't be sent.
        var drawn = false
    }
    var canMarkUp: Bool {
        guard let width, let height else { return false }
        #if SHARING
        // iOS stops a share extension at about 120 MB, and drawing takes 12 bytes for each pixel. A screenshot fits, a photo doesn't.
        return width * height <= 5_000_000
        #else
        return width * height > 0
        #endif
    }
    var isMarked: Bool { marks != nil || unkept != nil }

    var attachment: Attachment {
        Attachment(id: id, name: name.printable(), size: size, picture: width != nil, width: width, height: height)
    }
}

/// Something chosen, dropped or pasted.
public enum Incoming: Sendable {
    case file(URL)
    /// A picture with no file behind it, such as a screenshot on the clipboard.
    case picture(Data)
    /// One that takes a moment to get here, such as a photo that is still in iCloud. It comes in a folder of its own, which is ours to clear away.
    case later(@Sendable () async throws -> URL)
    /// The same for something that is a picture to whoever chose it: from a photo library, a camera or a copied image.
    /// It goes as one everybody can open. A file that was chosen as a file goes as it is.
    case photo(@Sendable () async throws -> URL)
}

/// Takes copies of what someone adds. Slow disks and large folders happen here, away from the main thread.
enum WaitingRoom {
    static let most = 30
    static let largest: Int64 = 100 << 20
    /// A folder this large isn't worth compressing to find out.
    private static let largestFolder: Int64 = 1 << 30
    private static let largestPicture = 50_000_000
    /// The longest side of a picture that is made again. The share sheet has little memory for it.
    #if SHARING
    private static let longestSide = 2048
    #else
    private static let longestSide = 8000
    #endif

    static func place(_ file: WaitingFile, in room: URL) -> URL { room.appendingPathComponent(file.id).appendingPathComponent(file.name) }

    /// Gives up at once when it is called off. Copying can't always stop halfway, so what it still makes is cleared away.
    static func take(_ item: Incoming, into room: URL) async throws -> WaitingFile {
        let (answers, answer) = AsyncStream<Result<WaitingFile, Error>>.makeStream()
        let work = Task.detached(priority: .userInitiated) {
            let made: Result<WaitingFile, Error>
            do { made = .success(try await copy(item, into: room)) } catch { made = .failure(error) }
            if case .terminated = answer.yield(made), case .success(let file) = made { try? FileManager.default.removeItem(at: place(file, in: room).deletingLastPathComponent()) }
            answer.finish()
        }
        return try await withTaskCancellationHandler {
            for await made in answers { return try made.get() }
            throw CancellationError()
        } onCancel: { work.cancel() }
    }

    /// Something that won't be taken after all. It may still be on its way.
    static func turnAway(_ item: Incoming) {
        switch item {
        case .later(let arrive), .photo(let arrive): Task.detached { if let url = try? await arrive() { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) } }.cancel()
        case .file, .picture: break
        }
    }

    private static func copy(_ item: Incoming, into room: URL) async throws -> WaitingFile {
        var file = WaitingFile(name: "Picture.png", size: 0)
        let folder = room.appendingPathComponent(file.id)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            switch item {
            case .file(let url): file.name = try copy(url, into: folder)
            case .later(let arrive), .photo(let arrive):
                let url = try await arrive()
                defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
                file.name = try copy(url, into: folder)
            case .picture(let data):
                if kind(of: CGImageSourceCreateWithData(data as CFData, nil)) == .png { try data.write(to: folder.appendingPathComponent(file.name)) }
                else if !redraw(CGImageSourceCreateWithData(data as CFData, nil), as: .png, to: folder.appendingPathComponent(file.name)) { throw unreadable("that picture") }
            }
            var here = folder.appendingPathComponent(file.name)
            // Someone else's file, passed on. Keep it as it came (no re-encoding),
            // while still reading its shape so the composer shows a preview thumbnail.
            if cameWithHilltop(here) {
                file.size = Int64(try here.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
                if let shape = shape(of: here) { file.width = shape.width; file.height = shape.height }
                return file
            }
            // An iPhone's own format, which few other things can open, or another format chosen as a photo.
            let found = kind(of: CGImageSourceCreateWithURL(here as CFURL, nil)), own = [.heic, .heif, UTType("public.avif")].contains(found)
            if own || isStrange(item, found, here) {
                let name = (file.name as NSString).deletingPathExtension + ".jpg", made = folder.appendingPathComponent(name + ".new")
                if redraw(CGImageSourceCreateWithURL(here as CFURL, nil), as: .jpeg, to: made) {
                    try FileManager.default.removeItem(at: here)
                    here = folder.appendingPathComponent(name); file.name = name
                    try FileManager.default.moveItem(at: made, to: here)
                } else if !own { throw unreadable(file.name) }
            }
            file.size = Int64(try here.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
            guard file.size <= largest else { throw tooLarge(file.name, file.size) }
            if let shape = shape(of: here) { file.width = shape.width; file.height = shape.height }
            return file
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    private static func copy(_ url: URL, into folder: URL) throws -> String {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let url = url.resolvingSymlinksInPath(), name = url.lastPathComponent
        guard let about = try? url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .fileSizeKey]), about.isDirectory == true || about.isRegularFile == true else { throw unreadable(name) }
        let isFolder = about.isDirectory == true
        if isFolder, weight(of: url) > largestFolder { throw ChatProblem(code: "too_large", message: "\(name.printable()) is too large. Hilltop sends files up to 100 MB.") }
        if let size = about.fileSize, !isFolder, size > largest { throw tooLarge(name, Int64(size)) }
        let target = isFolder ? name + ".zip" : name
        var problem: NSError?, failed: Error?
        // Compresses a folder, and waits for a file that is still in iCloud.
        NSFileCoordinator().coordinate(readingItemAt: url, options: isFolder ? .forUploading : [], error: &problem) { ready in
            do { try FileManager.default.copyItem(at: ready, to: folder.appendingPathComponent(target)) } catch { failed = error }
        }
        if problem != nil || failed != nil { throw unreadable(name) }
        return target
    }

    private static func weight(of folder: URL) -> Int64 {
        var total: Int64 = 0
        for case let url as URL in FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey]) ?? .init() {
            total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
            if total > largestFolder { break }
        }
        return total
    }

    private static func unreadable(_ name: String) -> ChatProblem { ChatProblem(code: "no_file", message: "Hilltop can’t read \(name.printable()).") }
    private static func tooLarge(_ name: String, _ size: Int64) -> ChatProblem {
        ChatProblem(code: "too_large", message: "\(name.printable()) is \(Attachment.sizeText(size)). Hilltop sends files up to 100 MB.")
    }

    // MARK: Pictures. These are files you chose, opened by the system as anywhere else.

    /// The command marks what it fetches as downloaded, by Hilltop. Copies keep the mark.
    static func cameWithHilltop(_ url: URL) -> Bool {
        var mark = [UInt8](repeating: 0, count: 256)
        let length = getxattr(url.path, "com.apple.quarantine", &mark, mark.count, 0, 0)
        guard length > 0 else { return false }
        let parts = String(decoding: mark[..<length], as: UTF8.self).split(separator: ";", omittingEmptySubsequences: false)
        return parts.count > 2 && parts[2] == "Hilltop"
    }

    /// A photo in a format that doesn't show in a chat. What isn't known by its contents goes by its ending.
    private static func isStrange(_ item: Incoming, _ found: UTType?, _ url: URL) -> Bool {
        guard case .photo = item else { return false }
        return found.map { ![.png, .jpeg, .gif, .webP].contains($0) } ?? (UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true)
    }

    private static func kind(of source: CGImageSource?) -> UTType? { source.flatMap(CGImageSourceGetType).flatMap { UTType($0 as String) } }

    /// The shape of what the command will also call a picture.
    private static func shape(of url: URL) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let kind = kind(of: source), [.png, .jpeg, .gif, .webP].contains(kind),
              let about = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = about[kCGImagePropertyPixelWidth] as? Int, let h = about[kCGImagePropertyPixelHeight] as? Int, w > 0, h > 0, w <= largestPicture / h else { return nil }
        return (about[kCGImagePropertyOrientation] as? Int ?? 1) >= 5 ? (h, w) : (w, h)
    }

    /// Keeps the way up and the time, so that a saved photo lands on the right day. Whatever else the camera noted stays behind.
    private static func redraw(_ source: CGImageSource?, as type: UTType, to url: URL) -> Bool {
        guard let source, let about = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = about[kCGImagePropertyPixelWidth] as? Int, let h = about[kCGImagePropertyPixelHeight] as? Int, w > 0, h > 0, w <= 200_000_000 / h,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                                          kCGImageSourceThumbnailMaxPixelSize: min(max(w, h), longestSide)] as CFDictionary),
              let out = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else { return false }
        var keep: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.9]
        if let taken = (about[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifDateTimeOriginal] as? String {
            keep[kCGImagePropertyExifDictionary] = [kCGImagePropertyExifDateTimeOriginal: taken]
        }
        CGImageDestinationAddImage(out, image, keep as CFDictionary)
        return CGImageDestinationFinalize(out)
    }
}
