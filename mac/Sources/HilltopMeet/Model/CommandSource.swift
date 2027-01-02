import Foundation

/// How the command is run. A Mac runs the program inside the app. An iPhone app can't run a program, so the command is linked into it.
protocol CommandRunner: Sendable {
    /// Everything it prints. `input` is what it reads from standard input.
    func run(_ arguments: [String], input: String?) async throws -> Data
    /// Each line from a command that keeps going, until it ends or nobody is reading.
    func lines(_ arguments: [String]) -> AsyncStream<Data>
}

/// Talks to the command. Every rule about chats lives there. This only asks and reads its JSON.
public struct CommandSource: ShareSource {
    let runner: any CommandRunner
    init(runner: any CommandRunner) { self.runner = runner }

    public func profile() async throws -> Profile { let mine: Profile = try await run(["name"]); return mine.printable }
    public func setName(_ name: String) async throws { let _: Ignored = try await run(["name", "--local", "--", name]) }
    public func setUsualIcon(_ icon: String) async throws { let _: Ignored = try await run(["icon", "--local", "--", icon]) }
    public func setUsualPicture(_ file: URL) async throws -> Profile { let mine: Profile = try await run(["icon", "--local", "--picture=" + file.path]); return mine.printable }

    // --local answers at once from what is on this Mac. `events()` keeps that current.
    public func chats() async throws -> [Chat] { let found: [Chat] = try await run(["chats", "--local"]); return found.map(\.printable) }
    public func chatsByUse() async throws -> [Chat] { let found: [Chat] = try await run(["chats", "--by-use", "--local"]); return found.map(\.printable) }
    public func carryOn(_ message: Message) async throws -> Message {
        let _: Ignored = try await run(["sync"])
        return try await messages(message.chat, thread: nil, before: nil, limit: 100).last { $0.id == message.id } ?? message
    }
    public func messages(_ chat: Chat.ID, thread: Message.ID?, before: Int64?, limit: Int) async throws -> [Message] {
        let found: [Message] = try await run(["messages", chat, "--local", "--limit", "\(limit)"] + (thread.map { ["--thread", $0] } ?? []) + (before.map { ["--before", "\($0)"] } ?? []))
        return found.map(\.printable)
    }
    public func messages(_ chat: Chat.ID, thread: Message.ID?, after: Int64, limit: Int) async throws -> [Message] {
        let found: [Message] = try await run(["messages", chat, "--local", "--limit", "\(limit)", "--after", "\(after)"] + (thread.map { ["--thread", $0] } ?? []))
        return found.map(\.printable)
    }
    public func threads(in chat: Chat.ID) async throws -> [Message] { let found: [Message] = try await run(["threads", chat, "--local"]); return found.map(\.printable) }
    // Message text, links and what you look for travel on standard input, where other processes can't see them.
    public func search(_ words: String) async throws -> Found {
        var found: Found = try await run(["search", "-", "--local"], input: words)
        found.messages = found.messages.map(\.printable)
        return found
    }
    public func shared(in chat: Chat, _ kind: SharedKind?, before: Int64?, limit: Int) async throws -> SharedMessages {
        let found: SharedMessages = try await run(["shared", chat.id, "--limit", "\(limit)"] + (chat.isOpen ? [] : ["--local"]) + (kind.map { ["--kind", $0.rawValue] } ?? []) + (before.map { ["--before", "\($0)"] } ?? []))
        return found.printable
    }
    public func send(_ text: String, to chat: Chat.ID, replyingTo: Message.ID?, alsoToChat: Bool, id: Message.ID?, preview: Bool) async throws -> Message {
        let sent: Message = try await run(["send", chat, "-"] + (id.map { ["--id", $0] } ?? []) + (replyingTo.map { ["--reply", $0] } ?? []) + (alsoToChat ? ["--also-to-chat"] : []) + (preview ? [] : ["--no-preview"]), input: text)
        return sent.printable
    }
    public func preview(_ text: String, typing: Bool) async throws -> LinkPreview? {
        struct Out: Decodable { var preview: LinkPreview? }
        let out: Out = try await run(["preview", "-"] + (typing ? ["--typing"] : []), input: text)
        return out.preview?.printable
    }
    public func answer(_ answer: Answer) async throws -> Message {
        let sent: Message = try await run(["send", answer.chat, "-", "--id", answer.id] + (answer.thread.map { ["--reply", $0] } ?? []) + (answer.seen.map { ["--seen", $0] } ?? []), input: answer.text)
        return sent.printable
    }
    public func read(_ chat: Chat.ID, to position: Int64?) async throws -> Chat { try await chatAfter(["read", chat] + (position.map { ["--to", "\($0)"] } ?? [])) }
    public func read(thread: Message.ID, in chat: Chat.ID, to position: Int64) async throws -> Chat { try await chatAfter(["read", chat, "--thread", thread, "--to", "\(position)"]) }
    public func markUnread(_ chat: Chat.ID) async throws -> Chat { try await chatAfter(["unread", chat]) }
    public func pin(_ chat: Chat.ID, _ on: Bool) async throws -> Chat { try await chatAfter([on ? "pin" : "unpin", chat]) }
    // Written here at once. The running listener sends it, now or when there is a connection.
    public func react(_ emoji: String, to message: Message.ID, in chat: Chat.ID, remove: Bool, picture: URL?) async throws -> Message {
        // A group picture is chosen by ID. Words from the emoji keyboard stay out.
        guard picture != nil || emoji.isOneEmoji || emoji.hasPrefix(":") && emoji.count == 33 else { throw ChatProblem(code: "bad_emoji", message: "A reaction is exactly one emoji, such as 👍.") }
        var args = ["react", chat, message, "--local"]
        if let picture { args.append("--picture=" + picture.path) }
        if remove { args.append("--remove") }
        let after: Message = try await run(args + ["--", emoji])
        return after.printable
    }
    public func answer(question: Message.ID, in chat: Chat.ID, with response: Question.Response) async throws -> Message {
        try await tell("answer", question, chat, response, response.isNothing ? ["--take-back"] : response.pass ? ["--pass"] : [])
    }
    public func close(question: Message.ID, in chat: Chat.ID, with response: Question.Response) async throws -> Message { try await tell("close", question, chat, response) }
    /// It counts choices from 1, and reads the words from standard input.
    private func tell(_ command: String, _ question: Message.ID, _ chat: Chat.ID, _ response: Question.Response, _ alone: [String] = []) async throws -> Message {
        if alone.isEmpty, !response.each.isEmpty {
            struct Whole: Encodable { let each: [Question.Said], text: String }
            let after: Message = try await run([command, chat, question, "--local", "--from-json"], input: String(decoding: try JSONEncoder().encode(Whole(each: response.each, text: response.text)), as: UTF8.self))
            return after.printable
        }
        let words = response.text.isEmpty ? nil : response.text
        let after: Message = try await run([command, chat, question, "--local"] + (alone.isEmpty ? response.choices.flatMap { ["--choice", "\($0 + 1)"] } + (words == nil ? [] : ["-"]) : alone), input: alone.isEmpty ? words : nil)
        return after.printable
    }
    public func edit(_ text: String, message: Message.ID, in chat: Chat.ID) async throws -> Message {
        let after: Message = try await run(["edit", chat, message, "-", "--local"], input: text)
        return after.printable
    }
    public func delete(_ message: Message.ID, in chat: Chat.ID) async throws -> Message { let after: Message = try await run(["delete", chat, message, "--local"]); return after.printable }
    public func pause(_ chat: Chat.ID, _ on: Bool) async throws -> Chat { try await chatAfter([on ? "pause" : "resume", chat, "--local"]) }

