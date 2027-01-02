import SwiftUI

/// The emoji under a message, each with how many put it there when that is more than one. Yours are marked. Pressing one adds yours or takes it off.
struct ReactionPills: View {
    @Environment(\.theme) private var theme
    @Environment(\.motion) private var motion
    @Environment(\.offscreen) private var offscreen
    @Environment(ChatStore.self) private var store: ChatStore?
    let chat: Chat, message: Message
    /// The open thread it shows in. Nil in the chat.
    let thread: Message.ID?
    /// It has waited long enough to wonder. With a connection it is gone in a moment.
    @State private var slow = false
    #if os(macOS)
    private static let height: CGFloat = 24, target: CGFloat = 24, gap: CGFloat = 4, between: CGFloat = 4
    #else
    private static let height: CGFloat = 32, target: CGFloat = 44, gap: CGFloat = 4, between: CGFloat = 0
    #endif

    var body: some View {
        // A message that waits itself says so already.
        let reactions = message.reactions ?? [], waits = message.reactionsPending == true && chat.isActive && !message.isOnItsWay
        // Your last one taken off can still be waiting, with none left to show.
        if !reactions.isEmpty || waits {
            Wrapping(gap: Self.gap, between: Self.between) {
                ForEach(reactions) { one in
                    pill(one.shown(in: chat)).anchorPreference(key: ReactionPlaces.self, value: .bounds) { [one.id: $0] }
                        .transition(.asymmetric(insertion: appears(thrown(one.id)), removal: .identity))
                }
                if waits, slow || offscreen {
                    Text("Waiting to send").font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary)).padding(.leading, 4).frame(minHeight: Self.target)
                        .transition(.asymmetric(insertion: .opacity, removal: .identity))
                }
            }
            .animation(motion.slide, value: reactions)
            .animation(motion.quick, value: waits && slow)
            // The room a finger needs is more than what shows.
            .padding(.vertical, (Self.height - Self.target) / 3)
            .task(id: waits) {
                slow = false
                guard waits else { return }
                try? await Task.sleep(for: .milliseconds(600))
                if !Task.isCancelled { slow = true }
            }
            .transition(.asymmetric(insertion: appears(reactions.lazy.compactMap { thrown($0.id) }.first), removal: .identity))
        }
    }

    /// The one you picked, on its way here.
    private func thrown(_ emoji: String) -> Thrown? { store?.thrown.flatMap { $0.isFor(message.id, thread, emoji) ? $0 : nil } }
    /// One that flies here was there all along, so only what it lands on appears.
    private func appears(_ thrown: Thrown?) -> AnyTransition { motion.reduced || thrown != nil ? .identity : .scale(scale: 0.6, anchor: .leading).combined(with: .opacity) }

    @ViewBuilder private func pill(_ one: Message.Reaction) -> some View {
        Group {
            if message.canReact(in: chat) {
                Button { store?.toggle(one, on: message, in: thread) } label: { face(one) }.buttonStyle(PressFeedback())
            } else { face(one) }
        }
        #if os(macOS)
        .help(one.art == nil ? one.names : one.emoji + ", " + one.names)
        #else
        .contentShape(.contextMenuPreview, Capsule())
        .contextMenu {
            if message.canReact(in: chat) {
                Button(one.isMine ? "Remove \(one.emoji)" : "React \(one.emoji)") { store?.toggle(one, on: message, in: thread) }
            } else { Text(one.names) }
        } preview: { WhoIsOn(chat: chat, title: one.emoji, by: one.by) }
        #endif
    }

    private func face(_ one: Message.Reaction) -> some View {
        HStack(spacing: 4) {
            Lands(emoji: one.emoji, art: chat.art?.first { $0.id == one.art }, by: one.by.count, thrown: thrown(one.id))
            if one.by.count > 1 {
                Text("\(one.by.count)").font(theme.type.secondaryText.weight(one.isMine ? .semibold : .medium)).monospacedDigit()
                    .foregroundStyle(Color(one.isMine ? theme.accent : theme.secondary)).contentTransition(motion.reduced ? .identity : .numericText(value: Double(one.by.count)))
            }
        }
        .lineLimit(1).fixedSize().padding(.horizontal, 8).padding(.vertical, 2).frame(minWidth: Self.target, minHeight: Self.height)
        .background {
            ZStack {
                Capsule().fill(Color(one.isMine ? theme.selection : theme.code))
                Capsule().strokeBorder(Color(theme.accent)).opacity(one.isMine ? 1 : 0)
            }
            .modifier(Awaits(waits: one.by.count == 1 && thrown(one.id) != nil))
        }
        // On an iPhone the room for a finger keeps the lines apart, and in very large text this does.
        .padding(.vertical, (4 - Self.between) / 2).frame(minHeight: Self.target).contentShape(Rectangle())
    }
}

