#if os(macOS)
import Foundation

extension CommandSource {
    /// Runs the bundled command. A nil profile uses the command's own default.
    public init(executable: URL, profile: URL?) { self.init(runner: ProcessRunner(executable: executable, profileFolder: profile)) }
}

struct ProcessRunner: CommandRunner {
    let executable: URL
    let profileFolder: URL?

    init(executable: URL, profileFolder: URL?) {
        self.executable = executable; self.profileFolder = profileFolder
        // Writing to a command that already ended should fail, not end the app.
        signal(SIGPIPE, SIG_IGN)
    }

    private func command(_ arguments: [String]) -> Process {
        let p = Process()
        p.executableURL = executable
        p.arguments = (profileFolder.map { ["--profile", $0.path] } ?? []) + arguments
        // Only what it needs to find its profile. Nothing from a shell.
        let env = ProcessInfo.processInfo.environment
        p.environment = env.filter { ["HOME", "TMPDIR", "LANG", "USER", "LOGNAME"].contains($0.key) }.merging(["PATH": "/usr/bin:/bin"]) { $1 }
        p.currentDirectoryURL = FileManager.default.temporaryDirectory
        p.standardError = FileHandle.nullDevice
        return p
    }

    func run(_ arguments: [String], input: String?) async throws -> Data {
        let p = command(arguments), output = Pipe(), stdin = Pipe()
        p.standardOutput = output; p.standardInput = stdin
        return try await withCheckedThrowingContinuation { done in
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
    }

    func lines(_ arguments: [String]) -> AsyncStream<Data> {
        AsyncStream { stream in
            // The command stops when this pipe closes, so nothing is left running if the app ends suddenly.
            let p = command(arguments), output = Pipe(), hold = Pipe()
            p.standardOutput = output; p.standardInput = hold
            do { try p.run() } catch { stream.finish(); return }
            let reader = Thread {
                let handle = output.fileHandleForReading
                var buffer = Data()
                while true {
                    let more = handle.availableData
                    if more.isEmpty { break }
                    buffer.append(more)
                    while let end = buffer.firstIndex(of: 0x0A) {
                        stream.yield(Data(buffer[buffer.startIndex..<end]))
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
#endif
