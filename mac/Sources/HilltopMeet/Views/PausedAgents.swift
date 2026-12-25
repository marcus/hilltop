import SwiftUI

/// A chat-wide control, even when the phone is showing a thread.
struct AgentButton: View {
    @Environment(\.theme) private var theme
    let store: ChatStore, chat: Chat
    private var paused: Bool { chat.agentsPaused == true }
    private var action: String { paused ? "Resume Agents" : "Pause Agents" }
    #if os(macOS)
    private static let target: CGFloat = 28
    #else
    private static let target: CGFloat = 44
    #endif

    var body: some View {
        Button { if !store.tookPlace { store.setPaused(chat.id, !paused) } } label: {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    symbol
                    // As wide as the longer of the two, so nothing beside it moves.
                    ZStack(alignment: .leading) {
                        Text("Pause Agents").opacity(paused ? 0 : 1)
                        Text("Agents Paused").opacity(paused ? 1 : 0)
                    }.font(theme.type.secondaryText.weight(.medium)).animation(nil, value: paused)
                }.padding(.horizontal, 4).fixedSize()
                symbol
            }
            .foregroundStyle(Color(paused ? theme.accent : theme.secondary))
            .frame(minWidth: Self.target, minHeight: Self.target).clipped()
            .contentShape(Rectangle())
        }
        .buttonStyle(PressFeedback())
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .help(action).accessibilityLabel(action)
        .accessibilityValue(paused ? "Agents paused" : "Agents active")
        .accessibilityHint("When paused, agents can still read the chat. Mention an agent to wake it.")
    }

    private var symbol: some View {
        Image(systemName: paused ? "play.circle.fill" : "pause.circle").modifier(Becomes(value: paused))
            .font(theme.type.toolSymbol).dynamicTypeSize(...DynamicTypeSize.large)
    }
}

/// The field and its controls share one surface. A slight tint travels with the
/// pause state, including to the thread beside the chat.
struct ComposerSurface: ViewModifier {
    @Environment(\.theme) private var theme
    @Environment(\.offscreen) private var offscreen
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    let paused: Bool

    private var needsOutline: Bool {
        if #available(macOS 26, *) { return paused || opaque || offscreen || contrast == .increased }
        return true
    }

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        let wash = Color(theme.selection).opacity(paused ? 0.5 : 0)
        content.clipShape(shape)
            .background {
                if #available(macOS 26, *), !offscreen && !opaque {
                    shape.fill(wash).glassEffect(.regular, in: shape)
                } else {
                    shape.fill(Color(theme.page))
                    shape.fill(wash)
                }
            }
            .overlay {
                if needsOutline {
                    shape.strokeBorder(Color(paused ? theme.accent : theme.outline)).allowsHitTesting(false)
                }
            }
    }
}

/// The same choice in Chat Info.
struct PauseAgents: View {
    @Environment(\.theme) private var theme
    let store: ChatStore, chat: Chat

    private var paused: Binding<Bool> { Binding { chat.agentsPaused == true } set: { store.setPaused(chat.id, $0) } }

    var body: some View {
        Toggle(isOn: paused) {
            HStack(spacing: 10) {
                Image(systemName: "pause.circle").font(theme.type.toolSymbol).frame(width: 22)
                Text("Pause Agents").font(theme.type.button)
                Spacer(minLength: 0)
            }
            .foregroundStyle(Color(theme.ink))
        }
        .toggleStyle(.switch).controlSize(.small)
        .help("Only a mention wakes an agent while they’re paused")
        .accessibilityRepresentation { Toggle("Pause Agents", isOn: paused) }
    }
}
