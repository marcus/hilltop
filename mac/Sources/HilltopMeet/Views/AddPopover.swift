#if os(macOS)
import AppKit
import SwiftUI

/// Inviting someone and bringing an agent.
struct AddPopover: View {
    @Environment(\.theme) private var theme
    @Bindable var store: ChatStore
    let chat: Chat
    let showing: ChatStore.AddPopover
    /// The chat the link and the prompt lead to, when it isn't this one: General, for a whole group.
    var place: Chat.ID?
    @State private var everything = false
    @State var onlyChat = false
    @State private var picked: [Member.ID] = []
    @State private var brought: Set<MyAgent.ID> = []
    @State private var copied: String?
    @State private var working = false
    /// The link just made is one the server hasn't heard of yet, because there is no connection.
    @State private var waiting = false

    var body: some View {
        // Everyone in General is in the group already, and an unlisted chat takes only people who are.
        let group = store.group(of: chat), some = !store.missing(from: chat).isEmpty && showing != .agent, only = group != nil && chat.listed != true, mine = mine
        VStack(spacing: 18) {
            if some { AddFromGroup(store: store, chat: chat, picked: $picked) { store.adding = nil } }
            if !picked.isEmpty {} else if only, let group, let general = group.general {
                if some { Divider() }
                if !mine.isEmpty { MyAgents(store: store, chat: chat.id, agents: mine, brought: $brought); Divider() }
                Button { store.invite(to: general, showing == .agent ? .agent : .both) } label: { Text(showing == .agent ? "Bring a New Agent to \(group.title)" : "Invite Someone to \(group.title)").font(theme.type.button).lineLimit(1).frame(maxWidth: .infinity) }
                    .controlSize(.large).modifier(FloatingButton(primary: !some && mine.isEmpty))
            } else {
                if some { Divider() }
                if showing != .agent { invite }
                if showing == .both { Divider() }
                if showing != .invite {
                    if !mine.isEmpty { MyAgents(store: store, chat: place ?? chat.id, agents: mine, brought: $brought); Divider() }
                    agent
                }
            }
            if let problem = store.problem { Text(problem).font(theme.type.secondaryText).foregroundStyle(Color(theme.alert)).fixedSize(horizontal: false, vertical: true) }
        }
        .frame(width: 256 * theme.type.chrome).padding(16)
        .disabled(working)
        .task { await store.refreshAgents() }
        .onChange(of: everything) { _, _ in copied = nil; waiting = false }
        .onChange(of: onlyChat) { copied = nil; waiting = false; store.problem = nil }
    }

    /// Your agents that can come. Those in the group already are among its people and agents above.
    private var mine: [MyAgent] {
        guard showing != .invite else { return [] }
        let there = showing == .agent ? [] : store.missing(from: chat).filter(\.isMyAgent).map(\.name)
        return MyAgents.shown(store, outside: chat, brought).filter { !there.contains($0.name) }
    }
    private var invite: some View {
        let talked = store.hasTalk(in: place ?? chat.id)
        return VStack(spacing: 12) {
            if let group = store.group(of: chat), !store.isGeneral(chat) { hint("For someone who isn’t in \(group.title)") }
            if talked {
                choice("They’ll see", "From now on", "Everything so far", selection: $everything)
            } else if chat.group == nil {
                hint("A private link that works once.")
            }
            limit
            if store.isSignedIn { InviteByUsername(store: store, chat: place ?? chat.id, everything: everything, onlyChat: onlyChat) }
            HStack(spacing: 10) {
                copyButton("Copy Link", kind: "link") {
                    if let url = await link() { copy(url, as: "link") }
                }
                ShareButton { copied = nil; working = true; defer { working = false }; return await link().flatMap(URL.init(string:)) }
                    .frame(width: 32, height: 32).help("Share…").accessibilityLabel("Share Link")
            }
            if waiting && copied != "prompt" { hint(Self.later) }
        }
    }

    static let later = "This link will work once you’re back online."

    private func link() async -> String? {
        let made = await store.makeLink(sharingEverything: everything, onlyChat: onlyChat, in: place)
        waiting = made?.pending == true
        return made?.url
    }

    /// Once in the panel, above everything it goes for: with the invitation, or alone with an agent's prompt.
    /// Never gone while it is on, or an ordinary link would follow.
    @ViewBuilder private var limit: some View {
        if chat.canLimit == true || onlyChat { CanOnlyChat(on: $onlyChat) }
    }
    private var agent: some View {
        VStack(spacing: 12) {
            if showing == .agent { limit }
            hint(store.isOffline && !onlyChat ? "The prompt will work once you’re back online." : mine.isEmpty ? "A prompt for one agent, on any computer." : "A prompt for a new agent, on any computer.")
            copyButton("Copy Prompt", kind: "prompt") {
                if let text = await store.agentPrompt(for: place, onlyChat: onlyChat) { copy(text, as: "prompt") }
            }
        }
    }

    private func choice(_ label: String, _ first: String, _ second: String, selection: Binding<Bool>) -> some View {
        HStack {
            Text(label).foregroundStyle(Color(theme.secondary))
            Spacer()
            Menu {
                Picker(label, selection: selection) { Text(first).tag(false); Text(second).tag(true) }.pickerStyle(.inline)
            } label: {
                HStack(spacing: 5) {
                    Text(selection.wrappedValue ? second : first).fontWeight(.medium)
                    Image(systemName: "chevron.down").font(theme.type.smallSymbol.weight(.semibold))
                }.foregroundStyle(Color(theme.ink)).frame(minHeight: 22).contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel(label).accessibilityValue(selection.wrappedValue ? second : first)
        }.font(theme.type.control).padding(.horizontal, 4)
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary))
            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
    }

    private func copyButton(_ title: String, kind: String, work: @escaping () async -> Void) -> some View {
        Button { act(work) } label: {
            Text(copied == kind ? "Copied" : title).font(theme.type.button).frame(maxWidth: .infinity)
        }
        .controlSize(.large).modifier(FloatingButton(primary: (showing != .both || kind == "link") && (kind == "link" || mine.isEmpty) && store.missing(from: chat).isEmpty))
    }

    private func act(_ work: @escaping () async -> Void) {
        working = true
        Task { await work(); working = false }
    }
    private func copy(_ text: String, as what: String) {
        Clipboard.copy(text)
        copied = what
        AccessibilityNotification.Announcement("Copied").post()
    }
}

/// Makes the link only when asked, then offers Messages, Mail and the rest.
private struct ShareButton: NSViewRepresentable {
    let make: () async -> URL?
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSButton {
        let b = NSButton(image: NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: "Share Link")!, target: context.coordinator, action: #selector(Coordinator.share(_:)))
        b.bezelStyle = .accessoryBarAction; b.isBordered = false
        return b
    }
    func updateNSView(_ b: NSButton, context: Context) { context.coordinator.make = make; b.isEnabled = context.environment.isEnabled }

    @MainActor final class Coordinator: NSObject {
        var make: () async -> URL? = { nil }
        @objc func share(_ sender: NSButton) {
            Task { if let url = await make() { NSSharingServicePicker(items: [url]).show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY) } }
        }
    }
}
#endif
