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
                    pill(one).anchorPreference(key: ReactionPlaces.self, value: .bounds) { [one.emoji: $0] }
                        .transition(.asymmetric(insertion: .opacity, removal: .identity))
                }
                if waits, slow || offscreen {
                    Text("Waiting to send").font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary)).padding(.leading, 4).frame(minHeight: Self.target)
                        .transition(.asymmetric(insertion: .opacity, removal: .identity))
                }
            }
            .animation(motion.quick, value: reactions)
            .animation(motion.quick, value: waits && slow)
            // The room a finger needs is more than what shows.
            .padding(.vertical, (Self.height - Self.target) / 3)
            .task(id: waits) {
                slow = false
                guard waits else { return }
                try? await Task.sleep(for: .milliseconds(600))
                if !Task.isCancelled { slow = true }
            }
        }
    }

    @ViewBuilder private func pill(_ one: Message.Reaction) -> some View {
        Group {
            if message.canReact(in: chat) {
                Button { store?.toggle(one, on: message, in: thread) } label: { face(one) }.buttonStyle(PressFeedback())
            } else { face(one) }
        }
        #if os(macOS)
        .help(one.names)
        #else
        .contentShape(.contextMenuPreview, Capsule())
        .contextMenu {
            if message.canReact(in: chat) {
                Button(one.isMine ? "Remove \(one.emoji)" : "React \(one.emoji)") { store?.toggle(one, on: message, in: thread) }
            } else { Text(one.names) }
        } preview: { WhoReacted(chat: chat, reaction: one) }
        #endif
    }

    private func face(_ one: Message.Reaction) -> some View {
        HStack(spacing: 4) {
            Text(one.emoji).font(theme.type.control)
            if one.by.count > 1 {
                Text("\(one.by.count)").font(theme.type.secondaryText.weight(one.isMine ? .semibold : .medium)).monospacedDigit()
                    .foregroundStyle(Color(one.isMine ? theme.accent : theme.secondary)).contentTransition(.identity)
            }
        }
        .lineLimit(1).fixedSize().padding(.horizontal, 8).padding(.vertical, 2).frame(minWidth: Self.target, minHeight: Self.height)
        .background {
            Capsule().fill(Color(one.isMine ? theme.accent : theme.code))
            if one.isMine { Capsule().fill(Color(theme.selection)).padding(1) }
        }
        // On an iPhone the room for a finger keeps the lines apart, and in very large text this does.
        .padding(.vertical, (4 - Self.between) / 2).frame(minHeight: Self.target).contentShape(Rectangle())
    }
}

/// Lines of things side by side, as many on each as there is room for.
private struct Wrapping: Layout {
    /// Beside each other, and from one line to the next.
    let gap: CGFloat, between: CGFloat

    private func places(_ width: CGFloat, _ subviews: Subviews) -> (frames: [CGRect], size: CGSize) {
        var frames: [CGRect] = [], x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(ProposedViewSize(width: width, height: nil))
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
                    if let place = places[one.emoji].map({ space[$0] }) {
                        let can = message.canReact(in: chat)
                        Color.clear.frame(width: place.width, height: place.height)
                            .accessibilityElement().accessibilityLabel(one.spoken).accessibilityAddTraits(can ? .isButton : .isStaticText)
                            .accessibilityAddTraits(one.isMine ? .isSelected : [])
                            .accessibilityAction { if can { store?.toggle(one, on: message, in: thread) } }
                            #if os(macOS)
                            .help(one.names)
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

/// The same choices for VoiceOver as in the menu.
struct SpokenReact: View {
    let store: ChatStore, message: Message, thread: Message.ID?
    var body: some View {
        ForEach(Message.quickEmoji, id: \.self) { emoji in Button("React \(emoji)") { store.react(emoji, to: message, in: thread) } }
        if SystemEmoji.isThere { Button("More Emoji") { store.choose(for: message, in: thread) } }
    }
}

#if os(macOS)
/// In a message's own menu.
struct ReactMenu: View {
    let store: ChatStore, message: Message, thread: Message.ID?
    var body: some View {
        Menu("React") {
            ForEach(Message.quickEmoji, id: \.self) { emoji in Button(emoji) { store.react(emoji, to: message, in: thread) } }
            Divider()
            Button("More Emoji…") { store.choose(for: message, in: thread) }
        }
    }
}

/// The few that people use most, in a row, then the system's own for the rest.
public struct QuickReactions: View {
    @Environment(\.theme) private var theme
    /// Nil for more.
    let chose: (String?) -> Void
    public init(chose: @escaping (String?) -> Void) { self.chose = chose }

    public var body: some View {
        HStack(spacing: 4) {
            ForEach(Message.quickEmoji, id: \.self) { emoji in Choice(name: "React \(emoji)", action: { chose(emoji) }) { Text(emoji).font(theme.type.panelTitle) } }
            Choice(name: "More Emoji", action: { chose(nil) }) { Image(systemName: "ellipsis").font(theme.type.toolSymbol).foregroundStyle(Color(theme.secondary)) }
        }.padding(8)
    }

    private struct Choice<Face: View>: View {
        @Environment(\.theme) private var theme
        let name: String, action: () -> Void
        @ViewBuilder let face: Face
        @State private var hovering = false
        var body: some View {
            Button(action: action) {
                face.frame(minWidth: 32, minHeight: 32).background(Color(theme.control).opacity(hovering ? 1 : 0), in: Circle()).contentShape(Rectangle())
            }
            .buttonStyle(PressFeedback()).onHover { hovering = $0 }.help(name).accessibilityLabel(name)
        }
    }
}
#else
/// Whose it is, while you hold it.
private struct WhoReacted: View {
    @Environment(\.theme) private var theme
    let chat: Chat, reaction: Message.Reaction
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(reaction.emoji).font(theme.type.screenTitle)
            ForEach(reaction.by, id: \.id) { who in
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
