import Foundation

/// Raw result of one helper invocation.
public struct CommandOutput: Sendable, Equatable {
    public var status: Int32
    public var stdout: Data
    public var stderr: Data

    public init(status: Int32, stdout: Data, stderr: Data) {
        self.status = status
        self.stdout = stdout
        self.stderr = stderr
    }
}

/// The seam between the app and the bundled `hilltop` command. Tests substitute a fake.
public protocol CommandRunner: Sendable {
    func run(_ arguments: [String], stdin: Data?) async throws -> CommandOutput
}

public enum HelperError: Error, Equatable, LocalizedError {
    /// The bundled command is missing or not executable.
    case missingHelper(String)
    case launchFailed
    case timedOut
    /// The command ran and reported a structured error.
    case command(String)
    case unreadableOutput

    public var errorDescription: String? {
        switch self {
        case .missingHelper:
            return "Hilltop couldn't find its built-in helper. Reinstall Hilltop to repair it."
        case .launchFailed:
            return "Hilltop couldn't start its built-in helper."
        case .timedOut:
            return "Hilltop took too long to respond. Try again in a moment."
        case .command(let message):
            return Self.friendly(message)
        case .unreadableOutput:
            return "Hilltop received a response it couldn't read. Make sure the app and the hilltop command are the same version."
        }
    }

    /// Another command holds the state lock. Retrying later is safe.
    public var isBusy: Bool {
        if case .command(let m) = self { return m.hasPrefix("state busy") }
        return false
    }

    /// The helper predates this command or flag.
    public var isUnsupported: Bool {
        if case .command(let m) = self { return m.hasPrefix("unknown command") || m.hasPrefix("unknown flag") || m.hasPrefix("flag provided but not defined") }
        return false
    }

    /// The private mailbox (relay) could not be reached. Local history stays available.
    public var isOffline: Bool {
        if case .command(let m) = self { return m.hasPrefix("relay unavailable") }
        return false
    }

    /// Translate service messages into plain language. Unknown messages pass through,
    /// capitalised, because they are already written for people.
    static func friendly(_ message: String) -> String {
        let table: [(String, String)] = [
            ("state busy", "Hilltop is finishing another task. Try again in a moment."),
            ("relay unavailable", "Can't reach the mailbox right now. Your messages are saved here and will go out when it's back."),
            ("relay refused", "The mailbox turned this request away. It may have expired or be busy. Try again, or check the conversation's status."),
            ("invitation expired", "This invitation has expired. Ask for a new one."),
            ("invalid invitation link", "This link isn’t a supported Hilltop invitation. Ask your friend to copy it again."),
            ("invalid invitation", "This isn't a Hilltop invitation, or it's damaged."),
            ("words did not match", "The words didn't match, so this introduction was cancelled. Ask for a new invitation."),
            ("run init first", "Set up your name and your agent's name first."),
            ("already initialized", "This Mac already has a Hilltop profile."),
            ("conversation is not connected", "This conversation isn't connected, so new messages can't be sent."),
            ("message must be", "Messages can be up to 8,192 bytes of plain text."),
            ("pilot message limit", "This conversation has reached the pilot's message limit."),
            ("pilot conversation limit", "This Mac has reached the pilot's conversation limit."),
            ("relay must be", "Use a private mailbox address like http://127.0.0.1:8787."),
            ("private pilot requires", "Use a private mailbox address like http://127.0.0.1:8787."),
            ("owner and agent names", "Use shorter names without line breaks or control characters. Some letters take more space than others."),
            ("configure mailbox", "Add the private mailbox file you were given before starting a conversation."),
            ("choose distinct connected v2 contacts", "Choose different contacts on the same mailbox. Make sure everyone has updated Hilltop and checked for new messages."),
            ("import a private sender grant before creating hosted groups", "To start a group, add your mailbox file in Invite Someone."),
            ("import a private sender grant", "Add a mailbox file to invite a friend."),
            ("invalid sender grant", "This file isn’t a valid Hilltop mailbox file."),
            ("mailbox not configured", "This Mac can't start conversations on a shared mailbox yet. Under Advanced, add the private mailbox file you were given, or use a local test mailbox."),
            ("invalid mailbox", "This file isn't a Hilltop mailbox file, or it's damaged."),
            ("unknown command", "This copy of the hilltop helper is too old for the app. Reinstall Hilltop."),
        ]
        for (prefix, text) in table where message.hasPrefix(prefix) { return text }
        guard let first = message.first else { return "Something went wrong." }
        return first.uppercased() + message.dropFirst() + (message.hasSuffix(".") ? "" : ".")
    }
}

/// Launches the helper directly (no shell), feeds private input on stdin and drains stdout and
/// stderr concurrently so neither pipe can fill and stall the child.
public struct ProcessRunner: CommandRunner {
    public let executable: URL
    public let timeout: TimeInterval
    public let environment: [String: String]

