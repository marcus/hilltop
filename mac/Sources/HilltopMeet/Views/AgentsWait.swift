import SwiftUI

/// Beside Send in a chat where agents answer without their name. It applies to the whole chat, also from a thread on the phone,
/// and then it goes. Chat Info has the switch.
struct HushAgents: View {
    @Environment(\.theme) private var theme
    let store: ChatStore, chat: Chat
    #if os(macOS)
    private static let target: CGFloat = 28
    #else
    private static let target: CGFloat = 44
    #endif

    var body: some View {
        Button { if !store.tookPlace { store.setPaused(chat.id, true) } } label: {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) { symbol; Text("Ask Agents to Wait").font(theme.type.secondaryText.weight(.medium)) }.padding(.horizontal, 4).fixedSize()
                symbol
            }
            .foregroundStyle(Color(theme.secondary))
            .frame(minWidth: Self.target, minHeight: Self.target).clipped()
            .contentShape(Rectangle())
        }
        .buttonStyle(PressFeedback())
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .help("Ask Agents to Wait for Their Name").accessibilityLabel("Ask Agents to Wait for Their Name")
        // The formatting buttons take its room at once.
        .transition(.asymmetric(insertion: .opacity, removal: .identity))
    }

    private var symbol: some View { AgentsWait.symbol.font(theme.type.toolSymbol).dynamicTypeSize(...DynamicTypeSize.large) }
}

/// The field and its controls share one surface.
struct ComposerSurface: ViewModifier {
    @Environment(\.theme) private var theme
    @Environment(\.offscreen) private var offscreen
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast

    private var needsOutline: Bool {
        if #available(macOS 26, *) { return opaque || offscreen || contrast == .increased }
        return true
    }

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        content.clipShape(shape)
            .background {
                if #available(macOS 26, *), !offscreen && !opaque {
                    Color.clear.glassEffect(.regular, in: shape)
                } else {
                    shape.fill(Color(theme.page))
                }
            }
            .overlay { if needsOutline { shape.strokeBorder(Color(theme.outline)).allowsHitTesting(false) } }
    }
}

/// The switch in Chat Info.
struct AgentsWait: View {
    static let title = "Agents Wait for Their Name"
    static var symbol: Image { Image(systemName: "pause.circle") }
    @Environment(\.theme) private var theme
    let store: ChatStore, chat: Chat

    private var on: Binding<Bool> { Binding { chat.agentsPaused == true } set: { store.setPaused(chat.id, $0) } }

    var body: some View {
        #if os(macOS)
        Toggle(isOn: on) {
            HStack(spacing: 10) {
                Self.symbol.font(theme.type.toolSymbol).frame(width: 22)
                Text(Self.title).font(theme.type.button).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .foregroundStyle(Color(theme.ink))
        }
        .toggleStyle(.switch).controlSize(.small)
        .accessibilityRepresentation { Toggle(Self.title, isOn: on) }
        #else
        Toggle(isOn: on) {
            HStack(spacing: 12) {
                Self.symbol.font(.toolSymbol).dynamicTypeSize(...DynamicTypeSize.xxxLarge).frame(width: 40)
                Text(Self.title).font(.button)
            }.foregroundStyle(Color(theme.ink))
        }.tint(Color(theme.button)).frame(minHeight: 52)
        #endif
    }
}
