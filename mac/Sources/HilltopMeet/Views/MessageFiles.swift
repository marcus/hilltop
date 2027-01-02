import SwiftUI

/// The pictures and files in a message, under its words.
struct MessageFiles: View {
    @Environment(ChatStore.self) private var store: ChatStore?
    let message: Message

    var body: some View {
        if let store {
            // Those on a question's card are there already.
            let below = (message.files ?? []).filter { $0.placed != true || !message.isCard }
            let pictures = below.filter { $0.isPicture && $0.gone != true }, rows = below.filter { !$0.isPicture || $0.gone == true }
            VStack(alignment: .leading, spacing: 4) {
                if pictures.contains(where: { $0.frame != nil }) {
                    // A time stays with its own picture, even when several arrive together.
                    ForEach(pictures) { file in
                        MosaicLayout(shapes: [file.shape]) { PictureTile(store: store, file: file, message: message) }
                        if let frame = file.frame { ShowInVideo(store: store, message: message, frame: frame) }
                    }
                } else if !pictures.isEmpty {
                    MosaicLayout(shapes: pictures.map(\.shape)) {
                        // What you sent is another file once it has gone. It is the same picture, in the same place.
                        ForEach(pictures) { PictureTile(store: store, file: $0, message: message).transition(.identity) }
                    }
                }
                ForEach(rows) { FileRow(store: store, file: $0, message: message).transition(.identity) }
            }
            .padding(.top, message.text.isEmpty ? 0 : 4)
        }
    }
}

struct MosaicLayout: Layout {
    let shapes: [CGSize]
    private func frames(_ proposal: ProposedViewSize) -> [CGRect] {
        Mosaic.frames(shapes, within: max(min(proposal.width ?? Metrics.measure, Metrics.measure), 80))
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        frames(proposal).reduce(CGRect.zero) { $0.union($1) }.size
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, frames(ProposedViewSize(width: bounds.width + 0.5, height: nil))) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }
}

extension EnvironmentValues {
    @Entry var listEdges: ListEdges? = nil
}
/// Where the list around a picture is in the window, when it isn't a scroll view of SwiftUI's.
@MainActor final class ListEdges {
    var frame: () -> CGRect? = { nil }
    /// A place on the screen, in the window, for something that flies from there to a message.
    var flight: (_ to: String, _ from: CGPoint) -> CGPoint? = { _, _ in nil }
}

/// One picture. Its place is kept from the start, so nothing moves when it arrives.
struct PictureTile: View {
    @Environment(\.theme) private var theme
    @Environment(\.motion) private var motion
    let store: ChatStore, file: Attachment, message: Message
    var corner: CGFloat = 12
    /// It belongs to a choice. The other choices' pictures are its neighbors then.
    var among = false
    var part: Int?
    /// For several side by side, which are cropped a little to one shape.
    static func ratio(_ shape: CGSize) -> CGFloat { shape.width > 0 && shape.height > 0 ? min(max(shape.width / shape.height, 0.8), 2) : 1.6 }
    @Environment(\.inThread) private var thread
    private struct Place: Equatable { var frame = CGRect.zero, within: CGRect? }
    @Environment(\.listEdges) private var edges
    @State private var place = Place()

    private var state: FileShelf.State? { store.files.states[file.id] }
    private var image: CGImage? { store.files.images[file.id] }

