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
    @State private var picked: [Member.ID] = []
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
                    Button { store.invite(to: general) } label: { Text("Invite Someone to \(group.title)").fontWeight(.semibold).frame(maxWidth: .infinity) }
                        .buttonBorderShape(.capsule).controlSize(.large).modifier(FloatingButton(primary: !some))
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
        .presentationDetents([.height(height)]).presentationDragIndicator(.visible).presentationBackground(Color(theme.page))
        .sheet(item: $sharing) { ShareSheet(item: $0.item).presentationDetents([.medium, .large]).ignoresSafeArea() }
    }

    private var invite: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                title("Invite Someone")
                hint(store.isOffline ? "The link will work once you’re back online." : store.group(of: chat).map { store.isGeneral(chat) ? "A private link that works once." : "For someone who isn’t in \($0.title). It works once." } ?? "A private link that works once.")
            }
            if (store.messages[place ?? chat.id] ?? []).contains(where: \.isTalk) {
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
            button("Share Link", primary: store.missing(from: chat).isEmpty) { await store.makeLink(sharingEverything: everything, in: place)?.url.flatMap(URL.init(string:)) }
        }
    }

    private var agent: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                title("Bring an Agent")
                hint(store.isOffline ? "The prompt will work once you’re back online." : "A prompt for one agent, on any computer.")
            }
            button("Share Prompt", primary: showing == .agent) { await store.agentPrompt(for: place) }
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
