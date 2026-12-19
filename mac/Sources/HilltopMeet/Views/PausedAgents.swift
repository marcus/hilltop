import SwiftUI

/// Above the message box while agents are paused. It sits where you are about to write, and turns them back on.
struct PausedAgents: View {
    @Environment(\.theme) private var theme
    let store: ChatStore, chat: Chat
    #if os(macOS)
    private static let height: CGFloat = 32
    #else
    private static let height: CGFloat = 44
    #endif

    var body: some View {
        HStack(spacing: 8) {
            // The smallest window with Chat Info open has room for one word.
            ViewThatFits(in: .horizontal) {
                state("Agents are paused", gap: 8)
                state("Paused", gap: 5)
            }
            .font(.button).foregroundStyle(Color(theme.ink))
            .accessibilityHint("Mention an agent to wake it")
            // The longer words are chosen before a closing panel has made room for them.
            .frame(maxWidth: .infinity, alignment: .leading).clipped()
            Button("Resume") { store.setPaused(chat.id, false) }
                .buttonStyle(.plain).font(.button).foregroundStyle(Color(theme.accent)).fixedSize().frame(minHeight: Self.height).contentShape(Rectangle())
                .accessibilityLabel("Resume Agents").help("Resume Agents")
        }
        .padding(.horizontal, Self.height * 3 / 8).frame(minHeight: Self.height)
        .background(Color(theme.sidebar), in: Capsule())
        .help("Mention an agent to wake it")
    }

    private func state(_ text: String, gap: CGFloat) -> some View {
        HStack(spacing: gap) {
            Image(systemName: "pause.circle.fill").font(.toolSymbol).foregroundStyle(Color(theme.secondary)).accessibilityHidden(true)
            Text(text).fixedSize().accessibilityLabel("Agents are paused")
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
                Image(systemName: "pause.circle").font(.toolSymbol).frame(width: 22)
                Text("Pause Agents").font(.button)
                Spacer(minLength: 0)
            }
            .foregroundStyle(Color(theme.ink))
        }
        .toggleStyle(.switch).controlSize(.small)
        .help("Only a mention wakes an agent while they’re paused")
        .accessibilityRepresentation { Toggle("Pause Agents", isOn: paused) }
    }
}