    var body: some View {
        Button(action: press) {
            Color(theme.code)
                .overlay(alignment: file.shape.height > file.shape.width ? .top : .center) {
                    if let image {
                        Image(decorative: image, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: .fill).transition(.opacity)
                    }
                }
                .overlay { if image == nil { note } }
                .overlay { if let outgoing { Wait(fraction: outgoing, show: true) } }
                .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
                // A white picture on a white page still has an edge.
                .overlay { RoundedRectangle(cornerRadius: corner, style: .continuous).strokeBorder(Color(theme.ink).opacity(corner == 0 ? 0 : 0.08)) }
                .contentShape(Rectangle())
        }
        .modifier(Opens())
        .animation(motion.quick, value: image != nil)
        .onGeometryChange(for: Place.self) { g in
            let frame = g.frame(in: .global)
            return Place(frame: frame, within: g.bounds(of: .scrollView)?.offsetBy(dx: frame.minX, dy: frame.minY))
        } action: { place = $0 }
        #if os(iOS)
        .modifier(GrowsInto(message: message.id, file: file.id))
        #endif
        .modifier(Handling(store: store, file: file, message: message))
        // Outside everything that changes when the picture arrives. Further in, the old view would say it left as it fades out.
        .modifier(OnScreen { if $0 { store.files.show(file, of: message, in: thread) } else { store.files.hide(file, in: thread) } })
        .help(file.name)
        .opacity(store.viewing?.file == file.id && store.viewing?.thread == thread && store.viewing?.from != nil ? 0 : 1)
    }

    private var outgoing: Double? { message.isOnItsWay ? store.files.sending[file.id] : nil }

    private func press() {
        #if os(iOS)
        if image != nil { return store.view(file, of: message, in: thread, among: among, part: part) }
        #endif
        if image != nil { store.view(file, of: message, in: thread, from: place.frame, within: place.within ?? edges?.frame(), among: among, part: part) } else { store.files.show(file, of: message, in: thread, asked: true) }
    }

    @ViewBuilder private var note: some View {
        switch state {
        case .loading(let done): Wait(fraction: done, show: true)
        case .failed(let why): words("arrow.clockwise", why)
        case .gone(let why): words("photo", why)
        case nil: if file.waitsToBeAsked { words("arrow.down", file.sizeText) }
        }
    }

    private func words(_ symbol: String, _ text: String) -> some View {
        ViewThatFits {
            VStack(spacing: 8) {
                Image(systemName: symbol).font(theme.type.toolSymbol)
                Text(text).font(theme.type.secondaryText).multilineTextAlignment(.center).frame(maxWidth: 220).fixedSize(horizontal: false, vertical: true)
            }.padding(12)
            Image(systemName: symbol).font(theme.type.toolSymbol).help(text)
        }
        .foregroundStyle(Color(theme.secondary))
    }
}

/// Loads what is on screen. An iPhone's chat makes all its rows at once, so there a picture has to say when it can be seen.
struct OnScreen: ViewModifier {
    let change: (Bool) -> Void
    func body(content: Content) -> some View {
        #if os(iOS)
        content.onScrollVisibilityChange(threshold: 0.01, change).onDisappear { change(false) }
        #else
        content.onAppear { change(true) }.onDisappear { change(false) }
        #endif
    }
}

/// Any other file: a name and a size. Click to open it.
struct FileRow: View {
    @Environment(\.theme) private var theme
    @Environment(\.motion) private var motion
    let store: ChatStore, file: Attachment, message: Message
    @State private var hovering = false
    @Environment(\.previewPointer) private var preview
    @Environment(\.dynamicTypeSize) private var type
    // Text grows on an iPhone, and the row with it.
    @ScaledMetric(relativeTo: .body) private var height = 52.0
    @ScaledMetric(relativeTo: .body) private var widest = 320.0

    private var state: FileShelf.State? { store.files.states[file.id] }
    private var gone: String? {
        if case .gone(let why) = state { return why }
        return file.gone == true ? "Ask \(message.from?.name ?? "them") to send it again." : nil
    }

