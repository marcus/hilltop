import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// The square of a picture that an icon shows.
struct Crop: Equatable {
    static let closest = 4.0
    let picture: CGSize
    private(set) var zoom = 1.0
    /// In the picture's own pixels.
    private(set) var center: CGPoint

    init(_ picture: CGSize) { self.picture = picture; center = CGPoint(x: picture.width / 2, y: picture.height / 2) }

    var side: CGFloat { min(picture.width, picture.height) / zoom }
    var square: CGRect { CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side) }

    /// By so much of the square's width. The picture always fills it.
    mutating func move(_ x: CGFloat, _ y: CGFloat) { put(CGPoint(x: center.x - x * side, y: center.y - y * side)) }
    mutating func zoom(to value: Double) { zoom = min(max(value, 1), Self.closest); put(center) }
    private mutating func put(_ point: CGPoint) {
        center = CGPoint(x: min(max(point.x, side / 2), picture.width - side / 2), y: min(max(point.y, side / 2), picture.height - side / 2))
    }
}

/// A picture someone chose for their icon, on its way in.
struct ChosenPicture: Identifiable {
    let id = UUID()
    let load: @Sendable () async throws -> CGImage

    /// More than this isn't seen, however close someone looks.
    private static let most = 2048
    static func file(_ url: URL) -> ChosenPicture {
        ChosenPicture {
            let ours = url.startAccessingSecurityScopedResource()
            defer { if ours { url.stopAccessingSecurityScopedResource() } }
            return try read(CGImageSourceCreateWithURL(url as CFURL, nil))
        }
    }
    static func data(_ get: @escaping @Sendable () async throws -> Data?) -> ChosenPicture {
        ChosenPicture { try read(try await get().flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }) }
    }
    private static func read(_ source: CGImageSource?) throws -> CGImage {
        guard let source, let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                                                    kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: most] as [CFString: Any] as CFDictionary)
        else { throw ChatProblem(code: "no_picture", message: "Hilltop can’t use this picture. Try another one.") }
        return image
    }

    /// The part that shows, as a file for the command. That makes the small copy that others get.
    static func cut(_ image: CGImage, _ crop: Crop) throws -> URL {
        let side = min(Int(crop.side.rounded(.up)), 1024), scale = CGFloat(side) / crop.side
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        guard let on = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw ChatProblem(code: "no_picture", message: "Hilltop can’t use this picture. Try another one.") }
        on.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); on.fill(CGRect(x: 0, y: 0, width: side, height: side))
        on.interpolationQuality = .high
        // Its origin is at the bottom.
        on.draw(image, in: CGRect(x: -crop.square.minX * scale, y: (crop.square.maxY - crop.picture.height) * scale, width: crop.picture.width * scale, height: crop.picture.height * scale))
        guard let cut = on.makeImage(), let out = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(out, cut, nil)
        guard CGImageDestinationFinalize(out) else { throw CocoaError(.fileWriteUnknown) }
        return url
    }
}

/// Move and zoom the picture in the shape others will see it in.
struct PictureCrop: View {
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    private let chosen: ChosenPicture, shape: IconShape
    private let reaction: (store: ChatStore, draft: ReactionDraft)?
    private let use: ((URL) -> Void)?

    init(chosen: ChosenPicture, shape: IconShape = .person, use: @escaping (URL) -> Void) {
        self.chosen = chosen; self.shape = shape; self.use = use; reaction = nil
    }

    init(store: ChatStore, draft: ReactionDraft) {
        chosen = ChosenPicture { try await store.files.large(draft.file, of: draft.message) }
        shape = .group; reaction = (store, draft); use = nil
    }

    private var chat: Chat? { reaction.flatMap { $0.store.chat($0.draft.message.chat) } }
    @State private var name = ""
    @State private var saving = false
    @State private var image: CGImage?
    @State private var crop = Crop(CGSize(width: 1, height: 1))
    @State private var problem: String?

    private var title: String { reaction == nil ? "Move and Zoom" : "Make Reaction" }
    private var action: String { reaction == nil ? "Use Picture" : "Add and React" }
    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var taken: Bool { chat?.art?.contains { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame } == true }
    private var disabled: Bool { saving || image == nil || reaction != nil && (trimmed.isEmpty || taken) }

