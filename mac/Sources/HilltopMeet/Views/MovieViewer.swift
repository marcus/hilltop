import AVFoundation
import QuickLook
import SwiftUI

struct ShowInVideo: View {
    @Environment(\.theme) private var theme
    let store: ChatStore, message: Message, frame: VideoFrame

    var body: some View {
        let time = VideoFrame.time(frame.ms)
        Button { store.showMovie(of: message, file: frame.file, at: frame) } label: {
            HStack(spacing: 8) {
                Image(systemName: "play.fill")
                Text(time).monospacedDigit()
            }
            .font(theme.type.button).foregroundStyle(Color(theme.accent))
            #if os(iOS)
            .frame(minHeight: 44)
            #else
            .frame(minHeight: 24)
            #endif
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help("Show in Video").accessibilityLabel("Show in Video").accessibilityValue(VideoFrame.spokenTime(frame.ms))
    }
}

extension VideoFrame {
    static func spokenTime(_ ms: Int) -> String {
        Duration.milliseconds(ms).formatted(.units(allowed: [.minutes, .seconds, .milliseconds], width: .wide))
    }

    /// Use the same outlined oval in the player and the picture that goes.
    func ring(in size: CGSize) -> Mark {
        let at = CGPoint(x: size.width * x, y: size.height * y)
        let r = min(size.width, size.height) * 0.046
        return Mark(.oval, color: MarkColor.blue, width: .thin, unit: r / 11,
                    points: [CGPoint(x: at.x - r, y: at.y - r), CGPoint(x: at.x + r, y: at.y + r)])
    }

    func draw(on image: CGImage) -> CGImage? {
        let size = CGSize(width: image.width, height: image.height)
        return MarkupPicture.draw(image, size, Markup(marks: [ring(in: size)]), firstNumber: 1, scale: 1)
    }

    /// 3.333 s is still the previous frame at 24 fps. Step inside the rounded millisecond.
    var seekTime: Double { (Double(ms) + 0.5) / 1000 }
}

struct MovieViewer: View {
    @Environment(\.theme) private var theme
    let store: ChatStore, movie: Movie

    @State private var url: URL?
    @State private var preview: URL?
    @State private var problem: String?
    @State private var progress: Double?
    @State private var player: AVPlayer?
    @State private var duration = 0.0
    @State private var time = 0.0
    @State private var playing = false
    @State private var shape = CGSize.zero
    @State private var still: CGImage?
    @State private var frame: VideoFrame?
    @State private var capture: Task<Void, Never>?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                Button { store.movie = nil } label: { Image(systemName: "xmark").font(theme.type.toolSymbol) }
                    .modifier(FloatingButton(round: true)).accessibilityLabel("Close").keyboardShortcut(.cancelAction)
                Spacer(minLength: 0)
                if let url {
                    ViewThatFits {
                        Text(url.lastPathComponent.printable()).font(theme.type.heading).foregroundStyle(Color(theme.ink)).fixedSize()
                            .accessibilityLabel("Video, \(url.lastPathComponent.printable())")
                        Color.clear.frame(width: 0, height: 0)
                    }
                }
                Spacer(minLength: 0)
                if store.selected?.canWrite == true, player != nil, problem == nil {
                    Button("Reply to Frame") {
                        if let still, let frame { store.reply(to: movie, image: still, frame: frame) }
                    }
                    .modifier(FloatingButton(primary: true)).fixedSize().disabled(frame == nil)
                }
            }
            .padding(.horizontal, 16)
            #if os(macOS)
            .padding(.leading, 80)
            #endif
            if let problem {
                VStack(spacing: 16) {
                    Text(problem).font(theme.type.button).foregroundStyle(Color(theme.secondary)).multilineTextAlignment(.center)
                    if let url {
                        Button("Open File") { preview = FileShelf.handOut(url) }.modifier(FloatingButton(primary: true))
                    }
                }
                .padding().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let player, let item = player.currentItem {
                picture(player).frame(maxWidth: .infinity, maxHeight: .infinity)
                controls(player, item: item)
            } else {
                Wait(fraction: progress, show: true).frame(maxWidth: .infinity, maxHeight: .infinity).accessibilityLabel("Loading video")
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.vertical, 12)
        .background(Color(theme.page).ignoresSafeArea())
        #if os(macOS)
        .accessibilityElement(children: .contain).accessibilityAddTraits(.isModal)
        #endif
        .accessibilityAction(.escape) { store.movie = nil }
        .quickLookPreview($preview)
        .task { await load() }
        .onDisappear { capture?.cancel(); player?.pause() }
    }

    private func picture(_ player: AVPlayer) -> some View {
        Color.clear.aspectRatio(shape, contentMode: .fit)
            .overlay {
                MovieLayer(player: player)
                if let still { Image(decorative: still, scale: 1).resizable() }
                if let frame {
                    Canvas { context, size in
                        for part in MarkShape.parts(frame.ring(in: size)) {
                            context.stroke(Path(part.path), with: .color(Color(part.color)), lineWidth: part.line)
                        }
                    }
                }
            }
            .clipped()
            .overlay {
                GeometryReader { box in
                    Color.clear.contentShape(Rectangle()).onTapGesture { p in
                        mark(player, x: p.x / box.size.width, y: p.y / box.size.height)
                    }
                }
            }
            .accessibilityElement(children: .ignore).accessibilityLabel("Mark a spot").accessibilityAddTraits(.isButton)
            .accessibilityValue(frame.map { "\(Int(($0.x * 100).rounded()))% across, \(Int(($0.y * 100).rounded()))% down" } ?? "")
            .accessibilityAction { mark(player, x: 0.5, y: 0.5) }
            .accessibilityActions {
                Button("Move left") { move(player, -1, 0) }
                Button("Move right") { move(player, 1, 0) }
                Button("Move up") { move(player, 0, -1) }
                Button("Move down") { move(player, 0, 1) }
            }
            .focusable().focused($focused).focusEffectDisabled()
            #if os(macOS)
            .help("Click to mark a spot").onAppear { focused = true }
            #endif
            .onKeyPress(.space) { mark(player, x: 0.5, y: 0.5); return .handled }
            .onKeyPress(.leftArrow) { move(player, -1, 0); return .handled }
            .onKeyPress(.rightArrow) { move(player, 1, 0); return .handled }
            .onKeyPress(.upArrow) { move(player, 0, -1); return .handled }
            .onKeyPress(.downArrow) { move(player, 0, 1); return .handled }
    }

