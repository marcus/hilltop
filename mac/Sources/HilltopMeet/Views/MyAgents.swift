import SwiftUI

/// Your own agents, one press each to bring one into a chat. A new one needs the prompt.
struct MyAgents: View {
    @Environment(\.theme) private var theme
    let store: ChatStore
    /// Where they go, and those to choose from.
    let chat: Chat.ID, agents: [MyAgent]
    /// Brought just now. They stay in the list with a check, so nothing moves under the pointer.
    @Binding var brought: Set<MyAgent.ID>
    @State private var working: MyAgent.ID?
    @State private var pointed: MyAgent.ID?
    #if os(macOS)
    private static let icon: CGFloat = 28, row: CGFloat = 44, gap: CGFloat = 10, rows = 4
    #else
    private static let icon: CGFloat = 40, row: CGFloat = 60, gap: CGFloat = 12, rows = Int.max
    #endif

    /// Those that can come, and those that just have.
    static func shown(_ store: ChatStore, outside chat: Chat, _ brought: Set<MyAgent.ID>) -> [MyAgent] {
        let out = Set(store.agents(outside: chat).map(\.id))
        return store.agents.filter { out.contains($0.id) || brought.contains($0.id) }
    }

    var body: some View {
        if agents.count > Self.rows {
            // Half a row more, so it shows that there are others.
            ScrollView { list }.frame(height: (CGFloat(Self.rows) + 0.5) * Self.row)
        } else { list }
    }

    private var list: some View {
        VStack(spacing: 0) {
            ForEach(agents) { agent in
                let here = brought.contains(agent.id)
                Button { bring(agent) } label: {
                    HStack(spacing: Self.gap) {
                        MemberIcon(name: agent.icon ?? IconCatalog.standIn(for: .agent, id: agent.id, taken: []), kind: .agent, size: Self.icon, picture: agent.picture)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(agent.name).font(theme.type.button).foregroundStyle(Color(theme.ink))
                            // The check takes some of the room, and it says enough.
                            if let detail = here ? agent.place : agent.detail { Text(detail).font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary)) }
                        }.lineLimit(2).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        if here { Image(systemName: "checkmark").font(theme.type.control.weight(.semibold)).foregroundStyle(Color(theme.accent)) }
                    }
                    .padding(.horizontal, 8).frame(minHeight: Self.row)
                    .background(agent.id == pointed && !here ? Color(theme.selection) : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(here || working != nil).onHover { pointed = $0 ? agent.id : pointed == agent.id ? nil : pointed }
                .accessibilityLabel(["Bring \(agent.name)", agent.detail].compactMap { $0 }.joined(separator: ", ")).accessibilityValue(here ? "Added" : "")
            }
        }.padding(.horizontal, -8)
    }

    private func bring(_ agent: MyAgent) {
        working = agent.id
        Task { if await store.bring(agent, to: chat) { brought.insert(agent.id) }; working = nil }
    }
}

/// Asks once before a message of yours is deleted for everyone.
struct AsksToDelete: ViewModifier {
    @Bindable var store: ChatStore
    func body(content: Content) -> some View {
        content.alert("Delete this message?", isPresented: Binding { store.deleting != nil } set: { if !$0 { store.deleting = nil } }, presenting: store.deleting) { m in
            Button("Delete", role: .destructive) { store.delete(m) }
            Button("Cancel", role: .cancel) {}
        } message: { m in Text((m.replies?.count ?? 0) > 0 ? "It will be gone for everyone here. The replies to it stay." : "It will be gone for everyone here.") }
    }
}
