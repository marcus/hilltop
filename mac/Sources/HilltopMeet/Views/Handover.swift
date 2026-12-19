import SwiftUI
#if os(macOS)
import AppKit
import UniformTypeIdentifiers

/// Files and pictures on a pasteboard, whether copied or dragged.
@MainActor enum Handover {
    static let types: [NSPasteboard.PasteboardType] = [.fileURL, .png, .tiff] + NSFilePromiseReceiver.readableDraggedTypes.map { .init($0) }

    /// What a paste would attach. Words win when there are both, because a spreadsheet or a web page copies a picture of itself too.
    static func copied(_ board: NSPasteboard) -> [Incoming] {
        let files = files(board)
        if !files.isEmpty { return files }
        let words = (board.string(forType: .string) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        // A picture copied in a browser brings its own address along.
        let isAddress = !words.contains(where: \.isWhitespace) && URL(string: words)?.scheme != nil
        return words.isEmpty || isAddress ? picture(board) : []
    }

    static func carries(_ board: NSPasteboard) -> Bool {
        board.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) || board.canReadObject(forClasses: [NSFilePromiseReceiver.self], options: nil)
            || board.availableType(from: [.png, .tiff]) != nil
    }

    /// Takes what was dropped. A file another app has yet to write comes a moment later.
    static func drop(_ board: NSPasteboard, _ take: @escaping @MainActor ([Incoming]) -> Void) {
        let files = files(board)
        if !files.isEmpty { return take(files) }
        let promises = board.readObjects(forClasses: [NSFilePromiseReceiver.self], options: nil) as? [NSFilePromiseReceiver] ?? []
        guard !promises.isEmpty else { return take(picture(board)) }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Hilltop files").appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for promise in promises {
            promise.receivePromisedFiles(atDestination: folder, options: [:], operationQueue: OperationQueue()) { url, error in
                if error == nil { Task { @MainActor in take([.file(url)]) } }
            }
        }
    }

    private static func files(_ board: NSPasteboard) -> [Incoming] {
        (board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []).map(Incoming.file)
    }
    private static func picture(_ board: NSPasteboard) -> [Incoming] {
        (board.data(forType: .png) ?? board.data(forType: .tiff)).map { [.picture($0)] } ?? []
    }
}

extension ChatStore {
    func saveToDownloads(_ file: Attachment, of message: Message) {
        Task {
            guard let url = await files.save(file, of: message, to: .downloadsDirectory) else { return }
            // Downloads in the Dock gives its usual bounce.
            DistributedNotificationCenter.default().post(name: .init("com.apple.DownloadFileFinished"), object: url.path)
        }
    }
    /// A picture can be pasted into a document, and any file into a folder.
    func copy(_ file: Attachment, of message: Message) {
        Task {
            guard let url = await files.copy(file, of: message) else { return }
            let item = NSPasteboardItem()
            item.setString(url.absoluteString, forType: .fileURL)
            if file.isPicture, let image = files.images[file.id], let png = NSBitmapImageRep(cgImage: (try? await files.large(file, of: message)) ?? image).representation(using: .png, properties: [:]) {
                item.setData(png, forType: .png)
            }
            Clipboard.board.clearContents(); Clipboard.board.writeObjects([item])
        }
    }
}

/// Drag a file out to the Finder or another app.
struct DragOut: ViewModifier {
    let store: ChatStore, file: Attachment, message: Message
    func body(content: Content) -> some View {
        if file.gone != true, !message.isPlaceholder { content.onDrag(item) } else { content }
    }

    private func item() -> NSItemProvider {
        // Given as a file. Given as what is in it, a picture would land in the Finder as "PNG image".
        if let here = store.files.copyInHand(file) { return NSItemProvider(object: here as NSURL) }
        // Not here yet, so it is fetched when it is dropped.
        let later = NSItemProvider(), name = file.name as NSString
        later.suggestedName = name.deletingPathExtension
        later.registerFileRepresentation(forTypeIdentifier: (UTType(filenameExtension: name.pathExtension) ?? .data).identifier, visibility: .all) { [store, file, message] done in
            Task { @MainActor in
                let copy = await store.files.copy(file, of: message)
                done(copy, false, copy == nil ? CocoaError(.fileReadUnknown) : nil)
            }
            return nil
        }
        return later
    }
}

/// Takes files dropped anywhere on the chat, or on a thread. It lies over everything, and clicks go through it.
struct DropArea: View {
    @Environment(\.theme) private var theme
    @Environment(\.motion) private var motion
    let store: ChatStore
    var thread: Message.ID?
    @State private var over = false
    @Environment(\.previewPointer) private var preview

    var body: some View {
        ZStack {
            if over || preview {
                // Follows the corners of a thread's panel.
                let shape = RoundedRectangle(cornerRadius: thread == nil ? 20 : 16, style: .continuous)
                shape.fill(Color(theme.accent).opacity(0.1))
                    .overlay { shape.strokeBorder(Color(theme.accent), lineWidth: 2) }
                    .padding(4).transition(.opacity)
            }
            Catcher(over: $over) { store.attach($0, in: thread) }
        }
        .animation(motion.quick, value: over).accessibilityHidden(true)
    }

    private struct Catcher: NSViewRepresentable {
        @Binding var over: Bool
        let take: @MainActor ([Incoming]) -> Void
        func makeNSView(context: Context) -> DropView { let v = DropView(); v.registerForDraggedTypes(Handover.types); return v }
        func updateNSView(_ view: DropView, context: Context) { view.over = { over = $0 }; view.take = take }
    }

    final class DropView: NSView {
        var over: (Bool) -> Void = { _ in }
        var take: @MainActor ([Incoming]) -> Void = { _ in }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        // A picture dragged out of the chat isn't something to add to it.
        override func draggingEntered(_ drag: NSDraggingInfo) -> NSDragOperation {
            guard drag.draggingSource == nil, Handover.carries(drag.draggingPasteboard) else { return [] }
            over(true)
            return .copy
        }
        override func draggingExited(_ drag: NSDraggingInfo?) { over(false) }
        override func draggingEnded(_ drag: NSDraggingInfo) { over(false) }
        override func performDragOperation(_ drag: NSDraggingInfo) -> Bool {
            over(false)
            Handover.drop(drag.draggingPasteboard, take)
            return true
        }
    }
}
#endif
