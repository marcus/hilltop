import Foundation
import Darwin

public enum UpdateChannel: String, Codable, Sendable { case direct, homebrew, unavailable }
public struct UpdateStatus: Codable, Equatable, Sendable {
    public var channel: UpdateChannel
    public var state: String
    public var message: String
    public var version: String?
    public init(_ channel: UpdateChannel, _ state: String, _ message: String, version: String? = nil) {
        self.channel = channel; self.state = state; self.message = message; self.version = version
    }
}

/// Paths are private implementation details, never included in structured output.
public struct UpdateInstallation: Sendable {
    public var channel: UpdateChannel
    public var brew: URL?
    public var app: URL
    public var reason: String
    public init(channel: UpdateChannel, brew: URL? = nil, app: URL, reason: String = "") {
        self.channel = channel; self.brew = brew; self.app = app; self.reason = reason
    }
}

public enum UpdateProbe {
    public static let cask = "marcus/tap/hilltop"
    public static let feed = "https://hilltop.opentangle.com/appcast.xml"
    /// Only these standard Homebrew installations are supported. PATH and user overrides are ignored.
    public static func installation(app: URL, publicKey: String?, enabled: Bool,
                                    prefixes: [URL] = [URL(fileURLWithPath: "/opt/homebrew"), URL(fileURLWithPath: "/usr/local")]) -> UpdateInstallation {
        probe(app: app, publicKey: publicKey, enabled: enabled, prefixes: prefixes, trustBrew: trustedExecutable)
    }
    // The trust seam lets disposable fixtures prove routing without creating a real brew installation.
    static func probe(app: URL, publicKey: String?, enabled: Bool, prefixes: [URL], trustBrew: (URL) -> Bool) -> UpdateInstallation {
        let fm = FileManager.default
        let app = app.resolvingSymlinksInPath().standardizedFileURL
        func unavailable(_ reason: String) -> UpdateInstallation { .init(channel: .unavailable, app: app, reason: reason) }
        guard app.pathExtension == "app", enabled else { return unavailable("Updates are off in this development build.") }
        let markerName = "com.opentangle.Hilltop.install-channel"
        let markerSize = getxattr(app.path, markerName, nil, 0, 0, 0)
        let markedManaged = markerSize >= 0
        var managed: [URL] = []
        for prefix in prefixes {
            let room = prefix.appendingPathComponent("Caskroom/hilltop")
            guard fm.fileExists(atPath: room.path) else { continue }
            // Presence with an unreadable or unfamiliar receipt is ambiguous, never permission for Sparkle.
            guard let data = try? Data(contentsOf: room.appendingPathComponent(".metadata/config.json")),
                  let config = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                return unavailable("Hilltop found a Homebrew record it couldn't read. Repair the installation with Homebrew, then try again.")
            }
            var appdir = "/Applications"
            for tier in ["default", "env", "explicit"] {
                if let value = (config[tier] as? [String: Any])?["appdir"] as? String { appdir = value }
            }
            guard appdir.hasPrefix("/"), !appdir.contains("\n") else { return unavailable("Hilltop couldn't confirm the Homebrew application folder.") }
            let target = URL(fileURLWithPath: appdir).appendingPathComponent("Hilltop.app").resolvingSymlinksInPath().standardizedFileURL
            if target == app { managed.append(prefix.appendingPathComponent("bin/brew")) }
        }
        if !managed.isEmpty {
            guard managed.count == 1, trustBrew(managed[0]), ownedByCurrentUser(app),
                  fm.isWritableFile(atPath: app.deletingLastPathComponent().path) else {
                return unavailable("Homebrew updates need this Mac's installation owner. Ask them to update Hilltop.")
            }
            return .init(channel: .homebrew, brew: managed[0], app: app)
        }
        if markedManaged {
            return unavailable("This copy is managed by Homebrew, but its installation record couldn't be confirmed. Ask the installation owner to repair it with Homebrew.")
        }
        guard let key = publicKey, Data(base64Encoded: key)?.count == 32 else {
            return unavailable("Updates aren't configured in this build. Get the next signed release from the Hilltop website.")
        }
        return .init(channel: .direct, app: app)
    }

    static func ownedByCurrentUser(_ url: URL) -> Bool {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attrs?[.ownerAccountID] as? NSNumber)?.uint32Value == getuid() && getuid() != 0
    }
    static func permitsMode(_ mode: Int, directory: Bool, group: String?) -> Bool {
        // Homebrew creates an admin-writable bin directory on macOS. Allow that
        // group only on directories. The executable itself must be owner-writable at most.
        guard mode & 0o002 == 0 else { return false }
        return mode & 0o020 == 0 || (directory && group == "admin")
    }

    static func trustedExecutable(_ url: URL) -> Bool {
        guard getuid() != 0, FileManager.default.isExecutableFile(atPath: url.path) else { return false }
        // Check both the standard launcher path and its resolved target, including parent directories.
        for initial in [url, url.resolvingSymlinksInPath()] {
            var item = initial
            while item.path != "/" {
                guard let attrs = try? FileManager.default.attributesOfItem(atPath: item.path),
                      let owner = attrs[.ownerAccountID] as? NSNumber,
                      owner.uint32Value == getuid() || owner.uint32Value == 0,
                      let mode = attrs[.posixPermissions] as? NSNumber,
                      permitsMode(mode.intValue, directory: attrs[.type] as? FileAttributeType == .typeDirectory,
                                  group: attrs[.groupOwnerAccountName] as? String) else { return false }
                item.deleteLastPathComponent()
            }
        }
        return true
    }
}