    public init(executable: URL, timeout: TimeInterval = 30, environment: [String: String]? = nil) {
        self.executable = executable
        self.timeout = timeout
        self.environment = environment ?? ProcessRunner.minimalEnvironment()
        // Writing to a child that already exited must fail with EPIPE, not kill the app.
        signal(SIGPIPE, SIG_IGN)
    }

    /// Only what the helper needs to find its default per-user state. No shell profile.
    public static func minimalEnvironment(_ source: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        var env: [String: String] = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
        for key in ["HOME", "TMPDIR", "LANG", "USER", "LOGNAME"] {
            if let v = source[key] { env[key] = v }
        }
        return env
    }

    public func run(_ arguments: [String], stdin: Data?) async throws -> CommandOutput {
        let executable = executable, timeout = timeout, environment = environment
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    continuation.resume(returning: try ProcessRunner.runBlocking(
                        executable: executable, arguments: arguments, stdin: stdin,
                        timeout: timeout, environment: environment))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    static func runBlocking(executable: URL, arguments: [String], stdin: Data?, timeout: TimeInterval,
                            environment: [String: String]) throws -> CommandOutput {
        guard FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw HelperError.missingHelper(executable.lastPathComponent)
        }
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = URL(fileURLWithPath: NSTemporaryDirectory())
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        let input: Pipe? = stdin == nil ? nil : Pipe()
        process.standardInput = input ?? FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            throw HelperError.launchFailed
        }

        let box = OutputBox()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async {
            box.setOut(out.fileHandleForReading.readDataToEndOfFile())
            group.leave()
        }
        group.enter()
        DispatchQueue.global().async {
            box.setErr(err.fileHandleForReading.readDataToEndOfFile())
            group.leave()
        }
        if let input, let stdin {
            group.enter()
            DispatchQueue.global().async {
                // A child that exits early closes the pipe; ignore the resulting EPIPE.
                try? input.fileHandleForWriting.write(contentsOf: stdin)
                try? input.fileHandleForWriting.close()
                group.leave()
            }
        }

        if group.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            if group.wait(timeout: .now() + 2) == .timedOut {
                kill(process.processIdentifier, SIGKILL)
                group.wait()
            }
            process.waitUntilExit()
            throw HelperError.timedOut
        }
        process.waitUntilExit()
        return CommandOutput(status: process.terminationStatus, stdout: box.out, stderr: box.err)
    }
}

private final class OutputBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _out = Data(), _err = Data()
    var out: Data { lock.lock(); defer { lock.unlock() }; return _out }
    var err: Data { lock.lock(); defer { lock.unlock() }; return _err }
    func setOut(_ d: Data) { lock.lock(); _out = d; lock.unlock() }
    func setErr(_ d: Data) { lock.lock(); _err = d; lock.unlock() }
}

/// Typed access to the CLI contract. Private material (invitations, words, message bodies)
/// travels on stdin or through app-created private files, never in arguments.
public struct HelperClient: Sendable {
    public let runner: CommandRunner
    /// Explicit CLI state directory, or nil for the helper's per-user default.
    public let state: URL?

    public init(runner: CommandRunner, state: URL?) {
        self.runner = runner
        self.state = state
    }

    func arguments(_ command: [String]) -> [String] {
        var args: [String] = []
        if let state { args += ["--state", state.path] }
        return args + command + ["--json"]
    }

    @discardableResult
    func call(_ command: [String], stdin: Data? = nil) async throws -> Data {
        let output = try await runner.run(arguments(command), stdin: stdin)
        guard output.status == 0 else {
            struct Failure: Decodable { var error: String }
            if let f = try? JSONDecoder().decode(Failure.self, from: output.stderr) {
                throw HelperError.command(f.error)
            }
            throw HelperError.command("the helper stopped unexpectedly")
        }
        return output.stdout
    }

