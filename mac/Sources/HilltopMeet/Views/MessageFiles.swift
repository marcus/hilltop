import SwiftUI

/// The pictures and files in a message, under its words.
struct MessageFiles: View {
    @Environment(ChatStore.self) private var store: ChatStore?
    let message: Message

    var body: some View {
        if let store {
            let pictures = message.pictures.filter { $0.gone != true }, rows = (message.files ?? []).filter { !$0.isPicture || $0.gone == true }
            VStack(alignment: .leading, spacing: 4) {
                if !pictures.isEmpty {
                    MosaicLayout(shapes: pictures.map(\.shape)) {
                        ForEach(pictures) { PictureTile(store: store, file: $0, message: message) }
                    }
                }
                ForEach(rows) { FileRow(store: store, file: $0, message: message) }
            }
            .padding(.top, message.text.isEmpty ? 0 : 4)
        }
    }
}

private struct MosaicLayout: Layout {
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
@MainActor final class ListEdges { var frame: () -> CGRect? = { nil } }

/// One picture. Its place is kept from the start, so nothing moves when it arrives.
private struct PictureTile: View {
    @Environment(\.theme) private var theme
    @Environment(\.motion) private var motion
    let store: ChatStore, file: Attachment, message: Message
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
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                // A white picture on a white page still has an edge.
                .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color(theme.ink).opacity(0.08)) }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(motion.quick, value: image != nil)
        .onGeometryChange(for: Place.self) { g in
            let frame = g.frame(in: .global)
            return Place(frame: frame, within: g.bounds(of: .scrollView)?.offsetBy(dx: frame.minX, dy: frame.minY))
        } action: { place = $0 }
        .onAppear { store.files.show(file, of: message, in: thread) }
        .onDisappear { store.files.hide(file, in: thread) }
        .modifier(Handling(store: store, file: file, message: message))
        .help(file.name)
        .opacity(store.viewing?.file == file.id && store.viewing?.thread == thread && store.viewing?.from != nil ? 0 : 1)
    }

    private var outgoing: Double? { message.isOnItsWay ? store.files.sending[file.id] : nil }

    private func press() {
        if image != nil { store.view(file, of: message, in: thread, from: place.frame, within: place.within ?? edges?.frame()) } else { store.files.show(file, of: message, in: thread, asked: true) }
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
                Image(systemName: symbol).font(.toolSymbol)
                Text(text).font(.secondaryText).multilineTextAlignment(.center).frame(maxWidth: 220).fixedSize(horizontal: false, vertical: true)
            }.padding(12)
            Image(systemName: symbol).font(.toolSymbol).help(text)
        }
        .foregroundStyle(Color(theme.secondary))
    }
}

/// Any other file: a name and a size. Click to open it.
private struct FileRow: View {
    @Environment(\.theme) private var theme
    @Environment(\.motion) private var motion
    let store: ChatStore, file: Attachment, message: Message
    @State private var hovering = false
    @Environment(\.previewPointer) private var preview

    private var state: FileShelf.State? { store.files.states[file.id] }
    private var gone: String? {
        if case .gone(let why) = state { return why }
        return file.gone == true ? "Ask \(message.from?.name ?? "them") to send it again." : nil
    }

    var body: some View {
        Button { Task { await store.files.open(file, of: message) } } label: {
            HStack(spacing: 12) {
                Image(systemName: file.symbol).font(.toolSymbol).imageScale(.large).foregroundStyle(Color(gone == nil ? theme.accent : theme.secondary)).frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(file.name).font(.button).foregroundStyle(Color(theme.ink)).truncationMode(.middle)
                    Text(detail).font(.secondaryText).foregroundStyle(Color(failed == nil ? theme.secondary : theme.alert)).contentTransition(.identity)
                }.lineLimit(1)
                Spacer(minLength: 0)
                // Its place is always there, so the name never moves.
                Color.clear.frame(width: 28, height: 28)
            }
            .padding(.leading, 12).padding(.trailing, 8).frame(height: 52)
            .background(Color(theme.code), in: RoundedRectangle(cornerRadius: 12, style: .continuous)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).allowsHitTesting(gone == nil)
        .overlay(alignment: .trailing) {
            Group {
                if case .loading(let done) = state { Wait(fraction: done, show: true) }
                else if message.isOnItsWay { if let sent = store.files.sending[file.id] { Wait(fraction: sent, show: true) } }
                else if hovering || preview || store.files.saved.contains(file.id), gone == nil, !message.isPlaceholder { SaveButton(store: store, file: file, message: message) }
            }
            .frame(width: 28, height: 28).padding(.trailing, 8)
        }
        .frame(maxWidth: 320)
        .onHover { hovering = $0 }
        .modifier(Handling(store: store, file: file, message: message))
        .help(file.name)
    }

    private var failed: String? { if case .failed(let why) = state { return why }; return nil }
    private var detail: String { gone ?? failed ?? (store.files.saved.contains(file.id) ? "Saved to Downloads" : file.sizeText) }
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

struct SaveButton: View {
    let store: ChatStore, file: Attachment, message: Message
    var body: some View {
        let done = store.files.saved.contains(file.id)
        ToolButton(done ? "Saved to Downloads" : "Save to Downloads", symbol: done ? "checkmark" : "arrow.down.to.line") { store.saveToDownloads(file, of: message) }
    }
}

/// What can be done with a file: the same for a picture and a row.
private struct Handling: ViewModifier {
    let store: ChatStore, file: Attachment, message: Message
    func body(content: Content) -> some View {
        content
            .contextMenu {
                if !message.isPlaceholder, file.gone != true { FileChoices(store: store, file: file, message: message) }
            }
            #if os(macOS)
            .modifier(DragOut(store: store, file: file))
            #endif
    }
}

struct FileChoices: View {
    @Environment(\.inThread) private var thread
    let store: ChatStore, file: Attachment, message: Message
    var body: some View {
        Button("Open") { if file.isPicture { store.view(file, of: message, in: thread) } else { Task { await store.files.open(file, of: message) } } }
        Button("Save to Downloads") { store.saveToDownloads(file, of: message) }
        Button("Copy") { store.copy(file, of: message) }
    }
}

/// What became of a message you sent, when there is something to say.
struct Outcome: View {
    @Environment(ChatStore.self) private var store: ChatStore?
    @Environment(\.theme) private var theme
    @Environment(\.offscreen) private var offscreen
    @Environment(\.inThread) private var thread
    let message: Message
    @State private var slow = false

    var body: some View {
        if let failed = message.failed, !failed.isEmpty {
            // A thread is narrow, so what to do goes under what went wrong.
            let layout = thread == nil ? AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            layout {
                Text("Not sent. \(failed)").foregroundStyle(Color(theme.alert)).fixedSize(horizontal: false, vertical: true)
                if let store {
                    HStack(spacing: 12) {
                        Button("Try Again") { store.sendAgain(message) }.buttonStyle(.plain).foregroundStyle(Color(theme.accent))
                        Button("Delete") { store.delete(unsent: message) }.buttonStyle(.plain).foregroundStyle(Color(theme.accent))
                    }
                }
            }.font(.secondaryText)
        } else if message.isOnItsWay, !message.isPlaceholder {
            // A file takes a moment, and shows how far it is. This is for when nothing is moving, as when it waits for one you sent before it.
            let sent = store?.files.areSent(message) ?? false
            let moving = !sent && message.files?.contains { store?.files.sending[$0.id] != nil } ?? false
            ZStack {
                if message.files == nil || (slow || offscreen) && !moving {
                    Text("Waiting to send").font(.secondaryText).foregroundStyle(Color(theme.secondary)).transition(.opacity)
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