/// The emoji under a message. The one you picked flies here from where it was, also to one that others have put here.
private struct Lands: View {
    @Environment(\.theme) private var theme
    @Environment(\.motion) private var motion
    let art: ReactionArt?
    let emoji: String, by: Int, thrown: Thrown?
    @State private var flies: Thrown?
    @State private var there = false
    init(emoji: String, art: ReactionArt?, by: Int, thrown: Thrown?) { self.art = art; self.emoji = emoji; self.by = by; self.thrown = thrown; _flies = State(initialValue: thrown) }

    @ViewBuilder private var words: some View {
        #if os(macOS)
        let size: CGFloat = 20
        #else
        let size: CGFloat = 28
        #endif
        if let art, let image = Portraits.at(art.picture, size: size) {
            Image(decorative: image, scale: 1).resizable().frame(width: size, height: size).modifier(PictureEdge(shape: IconShape.group, size: size))
        } else { Text(emoji).font(theme.type.control).frame(maxWidth: 160) }
    }

    var body: some View {
        let flying = flies != nil && !motion.reduced
        // Nothing waits here for the first one.
        words.opacity(flying && by == 1 ? 0 : 1)
            .overlay {
                if let flies, !motion.reduced {
                    // The size it was picked at.
                    words.scaleEffect(there ? 1 : 1.4).visualEffect { [there, from = flies.from] view, place in
                        let here = place.frame(in: .global)
                        return view.offset(x: there ? 0 : from.x - here.midX, y: there ? 0 : from.y - here.midY)
                    }
                    .onAppear { withAnimation(motion.grow) { there = true } completion: { if self.flies == flies { self.flies = nil } } }
                    .id(flies.at)
                }
            }
            .onChange(of: by) { if let thrown, thrown != flies { there = false; flies = thrown } }
    }
}

/// Appears while an emoji is on its way to it.
private struct Awaits: ViewModifier {
    @Environment(\.motion) private var motion
    @State private var shown: Bool
    init(waits: Bool) { _shown = State(initialValue: !waits) }
    func body(content: Content) -> some View {
        content.scaleEffect(shown || motion.reduced ? 1 : 0.6, anchor: .leading).opacity(shown || motion.reduced ? 1 : 0).onAppear { if !shown { withAnimation(motion.slide) { shown = true } } }
    }
}

/// Lines of things side by side, as many on each as there is room for.
struct Wrapping: Layout {
    /// Beside each other, and from one line to the next.
    let gap: CGFloat, between: CGFloat
    /// The last one, a field to write in, takes what is left of its line when that is at least this wide.
    var lastFills: CGFloat?

    private func places(_ width: CGFloat, _ subviews: Subviews) -> (frames: [CGRect], size: CGSize) {
        var frames: [CGRect] = [], x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for (i, view) in subviews.enumerated() {
            var size = view.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if let lastFills, i == subviews.count - 1, width.isFinite { size.width = width - x >= lastFills ? width - x : width }
            if x > 0, x + size.width > width { x = 0; y += line + between; line = 0 }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + gap; line = max(line, size.height); widest = max(widest, x - gap)
        }
        return (frames, CGSize(width: widest, height: y + line))
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { places(proposal.width ?? .infinity, subviews).size }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        // A little over, because the width it asked for can come back rounded.
        for (view, frame) in zip(subviews, places(bounds.width + 0.5, subviews).frames) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }
}

private struct ReactionPlaces: PreferenceKey {
    static let defaultValue: [String: Anchor<CGRect>] = [:]
    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) { value.merge(nextValue()) { $1 } }
}

/// A message is one thing to VoiceOver, so what is inside it can't be reached. Each emoji on it is a thing of its own after that, in its place.
struct SpokenReactions: ViewModifier {
    @Environment(ChatStore.self) private var store: ChatStore?
    let chat: Chat, message: Message, thread: Message.ID?

    func body(content: Content) -> some View {
        content.overlayPreferenceValue(ReactionPlaces.self) { places in
            GeometryReader { space in
                ForEach(message.reactions ?? []) { one in
                    if let place = places[one.id].map({ space[$0] }) {
                        let can = message.canReact(in: chat)
                        Color.clear.frame(width: place.width, height: place.height)
                            .accessibilityElement().accessibilityLabel(one.shown(in: chat).spoken).accessibilityAddTraits(can ? .isButton : .isStaticText)
                            .accessibilityAddTraits(one.isMine ? .isSelected : [])
                            // After the message, also while it makes room for them.
                            .accessibilitySortPriority(-1)
                            .accessibilityAction { if can { store?.toggle(one, on: message, in: thread) } }
                            #if os(macOS)
                            .help(one.art == nil ? one.names : one.emoji + ", " + one.names)
                            #else
                            .accessibilityCustomContent("From", one.names, importance: .high)
                            #endif
                            .offset(x: place.minX, y: place.minY)
                    }
                }
            }.allowsHitTesting(false)
        }
        .transformPreference(ReactionPlaces.self) { $0 = [:] }
    }
}