    @ViewBuilder private var naming: some View {
        if let reaction, let chat {
            VStack(alignment: .leading, spacing: 8) {
                Text("For everyone in \(reaction.store.group(of: chat)?.title ?? chat.title)").font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary)).lineLimit(2)
                TextField("Reaction name", text: $name).accessibilityLabel("Reaction name").textFieldStyle(.roundedBorder)
                    .disabled(image == nil || saving).autocorrectionDisabled().onChange(of: name) { problem = nil }.onSubmit(finish)
                if image != nil, let why = taken ? "That name is already in use." : problem {
                    Text(why).font(theme.type.secondaryText).foregroundStyle(Color(theme.alert)).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    var body: some View {
        #if os(macOS)
        VStack(spacing: 16) {
            Text(title).font(theme.type.panelTitle).foregroundStyle(Color(theme.ink)).accessibilityAddTraits(.isHeader)
            stage.frame(width: reaction == nil ? 320 : 256, height: reaction == nil ? 320 : 256).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            slider.frame(width: 240)
            if reaction != nil { naming.frame(width: 296) }
            HStack(spacing: 8) {
                Button("Cancel") { dismiss() }.buttonStyle(ActionButton(primary: false)).keyboardShortcut(.cancelAction)
                Button(action, action: finish).buttonStyle(ActionButton()).keyboardShortcut(.defaultAction).disabled(disabled)
            }
        }
        .padding(20).background(Color(theme.page)).task { await load() }
        #else
        NavigationStack {
            Group {
                if reaction != nil {
                    GeometryReader { room in
                        ScrollView {
                            VStack(spacing: 12) {
                                stage.aspectRatio(1, contentMode: .fit).frame(maxWidth: min(520, max(168, room.size.height - 176)))
                                slider.frame(maxWidth: 320).padding(.horizontal, 32)
                                naming.padding(.horizontal, 24)
                            }.padding(.vertical, 12)
                        }.scrollBounceBehavior(.basedOnSize).scrollDismissesKeyboard(.interactively)
                    }
                    .safeAreaInset(edge: .bottom) {
                        Button(action, action: finish).buttonStyle(.borderedProminent).controlSize(.large).tint(Color(theme.button))
                            .disabled(disabled).padding(.vertical, 8)
                    }
                } else {
                    VStack(spacing: 24) {
                        Spacer(minLength: 0)
                        stage.aspectRatio(1, contentMode: .fit).frame(maxWidth: 520)
                        slider.frame(maxWidth: 320).padding(.horizontal, 32)
                        Spacer(minLength: 0)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(theme.page))
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark", role: .close) { dismiss() }.tint(Color(theme.ink)) }
                if reaction == nil {
                    ToolbarItem(placement: .confirmationAction) { Button("Use Picture", action: finish).fontWeight(.semibold).buttonStyle(.glassProminent).tint(Color(theme.button)).disabled(disabled) }
                }
            }
        }
        .task { await load() }
        #endif
    }

    private var stage: some View {
        ZStack {
            Color(theme.code)
            if let image { CropStage(image: image, shape: shape, crop: $crop) }
            else if let problem { Text(problem).font(theme.type.control).foregroundStyle(Color(theme.secondary)).multilineTextAlignment(.center).padding(24) }
            else { Wait(fraction: nil, show: true) }
        }
    }

    private var slider: some View {
        HStack(spacing: 10) {
            Image(systemName: "minus.magnifyingglass").accessibilityHidden(true)
            Slider(value: Binding { crop.zoom } set: { crop.zoom(to: $0) }, in: 1...Crop.closest) { Text("Zoom") }.labelsHidden()
            Image(systemName: "plus.magnifyingglass").accessibilityHidden(true)
        }
        .foregroundStyle(Color(theme.secondary)).disabled(image == nil)
    }

    private func load() async {
        guard image == nil else { return }
        do {
            let load = chosen.load
            let ready = try await Task.detached(priority: .userInitiated) { try await load() }.value
            crop = Crop(CGSize(width: ready.width, height: ready.height)); image = ready
        } catch { problem = (error as? ChatProblem)?.message ?? "Hilltop couldn’t get this picture. Check your connection and try again." }
    }

    private func finish() {
        guard let image, !disabled else { return }
        do {
            let file = try ChosenPicture.cut(image, crop)
            guard let reaction else { dismiss(); use?(file); return }
            saving = true
            Task {
                defer { saving = false }
                do { try await reaction.store.addReaction(trimmed, picture: file, to: reaction.draft.message); dismiss() }
                catch { problem = ChatProblem.of(error).message }
            }
        } catch { if reaction == nil { self.image = nil }; problem = "Hilltop couldn’t save this picture. Check that there is room for it and try again." }
    }
}

private struct CropStage: View {
    @Environment(\.theme) private var theme
    let image: CGImage, shape: IconShape
    @Binding var crop: Crop
    @State private var moved = CGSize.zero
    @State private var pinched = 1.0
    @FocusState private var focused: Bool
    /// It has the keyboard from the start, and shows that once keys are used.
    @State private var keyed = false

    var body: some View {
        GeometryReader { room in
            let side = min(room.size.width, room.size.height) - 32, scale = side / crop.side
            let picture = Image(decorative: image, scale: 1).resizable().interpolation(.high)
                .frame(width: crop.picture.width * scale, height: crop.picture.height * scale).background(.white)
            let x = (crop.picture.width / 2 - crop.center.x) * scale, y = (crop.picture.height / 2 - crop.center.y) * scale
            ZStack {
                // What stays outside is still there to move in.
                picture.overlay { Color(theme.overPicture).opacity(0.6) }.offset(x: x, y: y)
                picture.offset(x: x, y: y).frame(width: side, height: side).clipShape(shape)
                shape.strokeBorder(Color(theme.onPicture), lineWidth: focused && keyed ? 3 : 1).frame(width: side + 2, height: side + 2)
            }
                .frame(width: room.size.width, height: room.size.height).clipped()
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 1)
                    .onChanged { now in
                        crop.move((now.translation.width - moved.width) / side, (now.translation.height - moved.height) / side)
                        moved = now.translation
                    }
                    .onEnded { _ in moved = .zero }
                    .simultaneously(with: MagnifyGesture()
                        .onChanged { crop.zoom(to: crop.zoom * $0.magnification / pinched); pinched = $0.magnification }
                        .onEnded { _ in pinched = 1 }))
        }
        #if os(macOS)
        .focusable(interactions: .edit).focused($focused).focusEffectDisabled()
        .onAppear { focused = true }
        .onChange(of: focused) { _, now in if !now { keyed = true } }
        .onMoveCommand { way in
            keyed = true
            switch way {
            case .left: crop.move(-0.05, 0)
            case .right: crop.move(0.05, 0)
            case .up: crop.move(0, -0.05)
            case .down: crop.move(0, 0.05)
            @unknown default: break
            }
        }
        #endif
        .accessibilityElement().accessibilityLabel("Picture").accessibilityAddTraits(.isImage)
        .accessibilityActions {
            Button("Move Left") { crop.move(-0.1, 0) }; Button("Move Right") { crop.move(0.1, 0) }
            Button("Move Up") { crop.move(0, -0.1) }; Button("Move Down") { crop.move(0, 0.1) }
        }
    }
}

#if os(macOS)
/// Where a picture for an icon comes from.
enum PictureSource { case file, words }

/// Asks for a picture and lets you move it into its shape, or makes one with you.
struct ChoosesPicture: ViewModifier {
    @Binding var from: PictureSource?
    var shape = IconShape.person
    let use: (URL) -> Void
    @State private var chosen: ChosenPicture?

    func body(content: Content) -> some View {
        content
            .fileImporter(isPresented: shows(.file), allowedContentTypes: [.image]) { if case .success(let url) = $0 { chosen = .file(url) } }
            .sheet(item: $chosen) { PictureCrop(chosen: $0, shape: shape, use: use).modifier(Themed()) }
            .background { Color.clear.sheet(isPresented: shows(.words)) { PictureMaker(shape: shape, use: use).modifier(Themed()) } }
    }
    private func shows(_ source: PictureSource) -> Binding<Bool> { Binding { from == source } set: { if !$0, from == source { from = nil } } }
}
#endif
