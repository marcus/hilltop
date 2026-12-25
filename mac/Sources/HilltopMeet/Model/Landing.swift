import Foundation
import UniformTypeIdentifiers

/// Files another app hands over. What the system gives is gone again a moment later, so each is kept in a folder of its own until it is added.
enum Landing {
    /// A folder of its own, so a file keeps its name.
    static func folder() throws -> URL {
        let folder = FileShelf.arriving.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    static func keep(_ file: URL, as name: String) throws -> URL {
        let folder = try folder(), url = folder.appendingPathComponent(name)
        do { try FileManager.default.copyItem(at: file, to: url) } catch { try? FileManager.default.removeItem(at: folder); throw error }
        return url
    }

    /// The other app may have given it any name, such as the title of a page.
    static func name(_ given: String, _ type: UTType) -> String {
        let words = given.components(separatedBy: CharacterSet(charactersIn: "/:").union(.controlCharacters)).joined(separator: "-")
            .trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: ".")))
        let name = words.isEmpty ? type.conforms(to: .image) ? "Picture" : "File" : words, ending = (name as NSString).pathExtension
        // What follows a dot isn't always an ending.
        if !ending.isEmpty, name.utf8.count < 200, UTType(filenameExtension: ending)?.conforms(to: type) == true { return name }
        return "\(name.prefix(60)).\(type.preferredFilenameExtension ?? "")"
    }

    /// Asked for at once, while the other app is still handing it over. Later, iOS would want to know whether that is all right.
    static func file(_ item: NSItemProvider, _ type: UTType) -> Incoming {
        let name = name(item.suggestedName ?? "", type), (files, coming) = AsyncStream<URL?>.makeStream()
        _ = item.loadFileRepresentation(forTypeIdentifier: type.identifier) { file, _ in
            let url = file.flatMap { try? keep($0, as: name) }
            if case .terminated = coming.yield(url), let url { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
            coming.finish()
        }
        let arrive: @Sendable () async throws -> URL = {
            for await url in files { if let url { return url } }
            throw ChatProblem(code: "no_file", message: "Hilltop can’t read \(name.printable()).")
        }
        return type.conforms(to: .image) ? .photo(arrive) : .later(arrive)
    }
}
