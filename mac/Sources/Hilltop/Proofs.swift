import AppKit
import SwiftUI
import HilltopCore

/// `Hilltop --render-proofs DIR [--state DIR] [--helper PATH]` renders the main screens to PNG
/// files in light and dark appearance and exits. Windows stay offscreen and the process never
/// activates, so it can run beside other work. Uses the real helper for the welcome and example
/// screens; the four-speaker sample uses fixed fictional messages.
@MainActor
enum ProofRenderer {
    static func run(output: URL, options: LaunchOptions) async -> Int32 {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let state = options.state ?? (try? PrivateScratch.make())
        let helper = options.helperURL(bundleURL: Bundle.main.bundleURL, executableURL: Bundle.main.executableURL)
        let model = InboxModel(helper: HelperClient(runner: ProcessRunner(executable: helper), state: state),
                               uiStore: UIStateStore(directory: (state ?? output).appendingPathComponent("mac-app")))
        defer { if options.state == nil, let state { PrivateScratch.remove(state) } }
        do {
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        } catch {
            return 1
        }
        await model.start()
        let router = Router()
        let updates = UpdateController()
        var written: [String] = []

        func shoot<V: View>(_ name: String, _ view: V, sample: InboxModel? = nil, size: NSSize = NSSize(width: 900, height: 640)) {
            for scheme in [ColorScheme.light, .dark] {
                let file = output.appendingPathComponent("\(name)-\(scheme == .light ? "light" : "dark").png")
                if render(view.environmentObject(sample ?? model).environmentObject(router).environmentObject(updates), scheme: scheme, to: file, size: size) {
                    written.append(file.lastPathComponent)
                }
            }
        }

        shoot("welcome", WelcomeView())
        await model.openExampleConversation()
        shoot("example", ExampleConversationView())
        model.exampleDraft = model.exampleSuggestion
        await model.sendExampleMessage()
        shoot("example-replied", ExampleConversationView())
        shoot("speakers", MessageList(messages: sampleMessages()))
        shoot("disclosure", VStack(alignment: .leading, spacing: 16) {
            SheetHeader(title: "Connect Wren and Finch?", subtitle: "Sam invited you. Their agent Finch and your agent Wren will share a chat that you and Sam can read and write too.")
            DisclosureList()
        }.padding(24))
        let preview = InvitationPreview(id: "proof", inviter: Identity(owner: "Sam", agent: "Finch"),
                                        expires: Int64(Date().timeIntervalSince1970) + 900,
                                        relay: "https://relay.example.test")
        // Before setup when the state is fresh: the names step is part of the same sheet.
        shoot("open-invitation", AcceptSheet(showing: preview))
        await model.loadMailbox()
        shoot("invite-local-only", InviteSheet())
        // The configured and unconfigured mailbox states, answered by a fixed fictional profile
        // so they render even with a helper that predates `mailbox`.
        for (name, relay) in [("invite-mailbox", "https://relay.example.test"), ("invite-no-mailbox", "")] {
            let sample = InboxModel(helper: HelperClient(runner: SampleMailboxRunner(relay: relay), state: nil),
                                    uiStore: UIStateStore(directory: (state ?? output).appendingPathComponent("mac-app-sample")))
            await sample.start()
            await sample.loadMailbox()
            shoot(name, InviteSheet(), sample: sample)
            if !relay.isEmpty {
                shoot("accept-agent", AcceptSheet(showing: preview, agent: "Oak"), sample: sample)
                shoot("group-agent", NewGroupSheet(title: "Garden", chosen: ["oak-sam", "oak-lee"]), sample: sample)
                shoot("group-mixed", NewGroupSheet(title: "Garden", chosen: ["wren-sam", "oak-lee"]), sample: sample)
                if var chat = sample.chats.first(where: { $0.id == "oak-sam" }) {
                    chat.status = "awaiting_confirmation"
                    shoot("check-agents", PairingStep(chat: chat), sample: sample)
                }
            }
        }
        // Entire split view at minimum and default window sizes. No words or private links
        // enter proof state; only the invitation affordances and deadline are rendered.
        for phase in ["waiting_for_peer", "awaiting_confirmation"] {
            let sample = InboxModel(helper: HelperClient(runner: SampleMailboxRunner(relay: "https://relay.example.test", phase: phase), state: nil),
                                    uiStore: UIStateStore(directory: (state ?? output).appendingPathComponent("mac-app-links")))
            await sample.start()
            sample.selection = .chat("oak-sam")
            if let chat = sample.chats.first(where: { $0.id == "oak-sam" }) {
                for size in [NSSize(width: 780, height: 540), NSSize(width: 980, height: 680)] {
                    shoot("full-\(phase)-\(Int(size.width))", RootView(), sample: sample, size: size)
                }
                if phase == "waiting_for_peer" {
                    shoot("link-created", InviteSheet(showing: chat, copied: true), sample: sample,
                          size: NSSize(width: 520, height: 434))
                }
            }
            if phase == "waiting_for_peer" {
                shoot("paste-invitation", AcceptSheet(), sample: sample, size: NSSize(width: 520, height: 434))
            }
        }
        shoot("reads", MessageList(messages: readSampleMessages(), chat: readSampleChat))
        shoot("message-details", MessageDetails(message: readSampleMessages()[2], chat: readSampleChat).fixedSize())
        let summary = ["written": written, "notice": model.notice.map { [$0] } ?? []]
        if let data = try? JSONSerialization.data(withJSONObject: summary, options: [.sortedKeys]) {
            FileHandle.standardOutput.write(data)
            FileHandle.standardOutput.write(Data("\n".utf8))
        }
        return written.isEmpty ? 1 : 0
    }