    var body: some View {
        Button { store.openFile(file, of: message) } label: {
            HStack(spacing: 12) {
                Image(systemName: file.symbol).font(theme.type.toolSymbol).imageScale(.large).foregroundStyle(Color(gone == nil ? theme.accent : theme.secondary)).frame(width: 24)
                    .dynamicTypeSize(...DynamicTypeSize.large)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(theme.type.button).foregroundStyle(Color(theme.ink)).truncationMode(.middle).lineLimit(type.isAccessibilitySize ? 3 : 1)
                    Text(detail).font(theme.type.secondaryText).foregroundStyle(Color(failed == nil ? theme.secondary : theme.alert)).contentTransition(.identity).lineLimit(Self.detailLines)
                }.multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                // Its place is always there, so the name never moves.
                Color.clear.frame(width: 28, height: 28)
            }
            .padding(.leading, 12).padding(.trailing, 8).padding(.vertical, 6).frame(minHeight: height)
            .background(Color(theme.code), in: RoundedRectangle(cornerRadius: 12, style: .continuous)).contentShape(Rectangle())
        }
        .modifier(Opens()).allowsHitTesting(gone == nil)
        .overlay(alignment: .trailing) {
            Group {
                if case .loading(let done) = state { Wait(fraction: done, show: true) }
                else if message.isOnItsWay { if let sent = store.files.sending[file.id] { Wait(fraction: sent, show: true) } }
                #if os(macOS)
                if hovering || preview || store.files.saved.contains(file.id), gone == nil, !message.isPlaceholder, !message.isOnItsWay, !isLoading { SaveButton(store: store, file: file, message: message) }
                #endif
            }
            .frame(width: 28, height: 28).padding(.trailing, 8)
        }
        .frame(maxWidth: widest)
        .onHover { hovering = $0 }
        .modifier(Handling(store: store, file: file, message: message))
        .help(file.name)
    }

    // An iPhone has no pointer to read the rest with, so what went wrong shows whole.
    #if os(iOS)
    private static let detailLines: Int? = nil
    #else
    private static let detailLines: Int? = 1
    #endif
    /// A name too long for its line breaks before its ending, rather than with a hyphen that isn't part of it.
    private var name: String { type.isAccessibilitySize ? file.name.replacingOccurrences(of: ".", with: "\u{200B}.") : file.name }
    private var isLoading: Bool { if case .loading = state { return true }; return false }
    private var failed: String? { if case .failed(let why) = state { return why }; return nil }
    private var detail: String { gone ?? failed ?? (store.files.saved.contains(file.id) ? "Saved to Downloads" : file.about(in: message)) }
}

/// Offscreen proofs have no pointer. This draws what one would bring out.
private struct PreviewPointer: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    public var previewPointer: Bool { get { self[PreviewPointer.self] } set { self[PreviewPointer.self] = newValue } }
}

/// The thread a list of messages belongs to. Nil in the chat.
private struct InThread: EnvironmentKey { static let defaultValue: Message.ID? = nil }
extension EnvironmentValues {
    var inThread: Message.ID? { get { self[InThread.self] } set { self[InThread.self] = newValue } }
}

/// How far something is, once it has taken long enough to wonder.
struct Wait: View {
    @Environment(\.theme) private var theme
    var fraction: Double?
    var show: Bool
    @Environment(\.offscreen) private var offscreen
    @State private var slow = false

    var body: some View {
        ZStack {
            if show, slow || offscreen {
                Circle().fill(Color(theme.page).opacity(0.92)).frame(width: 28, height: 28)
                if let fraction {
                    Circle().stroke(Color(theme.divider), lineWidth: 2.5).frame(width: 17, height: 17)
                    Circle().trim(from: 0, to: max(fraction, 0.03)).stroke(Color(theme.accent), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90)).frame(width: 17, height: 17).animation(.linear(duration: 0.15), value: fraction)
                } else { ProgressView().controlSize(.small) }
            }
        }
        .task(id: show) {
            slow = false
            guard show else { return }
            try? await Task.sleep(for: .milliseconds(600))
            if !Task.isCancelled { slow = true }
        }
        .accessibilityHidden(true)
    }
}

#if os(macOS)
struct SaveButton: View {
    let store: ChatStore, file: Attachment, message: Message
    var body: some View {
        let done = store.files.saved.contains(file.id)
        ToolButton(done ? "Saved to Downloads" : "Save to Downloads", symbol: done ? "checkmark" : "arrow.down.to.line") { store.saveToDownloads(file, of: message) }
    }
}
#endif