public struct UpdateCommand: Equatable, Sendable {
    public var executable: URL
    public var arguments: [String]
    public var environment: [String: String]
    public init(executable: URL, arguments: [String]) {
        self.executable = executable; self.arguments = arguments
        // No inherited Homebrew flags, shell functions, developer overrides or sudo.
        environment = ["HOME": NSHomeDirectory(), "USER": NSUserName(), "LOGNAME": NSUserName(),
                       "PATH": "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin",
                       "LANG": "en_US.UTF-8", "HOMEBREW_NO_AUTO_UPDATE": "1", "HOMEBREW_NO_ANALYTICS": "1",
                       "HOMEBREW_NO_INSTALL_CLEANUP": "1", "HOMEBREW_NO_ENV_HINTS": "1", "CI": "1",
                       "GIT_TERMINAL_PROMPT": "0", "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null"]
    }
}
public struct UpdateCommandResult: Sendable {
    public var code: Int32
    public var output: Data
    public init(code: Int32, output: Data = Data()) { self.code = code; self.output = output }
}
public protocol UpdateRunning: Sendable {
    func run(_ command: UpdateCommand) async throws -> UpdateCommandResult
}
public struct UpdateProcessRunner: UpdateRunning {
    private let checkTimeout: TimeInterval
    private let upgradeTimeout: TimeInterval
    public init() { checkTimeout = 60; upgradeTimeout = 900 }
    init(checkTimeout: TimeInterval, upgradeTimeout: TimeInterval) {
        self.checkTimeout = checkTimeout; self.upgradeTimeout = upgradeTimeout
    }
    public func run(_ command: UpdateCommand) async throws -> UpdateCommandResult {
        try await Task.detached {
            let pipe = Pipe()
            var actions: posix_spawn_file_actions_t?
            var attributes: posix_spawnattr_t?
            posix_spawn_file_actions_init(&actions)
            posix_spawnattr_init(&attributes)
            defer { posix_spawn_file_actions_destroy(&actions); posix_spawnattr_destroy(&attributes) }
            // A private process group makes timeout cleanup include Homebrew's children.
            posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP))
            posix_spawnattr_setpgroup(&attributes, 0)
            posix_spawn_file_actions_adddup2(&actions, pipe.fileHandleForWriting.fileDescriptor, STDOUT_FILENO)
            posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0)
            posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0)
            posix_spawn_file_actions_addclose(&actions, pipe.fileHandleForReading.fileDescriptor)
            posix_spawn_file_actions_addclose(&actions, pipe.fileHandleForWriting.fileDescriptor)
            let argv = ([command.executable.path] + command.arguments).map { strdup($0) } + [nil]
            let env = command.environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
            defer { argv.forEach { free($0) }; env.forEach { free($0) } }
            var pid: pid_t = 0
            let code = argv.withUnsafeBufferPointer { a in
                env.withUnsafeBufferPointer { e in
                    posix_spawn(&pid, command.executable.path, &actions, &attributes,
                                UnsafeMutablePointer(mutating: a.baseAddress!), UnsafeMutablePointer(mutating: e.baseAddress!))
                }
            }
            try pipe.fileHandleForWriting.close()
            guard code == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(code)) }
            let child = pid
            // These sources are cancelled before returning, including after normal completion.
            let timeout = DispatchSource.makeTimerSource()
            timeout.schedule(deadline: .now() + (command.arguments.first == "upgrade" ? upgradeTimeout : checkTimeout))
            timeout.setEventHandler { kill(-child, SIGKILL) }
            timeout.resume()
            defer { timeout.cancel() }
            var output = Data()
            while true {
                let chunk = pipe.fileHandleForReading.readData(ofLength: 8192)
                if chunk.isEmpty { break }
                if output.count < 2_000_000 { output.append(chunk.prefix(2_000_000 - output.count)) }
            }
            var status: Int32 = 0
            while waitpid(pid, &status, 0) == -1 && errno == EINTR {}
            return UpdateCommandResult(code: status == 0 ? 0 : 1, output: output)
        }.value
    }
}

