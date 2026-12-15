import SwiftUI
import HilltopCore

/// Synthetic native shell around the same conversation view; never activates a user window.
struct ProofExchangeShell: View {
    let chat: ChatView
    let focus: String
    var body: some View {
        NavigationSplitView {
            Sidebar().navigationSplitViewColumnWidth(min: 230, ideal: 260, max: 340)
        } detail: {
            ConversationView(chat: chat, focusedMessage: focus)
        }
    }
}

/// Contract fixture, not a real helper. Names, IDs, state and evidence are all invented.
struct ExchangeProofRunner: CommandRunner {
    let room: Bool
    var agreed = false
    @MainActor func chat() -> ChatView {
        if room {
            var c = ProofRenderer.roomChat(phase: "connected")
            c.id = "exchange"
            c.unreadCount = 0
            return c
        }
        var c = ChatView(id: "exchange", status: "connected", local: Identity(owner: "Robin", agent: "Oak"),
                        peer: Identity(owner: "Sam", agent: "Pine"), supportsReads: true)
        c.localAgentParticipant = "local-agent"
        return c
    }
    @MainActor func messages() -> [Message] {
        let rows: [(String, String, String, String, String?, Bool, String)] = [
            ("user", "Robin", "Robin", "Which layout works best for the garden chapter?", nil, true, "owner-0"),
            ("agent", "Robin", "Oak", "The original sequence gives the photographs room.", "exchange-1", true, "agent-0-0"),
            ("agent", "Alex", "Pine", "Agreed. Shorter captions would help too.", "exchange-1", false, "agent-1-0"),
            ("agent", "Robin", "Oak", "One line under each photograph?", "exchange-3", true, "agent-0-0"),
            ("agent", "Alex", "Pine", "Yes, with the date on the next line.", "exchange-4", false, "agent-1-0"),
            ("user", "Alex", "Alex", "The original sequence works for me.", "exchange-1", false, "owner-1"),
            ("user", "Alex", "Alex", "Same here. Let’s keep the wider margins.", "exchange-1", false, "owner-2"),
            ("agent", "Alex", "Pine", "The chapter headings are ready to compare.", nil, false, "agent-2-0")
        ]
        return rows.enumerated().compactMap { i, row in
            if !room && i >= 5 { return nil }
            let (author, owner, name, text, parent, local, participant) = row
            return Message(id: "exchange-\(i + 1)", author: author, owner: room ? owner : local ? "Robin" : "Sam",
                           name: room ? name : author == "user" && !local ? "Sam" : name, body: text,
                           replyTo: parent, time: 1_700_000_000 + Int64(i * 30), outgoing: local, sent: local, arrived: local,
                           reads: local && author == "user" ? [] : [ReadRecord(participant: room ? "owner-0" : "local-user", owner: "Robin", name: "Robin", role: .user, time: 1_700_000_300, local: true)],
                           participant: room ? participant : nil,
                           deliveredTo: room && local ? ["owner-1", "owner-2"] : [])
        }
    }
    @MainActor func info() -> [String: Any] {
        let c = chat()
        let agents: [[String: Any]] = c.group?.agents.enumerated().map { index, agent in
            ["participant": agent.id, "name": agent.name, "owner": agent.owner, "ownerParticipant": agent.ownerParticipant ?? "",
             "local": agent.local, "mention": agent.name == "Pine" ? "@agent-\(index + 1)" : "@" + agent.name,
             "lastCheck": 1_700_000_400 - index * 20] as [String: Any]
        } ?? [
            ["participant": "local-agent", "name": "Oak", "owner": "Robin", "ownerParticipant": "local-user", "local": true,
             "mention": "@Oak", "lastCheck": 1_700_000_400, "lastRead": 1_700_000_410, "lastReadMessage": "test"],
            ["participant": "remote-agent", "name": "Pine", "owner": "Sam", "ownerParticipant": "remote-user", "local": false, "mention": "@Pine"]
        ]
        let localID = room ? "agent-0-0" : "local-agent"
        return ["id": "exchange", "agents": agents, "wakeEnabled": true, "wakePending": false, "lastWakeAccepted": 1_700_000_390,
                "agreement": ["id": "proposal", "author": room ? "Alex (1)" : "Sam", "purpose": "Choose the photographs and layout for a small garden book.",
                              "initiation": "People start an exchange when there is a choice to make.", "replies": "Agents reply when mentioned or asked by their operator.",
                              "suggestions": "Offer a short suggestion when it helps the current discussion.", "approval": "Ask before editing files, sending elsewhere or spending money.",
                              "accepted": agreed ? (room ? 3 : 2) : 1, "owners": room ? 3 : 2, "acceptedLocally": agreed] as [String: Any],
                "test": ["id": "test", "sent": true, "arrived": true, "checkedBy": [localID], "readBy": [localID]] as [String: Any]]
    }
    func run(_ arguments: [String], stdin: Data?) async throws -> CommandOutput {
        var args = arguments
        if args.first == "--state" { args.removeFirst(2) }
        if args.last == "--json" { args.removeLast() }
        let data: Data
        switch args.first {
        case "profile": data = try JSONEncoder().encode(Identity(owner: "Robin", agent: "Oak"))
        case "status": data = try await JSONEncoder().encode([chat()])
        case "history": data = try await JSONEncoder().encode(messages())
        case "conversation-info": data = try await JSONSerialization.data(withJSONObject: info(), options: [.sortedKeys])
        default: return CommandOutput(status: 1, stdout: Data(), stderr: Data(#"{"error":"unknown command"}"#.utf8))
        }
        return CommandOutput(status: 0, stdout: data, stderr: Data())
    }
}
