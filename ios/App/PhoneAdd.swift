import SwiftUI
import UIKit

/// Inviting someone and bringing an agent. Each ends in the system's share sheet, which can also copy.
struct AddSheetPhone: View {
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var type
    @Bindable var store: ChatStore
    let chat: Chat, showing: ChatStore.AddPopover
    /// The chat the link and the prompt lead to, when it isn't this one: General, for a whole group.
    var place: Chat.ID?
    @State private var everything = false
    @State private var onlyChat = false
    @State private var picked: [Member.ID] = []
    @State private var brought: Set<MyAgent.ID> = []
    @State private var working = false
    @State private var sharing: Shared?
    @State private var height: CGFloat = 320
    private struct Shared: Identifiable { let id = UUID(), item: Any }

    var body: some View {
        // Everyone in General is in the group already, and an unlisted chat takes only people who are.
        let group = store.group(of: chat), some = !store.missing(from: chat).isEmpty && showing != .agent, only = group != nil && chat.listed != true
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                if some { AddFromGroup(store: store, chat: chat, picked: $picked) { store.adding = nil } }
                if !picked.isEmpty {} else if only, let group, let general = group.general {
                    if !mine.isEmpty { VStack(alignment: .leading, spacing: 8) { title("Bring an Agent"); MyAgents(store: store, chat: chat.id, agents: mine, brought: $brought) } }
                    Button { store.invite(to: general, showing == .agent ? .agent : .both) } label: { Text(showing == .agent ? "Bring a New Agent to \(group.title)" : "Invite Someone to \(group.title)").fontWeight(.semibold).frame(maxWidth: .infinity) }
                        .buttonBorderShape(.capsule).controlSize(.large).modifier(FloatingButton(primary: !some && mine.isEmpty))
                } else {
                    if showing != .agent { invite }
                    if showing != .invite { agent }
                }
                if let problem = store.problem { Text(problem).font(.secondaryText).foregroundStyle(Color(theme.alert)) }
            }
            .padding(24).padding(.top, 8).frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .disabled(working)
        .task { await store.refreshAgents() }
        .onChange(of: onlyChat) { store.problem = nil }
        .presentationDetents([.height(height)]).presentationDragIndicator(.visible).presentationBackground(Color(theme.page))
        .sheet(item: $sharing) { ShareSheet(item: $0.item).presentationDetents([.medium, .large]).ignoresSafeArea() }
    }

    /// Your agents that can come. Those in the group already are among its people and agents above.
    private var mine: [MyAgent] {
        guard showing != .invite else { return [] }
        let there = showing == .agent ? [] : store.missing(from: chat).filter(\.isMyAgent).map(\.name)
        return MyAgents.shown(store, outside: chat, brought).filter { !there.contains($0.name) }
    }
    private var once: String { store.isSignedIn ? "By username, or with a private link that works once." : "A private link that works once." }
    private var invite: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                title("Invite Someone")
                hint(store.isOffline && !onlyChat ? "The link will work once you’re back online." : store.group(of: chat).map { store.isGeneral(chat) ? once : "For someone who isn’t in \($0.title). It works once." } ?? once)
            }
            if store.hasTalk(in: place ?? chat.id) {
                let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout())
                layout {
                    Text("They’ll see").foregroundStyle(Color(theme.ink)).frame(maxWidth: .infinity, alignment: .leading)
                    Menu {
                        Picker("They’ll see", selection: $everything) { Text("From now on").tag(false); Text("Everything so far").tag(true) }.pickerStyle(.inline).labelsHidden()
                    } label: {
                        HStack(spacing: 6) {
                            Text(everything ? "Everything so far" : "From now on").multilineTextAlignment(.leading)
                            Image(systemName: "chevron.up.chevron.down").font(.detail.weight(.medium))
                        }.foregroundStyle(Color(theme.accent)).frame(minHeight: 44).contentShape(Rectangle())
                    }.accessibilityLabel("They’ll see").accessibilityValue(everything ? "Everything so far" : "From now on")
                }.frame(minHeight: 44)
            }
            limit
            if store.isSignedIn { InviteByUsername(store: store, chat: place ?? chat.id, everything: everything, onlyChat: onlyChat) }
            button("Share Link", primary: store.missing(from: chat).isEmpty) { await store.makeLink(sharingEverything: everything, onlyChat: onlyChat, in: place)?.url.flatMap(URL.init(string:)) }
        }
    }

    /// Once in the panel, above everything it goes for: with the invitation, or alone with an agent's prompt.
    /// Never gone while it is on, or an ordinary link would follow.
    @ViewBuilder private var limit: some View {
        if chat.canLimit == true || onlyChat { CanOnlyChat(on: $onlyChat) }
    }
    private var agent: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                title("Bring an Agent")
                if !mine.isEmpty { MyAgents(store: store, chat: place ?? chat.id, agents: mine, brought: $brought).padding(.bottom, 8) }
                hint(store.isOffline && !onlyChat ? "The prompt will work once you’re back online." : mine.isEmpty ? "A prompt for one agent, on any computer." : "A prompt for a new agent, on any computer.")
            }
            if showing == .agent { limit }
            button("Share Prompt", primary: showing == .agent && mine.isEmpty) { await store.agentPrompt(for: place, onlyChat: onlyChat) }
        }
    }

    private func title(_ t: String) -> some View { Text(t).font(.panelTitle).foregroundStyle(Color(theme.ink)).accessibilityAddTraits(.isHeader) }
    private func hint(_ t: String) -> some View { Text(t).font(.secondaryText).foregroundStyle(Color(theme.secondary)) }

    private func button(_ title: String, primary: Bool, make: @escaping () async -> Any?) -> some View {
        Button {
            working = true
            Task { if let item = await make() { sharing = Shared(item: item) }; working = false }
        } label: { Label(title, systemImage: "square.and.arrow.up").fontWeight(.semibold).frame(maxWidth: .infinity) }
            .buttonBorderShape(.capsule).controlSize(.large).modifier(FloatingButton(primary: primary))
    }
}

private struct ShareSheet: UIViewControllerRepresentable {
    let item: Any
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: [item], applicationActivities: nil) }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
