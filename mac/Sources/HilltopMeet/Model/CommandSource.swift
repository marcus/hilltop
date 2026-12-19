import Foundation

/// How the command is run. A Mac runs the program inside the app. An iPhone app can't run a program, so the command is linked into it.
protocol CommandRunner: Sendable {
    /// Everything it prints. `input` is what it reads from standard input.
    func run(_ arguments: [String], input: String?) async throws -> Data
    /// Each line from a command that keeps going, until it ends or nobody is reading.
    func lines(_ arguments: [String]) -> AsyncStream<Data>
}

/// Talks to the command. Every rule about chats lives there. This only asks and reads its JSON.
public struct CommandSource: ChatSource {
    let runner: any CommandRunner
    init(runner: any CommandRunner) { self.runner = runner }

    public func profile() async throws -> Profile { let mine: Profile = try await run(["name"]); return mine.printable }
    public func setName(_ name: String) async throws { let _: Ignored = try await run(["name", "--local", "--", name]) }
    public func setUsualIcon(_ icon: String) async throws { let _: Ignored = try await run(["icon", "--local", "--", icon]) }

    // --local answers at once from what is on this Mac. `events()` keeps that current.
    public func chats() async throws -> [Chat] { let found: [Chat] = try await run(["chats", "--local"]); return found.map(\.printable) }
    public func messages(_ chat: Chat.ID, thread: Message.ID?, before: Int64?, limit: Int) async throws -> [Message] {
        let found: [Message] = try await run(["messages", chat, "--local", "--limit", "\(limit)"] + (thread.map { ["--thread", $0] } ?? []) + (before.map { ["--before", "\($0)"] } ?? []))
        return found.map(\.printable)
    }
    public func threads(in chat: Chat.ID) async throws -> [Message] { let found: [Message] = try await run(["threads", chat, "--local"]); return found.map(\.printable) }
    // Message text and links travel on standard input, where other processes can't see them.
    public func send(_ text: String, to chat: Chat.ID, replyingTo: Message.ID?, alsoToChat: Bool, id: Message.ID?) async throws -> Message {
        let sent: Message = try await run(["send", chat, "-"] + (id.map { ["--id", $0] } ?? []) + (replyingTo.map { ["--reply", $0] } ?? []) + (alsoToChat ? ["--also-to-chat"] : []), input: text)
        return sent.printable
    }
    public func read(_ chat: Chat.ID, to position: Int64?) async throws -> Chat { try await chatAfter(["read", chat] + (position.map { ["--to", "\($0)"] } ?? [])) }
    public func read(thread: Message.ID, in chat: Chat.ID, to position: Int64) async throws -> Chat { try await chatAfter(["read", chat, "--thread", thread, "--to", "\(position)"]) }
    public func markUnread(_ chat: Chat.ID) async throws -> Chat { try await chatAfter(["unread", chat]) }
    public func pin(_ chat: Chat.ID, _ on: Bool) async throws -> Chat { try await chatAfter([on ? "pin" : "unpin", chat]) }
    // Written here at once. The running listener sends it, now or when there is a connection.
    public func pause(_ chat: Chat.ID, _ on: Bool) async throws -> Chat { try await chatAfter([on ? "pause" : "resume", chat, "--local"]) }

    public func start(_ title: String, name: String, icon: String) async throws -> Chat {
        try await chatAfter(["start", "--name=" + name, "--icon", icon] + (title.isEmpty ? [] : ["--", title]))
    }
    public func look(at link: String) async throws -> Invitation { let found: Invitation = try await run(["look", "-"], input: link); return found.printable }
    public func join(_ link: String, name: String, icon: String) async throws -> Chat {
        try await chatAfter(["join", "-", "--name=" + name, "--icon", icon], input: link)
    }
    public func setIcon(_ icon: String, in chat: Chat.ID, agent: String?) async throws -> Chat {
        try await chatAfter(["icon", chat, icon] + (agent.map { ["--as=" + $0] } ?? []))
    }

