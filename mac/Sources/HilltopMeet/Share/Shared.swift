import SwiftUI
import UniformTypeIdentifiers

/// One thing that another app shared.
enum Shared: Sendable {
    case item(Incoming)
    /// Shown and sent as its address. Hilltop never visits it.
    case link(String)
    case words(String)

    /// What to make of everything in the sheet, in the order it came. Asking starts at once, while the other app is still there.
    @MainActor static func all(in items: [NSExtensionItem]) async -> [Shared] {
        let asked = items.flatMap { $0.attachments ?? [] }.compactMap(Shared.ask)
        var found: [Shared] = []
        for ask in asked { if let one = await ask.value { found.append(one) } }
        // Words that came with files are here. A page brings its title, which its address says well enough, and selected words can come twice.
        if !found.contains(where: { if case .link = $0 { true } else { false } }) {
            found += items.compactMap { $0.attributedContentText?.string }.compactMap(made)
        }
        return found
    }

    /// A thing can come in several forms. The file itself is best, then a picture, an address, words, and last whatever else it is.
    @MainActor private static func ask(_ item: NSItemProvider) -> Task<Shared?, Never>? {
        let types = item.registeredTypeIdentifiers.compactMap { UTType($0) }
        func has(_ type: UTType) -> UTType? { types.first { $0.conforms(to: type) } }
        #if os(macOS)
        // The original is still there, and folders only come this way.
        if has(.fileURL) != nil { return Task { await address(item).flatMap { $0.isFileURL ? .item(.file($0)) : nil } } }
        #endif
        // One that shows in a chat as it is, if there is a choice. An iPhone's own format has to be made into another first.
        let picture = types.first { [.jpeg, .png, .gif, .webP].contains($0) } ?? has(.image)
        // No format at all: the other app gave a picture from its memory, such as a screenshot that was never saved.
        if picture == .image { return Task { await image(item).map { .item(.picture($0)) } } }
        if let form = picture ?? has(.audiovisualContent) { return ready(item, form) }
        // On an iPhone a file comes with a name for what is in it, so a text file is a file and selected words are words.
        if has(.fileURL) != nil, let form = types.first(where: { $0.conforms(to: .data) && !$0.conforms(to: .url) }) { return ready(item, form) }
        if has(.url) != nil { return Task { await address(item).map { $0.isFileURL ? .item(.file($0)) : .link($0.absoluteString) } } }
        if has(.plainText) != nil { return Task { await text(item).flatMap(made) } }
        return types.first { $0.conforms(to: .data) && $0.preferredFilenameExtension != nil }.flatMap { ready(item, $0) }
    }

    @MainActor private static func ready(_ item: NSItemProvider, _ form: UTType) -> Task<Shared?, Never> {
        let file = Shared.item(Landing.file(item, form))
        return Task { file }
    }
    /// An address by itself is a link, also when it came as words.
    private static func made(of text: String) -> Shared? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return nil }
        if !text.contains(where: \.isWhitespace), ["http", "https"].contains(URL(string: text)?.scheme?.lowercased()) { return .link(text) }
        return .words(text)
    }
    @MainActor private static func image(_ item: NSItemProvider) async -> Data? {
        await withCheckedContinuation { done in
            item.loadItem(forTypeIdentifier: UTType.image.identifier) { thing, _ in
                #if os(macOS)
                let drawn = (thing as? NSImage)?.tiffRepresentation
                #else
                let drawn = (thing as? UIImage)?.pngData()
                #endif
                done.resume(returning: drawn ?? thing as? Data ?? (thing as? URL).flatMap { try? Data(contentsOf: $0) })
            }
        }
    }
    @MainActor private static func address(_ item: NSItemProvider) async -> URL? {
        await withCheckedContinuation { done in _ = item.loadObject(ofClass: URL.self) { url, _ in done.resume(returning: url) } }
    }
    @MainActor private static func text(_ item: NSItemProvider) async -> String? {
        await withCheckedContinuation { done in _ = item.loadObject(ofClass: String.self) { text, _ in done.resume(returning: text) } }
    }
}