/// The shared application boundary for native controls and the non-interactive updater command.
public struct UpdateService: Sendable {
    public let installation: UpdateInstallation
    private let runner: any UpdateRunning
    public init(installation: UpdateInstallation, runner: any UpdateRunning = UpdateProcessRunner()) {
        self.installation = installation; self.runner = runner
    }
    public func check() async -> UpdateStatus {
        switch installation.channel {
        case .unavailable: return .init(.unavailable, "unavailable", installation.reason)
        case .direct: return .init(.direct, "direct_ready", "Hilltop will check for a signed update.")
        case .homebrew:
            guard let brew = installation.brew else { return .init(.homebrew, "unavailable", "Homebrew couldn't be found.") }
            do {
                // Refresh only Hilltop's tap, never all of Homebrew. A divergent or broken tap
                // fails closed; no reset, checkout, shell, hooks or inherited credential helper.
                let tap = brew.deletingLastPathComponent().deletingLastPathComponent()
                    .appendingPathComponent("Library/Taps/marcus/homebrew-tap").path
                let gitArgs = ["-c", "core.hooksPath=/dev/null", "-c", "core.fsmonitor=false",
                               "-c", "credential.helper=", "-c", "protocol.allow=never",
                               "-c", "protocol.https.allow=always", "-C", tap]
                for operation in [["fetch", "--no-tags", "--quiet", "https://github.com/marcus/homebrew-tap.git", "HEAD"],
                                  ["merge", "--ff-only", "--quiet", "FETCH_HEAD"]] {
                    let refreshed = try await runner.run(.init(executable: URL(fileURLWithPath: "/usr/bin/git"), arguments: gitArgs + operation))
                    guard refreshed.code == 0 else {
                        return .init(.homebrew, "unavailable", "Hilltop couldn't refresh its Homebrew catalog. Check your connection, or ask the installation owner to repair the Hilltop tap.")
                    }
                }
                let result = try await runner.run(.init(executable: brew, arguments: ["info", "--json=v2", "--cask", UpdateProbe.cask]))
                guard result.code == 0,
                      let json = try JSONSerialization.jsonObject(with: result.output) as? [String: Any],
                      let casks = json["casks"] as? [[String: Any]], casks.count == 1,
                      let cask = casks.first, cask["token"] as? String == "hilltop",
                      cask["tap"] as? String == "marcus/tap",
                      let installed = cask["installed"] as? String, !installed.isEmpty,
                      let version = cask["version"] as? String,
                      let outdated = cask["outdated"] as? Bool else {
                    return .init(.homebrew, "unavailable", "Homebrew couldn't confirm this installation. Repair it with Homebrew, then try again.")
                }
                if cask["pinned"] as? Bool == true { return .init(.homebrew, "pinned", "Hilltop is pinned in Homebrew. Ask the installation owner before changing it.", version: installed) }
                return .init(.homebrew, outdated ? "available" : "current",
                             outdated ? "A new Hilltop is ready. Your drafts will be saved before updating." : "You're up to date with this Mac's Homebrew catalog.", version: version)
            } catch { return .init(.homebrew, "failed", "Hilltop couldn't check Homebrew. Try again in a moment.") }
        }
    }
    /// Recheck immediately before mutation. The cask token and options never come from a caller.
    public func update() async -> UpdateStatus {
        let status = await check()
        if status.channel == .direct { return .init(.direct, "requires_app", "Open Hilltop's signed update window to continue.") }
        guard status.state == "available", let brew = installation.brew else { return status }
        let appdir = installation.app.deletingLastPathComponent().path
        do {
            let result = try await runner.run(.init(executable: brew, arguments: ["upgrade", "--cask", "--appdir=\(appdir)", UpdateProbe.cask]))
            guard result.code == 0 else { return .init(.homebrew, "failed", "Homebrew couldn't finish the update. Your conversations and drafts are still saved. Try again, or ask the installation owner for help.") }
            return .init(.homebrew, "restart", "Hilltop is updated. Restart when you're ready.")
        } catch { return .init(.homebrew, "failed", "Homebrew couldn't start the update. Try again in a moment.") }
    }
}