    private func controls(_ player: AVPlayer, item: AVPlayerItem) -> some View {
        let ms = Int((time * 1000).rounded())
        return HStack(spacing: 12) {
            Button {
                if playing { pause(player) }
                else {
                    clear()
                    if time >= duration { seek(player, 0) }
                    playing = true; player.play()
                }
            } label: {
                Image(systemName: playing ? "pause.fill" : "play.fill").font(theme.type.toolSymbol)
                    .foregroundStyle(Color(theme.accent)).frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel(playing ? "Pause" : "Play")
            Slider(value: Binding(get: { time }, set: { seek(player, $0) }), in: 0...duration)
                .tint(Color(theme.accent)).accessibilityLabel("Scrub video").accessibilityValue(VideoFrame.spokenTime(ms))
            Text(VideoFrame.time(ms)).monospacedDigit().font(theme.type.button).foregroundStyle(Color(theme.ink)).fixedSize().accessibilityHidden(true)
        }
        .frame(maxWidth: 960).padding(.horizontal, 16)
        .onReceive(player.publisher(for: \.rate)) { playing = $0 != 0 }
        .onReceive(item.publisher(for: \.status)) { if $0 == .failed { problem = "This video can’t be played." } }
        .task(id: playing) {
            while playing && !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
                if playing, !Task.isCancelled { time = player.currentTime().seconds }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification, object: item)) { _ in time = duration }
    }

    private func clear() {
        capture?.cancel()
        still = nil; frame = nil
    }

    private func seek(_ player: AVPlayer, _ seconds: Double) {
        player.pause(); playing = false
        clear()
        time = min(seconds, max(duration - 0.001, 0))
        player.seek(to: CMTime(seconds: time, preferredTimescale: 60000), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func move(_ player: AVPlayer, _ dx: Double, _ dy: Double) {
        mark(player, x: (frame?.x ?? 0.5) + dx * 0.01, y: (frame?.y ?? 0.5) + dy * 0.01)
    }

    private func pause(_ player: AVPlayer) {
        guard playing else { return }
        player.pause(); playing = false
        time = player.currentTime().seconds
    }

    private func mark(_ player: AVPlayer, x: Double, y: Double) {
        pause(player)
        let point = CGPoint(x: min(max(x, 0), 1), y: min(max(y, 0), 1))
        if still != nil {
            setFrame(point)
        } else {
            capture?.cancel()
            capture = Task { await freeze(player, at: point) }
        }
    }

    private func setFrame(_ point: CGPoint) {
        frame = VideoFrame(message: movie.message, file: movie.file, ms: Int((time * 1000).rounded()), x: point.x, y: point.y)
    }

    private func freeze(_ player: AVPlayer, at point: CGPoint?) async {
        guard let asset = player.currentItem?.asset else { return }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1600, height: 1600)
        generator.requestedTimeToleranceBefore = .zero; generator.requestedTimeToleranceAfter = .zero
        let moment = CMTime(seconds: min(time, max(duration - 0.001, 0)), preferredTimescale: 60000)
        do {
            let (image, actual) = try await generator.image(at: moment)
            guard !Task.isCancelled else { return }
            shape = CGSize(width: image.width, height: image.height)
            still = image
            time = actual.seconds
            if let point { setFrame(point) }
        } catch { if !Task.isCancelled { problem = "This video can’t be played." } }
    }

    private func load() async {
        do {
            let url = try await store.source.fetch(movie.file, of: movie.message, in: movie.chat, to: nil) { done in
                Task { @MainActor in progress = done }
            }
            guard !Task.isCancelled else { return }
            self.url = url
            let asset = AVURLAsset(url: url)
            duration = try await asset.load(.duration).seconds
            guard duration.isFinite, duration > 0 else { problem = "This video can’t be played."; return }
            let player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
            if let frame = movie.frame { seek(player, frame.seekTime) }
            await freeze(player, at: movie.frame.map { CGPoint(x: $0.x, y: $0.y) })
            if !Task.isCancelled { self.player = player }
        } catch {
            let why = ChatProblem.of(error)
            if url != nil { problem = "This video can’t be played." }
            else if ["no_file", "no_files", "no_message"].contains(why.code) { problem = "This video is no longer available." }
            else { problem = why.message }
        }
    }
}

#if os(macOS)
private struct MovieLayer: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.layer = AVPlayerLayer(player: player); view.wantsLayer = true
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {}
}
#else
private struct MovieLayer: UIViewRepresentable {
    let player: AVPlayer
    final class Screen: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
    }
    func makeUIView(context: Context) -> Screen {
        let view = Screen()
        (view.layer as? AVPlayerLayer)?.player = player
        return view
    }
    func updateUIView(_ view: Screen, context: Context) {}
}
#endif
