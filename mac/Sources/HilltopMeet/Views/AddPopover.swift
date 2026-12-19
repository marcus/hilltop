#if os(macOS)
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
        VStack(spacing: 18) {
            if showing != .agent { invite }
            if showing == .both { Divider() }
            if showing != .invite { agent }
            if let problem = store.problem { Text(problem).font(.callout).foregroundStyle(Color(theme.alert)).fixedSize(horizontal: false, vertical: true) }
        }
        .frame(width: 256).padding(16)
        .disabled(working)
        .onChange(of: everything) { _, _ in copied = nil; waiting = false }
        .onChange(of: elsewhere) { _, _ in copied = nil; waiting = false }
    }

    private var invite: some View {
        let talked = (store.messages[chat.id] ?? []).contains(where: \.isTalk)
        return VStack(spacing: 12) {
            if talked {
                choice("They’ll see", "From now on", "Everything so far", selection: $everything)
            } else {
                hint("A private link that works once.")
            }
            HStack(spacing: 10) {
                copyButton("Copy Link", kind: "link") {
                    if let url = await link() { copy(url, as: "link") }
                }
                ShareButton { copied = nil; return await link().flatMap(URL.init(string:)) }
                    .frame(width: 32, height: 32).help("Share…").accessibilityLabel("Share Link")
            }
            if waiting && copied != "prompt" { hint(Self.later) }
        }
    }

    static let later = "This link will work once you’re back online."

    private func link() async -> String? {
        let made = await store.makeLink(sharingEverything: everything)
        waiting = made?.pending == true
        return made?.url
    }

    private var agent: some View {
        VStack(spacing: 12) {
            choice("For an agent", "On this Mac", "Somewhere else", selection: $elsewhere)
            copyButton("Copy Prompt", kind: "prompt") {
                if let text = await store.agentPrompt(onAnotherComputer: elsewhere) {
                    waiting = elsewhere && store.isOffline
                    copy(text, as: "prompt")
                }
            }
            hint(copied == "prompt" && waiting ? Self.later : elsewhere ? "The prompt includes a one-use link." : "Paste the prompt into your agent.")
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
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                }.foregroundStyle(Color(theme.ink)).frame(height: 22).contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel(label).accessibilityValue(selection.wrappedValue ? second : first)
        }.font(.system(size: 13)).padding(.horizontal, 4)
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.system(size: 12.5)).foregroundStyle(Color(theme.secondary))
            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
    }

    private func copyButton(_ title: String, kind: String, work: @escaping () async -> Void) -> some View {
        Button { act(work) } label: {
            Text(copied == kind ? "Copied" : title).font(.system(size: 13.5, weight: .semibold)).frame(maxWidth: .infinity)
        }
        .controlSize(.large).modifier(FloatingButton(primary: showing != .both || kind == "link"))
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
    let make: () async -> URL?
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSButton {
        let b = NSButton(image: NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: "Share Link")!, target: context.coordinator, action: #selector(Coordinator.share(_:)))
        b.bezelStyle = .accessoryBarAction; b.isBordered = false; b.font = .systemFont(ofSize: 13, weight: .medium)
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
