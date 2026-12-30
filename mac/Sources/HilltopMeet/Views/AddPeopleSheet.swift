import SwiftUI

/// Adding people and agents, the same for a group and for one of its chats. Whoever isn't in the group yet comes into the group.
struct AddPeopleSheet: View {
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var type
    let store: ChatStore, adding: ChatStore.Adding
    /// The chat they come to. For a whole group that is its first one.
    let chat: Chat, group: ChatGroup?
    @State private var picked: [String] = []
    @State private var username = ""
    @State private var everything = false
    @State private var working = false
    /// A new agent needs a prompt, which has a page of its own here.
    @State private var prompting = false
    @State private var copied = false
    /// The link just made is one the server hasn't heard of yet, because there is no connection.
    @State private var waiting = false
    #if os(iOS)
    @State private var sharing: Shared?
    private struct Shared: Identifiable { let id = UUID(), item: Any }
    #endif

    init?(store: ChatStore, adding: ChatStore.Adding) {
        let group = store.group(adding.place)
        guard let chat = store.chat(group?.general ?? adding.place), chat.isActive else { return nil }
        self.store = store; self.adding = adding; self.chat = chat; self.group = group ?? store.group(of: chat)
    }
    private var isWhole: Bool { group?.id == adding.place }
    /// Only those in it see this chat, so nobody comes from outside the group.
    private var isPicked: Bool { group != nil && !isWhole && !store.isListed(chat) }
    private var missing: [Member] { isWhole ? [] : store.missing(from: chat) }
    private var rows: [Tick] {
        let missing = missing, here = (group?.members ?? chat.members).compactMap(\.contact)
        let members = Tick.members(missing.filter { !adding.agents || $0.kind == .agent }, in: group?.room ?? chat) { store.cannotAdd($0, to: chat, with: Tick.ids("m", in: picked)) }
        let known = isPicked || adding.agents ? [] : Tick.known(store.known.filter { !here.contains($0.id) }, about: isWhole ? nil : group.map { "Not in \($0.title) yet" })
        return members + known + Tick.agents(store.agents(outside: chat).filter { a in !missing.contains { $0.isMyAgent && $0.name == a.name } })
    }
    private var byName: Bool { !isPicked && !adding.agents && store.isSignedIn }
    private var user: String { byName ? ChatStore.username(username) : "" }

    var body: some View {
        let rows = rows, names = rows.filter { picked.contains($0.id) }.map(\.name) + (user.isEmpty ? [] : ["@" + user]), nothing = rows.isEmpty && !byName
        // With nobody to bring, the prompt is all there is.
        if prompting || adding.agents && !isPicked && nothing { prompt(canGoBack: prompting) } else {
            SmallSheet(title: title, action: nothing ? nil : action(names), ready: !names.isEmpty && !working, act: add, close: close, problem: store.problem, under: place) {
                if !rows.isEmpty { TickRows(rows: rows, label: title, picked: chosen) } else if isPicked, let group { note(adding.agents ? "There is no other agent to bring." : "Everyone in \(group.title) is here.") }
                if byName { UsernameLine(text: $username, submit: add) }
                if !isPicked { newAgent }
                if sees(names), !(rows.isEmpty && isPicked) { history }
                if waiting { note("This link will work once you’re back online.") }
            } beside: {
                if isPicked, let group { Button { store.add(to: group.id, agents: adding.agents) } label: { Text("\(adding.agents ? "Bring an Agent" : "Add People") to \(group.title)").frame(maxWidth: Self.widest) }.buttonStyle(ActionButton(primary: false, height: Self.button)) } else if !adding.agents { link(nothing) }
            }
            .onChange(of: everything) { copied = false; waiting = false }
            .task { await store.refreshAgents() }
            #if os(iOS)
            .sheet(item: $sharing) { SystemShareSheet(item: $0.item).presentationDetents([.medium, .large]).ignoresSafeArea() }
            #endif
        }
    }
    #if os(macOS)
    private static let button: CGFloat = 32, widest: CGFloat? = nil
    private func action(_ names: [String]) -> String {
        names.isEmpty ? "Add" : names.count > 3 ? "Add \(names[0]), \(names[1]) and \(names.count - 2) More" : "Add \(names.formatted(.list(type: .and)))"
    }
    private var title: String {
        adding.agents ? "Bring an Agent" : place.map { "Add People to \($0)" } ?? "Add People"
    }
    #else
    private static let button: CGFloat = 48, widest: CGFloat? = .infinity
    // Beside the title there is room for one word.
    private func action(_ names: [String]) -> String { "Add" }
    private var title: String { adding.agents ? "Bring an Agent" : "Add People" }
    #endif
    /// What they are added to. One that nobody named only has the names of those in it.
    private var place: String? {
        guard let group, !chat.isDirect, !(isWhole && group.automaticTitle == true) else { return nil }
        return isWhole ? group.title : chat.title
    }

