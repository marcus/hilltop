import Foundation

/// Talks to the bundled command. Every rule about chats lives there. This only runs it and reads its JSON.
public struct CommandSource: ChatSource {
    let executable: URL
    /// nil uses the command's own default.
    let profileFolder: URL?

    public init(executable: URL, profile: URL?) {
        self.executable = executable; self.profileFolder = profile
        // Writing to a command that already ended should fail, not end the app.
        signal(SIGPIPE, SIG_IGN)
    }

    public func profile() async throws -> Profile { try await run(["name"]) }
    public func setName(_ name: String) async throws { let _: Ignored = try await run(["name", "--", name]) }

    // --local answers at once from what is on this Mac. `events()` keeps that current.
    public func chats() async throws -> [Chat] { try await run(["chats", "--local"]) }
    public func messages(_ chat: Chat.ID, before: Int64?, limit: Int) async throws -> [Message] {
        try await run(["messages", chat, "--local", "--limit", "\(limit)"] + (before.map { ["--before", "\($0)"] } ?? []))
    }
    // Message text and links travel on standard input, where other processes can't see them.
    public func send(_ text: String, to chat: Chat.ID, replyingTo: Message.ID?) async throws -> Message {
        try await run(["send", chat, "-"] + (replyingTo.map { ["--reply", $0] } ?? []), input: text)
    }
    public func read(_ chat: Chat.ID, to position: Int64) async throws -> Chat { try await run(["read", chat, "--to", "\(position)"]) }

    public func start(_ title: String, name: String, icon: String) async throws -> Chat {
        try await run(["start", "--name=" + name, "--icon", icon, "--", title])
    }
    public func look(at link: String) async throws -> Invitation { try await run(["look", "-"], input: link) }
    public func join(_ link: String, name: String, icon: String) async throws -> Chat {
        try await run(["join", "-", "--name=" + name, "--icon", icon], input: link)
    }
    public func setIcon(_ icon: String, in chat: Chat.ID, agent: String?) async throws -> Chat {
        try await run(["icon", chat, icon] + (agent.map { ["--as=" + $0] } ?? []))
    }

    public func rename(_ chat: Chat.ID, to title: String) async throws -> Chat { try await run(["rename", chat, "--", title]) }
    public func leave(_ chat: Chat.ID) async throws -> Chat { try await run(["leave", chat]) }
    public func forget(_ chat: Chat.ID) async throws { let _: Ignored = try await run(["forget", chat]) }
    public func remove(seat: String, from chat: Chat.ID) async throws -> Chat { try await run(["remove", chat, seat]) }
    public func dismiss(agent: String, from chat: Chat.ID) async throws -> Chat { try await run(["dismiss", chat, "--agent=" + agent]) }

    public func invite(to chat: Chat.ID, sharingEverything: Bool) async throws -> InviteLink {
        try await run(["invite", chat, "--history", sharingEverything ? "all" : "now"])
    }
    public func links(in chat: Chat.ID) async throws -> [InviteLink] { try await run(["links", chat, "--local"]) }
    public func revoke(_ link: InviteLink.ID, in chat: Chat.ID) async throws { let _: Ignored = try await run(["revoke", chat, link]) }
    public func agentPrompt(for chat: Chat.ID, onAnotherComputer: Bool) async throws -> String {
        struct Out: Decodable { var prompt: String }
        let out: Out = try await run(["prompt", chat] + (onAnotherComputer ? ["--remote"] : []))
        return out.prompt
    }

    // MARK: Running it

    private struct Ignored: Decodable { init(from decoder: Decoder) throws {} }
    private struct Failure: Decodable { struct Body: Decodable { var code, message: String }; var error: Body }

    static func decoder() -> JSONDecoder {
        let d = JSONDecoder(); d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }

    private func command(_ arguments: [String]) -> Process {
        let p = Process()
        p.executableURL = executable
        p.arguments = (profileFolder.map { ["--profile", $0.path] } ?? []) + ["--json"] + arguments
        // Only what it needs to find its profile. Nothing from a shell.
        let env = ProcessInfo.processInfo.environment
        p.environment = env.filter { ["HOME", "TMPDIR", "LANG", "USER", "LOGNAME"].contains($0.key) }.merging(["PATH": "/usr/bin:/bin"]) { $1 }
        p.currentDirectoryURL = FileManager.default.temporaryDirectory
        p.standardError = FileHandle.nullDevice
        return p
    }

    private func run<T: Decodable>(_ arguments: [String], input: String? = nil) async throws -> T {
        let p = command(arguments), output = Pipe(), stdin = Pipe()
        p.standardOutput = output; p.standardInput = stdin
        let data: Data = try await withCheckedThrowingContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                do { try p.run() } catch {
                    done.resume(throwing: ChatProblem(code: "no_command", message: "Part of Hilltop is missing. Download it again to repair it."))
                    return
                }
                // Written beside the read, so neither side can wait on a full pipe.
                DispatchQueue.global().async {
                    if let input { try? stdin.fileHandleForWriting.write(contentsOf: Data(input.utf8)) }
                    try? stdin.fileHandleForWriting.close()
                }
                let data = output.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                done.resume(returning: data)
            }
        }
        if let failure = try? Self.decoder().decode(Failure.self, from: data) {
            throw ChatProblem(code: failure.error.code, message: failure.error.message)
        }
        do { return try Self.decoder().decode(T.self, from: data) } catch {
            throw ChatProblem(code: "unreadable", message: "Hilltop couldn’t finish that. Try again.")
        }
    }

    // MARK: Listening

    private struct Line: Decodable {
        var type: String
        var message: Message?
        var view: Chat?
        var server: String?
        var online: Bool?

        var event: ChatEvent? {
            switch type {
            case "ready": return .ready
            case "message": return message.map { .message($0) }
            case "changed": return view.map { .changed($0) }
            case "connection": return .connection(server: server ?? "", online: online ?? false)
            default: return nil
            }
        }
    }

    public func events() -> AsyncStream<ChatEvent> {
        AsyncStream { stream in
            // The command stops when this pipe closes, so nothing is left running if the app ends suddenly.
            let p = command(["listen", "--until-eof"]), output = Pipe(), hold = Pipe()
            p.standardOutput = output; p.standardInput = hold
            do { try p.run() } catch { stream.finish(); return }
            let reader = Thread {
                let decoder = Self.decoder(), handle = output.fileHandleForReading
                var buffer = Data()
                while true {
                    let more = handle.availableData
                    if more.isEmpty { break }
                    buffer.append(more)
                    while let end = buffer.firstIndex(of: 0x0A) {
                        if let event = (try? decoder.decode(Line.self, from: buffer[buffer.startIndex..<end]))?.event { stream.yield(event) }
                        buffer = Data(buffer[buffer.index(after: end)...])
                    }
                }
                stream.finish()
            }
            reader.name = "Hilltop events"
            reader.start()
            stream.onTermination = { _ in
                try? hold.fileHandleForWriting.close()
                if p.isRunning { p.terminate() }
            }
        }
    }
}
