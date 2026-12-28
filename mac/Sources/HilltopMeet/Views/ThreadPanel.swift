#if os(macOS)
import SwiftUI

/// One thread beside the chat: the message that started it, the replies and a message box of its own.
struct ThreadPanel: View {
    @Environment(\.theme) private var theme
    @Bindable var store: ChatStore
    let chat: Chat, thread: Message.ID
    let bounds: ThreadWidth
    @GestureState private var dragging: CGFloat?
    @State private var hovering = false
    @FocusState private var resizing: Bool

    var body: some View {
        // The replies go by under the title.
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                // Code in the box lies on the box, so it keeps its usual color.
                Transcript(store: store, chat: chat, thread: thread, topInset: header - 8).padding(.top, 8).padding(.bottom, chat.canWrite ? 0 : 12).environment(\.theme, theme.onPanel).zIndex(1)
                if chat.canWrite { Composer(store: store, chat: chat.still, thread: thread) }
            }
            .id(thread).environment(\.inThread, thread)
            HStack(spacing: 6) {
                Text("Thread").font(theme.type.panelTitle).foregroundStyle(Color(theme.ink)).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                // With no message box to take Esc, the button does.
                ToolButton("Close Thread", symbol: "xmark") { store.closeThread() }.keyboardShortcut(chat.canWrite || store.viewing != nil ? nil : .cancelAction)
            }
            .padding(.leading, Metrics.threadSide).padding(.trailing, 12).padding(.top, 8).frame(height: header)
            .background(alignment: .top) {
                SoftEdge(.top, solid: header - 4).clipShape(UnevenRoundedRectangle(topLeadingRadius: 20, topTrailingRadius: 20, style: .continuous))
            }
        }
        .frame(maxHeight: .infinity)
        .background(Color(theme.sidebar), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay { if chat.isActive { DropArea(store: store, thread: thread) } }
        .padding(.trailing, 12).padding(.bottom, 12)
        .frame(width: bounds.fit(dragging ?? store.keep.threadWidth))
        .overlay(alignment: .leading) {
            if bounds.range.lowerBound < bounds.range.upperBound { divider }
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Thread")
    }
    private var header: CGFloat { max(44, (theme.type.chrome * 24).rounded(.up) + 16) }
    private var divider: some View {
        let width = bounds.fit(store.keep.threadWidth)
        return Capsule()
            .fill(Color(resizing ? theme.accent : hovering || dragging != nil ? theme.secondary : theme.outline))
            .frame(width: resizing ? 4 : 3, height: 32)
            .frame(width: 12).frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .onHover { inside in
                guard inside != hovering else { return }
                hovering = inside
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .onDisappear {
                if hovering { NSCursor.pop(); hovering = false }
            }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .updating($dragging) { value, live, _ in live = bounds.fit(width - value.translation.width) }
                .onEnded { value in
                    store.keep.threadWidth = bounds.fit(width - value.translation.width)
                })
            .focusable(interactions: .activate).focused($resizing).focusEffectDisabled()
            .onMoveCommand { direction in
                if direction == .left { store.keep.threadWidth = bounds.fit(width + 24) }
                if direction == .right { store.keep.threadWidth = bounds.fit(width - 24) }
            }
            .accessibilityElement().accessibilityLabel("Thread width").help("Resize Thread")
            .accessibilityValue("\(Int(dragging ?? width)) points")
            .accessibilityAdjustableAction { direction in
                store.keep.threadWidth = bounds.fit(width + (direction == .increment ? 24 : -24))
            }
    }
}

/// Where rows go out of sight in a panel. They fade into it, and nothing ends at a hard line.
struct SoftEdge: View {
    static let height: CGFloat = 16
    @Environment(\.theme) private var theme
    let edge: VerticalEdge, solid: CGFloat, color: UInt32?
    init(_ edge: VerticalEdge, solid: CGFloat = 0, color: UInt32? = nil) { self.edge = edge; self.solid = solid; self.color = color }

    var body: some View {
        let color = Color(color ?? theme.sidebar)
        VStack(spacing: 0) {
            if edge == .top { color.frame(height: solid) }
            LinearGradient(colors: [color, color.opacity(0)], startPoint: edge == .top ? .top : .bottom, endPoint: edge == .top ? .bottom : .top).frame(height: Self.height)
            if edge == .bottom { color.frame(height: solid) }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// On small windows the two conversations share what's left after the sidebar.
/// Fitting a window never overwrites a deliberate choice in a wider one.
struct ThreadWidth {
    let available: CGFloat
    var range: ClosedRange<CGFloat> {
        let half = available / 2
        return min(288, half)...min(640, available - min(320, half))
    }
    func fit(_ proposed: CGFloat?) -> CGFloat {
        min(range.upperBound, max(range.lowerBound, proposed ?? min(420, available / 2)))
    }
}

/// Goes with a reply, under its message box.
struct AlsoToChat: View {
    @Environment(\.theme) private var theme
    @Bindable var store: ChatStore
    let place: String

    var body: some View {
        Toggle("Also send to chat", isOn: Binding { store.keep.alsoToChat.contains(place) } set: { on in
            if on { store.keep.alsoToChat.insert(place) } else { store.keep.alsoToChat.remove(place) }
        })
        .toggleStyle(.checkbox).font(theme.type.secondaryText).foregroundStyle(Color(theme.ink))
    }
}

extension Metrics {
    /// Where everything in a thread starts and ends.
    static let threadSide: CGFloat = 16
}

extension Theme {
    /// Code blocks would vanish on a panel, which is nearly their color.
    var onPanel: Theme {
        Theme(page: page, sidebar: sidebar, field: field, selection: selection, ink: ink, secondary: secondary, accent: accent, button: button, code: page,
              divider: divider, outline: outline, control: control, alert: alert, codeString: codeString, codeNumber: codeNumber, codeWord: codeWord, codeAdded: codeAdded, codeRemoved: codeRemoved)
    }
}
#endif