    private func note(_ text: String) -> some View { Text(text).font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary)).fixedSize(horizontal: false, vertical: true) }
    /// Whoever comes from the group into a chat for all of it can read everything there anyway.
    private func sees(_ names: [String]) -> Bool {
        store.hasTalk(in: chat.id) && !(!isWhole && !isPicked && !names.isEmpty && user.isEmpty && picked.allSatisfy { $0.hasPrefix("m/") })
    }
    /// Without its person, an agent can't be in a chat for a few, so it goes with them.
    private var chosen: Binding<[String]> {
        Binding { picked } set: { now in
            let gone = isPicked ? (group?.members ?? []).stranded(Tick.ids("m", in: now), beside: chat.members).map { "m/" + $0.id } : []
            picked = now.filter { !gone.contains($0) }
            store.problem = nil
        }
    }

    private var newAgent: some View {
        Button { prompting = true; copied = false; store.problem = nil } label: {
            HStack {
                Text("Bring a New Agent").foregroundStyle(Color(theme.ink))
                Spacer()
                Image(systemName: "chevron.forward").font(theme.type.smallSymbol.weight(.semibold)).foregroundStyle(Color(theme.secondary))
            }.font(theme.type.control).frame(minHeight: Self.button).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    private var history: some View {
        // Very large text needs the whole line for each.
        let row = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout())
        return row {
            Text("They’ll see").foregroundStyle(Color(theme.secondary))
            if !type.isAccessibilitySize { Spacer() }
            Menu {
                Picker("They’ll see", selection: $everything) { Text("From now on").tag(false); Text("Everything so far").tag(true) }.pickerStyle(.inline).labelsHidden()
            } label: {
                HStack(spacing: 5) {
                    Text(everything ? "Everything so far" : "From now on").fontWeight(.medium)
                    Image(systemName: "chevron.up.chevron.down").font(theme.type.smallSymbol.weight(.medium))
                }.foregroundStyle(Color(theme.ink)).frame(minHeight: Self.button).contentShape(Rectangle())
            }
            #if os(macOS)
            .menuStyle(.button).menuIndicator(.hidden)
            #endif
            .buttonStyle(.plain).fixedSize().accessibilityLabel("They’ll see").accessibilityValue(everything ? "Everything so far" : "From now on")
        }.font(theme.type.control)
    }
    private func prompt(canGoBack: Bool) -> some View {
        SmallSheet(title: "Bring a New Agent", action: nil, ready: false, act: {}, close: close, back: canGoBack ? { prompting = false; store.problem = nil } : nil, problem: store.problem) {
            note(store.isOffline ? "The prompt will work once you’re back online." : "Give this prompt to an agent, on any computer.")
        } beside: {
            #if os(macOS)
            Button { make { if let text = await store.agentPrompt(for: chat.id) { copy(text) } } } label: { Text(copied ? "Copied" : "Copy Prompt") }.buttonStyle(ActionButton()).keyboardShortcut(.defaultAction).disabled(working)
            #else
            share("Share Prompt", primary: true) { await store.agentPrompt(for: chat.id) }
            #endif
        }
        #if os(iOS)
        .sheet(item: $sharing) { SystemShareSheet(item: $0.item).presentationDetents([.medium, .large]).ignoresSafeArea() }
        #endif
    }

    /// Nothing is made until someone asks to copy or share it.
    private func made() async -> String? {
        let made = await store.makeLink(sharingEverything: everything, in: chat.id)
        waiting = made?.pending == true
        if let group { store.refreshLinks(for: group.id) }
        return made?.url
    }
    @ViewBuilder private func link(_ only: Bool) -> some View {
        #if os(macOS)
        HStack(spacing: 4) {
            Button { make { if let url = await made() { copy(url) } } } label: { Text(copied ? "Copied" : "Copy Link") }.buttonStyle(ActionButton(primary: only)).disabled(working)
            ShareButton { copied = false; return await made().flatMap(URL.init(string:)) }.frame(width: 32, height: 32).help("Share…").accessibilityLabel("Share Link")
        }
        #else
        share("Share Link", primary: only) { await made().flatMap(URL.init(string:)) }
        #endif
    }
    private func make(_ work: @escaping () async -> Void) { working = true; Task { await work(); working = false } }
    #if os(macOS)
    private func copy(_ text: String) {
        Clipboard.copy(text)
        copied = true
        AccessibilityNotification.Announcement("Copied").post()
    }
    #else
    private func share(_ title: String, primary: Bool, item: @escaping () async -> Any?) -> some View {
        Button { make { if let item = await item() { sharing = Shared(item: item) } } } label: { Label(title, systemImage: "square.and.arrow.up").fontWeight(.semibold).frame(maxWidth: .infinity) }
            .buttonBorderShape(.capsule).controlSize(.large).modifier(FloatingButton(primary: primary)).disabled(working)
    }
    #endif

    private func close() { store.adding = nil; store.problem = nil }
    private func add() {
        let members = Tick.ids("m", in: picked), agents = Tick.ids("a", in: picked), people = Tick.ids("c", in: picked)
        guard !working, !picked.isEmpty || !user.isEmpty else { return }
        working = true
        Task {
            let came = await store.bring(.init(members: missing.filter { members.contains($0.id) }, people: people, agents: store.agents.filter { agents.contains($0.id) }, username: user), to: chat.id, sharingEverything: everything)
            working = false
            if let why = came.problem {
                picked.removeAll { came.done.contains(String($0.dropFirst(2))) }
                if came.done.contains(user) { username = "" }
                store.problem = why
                return
            }
            // Whoever was asked shows there until they come.
            let place = group?.id
            close()
            if came.asked { if let place { store.showInfo(ofGroup: place) } else { store.showInfo(of: chat.id) } }
        }
    }
}

#if os(macOS)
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
#else
struct SystemShareSheet: UIViewControllerRepresentable {
    let item: Any
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: [item], applicationActivities: nil) }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
#endif
