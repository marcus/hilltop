import AppKit
import SwiftUI
import HilltopCore

/// Reports whether the window holding this view is where the person is looking: Hilltop is the
/// active app, the window is key, visible, not minimized or hidden, and no sheet or dialog is
/// attached to it. Also reports the part of the window that is on a screen, in SwiftUI's global
/// (window content, top-left) coordinates, so content dragged off the display doesn't count.
struct WindowForeground: NSViewRepresentable {
    struct State: Equatable {
        var foreground: Bool
        var onScreen: CGRect
    }

    let changed: (State) -> Void

    func makeNSView(context: Context) -> ObserverView {
        let view = ObserverView()
        view.changed = changed
        return view
    }

    func updateNSView(_ view: ObserverView, context: Context) {
        view.changed = changed
        view.evaluate()
    }

    static func dismantleNSView(_ view: ObserverView, coordinator: ()) {
        view.stop()
    }

    final class ObserverView: NSView {
        var changed: ((State) -> Void)?
        private var tokens: [NSObjectProtocol] = []
        private var last: State?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            let center = NotificationCenter.default
            let windowNames: [Notification.Name] = [
                NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
                NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification,
                NSWindow.didDeminiaturizeNotification, NSWindow.willBeginSheetNotification,
                NSWindow.didEndSheetNotification, NSWindow.didMoveNotification,
                NSWindow.didResizeNotification, NSWindow.didChangeScreenNotification,
            ]
            if let window {
                for name in windowNames {
                    tokens.append(center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                        MainActor.assumeIsolated { self?.evaluate() }
                    })
                }
            }
            for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification,
                         NSApplication.didHideNotification, NSApplication.didUnhideNotification,
                         NSApplication.didChangeScreenParametersNotification] {
                tokens.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.evaluate() }
                })
            }
            evaluate()
        }

        func stop() {
            tokens.forEach(NotificationCenter.default.removeObserver)
            tokens = []
        }

        func evaluate() {
            let now: State
            if let window {
                let foreground = NSApp.isActive && !NSApp.isHidden && window.isVisible && window.isKeyWindow
                    && !window.isMiniaturized && window.attachedSheet == nil
                    && window.occlusionState.contains(.visible)
                now = State(foreground: foreground, onScreen: Self.onScreen(window))
            } else {
                now = State(foreground: false, onScreen: .zero)
            }
            guard now != last else { return }
            last = now
            let changed = changed
            // Report after the current view update finishes.
            DispatchQueue.main.async { changed?(now) }
        }

        /// The largest part of the window on any one display, in content-view top-left coordinates.
        static func onScreen(_ window: NSWindow) -> CGRect {
            guard let content = window.contentView else { return .zero }
            let shown = NSScreen.screens.map { $0.frame.intersection(window.frame) }
                .filter { !$0.isNull }
                .max { $0.width * $0.height < $1.width * $1.height } ?? .zero
            guard !shown.isEmpty else { return .zero }
            let inWindow = shown.offsetBy(dx: -window.frame.minX, dy: -window.frame.minY)
            var r = content.convert(inWindow, from: nil)
            if !content.isFlipped { r.origin.y = content.bounds.height - r.maxY }
            return r
        }

        deinit {
            tokens.forEach(NotificationCenter.default.removeObserver)
        }
    }
}

/// Collects bubble frames without republishing on every scroll step, and reports a reading
/// snapshot to the model whenever what's on screen changes.
@MainActor
final class ReadingTracker {
    var frames: [String: CGRect] = [:]
    var viewport: CGRect = .zero
    /// The part of the window on a display; .null until known.
    var onScreen: CGRect = .null
    var foreground = false
    var covered = false

    func snapshot(chat: String, noticeFrame: CGRect, overlays: [CGRect] = []) -> ReadingSnapshot {
        let visible = foreground && !covered
            ? ReadVisibility.readable(frames, viewport: onScreen.isNull ? viewport : viewport.intersection(onScreen),
                                      covers: [noticeFrame] + overlays)
            : []
        return ReadingSnapshot(chat: chat, visible: visible, foreground: foreground && !covered,
                               geometry: frames.filter { visible.contains($0.key) })
    }
}

/// Delivery and read state under a bubble. Delivery (for messages sent from here) and reads
/// are separate pieces so one is never mistaken for the other. Opens the message's details.
struct MessageStatus: View {
    let message: Message
    let chat: ChatView?
    @State private var showDetails = false
    @State private var overlayID = UUID()
    @EnvironmentObject private var model: InboxModel

    static func text(_ message: Message, chat: ChatView?) -> String? {
        let parts = [Presentation.receipt(message, chat: chat),
                     Presentation.readSummary(message, readsEnabled: chat?.readsEnabled == true, chat: chat)].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    var body: some View {
        let receipt = Presentation.receipt(message, chat: chat)
        let read = Presentation.readSummary(message, readsEnabled: chat?.readsEnabled == true, chat: chat)
        Button {
            if chat != nil { showDetails = true }
        } label: {
            HStack(spacing: 6) {
                if let receipt {
                    Text(receipt)
                        .foregroundStyle(message.canceled ? Color.red : Color.secondary)
                }
                if receipt != nil, read != nil {
                    Text("·").foregroundStyle(.tertiary)
                }
                if let read {
                    Label(read, systemImage: "eye")
                        .labelStyle(ReadLabelStyle())
                        .foregroundStyle(Theme.brand)
                }
            }
            .font(.caption2)
            .padding(.horizontal, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help([Presentation.receiptHelp(message, chat: chat), read.map { _ in Presentation.readHelp }]
            .compactMap { $0 }.joined(separator: " "))
        .accessibilityLabel([receipt, read].compactMap { $0 }.joined(separator: ". "))
        .accessibilityHint(chat != nil ? "Shows message details" : "")
        .onChange(of: showDetails) { _, visible in model.setReadingOverlay(overlayID, visible: visible) }
        .onDisappear { model.setReadingOverlay(overlayID, visible: false) }
        .popover(isPresented: $showDetails, arrowEdge: .bottom) {
            if let chat { MessageDetails(message: message, chat: chat) }
        }
    }
}

private struct ReadLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.icon.imageScale(.small)
            configuration.title
        }
    }
}

/// Everything known about one message: who wrote it, whether it arrived, and who has read it.
struct MessageDetails: View {
    let message: Message
    let chat: ChatView

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Message details").font(.headline)
                if let summary = Presentation.messageDetailsSummary(message, chat: chat) {
                    Text(summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            ScrollView {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
                    ForEach(Presentation.details(message, chat: chat)) { row in
                        GridRow {
                            Text(row.title).foregroundStyle(.secondary)
                            Label(row.value, systemImage: row.done ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(row.done ? Color.primary : Color.secondary)
                        }
                    }
                }
                .padding(.trailing, 4)
            }
            .scrollIndicators(.visible)
            .frame(maxHeight: 330)
            if chat.readsEnabled {
                Text(Presentation.readHelp)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("This conversation started before Hilltop showed reads, so only delivery is shown.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(18)
        .frame(width: 340)
    }
}