    func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw HelperError.unreadableOutput
        }
    }

    public func profile() async throws -> Identity {
        try decode(Identity.self, try await call(["profile"]))
    }

    public func initialize(owner: String, agent: String) async throws {
        try await call(["init", "--owner", owner, "--agent", agent])
    }

    public func status() async throws -> [ChatView] {
        try decode([ChatView].self, try await call(["status"]))
    }

    public func history(_ id: String) async throws -> [Message] {
        try decode([Message].self, try await call(["history", id]))
    }

    public func sync(_ id: String) async throws -> ChatView {
        try decode(ChatView.self, try await call(["sync", id]))
    }

    public func send(_ id: String, body: String, as author: String = "user", replyTo: String? = nil, participant: String? = nil) async throws -> Message {
        var command = ["send", id, "--as", author, "--file", "-"]
        if let replyTo { command += ["--reply-to", replyTo] }
        if let participant { command += ["--participant", participant] }
        return try decode(Message.self, try await call(command, stdin: Data(body.utf8)))
    }

    /// Read-only evidence. An older helper may reject this command without affecting history.
    public func conversationInfo(_ id: String) async throws -> ConversationInfo {
        try decode(ConversationInfo.self, try await call(["conversation-info", id]))
    }

    public func proposeAgreement(_ id: String, text: AgreementText) async throws -> Message {
        try decode(Message.self, try await call(["agreement", id, "--file", "-"], stdin: JSONEncoder().encode(text)))
    }

    public func acceptAgreement(_ id: String, proposal: String) async throws -> Message {
        try decode(Message.self, try await call(["agreement", id, "--accept", proposal]))
    }

    public func testConnection(_ id: String) async throws -> Message {
        try decode(Message.self, try await call(["test-connection", id]))
    }

    public func disconnect(_ id: String) async throws -> ChatView {
        try decode(ChatView.self, try await call(["disconnect", id]))
    }

    /// Starts a project group from confirmed direct conversations. Title and contacts travel on
    /// stdin. The helper returns the new group's view; a sync delivers the invitations.
    public func groupCreate(title: String, contacts: [String], agentRosters: [[String]]? = nil) async throws -> ChatView {
        struct Request: Encodable { var title: String; var contacts: [String]; var agentRosters: [[String]]? }
        let body = try JSONEncoder().encode(Request(title: title, contacts: contacts, agentRosters: agentRosters))
        return try decode(ChatView.self, try await call(["group-create", "--file", "-"], stdin: body))
    }

    public func chatLabel(_ id: String, localTitle: String? = nil, invitationFor: String? = nil) async throws -> ChatView {
        struct Request: Encodable { var localTitle: String?; var invitationFor: String? }
        let body = try JSONEncoder().encode(Request(localTitle: localTitle, invitationFor: invitationFor))
        return try decode(ChatView.self, try await call(["chat-label", id, "--file", "-"], stdin: body))
    }

    /// Records this person's consent to a group they were invited to.
    public func groupJoin(_ id: String) async throws -> ChatView {
        try decode(ChatView.self, try await call(["group-join", id]))
    }

    /// A fresh isolated example. With `message`, the example includes it and a scripted reply.
    public func demo(message: String? = nil) async throws -> DemoResult {
        if let message {
            return try decode(DemoResult.self, try await call(["demo", "--file", "-"], stdin: Data(message.utf8)))
        }
        return try decode(DemoResult.self, try await call(["demo"]))
    }

    public func preview(invitation: Data) async throws -> InvitationPreview {
        try decode(InvitationPreview.self, try await call(["preview", "--file", "-"], stdin: invitation))
    }

    public func accept(invitation: Data, agent: String? = nil) async throws -> ChatView {
        var command = ["accept", "--file", "-"]
        if let agent { command += ["--agent", agent] }
        return try decode(ChatView.self, try await call(command, stdin: invitation))
    }

    /// Creates an invitation. The helper writes it to `privateFile`, which must not exist yet.
    /// Without `relay` it uses this Mac's configured private mailbox; an explicit relay is for
    /// local tests.
    public func invite(relay: String? = nil, agent: String? = nil, privateFile: URL) async throws -> ChatView {
        var command = ["invite"]
        if let relay { command += ["--relay", relay, "--protocol", "2"] }
        if let agent { command += ["--agent", agent] }
        return try decode(ChatView.self, try await call(command + ["--out", privateFile.path]))
    }

    /// Whether this Mac may start hosted conversations. Never includes the grant.
    public func mailbox() async throws -> MailboxStatus {
        try decode(MailboxStatus.self, try await call(["mailbox"]))
    }

    /// Imports a private sender grant. The grant travels on stdin only.
    public func importMailbox(grant: Data) async throws -> MailboxStatus {
        try decode(MailboxStatus.self, try await call(["mailbox", "--file", "-"], stdin: grant))
    }

    /// Records that `role` has seen these exact messages. Idempotent; the IDs travel on stdin.
    @discardableResult
    public func read(_ id: String, as role: ReadRecord.Role, messages: [String], participant: String? = nil) async throws -> Int {
        struct Marked: Decodable { var marked: Int }
        let ids = try JSONEncoder().encode(messages)
        return try decode(Marked.self, try await call(["read", id, "--as", role.rawValue, "--file", "-"] + (participant.map { ["--participant", $0] } ?? []), stdin: ids)).marked
    }

    public func exportInvitation(_ id: String, privateFile: URL, link: Bool = false) async throws {
        try await call(["invite-file", id, "--out", privateFile.path] + (link ? ["--link"] : []))
    }

    /// Reads the three matching words through a private temporary file that is removed at once.
    public func words(_ id: String) async throws -> String {
        let dir = try PrivateScratch.make()
        defer { PrivateScratch.remove(dir) }
        let file = dir.appendingPathComponent("words")
        try await call(["words", id, "--out", file.path])
        let data = try Data(contentsOf: file)
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Confirms after the person compared words through their trusted channel.
    public func confirm(_ id: String, words: String) async throws -> ChatView {
        try decode(ChatView.self, try await call(["confirm", id, "--words-file", "-"], stdin: Data(words.utf8)))
    }
}

/// Private (0700) scratch directories for files the helper writes for the app.
public enum PrivateScratch {
    public static func make() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("hilltop-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        return dir
    }

    public static func remove(_ dir: URL) {
        try? FileManager.default.removeItem(at: dir)
    }
}