    public func attention(in chat: Chat.ID, _ change: AttentionChange?) async throws -> Attention {
        let more = switch change {
        case .mode(let mode): [mode]
        case .snooze(let until): ["--until", until.formatted(.iso8601)]
        case .unsnooze: ["--unsnooze"]
        case nil: [String]()
        }
        return try await run(["wake", chat] + more)
    }

    public func rename(_ chat: Chat.ID, to title: String) async throws -> Chat { try await chatAfter(["rename", chat, "--", title]) }
    public func leave(_ chat: Chat.ID) async throws -> Chat { try await chatAfter(["leave", chat]) }
    public func forget(_ chat: Chat.ID) async throws { let _: Ignored = try await run(["forget", chat]) }
    public func remove(seat: String, from chat: Chat.ID) async throws -> Chat { try await chatAfter(["remove", chat, seat]) }
    public func dismiss(agent: String, from chat: Chat.ID) async throws -> Chat { try await chatAfter(["dismiss", chat, "--agent=" + agent]) }

    public func invite(to chat: Chat.ID, sharingEverything: Bool) async throws -> InviteLink {
        let made: InviteLink = try await run(["invite", chat, "--history", sharingEverything ? "all" : "now"])
        return made.printable
    }
    public func links(in chat: Chat.ID) async throws -> [InviteLink] { let found: [InviteLink] = try await run(["links", chat, "--local"]); return found.map(\.printable) }
    public func revoke(_ link: InviteLink.ID, in chat: Chat.ID) async throws { let _: Ignored = try await run(["revoke", chat, link]) }
    public func agentPrompt(for chat: Chat.ID, onAnotherComputer: Bool) async throws -> String {
        struct Out: Decodable { var prompt: String }
        let out: Out = try await run(["prompt", chat] + (onAnotherComputer ? ["--remote"] : []))
        return out.prompt.printable(lines: true)
    }

    // MARK: Running it

    private func chatAfter(_ arguments: [String], input: String? = nil) async throws -> Chat {
        let chat: Chat = try await run(arguments, input: input)
        return chat.printable
    }

    private struct Ignored: Decodable { init(from decoder: Decoder) throws {} }
    private struct Failure: Decodable { struct Body: Decodable { var code, message: String }; var error: Body }

    static func decoder() -> JSONDecoder {
        let d = JSONDecoder(); d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }

    func run<T: Decodable>(_ arguments: [String], input: String? = nil) async throws -> T {
        try Self.read(await runner.run(["--json"] + arguments, input: input))
    }
    static func read<T: Decodable>(_ data: Data) throws -> T {
        if let failure = try? decoder().decode(Failure.self, from: data) {
            throw ChatProblem(code: failure.error.code, message: failure.error.message.printable())
        }
        do { return try decoder().decode(T.self, from: data) } catch {
            throw ChatProblem(code: "unreadable", message: "Hilltop couldn’t finish that. Try again.")
        }
    }

    // MARK: Listening

    private struct Line: Decodable {
        var type: String
        var message: Message?
        var view: Chat?
        var chat: String?
        var wake: Wake?
        var server: String?
        var online: Bool?
        var progress: FileProgress?

        var event: ChatEvent? {
            switch type {
            case "ready": return .ready
            case "message": return message.map { .message($0.printable) }
            case "changed": return view.map { .changed($0.printable) }
            case "wake": return wake.flatMap { w in chat.map { .wake($0, w.printable) } }
            case "progress": return progress.map { .progress($0) }
            case "connection": return .connection(server: server ?? "", online: online ?? false)
            default: return nil
            }
        }
    }

    public func events() -> AsyncStream<ChatEvent> {
        AsyncStream { stream in
            let reading = Task {
                let decoder = Self.decoder()
                for await line in runner.lines(["--json", "listen", "--until-eof", "--wake-me"]) {
                    if let event = (try? decoder.decode(Line.self, from: line))?.event { stream.yield(event) }
                }
                stream.finish()
            }
            stream.onTermination = { _ in reading.cancel() }
        }
    }
}