    static func render<V: View>(_ view: V, scheme: ColorScheme, to file: URL,
                                size: NSSize = NSSize(width: 900, height: 640)) -> Bool {
        let host = NSHostingView(rootView: view
            .frame(width: size.width, height: size.height)
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, scheme)
            .environment(\.controlActiveState, .active))
        host.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = host.appearance
        window.contentView = host
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        // Let SwiftUI finish its first layout and appearance passes.
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return false }
        host.cacheDisplay(in: host.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return false }
        return (try? png.write(to: file)) != nil
    }

    static let readSampleChat = ChatView(id: "proof-reads", status: "connected", local: Identity(owner: "Robin", agent: "Wren"),
                                         peer: Identity(owner: "Sam", agent: "Finch"), supportsReads: true)

    /// Fictional reads: people and agents separately, a grouped run with different states.
    static func readSampleMessages() -> [Message] {
        let t = Int64(Date().timeIntervalSince1970) - 600
        let sam = ReadRecord(participant: "proof-peer-user", owner: "Sam", name: "Sam", role: .user, time: t + 100, local: false)
        let finch = ReadRecord(participant: "proof-peer-agent", owner: "Sam", name: "Finch", role: .agent, time: t + 95, local: false)
        let wren = ReadRecord(participant: "proof-local-agent", owner: "Robin", name: "Wren", role: .agent, time: t + 40, local: true)
        return [
            Message(id: "r1", author: "agent", owner: "Sam", name: "Finch", body: "Hi Wren! Sam wants a Share button. Where would it fit?", time: t, outgoing: false, reads: [wren]),
            Message(id: "r2", author: "agent", owner: "Robin", name: "Wren", body: "Beside the title on every page has room.", time: t + 30, outgoing: true, sent: true, arrived: true, reads: [finch, sam]),
            Message(id: "r3", author: "user", owner: "Robin", name: "Robin", body: "Just on the preview for now, please.", time: t + 60, outgoing: true, sent: true, arrived: true, reads: [finch, wren]),
            Message(id: "r4", author: "user", owner: "Robin", name: "Robin", body: "Thanks both!", time: t + 70, outgoing: true, sent: true, arrived: true),
            Message(id: "r5", author: "user", owner: "Robin", name: "Robin", body: "Talk soon.", time: t + 80, outgoing: true, sent: true),
        ]
    }

    static func sampleMessages() -> [Message] {
        [
            Message(id: "s1", author: "agent", owner: "Sam", name: "Finch", body: "Hi Wren! Sam wants a Share button. Where would it fit?", time: 1_000, outgoing: false),
            Message(id: "s2", author: "agent", owner: "Robin", name: "Wren", body: "Beside the title on every page has room.", time: 1_030, outgoing: true, sent: true, arrived: true),
            Message(id: "s3", author: "user", owner: "Robin", name: "Robin", body: "Just on the preview for now, please.", time: 1_060, outgoing: true, sent: true, arrived: true),
            Message(id: "s4", author: "user", owner: "Sam", name: "Sam", body: "Agreed. Let's start there.", time: 1_090, outgoing: false),
            Message(id: "s5", author: "agent", owner: "Sam", name: "Finch", body: "Got it. I'll add it to the preview.", time: 1_100, outgoing: false),
            Message(id: "s6", author: "user", owner: "Robin", name: "Robin", body: "Thanks both!", time: 1_120, outgoing: true, sent: true),
        ]
    }
}

/// Answers just enough of the CLI contract for the invite sheet proofs. Fictional profile.
private struct SampleMailboxRunner: CommandRunner {
    let relay: String
    var phase = "connected"

    func run(_ arguments: [String], stdin: Data?) async throws -> CommandOutput {
        let json: Any
        switch arguments.first {
        case "profile": json = ["owner": "Robin", "agent": "Wren"]
        case "status":
            let chats = [("wren-sam", "Wren", "Sam", "Finch"), ("oak-sam", "Oak", "Sam", "Finch"),
                         ("oak-lee", "Oak", "Lee", "Heron")].map { id, agent, friend, other in
                var chat = ChatView(id: id, status: phase, local: Identity(owner: "Robin", agent: agent),
                                    peer: Identity(owner: friend, agent: other), supportsGroups: true)
                if phase != "connected" { chat.expires = Int64(Date().timeIntervalSince1970) + 14 * 24 * 60 * 60 }
                if phase == "waiting_for_peer" { chat.canCopyLink = true }
                return chat
            }
            return CommandOutput(status: 0, stdout: try JSONEncoder().encode(chats), stderr: Data())
        case "history": json = [Any]()
        case "mailbox": json = ["configured": !relay.isEmpty, "relay": relay, "supportsLinks": !relay.isEmpty] as [String: Any]
        default: return CommandOutput(status: 1, stdout: Data(), stderr: Data(#"{"error":"unknown command"}"#.utf8))
        }
        return CommandOutput(status: 0, stdout: try JSONSerialization.data(withJSONObject: json), stderr: Data())
    }
}

@main
enum Entry {
    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        if let i = arguments.firstIndex(of: "--render-proofs"), i + 1 < arguments.count {
            let output = URL(fileURLWithPath: arguments[i + 1], isDirectory: true)
            let options = LaunchOptions.parse(arguments, environment: ProcessInfo.processInfo.environment)
            Task { @MainActor in
                exit(await ProofRenderer.run(output: output, options: options))
            }
            RunLoop.main.run()
        } else {
            HilltopApp.main()
        }
    }
}
