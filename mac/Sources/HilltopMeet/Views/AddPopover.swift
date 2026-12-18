import AppKit
import SwiftUI

/// Inviting someone and bringing an agent. Each is one choice with a default, then Copy.
struct AddPopover: View {
    @Environment(\.theme) private var theme
    @Bindable var store: ChatStore
    let chat: Chat
    let showing: ChatStore.AddPopover
    @State private var everything = false
    @State private var elsewhere = false
    @State private var copied: String?
    @State private var working = false
    /// What was just made has a link the server hasn't heard of yet, because there is no connection.
    @State private var waiting = false

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            if showing != .agent { invite }
            if showing != .invite { agent }
            if let problem = store.problem { Text(problem).font(.system(size: 12)).foregroundStyle(Color(theme.alert)).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(18).frame(width: 312, alignment: .leading)
        .onChange(of: everything) { _, _ in copied = nil; waiting = false }
        .onChange(of: elsewhere) { _, _ in copied = nil; waiting = false }
        .background(Color(theme.page))
    }

    private var invite: some View {
        let talked = (store.messages[chat.id] ?? []).contains(where: \.isTalk)
        return section("Invite someone", copied != "prompt" && waiting ? Self.later : copied == "link" ? "Copied. Send it to your friend. It works once." : talked ? "Send a friend a private link. They’ll see:" : "Send a friend a private link to this chat.") {
            if talked {
                Picker("They’ll see", selection: $everything) { Text("From now on").tag(false); Text("Everything so far").tag(true) }
                    .pickerStyle(.segmented).labelsHidden().accessibilityLabel("What they’ll see")
            }
            HStack(spacing: 8) {
                Button(copied == "link" ? "Copied" : "Copy Link") { act { if let url = await link() { copy(url, as: "link") } } }
                    .buttonStyle(ActionButton())
                ShareButton(title: "Share…", color: NSColor(Color(theme.accent))) { copied = nil; return await link().flatMap(URL.init(string:)) }
                    .frame(height: 32).fixedSize()
            }.disabled(working)
        }
    }

    static let later = "This link will work once you’re back online."

    private func link() async -> String? {
        let made = await store.makeLink(sharingEverything: everything)
        waiting = made?.pending == true
        return made?.url
    }

    private var agent: some View {
        section("Bring an agent", copied == "prompt" && waiting ? "Copied. Its link will work once you’re back online." : copied == "prompt" ? "Copied. Your agent appears here once it joins." : "Paste a prompt into an agent you already use.") {
            Picker("Where it runs", selection: $elsewhere) { Text("On this Mac").tag(false); Text("Somewhere else").tag(true) }
                .pickerStyle(.segmented).labelsHidden().accessibilityLabel("Where it runs")
            Button(copied == "prompt" ? "Copied" : "Copy Prompt") { act { if let text = await store.agentPrompt(onAnotherComputer: elsewhere) { waiting = elsewhere && store.isOffline; copy(text, as: "prompt") } } }
                .buttonStyle(ActionButton(primary: showing == .agent)).disabled(working)
        }
    }

    private func section(_ title: String, _ text: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(Color(theme.ink)).accessibilityAddTraits(.isHeader)
                Text(text).font(.system(size: 12.5)).foregroundStyle(Color(theme.secondary)).fixedSize(horizontal: false, vertical: true)
            }
            content()
        }
    }

    private func act(_ work: @escaping () async -> Void) {
        working = true
        Task { await work(); working = false }
    }
    private func copy(_ text: String, as what: String) {
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string)
        copied = what
        AccessibilityNotification.Announcement("Copied").post()
    }
}

/// Makes the link only when asked, then offers Messages, Mail and the rest.
private struct ShareButton: NSViewRepresentable {
    let title: String, color: NSColor
    let make: () async -> URL?
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSButton {
        let b = NSButton(title: title, target: context.coordinator, action: #selector(Coordinator.share(_:)))
        b.bezelStyle = .accessoryBarAction; b.isBordered = false; b.font = .systemFont(ofSize: 13, weight: .medium)
        return b
    }
    func updateNSView(_ b: NSButton, context: Context) { context.coordinator.make = make; b.contentTintColor = color; b.isEnabled = context.environment.isEnabled }

    @MainActor final class Coordinator: NSObject {
        var make: () async -> URL? = { nil }
        @objc func share(_ sender: NSButton) {
            Task { if let url = await make() { NSSharingServicePicker(items: [url]).show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY) } }
        }
    }
}
