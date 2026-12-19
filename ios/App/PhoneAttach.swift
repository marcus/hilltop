import AVFoundation
import ImageIO
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Adds photos and files to the message being written.
struct AddFiles: View {
    @Environment(\.theme) private var theme
    @Environment(\.openURL) private var openURL
    let store: ChatStore, place: String
    @State private var picking = false
    @State private var picked: [PhotosPickerItem] = []
    @State private var shooting = false
    @State private var refused = false
    @State private var browsing = false
    private var room: Int { max(WaitingRoom.most - store.waiting(in: place).count, 1) }

    var body: some View {
        Menu {
            Button("Photos", systemImage: "photo.on.rectangle") { picking = true }
            if Camera.isHere { Button("Camera", systemImage: "camera", action: shoot) }
            Button("Files", systemImage: "folder") { browsing = true }
        } label: {
            Image(systemName: "plus").font(.toolSymbol).dynamicTypeSize(...DynamicTypeSize.large).foregroundStyle(Color(theme.ink))
                .frame(width: 46, height: 46).contentShape(Rectangle())
        }
        .accessibilityLabel("Attach Files")
        // The system's own picker. Hilltop gets what you choose and can't see the rest, so iOS has nothing to ask.
        .photosPicker(isPresented: $picking, selection: $picked, maxSelectionCount: room, selectionBehavior: .ordered, matching: .any(of: [.images, .videos]), preferredItemEncoding: .current)
        .modifier(WithoutPlaces())
        .onChange(of: picked) {
            guard !picked.isEmpty else { return }
            add(picked.map(PickedFiles.photo)); picked = []
        }
        .fileImporter(isPresented: $browsing, allowedContentTypes: [.item, .folder], allowsMultipleSelection: true) { chosen in
            if case .success(let urls) = chosen { add(urls.map(Incoming.file)) }
        }
        .fullScreenCover(isPresented: $shooting) { Camera { add([PickedFiles.shot($0, at: .now)]) }.ignoresSafeArea() }
        .alert("Hilltop can’t use the camera", isPresented: $refused) {
            Button("Open Settings") { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("You can allow it in Settings.") }
    }

    private func add(_ items: [Incoming]) { store.attach(items, in: ChatStore.parts(place).thread) }

    /// iOS asks the first time, and only when someone wants to take a photo.
    private func shoot() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: shooting = true
        case .notDetermined: Task { shooting = await AVCaptureDevice.requestAccess(for: .video) }
        default: refused = true
        }
    }
}

/// Hilltop takes the place out of every photo it sends. From iOS 27 the picker can leave it out already, and then doesn't say it is included.
private struct WithoutPlaces: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 27, *) { content.photosPickerMetadataOptions(.removeLocation) } else { content }
    }
}

/// Things that take a moment to get here. Each starts on its way at once, and they are added in the order they were chosen.
enum PickedFiles {
    /// A folder of its own, so a file keeps its name.
    static func folder() throws -> URL {
        let folder = FileShelf.arriving.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private static func coming(orElse problem: String, _ arrive: @escaping @Sendable () async throws -> URL?) -> Incoming {
        let coming = Task.detached(priority: .userInitiated) {
            do { if let url = try await arrive() { return url } } catch {}
            throw ChatProblem(code: "no_file", message: problem)
        }
        return .photo { try await withTaskCancellationHandler { try await coming.value } onCancel: { coming.cancel() } }
    }

    /// A photo or video from the library, as it was taken. One that is only in iCloud comes from there first.
    static func photo(_ item: PhotosPickerItem) -> Incoming {
        coming(orElse: "Hilltop couldn’t get that from Photos. Check your connection and try again.") { try await item.loadTransferable(type: Chosen.self)?.url }
    }

    private struct Chosen: Transferable {
        let url: URL
        static var transferRepresentation: some TransferRepresentation {
            FileRepresentation(importedContentType: .image) { try take($0) }
            FileRepresentation(importedContentType: .movie) { try take($0) }
        }
        private static func take(_ received: ReceivedTransferredFile) throws -> Chosen { Chosen(url: try keep(received.file, as: received.file.lastPathComponent)) }
    }

    /// What the system hands over is gone again a moment later.
    static func keep(_ file: URL, as name: String) throws -> URL {
        let folder = try folder(), url = folder.appendingPathComponent(name)
        do { try FileManager.default.copyItem(at: file, to: url) } catch { try? FileManager.default.removeItem(at: folder); throw error }
        return url
    }

    /// A photo taken just now. It says when, the right way up, and nothing else.
    static func shot(_ photo: UIImage, at time: Date) -> Incoming {
        coming(orElse: "Hilltop couldn’t keep that photo. Check that your iPhone isn’t full and try again.") {
            let url = try folder().appendingPathComponent("Photo.jpg"), taken = DateFormatter()
            taken.locale = Locale(identifier: "en_US_POSIX"); taken.dateFormat = "yyyy:MM:dd HH:mm:ss"
            guard let image = photo.cgImage, let out = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
            let turn: CGImagePropertyOrientation = switch photo.imageOrientation {
            case .down: .down
            case .left: .left
            case .right: .right
            case .upMirrored: .upMirrored
            case .downMirrored: .downMirrored
            case .leftMirrored: .leftMirrored
            case .rightMirrored: .rightMirrored
            default: .up
            }
            CGImageDestinationAddImage(out, image, [kCGImageDestinationLossyCompressionQuality: 0.9, kCGImagePropertyOrientation: turn.rawValue,
                                                    kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: taken.string(from: time)]] as [CFString: Any] as CFDictionary)
            return CGImageDestinationFinalize(out) ? url : nil
        }
    }
}

