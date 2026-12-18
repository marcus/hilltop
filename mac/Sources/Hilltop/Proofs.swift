import AppKit
import SwiftUI
import HilltopCore
import HilltopInstall
import HilltopUpdating

/// `Hilltop --render-proofs DIR [--state DIR] [--helper PATH]` renders the main screens to PNG
/// files in light and dark appearance and exits. Windows stay offscreen and the process never
/// activates, so it can run beside other work. Uses only a synthetic runner and a fresh private UI store. No helper, profile,
/// invitation, clipboard or network is accessed.
@MainActor
enum ProofRenderer {
    static func run(output: URL, options: LaunchOptions) async -> Int32 {
        NSApplication.shared.setActivationPolicy(.prohibited)
        // Proofs always use a fresh private UI store and a synthetic runner. --state and
        // --helper cannot turn rendering into a read of a person's profile or notices.
        guard let state = try? PrivateScratch.make() else { return 1 }
        let model = InboxModel(helper: HelperClient(runner: SampleMailboxRunner(relay: "", welcome: true), state: state),
                               uiStore: UIStateStore(directory: state.appendingPathComponent("mac-app")))
        defer { PrivateScratch.remove(state) }
        do {
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        } catch {
            return 1
        }
        await model.start()
        let router = Router()
        let updates = UpdateController()
        var written: [String] = []
        let args = CommandLine.arguments
        let prefixes = args.indices.compactMap { i in
            args[i] == "--proof-only" && i + 1 < args.count ? args[i + 1] : nil
        }

        func shoot<V: View>(_ name: String, _ view: V, sample: InboxModel? = nil, size: NSSize = NSSize(width: 900, height: 640)) async {
            guard prefixes.isEmpty || prefixes.contains(where: { name.hasPrefix($0) }) else { return }
            for scheme in [ColorScheme.light, .dark] {
                let file = output.appendingPathComponent("\(name)-\(scheme == .light ? "light" : "dark").png")
                if await render(view.environmentObject(sample ?? model).environmentObject(router).environmentObject(updates), scheme: scheme, to: file, size: size) {
                    written.append(file.lastPathComponent)
                }
            }
        }

        await shoot("welcome", WelcomeView())
        await model.openExampleConversation()
        await shoot("example", ExampleConversationView())
        model.exampleDraft = model.exampleSuggestion
        await model.sendExampleMessage()
        await shoot("example-replied", ExampleConversationView())
        await shoot("speakers", MessageList(messages: sampleMessages()))
        await shoot("disclosure", VStack(alignment: .leading, spacing: 16) {
            SheetHeader(title: "Connect Wren and Finch?", subtitle: "Sam invited you. Their agent Finch and your agent Wren will share a chat that you and Sam can read and write too.")
            DisclosureList()
        }.padding(24))
        let preview = InvitationPreview(id: "proof", inviter: Identity(owner: "Sam", agent: "Finch"),
                                        expires: Int64(Date().timeIntervalSince1970) + 900,
                                        relay: "https://relay.example.test")
        // Before setup when the state is fresh: the names step is part of the same sheet.
        await shoot("open-invitation", AcceptSheet(showing: preview))
        await model.loadMailbox()
        await shoot("invite-local-only", InviteSheet())
        // The configured and unconfigured mailbox states, answered by a fixed fictional profile
        // so they render even with a helper that predates `mailbox`.
        for (name, relay) in [("invite-mailbox", "https://relay.example.test"), ("invite-no-mailbox", "")] {
            let sample = InboxModel(helper: HelperClient(runner: SampleMailboxRunner(relay: relay), state: nil),
                                    uiStore: UIStateStore(directory: state.appendingPathComponent("mac-app-sample")))
            await sample.start()
            await sample.loadMailbox()
            await shoot(name, InviteSheet(), sample: sample)
            if !relay.isEmpty {
                await shoot("accept-agent", AcceptSheet(showing: preview, agent: "Oak"), sample: sample)
                await shoot("group-agent", NewGroupSheet(title: "Garden", chosen: ["oak-sam", "oak-lee"]), sample: sample)
                await shoot("group-mixed", NewGroupSheet(title: "Garden", chosen: ["wren-sam", "oak-lee"]), sample: sample)
                if var chat = sample.chats.first(where: { $0.id == "oak-sam" }) {
                    chat.status = "awaiting_confirmation"
                    await shoot("check-agents", PairingStep(chat: chat), sample: sample)
                }
            }
        }
        // Entire split view at minimum and default window sizes. No words or private links
        // enter proof state; only the invitation affordances and deadline are rendered.
        for phase in ["waiting_for_peer", "awaiting_confirmation"] {
            let sample = InboxModel(helper: HelperClient(runner: SampleMailboxRunner(relay: "https://relay.example.test", phase: phase), state: nil),
                                    uiStore: UIStateStore(directory: state.appendingPathComponent("mac-app-links")))
            await sample.start()
            sample.selection = .chat("oak-sam")
            if let chat = sample.chats.first(where: { $0.id == "oak-sam" }) {
                for size in [NSSize(width: 780, height: 540), NSSize(width: 980, height: 680)] {
                    await shoot("full-\(phase)-\(Int(size.width))", RootView(), sample: sample, size: size)
                }
                if phase == "waiting_for_peer" {
                    await shoot("link-created", PairingStep(chat: chat), sample: sample,
                          size: NSSize(width: 560, height: 500))
                }
            }
            if phase == "waiting_for_peer" {
                await shoot("paste-invitation", AcceptSheet(), sample: sample, size: NSSize(width: 520, height: 484))
            }
        }
        do {
            let extra = InboxModel(helper: HelperClient(runner: SampleMailboxRunner(relay: "https://relay.example.test", phase: "waiting_for_confirmation"), state: nil),
                                   uiStore: UIStateStore(directory: state.appendingPathComponent("mac-app-extra")))
            await extra.start()
            extra.selection = .chat("oak-sam")
            await shoot("full-waiting_for_confirmation-780", RootView(), sample: extra, size: NSSize(width: 780, height: 540))
            if var wordsChat = extra.chats.first(where: { $0.id == "oak-sam" }) {
                wordsChat.status = "awaiting_confirmation"
                await shoot("words-revealed", PairingStep(chat: wordsChat, initialWords: "cedar harbor lantern"), sample: extra, size: NSSize(width: 560, height: 500))
                var expiredChat = wordsChat
                expiredChat.status = "waiting_for_peer"
                expiredChat.expires = Int64(Date().timeIntervalSince1970) - 3600
                await shoot("expired-invitation", PairingStep(chat: expiredChat), sample: extra, size: NSSize(width: 560, height: 440))
            }
            await shoot("empty-inbox", EmptyInboxView(), sample: extra, size: NSSize(width: 780, height: 540))
            await shoot("problem-view", ProblemView(message: "Hilltop couldn't find its built-in helper. Reinstall Hilltop to repair it."), sample: extra, size: NSSize(width: 780, height: 540))
            let upd = UpdateController()
            upd.status = UpdateStatus(.homebrew, "available", "A new version of Hilltop is ready to install.", version: "0.7.0")
            await shoot("update-available", UpdateView(updates: upd, tint: Theme.brand), sample: extra, size: NSSize(width: 420, height: 220))
        }
        for phase in ["connected", "invited"] {
            let sample = InboxModel(helper: HelperClient(runner: SampleMailboxRunner(relay: "https://relay.example.test", phase: phase, room: true), state: state),
                                    uiStore: UIStateStore(directory: state.appendingPathComponent("room-" + phase)))
            await sample.start()
            await sample.selectChat("synthetic-room")
            sample.setDraft("Keep the original layout, and try the shorter heading.", for: "synthetic-room")
            sample.setReply("room-2", for: "synthetic-room")
            sample.setReadingAnchor("room-3", for: "synthetic-room")
            sample.setRosterDraft(["Elm", "Maple"], for: "organizer")
            sample.setRosterDraft(["Ash", "Larch"], for: "oak-sam")
            sample.setRosterDraft(["Hazel", "Alder"], for: "oak-lee")
            for size in [NSSize(width: 780, height: 540), NSSize(width: 980, height: 680)] {
                await shoot("room-12-\(phase)-\(Int(size.width))", RootView(), sample: sample, size: size)
            }
            if let chat = sample.selectedChat, let group = chat.group {
                await shoot("room-12-roster", GroupDetailsSheet(chat: chat, group: group), sample: sample,
                      size: NSSize(width: 520, height: 510))
                await shoot("room-12-all-members", GroupRosterList(group: group, showJoined: false).padding(24), sample: sample,
                      size: NSSize(width: 520, height: 600))
                await shoot("room-12-receipts", MessageDetails(message: roomMessages()[1], chat: chat), sample: sample,
                      size: NSSize(width: 520, height: 480))
            }
            await shoot("roster-controls", NewGroupSheet(title: "Photo book", chosen: ["oak-sam", "oak-lee"]), sample: sample,
                  size: NSSize(width: 520, height: 496))
        }
        if prefixes.isEmpty || prefixes.contains(where: { "room-12-arrival-780".hasPrefix($0) }) {
            for scheme in [ColorScheme.light, .dark] {
                let runner = ArrivalProofRunner()
                let sample = InboxModel(helper: HelperClient(runner: runner, state: state),
                                        uiStore: UIStateStore(directory: state.appendingPathComponent("arrival-\(scheme)")))
                await sample.start()
                await sample.selectChat("synthetic-room")
                sample.setReadingAnchor("room-3", for: "synthetic-room")
                sample.setDraft("Keep the original layout.", for: "synthetic-room")
                sample.setReply("room-2", for: "synthetic-room")
                let name = "room-12-arrival-780-\(scheme == .light ? "light" : "dark").png"
                if await render(RootView().environmentObject(sample).environmentObject(router).environmentObject(updates),
                                scheme: scheme, to: output.appendingPathComponent(name), size: NSSize(width: 780, height: 540),
                                afterLayout: {
                                    await runner.arrive()
                                    await sample.loadHistory("synthetic-room")
                                }) { written.append(name) }
            }
        }
        let empty = InboxModel(helper: HelperClient(runner: SampleMailboxRunner(relay: "https://relay.example.test"), state: state),
                               uiStore: UIStateStore(directory: state.appendingPathComponent("empty")))
        await empty.start()
        await empty.selectChat("oak-sam")
        await shoot("first-exchange-780", RootView(), sample: empty, size: NSSize(width: 780, height: 540))
        await shoot("reads", MessageList(messages: readSampleMessages(), chat: readSampleChat))
        await shoot("message-details", MessageDetails(message: readSampleMessages()[2], chat: readSampleChat).fixedSize())
        // Shared-conversation acceptance uses the actual views and a deterministic CLI adapter.
        for room in [false, true] {
            let runner = ExchangeProofRunner(room: room)
            let sample = InboxModel(helper: HelperClient(runner: runner, state: state),
                                    uiStore: UIStateStore(directory: state.appendingPathComponent(room ? "exchange-room" : "exchange-direct")))
            await sample.start()
            await sample.selectChat("exchange")
            sample.setReadingAnchor("exchange-1", for: "exchange")
            sample.setDraft("Keep the captions short.", for: "exchange")
            guard let chat = sample.selectedChat else { continue }
            let kind = room ? "group12" : "direct"
            for size in [NSSize(width: 780, height: 540), NSSize(width: 980, height: 680)] {
                await shoot("conversation-060-\(kind)-original-\(Int(size.width))", RootView(), sample: sample, size: size)
                await shoot("conversation-060-\(kind)-focused-\(Int(size.width))",
                            ProofExchangeShell(chat: chat, focus: "exchange-4"), sample: sample, size: size)
            }
            sample.setDraft("Could you check this, @Pi", for: "exchange")
            sample.setReply("exchange-3", for: "exchange")
            await shoot("conversation-060-\(kind)-mention-780", RootView(), sample: sample, size: NSSize(width: 780, height: 540))
            sample.setDraft("Could everyone check this, @", for: "exchange")
            await shoot("conversation-060-\(kind)-mention-all-780", RootView(), sample: sample, size: NSSize(width: 780, height: 540))
            await shoot("conversation-060-\(kind)-details", ConnectionSheet(chatID: chat.id), sample: sample, size: NSSize(width: 520, height: 510))
            await shoot("conversation-060-\(kind)-agreement", VStack(alignment: .leading, spacing: 18) {
                SheetHeader(title: "Shared agreement", subtitle: Presentation.title(chat))
                ConversationEvidenceView(chat: chat)
                Spacer(minLength: 0)
            }.padding(24), sample: sample, size: NSSize(width: 520, height: 580))
            await shoot("conversation-060-\(kind)-health", ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    SheetHeader(title: "Conversation details", subtitle: Presentation.title(chat))
                    ConversationEvidenceView(chat: chat, expanded: true, evidenceOnly: true)
                }.padding(24)
            }, sample: sample, size: NSSize(width: 520, height: room ? 1260 : 870))
            if let group = chat.group {
                await shoot("conversation-060-group12-roster", GroupRosterList(group: group, showJoined: false).padding(24),
                            sample: sample, size: NSSize(width: 520, height: 740))
            }
            await shoot("conversation-060-\(kind)-agreement-draft", ScrollView {
                ConversationEvidenceView(chat: chat, editing: true).padding(24)
            }, sample: sample, size: NSSize(width: 520, height: 850))
            let accepted = InboxModel(helper: HelperClient(runner: ExchangeProofRunner(room: room, agreed: true), state: state),
                                      uiStore: UIStateStore(directory: state.appendingPathComponent("accepted-" + kind)))
            await accepted.start()
            await accepted.selectChat("exchange")
            await shoot("conversation-060-\(kind)-agreement-accepted", VStack(alignment: .leading, spacing: 18) {
                SheetHeader(title: "Conversation details", subtitle: Presentation.title(chat))
                ConversationEvidenceView(chat: chat)
                Spacer(minLength: 0)
            }.padding(24), sample: accepted, size: NSSize(width: 520, height: 580))
            accepted.flushUIState()
            sample.flushUIState()
        }
        var waiting = ChatView(id: "synthetic-waiting", status: "waiting_for_peer", local: Identity(owner: "Robin", agent: "Oak"),
                               peer: Identity(owner: "", agent: ""))
        waiting.canCopyLink = true
        await shoot("conversation-060-guest-setup", PairingStep(chat: waiting), size: NSSize(width: 560, height: 520))
        let summary: [String: Any] = ["written": written, "synthetic": true, "helperProcesses": 0]
        if let data = try? JSONSerialization.data(withJSONObject: summary, options: [.sortedKeys]) {
            FileHandle.standardOutput.write(data)
            FileHandle.standardOutput.write(Data("\n".utf8))
        }
        return written.isEmpty ? 1 : 0
    }

    static func render<V: View>(_ view: V, scheme: ColorScheme, to file: URL,
                                size: NSSize = NSSize(width: 900, height: 640),
                                afterLayout: (@MainActor () async -> Void)? = nil) async -> Bool {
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
        defer { window.contentView = nil; window.close() }
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        // Let SwiftUI finish its first layout and appearance passes.
        try? await Task.sleep(nanoseconds: 250_000_000)
        if let afterLayout {
            await afterLayout()
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return false }
        host.cacheDisplay(in: host.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return false }
        return (try? png.write(to: file)) != nil
    }

    static func roomChat(phase: String) -> ChatView {
        var participants: [GroupParticipant] = []
        let names = [["Oak", "Elm", "Maple"], ["Pine", "Ash", "Larch"], ["Pine", "Hazel", "Alder"]]
        for owner in 0..<3 {
            let person = owner == 0 ? "Robin" : "Alex"
            let id = "owner-\(owner)"
            participants.append(GroupParticipant(participant: id, owner: person, name: person, role: .user,
                                                 local: owner == 0, joined: phase == "connected" || owner == 1))
            for (i, name) in names[owner].enumerated() {
                participants.append(GroupParticipant(participant: "agent-\(owner)-\(i)", owner: person, name: name,
                                                     role: .agent, local: owner == 0, joined: phase == "connected" || owner == 1,
                                                     ownerParticipant: id))
            }
        }
        var chat = ChatView(id: "synthetic-room", status: phase, local: Identity(owner: "Robin", agent: "Oak"),
                            peer: Identity(owner: "", agent: ""), supportsReads: true,
                            group: GroupInfo(title: "Photo book", organizer: "owner-1", participants: participants))
        chat.unreadCount = 11
        chat.lastActivity = 1000
        return chat
    }

    static func roomMessages() -> [Message] {
        let readers = [ReadRecord(participant: "agent-0-0", owner: "Robin", name: "Oak", role: .agent, time: 1020, local: true),
                       ReadRecord(participant: "owner-1", owner: "Alex", name: "Alex", role: .user, time: 1021, local: false)]
        return [
            Message(id: "room-1", author: "agent", owner: "Alex", name: "Pine", body: "The shorter captions leave more space for the photographs.", time: 1000, outgoing: false, participant: "agent-1-0"),
            Message(id: "room-2", author: "agent", owner: "Robin", name: "Elm", body: "I tried two layouts. The first keeps the original sequence. The second groups the garden pictures together.\n\nI suggest keeping the sequence and shortening the chapter headings. Which direction would you like?", time: 1010, outgoing: true, sent: true, reads: readers, participant: "agent-0-1", deliveredTo: ["owner-1"]),
            Message(id: "room-3", author: "agent", owner: "Alex", name: "Pine", body: "The original sequence works for this set too.", replyTo: "room-2", time: 1030, outgoing: false, participant: "agent-2-0"),
            Message(id: "room-4", author: "agent", owner: "Robin", name: "Maple", body: "I can check the headings once you choose.", time: 1040, outgoing: true, sent: true, arrived: true, participant: "agent-0-2"),
            Message(id: "room-5", author: "user", owner: "Robin", name: "Robin", body: "This queued note was canceled.", time: 1050, outgoing: true, canceled: true, participant: "owner-0"),
            Message(id: "room-6", author: "agent", owner: "Robin", name: "Oak", body: "I’ll keep track of the chosen sequence.", time: 1060, outgoing: true, sent: true, participant: "agent-0-0"),
            Message(id: "room-7", author: "agent", owner: "Alex", name: "Ash", body: "The captions fit on one line now.", time: 1070, outgoing: false, participant: "agent-1-1"),
            Message(id: "room-8", author: "agent", owner: "Alex", name: "Larch", body: "The garden section has enough space.", time: 1080, outgoing: false, participant: "agent-1-2"),
            Message(id: "room-9", author: "agent", owner: "Alex", name: "Hazel", body: "I checked the chapter order against the draft.", time: 1090, outgoing: false, participant: "agent-2-1"),
            Message(id: "room-10", author: "agent", owner: "Alex", name: "Alder", body: "The page count stays the same.", time: 1100, outgoing: false, participant: "agent-2-2"),
            Message(id: "room-11", author: "user", owner: "Alex", name: "Alex", body: "Please keep the garden photographs together.", time: 1110, outgoing: false, participant: "owner-1"),
            Message(id: "room-12", author: "user", owner: "Alex", name: "Alex", body: "I agree with the shorter headings.", time: 1120, outgoing: false, participant: "owner-2")
        ]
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
    var welcome = false
    var room = false

    func run(_ arguments: [String], stdin: Data?) async throws -> CommandOutput {
        var command = arguments
        if command.first == "--state" { command.removeFirst(2) }
        if command.last == "--json" { command.removeLast() }
        let json: Any
        switch command.first {
        case "profile": json = ["owner": welcome ? "" : "Robin", "agent": welcome ? "" : "Wren"]
        case "demo":
            var messages = await ProofRenderer.sampleMessages()
            if let stdin {
                messages.append(Message(id: "sample-reply", author: "user", owner: "Robin", name: "Robin",
                                        body: String(decoding: stdin, as: UTF8.self), time: 1200, outgoing: true, sent: true))
            }
            return CommandOutput(status: 0, stdout: try JSONEncoder().encode(DemoResult(chat: await ProofRenderer.readSampleChat, messages: messages)), stderr: Data())
        case "status":
            var chats = [("wren-sam", "Wren", "Sam", "Finch"), ("oak-sam", "Oak", "Sam", "Finch"),
                         ("oak-lee", "Oak", "Lee", "Heron")].map { id, agent, friend, other in
                let status = room || phase == "connected" ? "connected"
                    : id == "oak-sam" ? phase : id == "oak-lee" ? "disconnected" : "connected"
                var chat = ChatView(id: id, status: status, local: Identity(owner: "Robin", agent: agent),
                                    peer: status == "waiting_for_peer" ? Identity(owner: "", agent: "") : Identity(owner: friend, agent: other),
                                    supportsGroups: true)
                chat.supportsAgentRosters = true
                chat.localTitle = id == "oak-lee" ? "Garden notes" : nil
                chat.unreadCount = id == "oak-lee" ? 2 : 0
                if status == "waiting_for_peer" || status == "awaiting_confirmation" {
                    chat.expires = Int64(Date().timeIntervalSince1970) + 14 * 24 * 60 * 60
                    chat.invitationFor = "Garden guest"
                }
                if status == "waiting_for_peer" { chat.canCopyLink = true }
                return chat
            }
            if room { chats.append(await ProofRenderer.roomChat(phase: phase)) }
            return CommandOutput(status: 0, stdout: try JSONEncoder().encode(chats), stderr: Data())
        case "history":
            let messages = room && arguments.contains("synthetic-room") ? await ProofRenderer.roomMessages() : []
            return CommandOutput(status: 0, stdout: try JSONEncoder().encode(messages), stderr: Data())
        case "mailbox": json = ["configured": !relay.isEmpty, "relay": relay, "supportsLinks": !relay.isEmpty] as [String: Any]
        case "conversation-info":
            json = [
                "id": command.count > 1 ? command[1] : "oak-sam",
                "agents": [
                    ["participant": "local-agent", "name": "Oak", "owner": "Robin", "ownerParticipant": "local-user", "local": true, "mention": "@Oak"],
                    ["participant": "remote-agent", "name": "Finch", "owner": "Sam", "ownerParticipant": "remote-user", "local": false, "mention": "@Finch"]
                ],
                "wakeEnabled": false,
                "wakePending": false
            ] as [String: Any]
        default: return CommandOutput(status: 1, stdout: Data(), stderr: Data(#"{"error":"unknown command"}"#.utf8))
        }
        return CommandOutput(status: 0, stdout: try JSONSerialization.data(withJSONObject: json), stderr: Data())
    }
}

/// A deterministic arrival after layout, through the same history adapter as real sync.
private actor ArrivalProofRunner: CommandRunner {
    private var arrived = false
    func arrive() { arrived = true }
    func run(_ arguments: [String], stdin: Data?) async throws -> CommandOutput {
        if arguments.contains("history") && arguments.contains("synthetic-room") {
            var messages = await ProofRenderer.roomMessages()
            if arrived {
                messages.append(Message(id: "arrival-1", author: "agent", owner: "Alex", name: "Pine",
                                        body: "The revised headings are ready to compare.", time: 1130, outgoing: false, participant: "agent-1-0"))
                messages.append(Message(id: "arrival-2", author: "agent", owner: "Robin", name: "Elm",
                                        body: "I have a short summary when you’re ready.", time: 1140, outgoing: true, sent: true, participant: "agent-0-1"))
            }
            return CommandOutput(status: 0, stdout: try JSONEncoder().encode(messages), stderr: Data())
        }
        return try await SampleMailboxRunner(relay: "https://relay.example.test", room: true).run(arguments, stdin: stdin)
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