    public func start(_ title: String, name: String, icon: String) async throws -> Chat {
        try await chatAfter(["start", "--name=" + name, "--icon", icon] + (title.isEmpty ? [] : ["--", title]))
    }
    public func look(at link: String) async throws -> Invitation { let found: Invitation = try await run(["look", "-"], input: link); return found.printable }
    public func join(_ link: String, name: String, icon: String) async throws -> Chat {
        var args = ["join", "-"]
        if !name.isEmpty { args.append("--name=" + name) }
        if !icon.isEmpty { args += ["--icon", icon] }
        return try await chatAfter(args, input: link)
    }
    public func setStatus(_ text: String, in first: Chat.ID) async throws -> Chat {
        try await chatAfter(["status", first, "-", "--local"], input: text)
    }
    public func setIcon(_ icon: String, in chat: Chat.ID, agent: String?) async throws -> Chat {
        try await chatAfter(["icon", chat, icon] + (agent.map { ["--as=" + $0] } ?? []))
    }
    public func setPicture(_ file: URL, in chat: Chat.ID, agent: String?) async throws -> Chat {
        try await chatAfter(["icon", chat, "--picture=" + file.path] + (agent.map { ["--as=" + $0] } ?? []))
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
    public func agentPrompt(for chat: Chat.ID) async throws -> String {
        struct Out: Decodable { var prompt: String }
        let out: Out = try await run(["prompt", chat])
        return out.prompt.printable(lines: true)
    }

    // MARK: Accounts, devices, QR pairing and email recovery

    public func account() async throws -> AccountView {
        let out: AccountView = try await run(["account"])
        return out.printable
    }

    public func createAccount(username: String, password: String, server: String, deviceName: String, deviceKind: String) async throws -> AccountView {
        struct Payload: Encodable { var username, password, server, deviceName, deviceKind: String }
        let out: AccountView = try await runJSON(
            ["account", "create", "--from-json"],
            payload: Payload(username: username, password: password, server: server, deviceName: deviceName, deviceKind: deviceKind)
        )
        return out.printable
    }

    public func signIn(username: String, password: String, server: String, deviceName: String, deviceKind: String) async throws -> SignInResult {
        struct Payload: Encodable { var username, password, server, deviceName, deviceKind: String }
        var out: SignInResult = try await runJSON(
            ["sign-in", "--from-json"],
            payload: Payload(username: username, password: password, server: server, deviceName: deviceName, deviceKind: deviceKind)
        )
        out.account = out.account.printable
        return out
    }

    public func signOut() async throws -> SignOutResult {
        try await run(["sign-out"])
    }

    public func devices() async throws -> DevicesList {
        let out: DevicesList = try await run(["devices"])
        return out.printable
    }

    public func removeDevice(id: String, password: String, newPassword: String?) async throws -> RemoveDeviceResult {
        struct Payload: Encodable { var deviceId, password: String; var newPassword: String? }
        return try await runJSON(
            ["remove-device", "--from-json"],
            payload: Payload(deviceId: id, password: password, newPassword: newPassword.flatMap { $0.isEmpty ? nil : $0 })
        )
    }

    public func changePassword(current: String, new: String) async throws {
        struct Payload: Encodable { var password, newPassword: String }
        let _: Ignored = try await runJSON(["password", "--from-json"], payload: Payload(password: current, newPassword: new))
    }

    public func deleteAccount(password: String) async throws {
        struct Payload: Encodable { var password: String }
        let _: Ignored = try await runJSON(["account", "delete", "--from-json"], payload: Payload(password: password))
    }

    public func startPairing() async throws -> PairingSession {
        try await run(["pair", "start"])
    }

    public func pairingStatus(id: String) async throws -> PairingStatus {
        let out: PairingStatus = try await run(["pair", "status", "-"], input: id)
        return out.printable
    }

    public func approvePairing(id: String, deviceName: String?) async throws -> ApprovePairingResult {
        struct Payload: Encodable { var id: String; var deviceName: String? }
        return try await runJSON(["pair", "approve", "--from-json"], payload: Payload(id: id, deviceName: deviceName))
    }

    public func joinPairing(url: String, deviceName: String, deviceKind: String, timeoutSeconds: Int) async throws -> SignInResult {
        struct Payload: Encodable { var url, deviceName, deviceKind: String }
        var args = ["pair", "join", "--from-json"]
        if timeoutSeconds > 0 { args += ["--timeout", "\(timeoutSeconds)s"] }
        var out: SignInResult = try await runJSON(args, payload: Payload(url: url, deviceName: deviceName, deviceKind: deviceKind))
        out.account = out.account.printable
        return out
    }

    public func emailStatus() async throws -> EmailStatus {
        let out: EmailStatus = try await run(["email"])
        return out.printable
    }

    public func addEmail(_ email: String) async throws {
        let _: Ignored = try await run(["email", "add", "--", email])
    }

    public func confirmEmail(_ email: String, code: String) async throws -> EmailStatus {
        struct Payload: Encodable { var email, code: String }
        let out: EmailStatus = try await runJSON(["email", "confirm", "--from-json"], payload: Payload(email: email, code: code))
        return out.printable
    }

    public func removeEmail() async throws {
        let _: Ignored = try await run(["email", "remove"])
    }

    public func startPasswordReset(identifier: String, server: String) async throws {
        var args = ["reset-password", "start"]
        if !server.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { args += ["--server", server.trimmingCharacters(in: .whitespacesAndNewlines)] }
        args += ["--", identifier]
        let _: Ignored = try await run(args)
    }

    public func finishPasswordReset(identifier: String, code: String, newPassword: String, server: String, deviceName: String, deviceKind: String) async throws -> SignInResult {
        struct Payload: Encodable { var server, identifier, code, newPassword, deviceName, deviceKind: String }
        var out: SignInResult = try await runJSON(
            ["reset-password", "finish", "--from-json"],
            payload: Payload(server: server, identifier: identifier, code: code, newPassword: newPassword, deviceName: deviceName, deviceKind: deviceKind)
        )
        out.account = out.account.printable
        return out
    }

    // MARK: Running it

    private func chatAfter(_ arguments: [String], input: String? = nil) async throws -> Chat {
        let chat: Chat = try await run(arguments, input: input)
        return chat.printable
    }

    struct Ignored: Decodable { init(from decoder: Decoder) throws {} }
    private struct Failure: Decodable { struct Body: Decodable { var code, message: String }; var error: Body }

    static func decoder() -> JSONDecoder {
        let d = JSONDecoder(); d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }

    static func encoder() -> JSONEncoder {
        let e = JSONEncoder(); e.keyEncodingStrategy = .convertToSnakeCase
        return e
    }

    func runJSON<T: Decodable, P: Encodable>(_ arguments: [String], payload: P) async throws -> T {
        let data = try Self.encoder().encode(payload)
        let json = String(decoding: data, as: UTF8.self)
        return try await run(arguments, input: json)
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
        var group: ChatGroup?
        var invitation: PersonalInvitation?
        var account: AccountView?
        var chat: String?
        var wake: Wake?
        var server: String?
        var online: Bool?
        var progress: FileProgress?
        var pairingId: String?
        var devicesRev: Int64?
        var vaultVer: Int64?

        var event: ChatEvent? {
            switch type {
            case "ready": return .ready
            case "message": return message.map { .message($0.printable) }
            case "reacted": return message.map { .reacted($0.printable) }
            case "changed": return view.map { .changed($0.printable) }
            case "group": return group.map { .group($0.printable) }
            case "invitation": return invitation.map { .invitation($0.printable) }
            case "account": return account.map { .account($0.printable) }
            case "wake": return wake.flatMap { w in chat.map { .wake($0, w.printable) } }
            case "progress": return progress.map { .progress($0) }
            case "connection": return .connection(server: server ?? "", online: online ?? false)
            case "device_removed": return .deviceRemoved(server: server ?? "")
            case "vault_changed": return .vaultChanged(server: server ?? "", vaultVer: vaultVer ?? 0)
            case "pairing": return pairingId.map { .pairing(server: server ?? "", pairingID: $0) }
            case "devices_changed": return .devicesChanged(server: server ?? "", devicesRev: devicesRev ?? 0)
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