struct ArtChoices: View {
    let store: ChatStore, message: Message, thread: Message.ID?
    var body: some View {
        ForEach(store.chat(message.chat)?.art ?? []) { art in
            Button { store.react(art.choice, to: message, in: thread) } label: {
                Label { Text(art.name) } icon: {
                    if let image = Portraits.at(art.picture, size: 24) {
                        #if os(iOS)
                        Image(uiImage: UIImage(cgImage: image, scale: CGFloat(image.width) / 24, orientation: .up).withRenderingMode(.alwaysOriginal))
                        #else
                        Image(nsImage: NSImage(cgImage: image, size: NSSize(width: 20, height: 20)))
                        #endif
                    }
                }
            }.accessibilityLabel("React \(art.name)")
        }
    }
}

/// The same choices for VoiceOver as in the menu.
struct SpokenReact: View {
    let store: ChatStore, message: Message, thread: Message.ID?
    var body: some View {
        ForEach(Message.quickEmoji, id: \.self) { emoji in Button("React \(emoji)") { store.react(emoji, to: message, in: thread) } }
        ArtChoices(store: store, message: message, thread: thread)
        if SystemEmoji.isThere { Button("More Emoji") { store.choose(for: message, in: thread) } }
    }
}

#if os(macOS)
/// In a message's own menu.
struct ReactMenu: View {
    let store: ChatStore, message: Message, thread: Message.ID?
    var body: some View {
        Menu("React") {
            ArtChoices(store: store, message: message, thread: thread)
            ForEach(Message.quickEmoji, id: \.self) { emoji in Button(emoji) { store.react(emoji, to: message, in: thread) } }
            Divider()
            Button("More Emoji…") { store.choose(for: message, in: thread) }
        }
    }
}

/// The few that people use most, in a row, then the system's own for the rest.
public struct QuickReactions: View {
    @Environment(\.theme) private var theme
    /// Nil for more. With where the emoji is on the screen.
    let chose: (String?, CGPoint?) -> Void
    let art: [ReactionArt]
    public init(art: [ReactionArt] = [], chose: @escaping (String?, CGPoint?) -> Void) { self.art = art; self.chose = chose }

    public var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !art.isEmpty {
                Text("Group Reactions").font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary)).padding(.leading, 4)
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(32), spacing: 4), count: 6), alignment: .leading, spacing: 4) {
                        ForEach(art) { item in
                            Choice(name: item.name, action: { chose(item.choice, $0) }) {
                                if let image = Portraits.at(item.picture, size: 28) {
                                    Image(decorative: image, scale: 1).resizable().frame(width: 28, height: 28).modifier(PictureEdge(shape: IconShape.group, size: 28))
                                } else { Text(item.name).lineLimit(1).font(theme.type.detail) }
                            }
                        }
                    }
                }.frame(width: 212, height: CGFloat(min((art.count + 5) / 6, 4) * 36 - 4))
            }
            HStack(spacing: 4) {
                ForEach(Message.quickEmoji, id: \.self) { emoji in Choice(name: "React \(emoji)", action: { chose(emoji, $0) }) { Text(emoji).font(theme.type.panelTitle) } }
                Choice(name: "More Emoji", action: { chose(nil, $0) }) { Image(systemName: "ellipsis").font(theme.type.toolSymbol).foregroundStyle(Color(theme.secondary)) }
            }
        }.padding(8)
    }

    /// Where a view is on the screen. The row of emoji is in a window of its own.
    @MainActor private final class Spot {
        weak var view: NSView?
        var onScreen: CGPoint? { view.flatMap { view in view.window.map { $0.convertPoint(toScreen: view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)) } } }
        struct Marks: NSViewRepresentable {
            let spot: Spot
            func makeNSView(context: Context) -> NSView { let view = NSView(); spot.view = view; return view }
            func updateNSView(_ view: NSView, context: Context) {}
        }
    }
    private struct Choice<Face: View>: View {
        @Environment(\.theme) private var theme
        let name: String, action: (CGPoint?) -> Void
        @ViewBuilder let face: Face
        @State private var hovering = false
        @State private var spot = Spot()
        var body: some View {
            Button { action(spot.onScreen) } label: {
                face.background { Spot.Marks(spot: spot) }.frame(minWidth: 32, minHeight: 32).background(Color(theme.control).opacity(hovering ? 1 : 0), in: Circle()).contentShape(Rectangle())
            }
            .buttonStyle(PressFeedback()).onHover { hovering = $0 }.help(name).accessibilityLabel(name)
        }
    }
}
#else
/// Whose it is, while you hold it.
struct WhoIsOn: View {
    @Environment(\.theme) private var theme
    let chat: Chat, title: String, by: [Author]
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(title.isOneEmoji ? theme.type.screenTitle : theme.type.heading).foregroundStyle(Color(theme.ink))
            ForEach(by, id: \.id) { who in
                HStack(spacing: 12) {
                    MemberIcon(author: who, in: chat, size: 28)
                    Text(who.isMe ? "You" : who.label).font(theme.type.message).foregroundStyle(Color(theme.ink)).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(20).frame(minWidth: 200, alignment: .leading).background(Color(theme.page))
    }
}
#endif