/// Files and pictures someone has copied.
@MainActor enum Pasted {
    /// The first of a copied thing's forms that is a file, rather than words or a link.
    private static func form(_ types: [String]) -> UTType? {
        types.lazy.compactMap { UTType($0) }.first { type in
            type.conforms(to: .data) && type.preferredFilenameExtension != nil && ![UTType.text, .url, .rtfd, .flatRTFD, .webArchive].contains { type.conforms(to: $0) }
        }
    }

    /// Whether there is something to paste besides words. Looking doesn't read any of it.
    static func waits(on board: UIPasteboard) -> Bool { board.types(forItemSet: nil)?.contains { form($0) != nil } ?? false }

    /// What a paste would attach. Words win when there are both, because a spreadsheet or a web page copies a picture of itself too.
    static func files(on board: UIPasteboard) -> [Incoming] {
        guard waits(on: board) else { return [] }
        let words = (board.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        // A picture copied in a browser brings its own address along.
        let isAddress = !words.contains(where: \.isWhitespace) && URL(string: words)?.scheme != nil
        guard words.isEmpty || isAddress else { return [] }
        return board.itemProviders.compactMap { item in
            form(item.registeredTypeIdentifiers).map { arriving(item, $0, as: name(item.suggestedName ?? "", $0)) }
        }
    }

    /// The other app may have given it any name, such as the title of a page.
    private static func name(_ given: String, _ type: UTType) -> String {
        let words = given.components(separatedBy: CharacterSet(charactersIn: "/:").union(.controlCharacters)).joined(separator: "-")
            .trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: ".")))
        let name = words.isEmpty ? type.conforms(to: .image) ? "Picture" : "File" : words, ending = (name as NSString).pathExtension
        // What follows a dot isn't always an ending.
        if !ending.isEmpty, name.utf8.count < 200, UTType(filenameExtension: ending)?.conforms(to: type) == true { return name }
        return "\(name.prefix(60)).\(type.preferredFilenameExtension ?? "")"
    }

    /// Asked for while the paste is going on. Later, iOS would want to know whether that is all right.
    private static func arriving(_ item: NSItemProvider, _ type: UTType, as name: String) -> Incoming {
        let (files, coming) = AsyncStream<URL?>.makeStream()
        _ = item.loadFileRepresentation(forTypeIdentifier: type.identifier) { file, _ in
            let url = file.flatMap { try? PickedFiles.keep($0, as: name) }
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

/// The system's camera. It takes one photo, which goes into the message box.
private struct Camera: UIViewControllerRepresentable {
    static var isHere: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }
    @Environment(\.dismiss) private var dismiss
    let take: (UIImage) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let camera = UIImagePickerController()
        camera.sourceType = .camera; camera.mediaTypes = [UTType.image.identifier]; camera.delegate = context.coordinator
        return camera
    }
    func updateUIViewController(_ camera: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let camera: Camera
        init(_ camera: Camera) { self.camera = camera }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let photo = info[.originalImage] as? UIImage { camera.take(photo) }
            camera.dismiss()
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { camera.dismiss() }
    }
}
