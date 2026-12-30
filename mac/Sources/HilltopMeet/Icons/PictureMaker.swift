import ImagePlayground
import SwiftUI

/// Describe a picture and have Apple's Image Playground make it, for a group or for yourself. All you make stays to choose from until you close this.
struct PictureMaker: View {
    struct Made: Identifiable { let id = UUID(); let image: CGImage }
    /// Apple's own symbol for it.
    static let symbol = "apple.image.playground"
    private static let question = "What should it show?"

    @Environment(\.theme) private var theme
    @Environment(\.motion) private var motion
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    let shape: IconShape
    let use: (URL) -> Void
    @State var words = ""
    @State var made: [Made] = []
    @State private var picked: Made.ID?
    @State private var asking = false
    @State private var problem: String?
    @FocusState private var writing: Bool
    #if os(macOS)
    private static let size: CGFloat = 160, small: CGFloat = 40, button: CGFloat = 32
    #else
    private static let size: CGFloat = 132, small: CGFloat = 52, button: CGFloat = 44
    #endif

    private var shown: Made? { made.first { $0.id == picked } ?? made.last }

    var body: some View {
        SmallSheet(title: "Create a Picture", action: "Use Picture", ready: shown != nil, act: finish, close: { dismiss() }, problem: problem) {
            VStack(spacing: 14) {
                preview
                if made.count > 1 { others }
            }.frame(maxWidth: .infinity)
            // One line has no room for very large words.
            if type.isAccessibilitySize { SheetHeading(Self.question) }
            FormLine("") {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    PlainField(label: type.isAccessibilitySize ? "" : Self.question, text: $words, axis: .vertical).accessibilityLabel(Self.question).lineLimit(1...4).focused($writing).onSubmit(create)
                        #if os(iOS)
                        .submitLabel(.go)
                        .onChange(of: words) { old, new in if writing, let before = Self.beforeReturn(old, new) { words = before; create() } }
                        #endif
                    #if os(macOS)
                    createButton
                    #endif
                }
            }
            #if os(iOS)
            createButton
            #endif
        } beside: {}
        .modifier(AsksPlayground(isPresented: $asking, words: words, done: take))
        .interactiveDismissDisabled(!made.isEmpty)
        .onAppear { if made.isEmpty { writing = true } }
    }

    private var createButton: some View {
        Button(action: create) {
            Text(made.isEmpty ? "Create" : "Create Another").multilineTextAlignment(.center)
                #if os(iOS)
                .frame(maxWidth: .infinity)
                #endif
        }
        .buttonStyle(ActionButton(primary: made.isEmpty, height: Self.button)).disabled(words.trimmed.isEmpty)
    }

    private var preview: some View {
        ZStack {
            if let shown { picture(shown, Self.size).id(shown.id).transition(motion.reduced ? .identity : .scale(scale: 0.9).combined(with: .opacity)) }
            else { shape.fill(Color(theme.code)).overlay { Image(systemName: Self.symbol).font(.system(size: Self.size * 0.28)).foregroundStyle(Color(theme.secondary)) } }
        }
        .frame(width: Self.size, height: Self.size).animation(motion.slide, value: shown?.id)
        .accessibilityElement().accessibilityLabel(shown == nil ? "No picture yet" : "Picture").accessibilityAddTraits(.isImage)
    }

    private var others: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(Array(made.enumerated()), id: \.element.id) { i, one in
                    let current = one.id == shown?.id
                    Button { picked = one.id } label: {
                        picture(one, Self.small).padding(4).overlay { if current { shape.strokeBorder(Color(theme.accent), lineWidth: 3) } }.contentShape(shape)
                    }.buttonStyle(.plain).accessibilityLabel("Picture \(i + 1) of \(made.count)").accessibilityAddTraits(current ? .isSelected : [])
                }
            }
        }
        .scrollIndicators(.never).scrollBounceBehavior(.basedOnSize, axes: .horizontal).defaultScrollAnchor(.trailing).fixedSize(horizontal: made.count < 6, vertical: true)
    }
    private func picture(_ one: Made, _ size: CGFloat) -> some View {
        Image(decorative: one.image, scale: 1).resizable().interpolation(.high).scaledToFill().frame(width: size, height: size).modifier(PictureEdge(shape: shape, size: size))
    }

    /// Return starts a new line in a field that grows, and here it means Create. The last letters or a correction can come together with it. Lines you paste stay.
    static func beforeReturn(_ old: String, _ new: String) -> String? {
        guard new.filter(\.isNewline).count == old.filter(\.isNewline).count + 1 else { return nil }
        if new.last?.isNewline == true { return String(new.dropLast()) }
        return new.count == old.count + 1 ? old : nil
    }
    private func create() {
        guard !words.trimmed.isEmpty else { return }
        problem = nil; writing = false; asking = true
    }
    private func take(_ url: URL) {
        // The file goes as soon as this returns.
        let data = try? Data(contentsOf: url), load = ChosenPicture.data { data }.load
        Task {
            do {
                let one = Made(image: try await Task.detached(priority: .userInitiated) { try await load() }.value)
                made.append(one); picked = one.id
                AccessibilityNotification.Announcement("Picture made").post()
            } catch { problem = "Hilltop couldn’t get this picture. Try making it again." }
        }
    }
    private func finish() {
        guard let image = shown?.image else { return }
        do { let file = try ChosenPicture.cut(image, Crop(CGSize(width: image.width, height: image.height))); dismiss(); use(file) }
        catch { problem = "Hilltop couldn’t save this picture. Check that there is room for it and try again." }
    }
}

