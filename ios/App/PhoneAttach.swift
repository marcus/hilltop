import AVFoundation
import ImageIO
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Adds photos and files to the message being written.
struct AddFiles: View {
    @Environment(\.theme) private var theme
    let store: ChatStore, place: String
    @State private var picking = false
    @State private var picked: [PhotosPickerItem] = []
    @State private var shooting = false
    @State private var browsing = false
    private var room: Int { max(WaitingRoom.most - store.waiting(in: place).count, 1) }

    var body: some View {
        Menu {
            Button("Photos", systemImage: "photo.on.rectangle") { picking = true }
            if Camera.isHere { Button("Camera", systemImage: "camera") { shooting = true } }
            Button("Files", systemImage: "folder") { browsing = true }
        } label: {
            Image(systemName: "plus").font(.toolSymbol).dynamicTypeSize(...DynamicTypeSize.large).foregroundStyle(Color(theme.ink))
                .frame(width: 46, height: 46).contentShape(Rectangle())
        }
        .accessibilityLabel("Attach Files")
        // The system's own picker. Hilltop gets what you choose and can't see the rest, so iOS has nothing to ask.
        .photosPicker(isPresented: $picking, selection: $picked, maxSelectionCount: room, selectionBehavior: .ordered, matching: .images, preferredItemEncoding: .current)
        .onChange(of: picked) {
            guard !picked.isEmpty else { return }
            add(picked.map(PickedFiles.photo)); picked = []
        }
        .fileImporter(isPresented: $browsing, allowedContentTypes: [.item, .folder], allowsMultipleSelection: true) { chosen in
            if case .success(let urls) = chosen { add(urls.map(Incoming.file)) }
        }
        .modifier(TakesPhoto(isPresented: $shooting) { add([PickedFiles.shot($0, at: .now)]) })
    }

    private func add(_ items: [Incoming]) { store.attach(items, in: ChatStore.parts(place).thread) }
}

/// Opens the camera for one photo. iOS asks the first time, and only when someone wants to take one.
struct TakesPhoto: ViewModifier {
    @Environment(\.openURL) private var openURL
    @Binding var isPresented: Bool
    let take: (UIImage) -> Void
    @State private var shooting = false
    @State private var refused = false

    func body(content: Content) -> some View {
        content
            .onChange(of: isPresented) {
                guard isPresented else { return }
                isPresented = false
                switch AVCaptureDevice.authorizationStatus(for: .video) {
                case .authorized: shooting = true
                case .notDetermined: Task { shooting = await AVCaptureDevice.requestAccess(for: .video) }
                default: refused = true
                }
            }
            .fullScreenCover(isPresented: $shooting) { Camera(take: take).ignoresSafeArea() }
            .alert("Hilltop can’t use the camera", isPresented: $refused) {
                Button("Open Settings") { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }
                Button("Cancel", role: .cancel) {}
            } message: { Text("You can allow it in Settings.") }
    }
}

/// Things that take a moment to get here. Each starts on its way at once, and they are added in the order they were chosen.
enum PickedFiles {
    private static func coming(orElse problem: String, _ arrive: @escaping @Sendable () async throws -> URL?) -> Incoming {
        let coming = Task.detached(priority: .userInitiated) {
            do { if let url = try await arrive() { return url } } catch {}
            throw ChatProblem(code: "no_file", message: problem)
        }
        return .photo { try await withTaskCancellationHandler { try await coming.value } onCancel: { coming.cancel() } }
    }

    /// A photo from the library, as it was taken. One that is only in iCloud comes from there first.
    static func photo(_ item: PhotosPickerItem) -> Incoming {
        coming(orElse: "Hilltop couldn’t get that from Photos. Check your connection and try again.") { try await item.loadTransferable(type: Chosen.self)?.url }
    }

    private struct Chosen: Transferable {
        let url: URL
        static var transferRepresentation: some TransferRepresentation {
            FileRepresentation(importedContentType: .image) { try take($0) }
        }
        private static func take(_ received: ReceivedTransferredFile) throws -> Chosen { Chosen(url: try Landing.keep(received.file, as: received.file.lastPathComponent)) }
    }

    /// A photo taken just now. It says when, the right way up, and nothing else.
    static func shot(_ photo: UIImage, at time: Date) -> Incoming {
        coming(orElse: "Hilltop couldn’t keep that photo. Check that your iPhone isn’t full and try again.") {
            let url = try Landing.folder().appendingPathComponent("Photo.jpg"), taken = DateFormatter()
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
            form(item.registeredTypeIdentifiers).map { Landing.file(item, $0) }
        }
    }
}

/// The system's camera. It takes one photo.
struct Camera: UIViewControllerRepresentable {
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