/// A click opens a file. On the Mac it can also be dragged away.
private struct Opens: ViewModifier {
    func body(content: Content) -> some View {
        #if os(macOS)
        content.buttonStyle(AlsoDragged())
        #else
        content.buttonStyle(.plain)
        #endif
    }
}

#if os(macOS)
/// Every other button style keeps the mouse to itself, so a drag that begins on one goes nowhere.
private struct AlsoDragged: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label.onTapGesture { configuration.trigger() } }
}
#endif

/// What can be done with a file: the same for a picture and a row.
private struct Handling: ViewModifier {
    let store: ChatStore, file: Attachment, message: Message
    func body(content: Content) -> some View {
        content
            .contextMenu {
                if !message.isPlaceholder, file.gone != true { FileChoices(store: store, file: file, message: message) }
            }
            #if os(macOS)
            .modifier(DragOut(store: store, file: file, message: message))
            #endif
    }
}

#if os(macOS)
struct FileChoices: View {
    @Environment(\.inThread) private var thread
    let store: ChatStore, file: Attachment, message: Message
    var body: some View {
        Button("Open") { if file.isPicture { store.view(file, of: message, in: thread) } else { store.openFile(file, of: message) } }
        if store.canMakeReaction(file, of: message) {
            Button("Make Reaction", systemImage: "face.smiling") { store.makeReaction(file, of: message, in: thread) }
        }
        Button("Save to Downloads") { store.saveToDownloads(file, of: message) }
        Button("Copy") { store.copy(file, of: message) }
    }
}
#endif

/// What became of a message you sent, when there is something to say.
struct Outcome: View {
    @Environment(ChatStore.self) private var store: ChatStore?
    @Environment(\.theme) private var theme
    @Environment(\.offscreen) private var offscreen
    @Environment(\.inThread) private var thread
    @Environment(\.dynamicTypeSize) private var type
    let message: Message
    @State private var slow = false
    #if os(iOS)
    private static let narrow = true, target: CGFloat? = 44
    #else
    private static let narrow = false, target: CGFloat? = nil
    #endif
    private func choice(_ title: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Text(title).frame(minWidth: Self.target, minHeight: Self.target, alignment: .leading).contentShape(Rectangle()) }
            .buttonStyle(.plain).foregroundStyle(Color(theme.accent))
    }

    var body: some View {
        if let failed = message.failed, !failed.isEmpty {
            // A thread or an iPhone is narrow, so what to do goes under what went wrong.
            let layout = thread == nil && !Self.narrow ? AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12)) : AnyLayout(VStackLayout(alignment: .leading, spacing: Self.narrow ? 0 : 4))
            layout {
                Text("Not sent. \(failed)").foregroundStyle(Color(theme.alert)).fixedSize(horizontal: false, vertical: true)
                if let store {
                    // In very large text, two choices side by side read as one.
                    (type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 12))) {
                        choice("Try Again") { store.sendAgain(message) }
                        choice("Delete") { store.delete(unsent: message) }
                    }
                }
            }.font(theme.type.secondaryText)
        } else if message.isOnItsWay, !message.isPlaceholder {
            // A preview or a file takes a moment, and a file shows how far it is. This is for when nothing is moving, as when it waits for one you sent before it.
            let sent = store?.files.areSent(message) ?? false
            let moving = !sent && message.files?.contains { store?.files.sending[$0.id] != nil } ?? false
            ZStack {
                if store?.isOffline == true && message.files == nil || (slow || offscreen) && !moving {
                    Text("Waiting to send").font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary)).transition(.opacity)
                }
            }
            .task(id: sent) {
                slow = false
                try? await Task.sleep(for: .seconds(sent ? 3 : max(0, 3 + message.date.timeIntervalSinceNow)))
                if !Task.isCancelled { slow = true }
            }
        }
    }
}

extension Message {
    var isOnItsWay: Bool { pending == true && (failed ?? "").isEmpty }
}