/// Shows something only where Apple Intelligence can make a picture. Elsewhere it isn't there.
struct WherePicturesAreMade<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        #if DEBUG
        if let pretends = PretendPlayground.isOn { if pretends { content } } else { real }
        #else
        real
        #endif
    }
    @ViewBuilder private var real: some View { if #available(macOS 15.1, iOS 18.1, *) { Supported { content } } }

    @available(macOS 15.1, iOS 18.1, *) private struct Supported: View {
        @Environment(\.supportsImagePlayground) private var supported
        @ViewBuilder let content: Content
        var body: some View { if supported { content } }
    }
}

/// Apple's sheet, with your words as you wrote them. It does the waiting and offers its styles, and says so itself when it can't make something.
private struct AsksPlayground: ViewModifier {
    @Binding var isPresented: Bool
    let words: String, done: (URL) -> Void
    /// An icon is mostly seen small. Newer systems show this right after the words.
    private static let hint = "with one clear subject"

    func body(content: Content) -> some View {
        #if DEBUG
        if PretendPlayground.isOn == true { content.sheet(isPresented: $isPresented) { PretendPlayground(words: words, done: done) } } else { real(content) }
        #else
        real(content)
        #endif
    }
    @ViewBuilder private func real(_ content: Content) -> some View {
        if #available(macOS 15.1, iOS 18.1, *) {
            content.imagePlaygroundSheet(isPresented: $isPresented, concepts: [.text(words), .text(Self.hint)], onCompletion: done)
        } else { content }
    }
}

#if DEBUG
/// In place of Apple's sheet where there is none, as in the simulator: a kite in the wind, another color each time. `HILLTOP_PLAYGROUND=pretend` turns it on.
struct PretendPlayground: View {
    /// Nothing asks the device.
    @MainActor static var isOn: Bool? = ProcessInfo.processInfo.environment["HILLTOP_PLAYGROUND"] == "pretend" ? true : nil
    @MainActor private static var turn = 0
    @Environment(\.dismiss) private var dismiss
    let words: String, done: (URL) -> Void

    var body: some View {
        VStack(spacing: 16) {
            Text(words).font(.headline)
            Text("Not the real Image Playground").font(.footnote).foregroundStyle(.secondary)
            HStack { Button("Cancel Making") { dismiss() }; Button("Done Making", action: make).buttonStyle(.borderedProminent) }
        }.padding(32)
    }
    private func make() {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        if let image = Self.next(), let out = CGImageDestinationCreateWithURL(file as CFURL, "public.png" as CFString, 1, nil) { CGImageDestinationAddImage(out, image, nil); CGImageDestinationFinalize(out) }
        dismiss(); done(file)
        try? FileManager.default.removeItem(at: file)
    }
    @MainActor static func next() -> CGImage? {
        turn += 1
        let skies: [Color] = [.cyan, .orange, .indigo, .mint], sky = skies[turn % skies.count]
        let drawing = Canvas { on, size in
            let all = CGRect(origin: .zero, size: size), w = size.width
            on.fill(Path(all), with: .linearGradient(Gradient(colors: [sky.opacity(0.55), sky]), startPoint: .zero, endPoint: CGPoint(x: 0, y: w)))
            on.fill(Path(ellipseIn: CGRect(x: -w * 0.3, y: w * 0.72, width: w * 1.6, height: w)), with: .color(.green))
            var kite = Path(); kite.addLines([CGPoint(x: w * 0.55, y: w * 0.15), CGPoint(x: w * 0.78, y: w * 0.36), CGPoint(x: w * 0.5, y: w * 0.68), CGPoint(x: w * 0.32, y: w * 0.32)]); kite.closeSubpath()
            on.fill(kite, with: .color(.red))
            var tail = Path(); tail.move(to: CGPoint(x: w * 0.5, y: w * 0.68)); tail.addQuadCurve(to: CGPoint(x: w * 0.25, y: w * 0.9), control: CGPoint(x: w * 0.5, y: w * 0.85))
            on.stroke(tail, with: .color(.white), lineWidth: w * 0.015)
        }.frame(width: 1024, height: 1024)
        let renderer = ImageRenderer(content: drawing); renderer.scale = 1
        return renderer.cgImage
    }
}
#endif
