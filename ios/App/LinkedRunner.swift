import Foundation

/// Runs the command that is linked into the app. It takes the same arguments and prints the same JSON as the program on a Mac.
struct LinkedRunner: CommandRunner {
    /// The command makes this folder itself, readable only by the app.
    let profileFolder: URL

    func run(_ arguments: [String], input: String?) async throws -> Data {
        await Door.shared.enter()
        return await execute(arguments, input: input)
    }

    /// Even on a cold launch in the background, admit this command alone.
    /// The normal door stays closed unless the phone comes back on screen.
    func readMarks() async throws -> ReadMarksView {
        try await Away.$works.withValue(true) { try CommandSource.read(await run(["--json", "push", "read-marks"], input: nil)) }
    }

    func backgroundWake(tag: String) async throws -> BackgroundWakeView {
        try await Away.$works.withValue(true) { try CommandSource.read(await run(["--json", "push", "wake", "--tag", tag, "--background"], input: nil)) }
    }

    private func execute(_ arguments: [String], input: String?) async -> Data {
        let all = ["--profile", profileFolder.path] + arguments
        let answer = await withCheckedContinuation { done in
            // It can wait on the network, so never on one of Swift's own threads.
            DispatchQueue.global(qos: .userInitiated).async {
                done.resume(returning: runCommand(all, input: input))
            }
        }
        await Door.shared.leave()
        return answer
    }

    func lines(_ arguments: [String]) -> AsyncStream<Data> {
        let all = ["--profile", profileFolder.path] + arguments
        return AsyncStream { stream in
            let listener = Listener(stream)
            stream.onTermination = { _ in listener.stop() }
            // The store stops listening by itself when you leave. Anything else, such as a download, is stopped at the door.
            if arguments.contains("listen") { return listener.start(all) }
            Task { await Door.shared.pass(listener, all) }
        }
    }
}

/// Something iOS woke the app for, such as an answer written in a notification. Its commands run though the app isn't on screen.
/// Whoever sets this holds a `BackgroundTime` for as long, and gives up when that ends.
enum Away { @TaskLocal static var works = false }

/// Every command goes through here, so the app knows when it is safe to be suspended.
/// iOS ends an app that is suspended while it holds a lock on a shared file.
@MainActor final class Door {
    static let shared = Door()
    private var inside = 0, moves = 0, open = false, closing = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var downloads: [ObjectIdentifier: Listener] = [:]

    func enter() async {
        while !open && !Away.works { await withCheckedContinuation { waiting.append($0) } }
        admit()
    }
    private func admit() { inside += 1; moves += 1 }
    func leave() { inside -= 1; moves += 1 }

    /// A download can take long, so none begins once you've left. One that was going is told there is no connection. A picture on screen then starts again when you're back.
    fileprivate func pass(_ download: Listener, _ arguments: [String]) async {
        while !open || closing { await withCheckedContinuation { waiting.append($0) } }
        admit(); downloads[ObjectIdentifier(download)] = download
        download.start(arguments)
        await download.end()
        downloads[ObjectIdentifier(download)] = nil; leave()
    }

    /// The app is on screen. Anything asked for in the meantime goes ahead.
    func reopen() {
        open = true; closing = false
        let all = waiting; waiting = []; all.forEach { $0.resume() }
    }

    /// Out of time. Nothing new starts, and what is still waiting on the network ends.
    /// A message that didn't get through stays in the profile and goes when you return.
    func giveUp() { open = false; downloads.values.forEach { $0.stop() }; hilltop_give_up() }

    /// Lets what you started finish, such as a message on its way, then holds back anything new until the app returns.
    /// One thing can lead to the next, so it waits for a moment with nothing going on.
    func close() async {
        closing = true
        downloads.values.forEach { $0.stop() }
        await withCheckedContinuation { done in Listener.queue.async { done.resume() } }
        while closing {
            let before = moves
            try? await Task.sleep(for: .milliseconds(250))
            if closing, inside == 0, moves == before { open = false; return }
        }
    }
}

/// One command that keeps printing. Starting and stopping happen in turn on one queue, so neither can overtake the other.
private final class Listener: @unchecked Sendable {
    static let queue = DispatchQueue(label: "com.opentangle.Hilltop.listener")
    private let stream: AsyncStream<Data>.Continuation
    private var running: UInt?
    private var stopped = false
    private var ended: CheckedContinuation<Void, Never>?

    init(_ stream: AsyncStream<Data>.Continuation) { self.stream = stream }

    func start(_ arguments: [String]) {
        Self.queue.async { [self] in
            guard !stopped else { return stream.finish() }
            let context = Unmanaged.passRetained(self).toOpaque()
            running = withArguments(arguments) { argv, argc in
                hilltop_listen(argv, argc, { context, bytes, length in
                    guard let context else { return }
                    let listener = Unmanaged<Listener>.fromOpaque(context)
                    if let bytes, length >= 0 {
                        listener.takeUnretainedValue().stream.yield(Data(bytes: bytes, count: length))
                    } else {
                        // Over, for whatever reason. Finishing the stream also asks for the listener to be put away.
                        listener.takeRetainedValue().stream.finish()
                    }
                }, context)
            }
        }
    }

    func stop() {
        Self.queue.async { [self] in
            stopped = true
            if let running { hilltop_stop(running) }
            running = nil
            ended?.resume(); ended = nil
        }
    }

    /// Returns once it has let go of the profile, whether it finished or was stopped.
    func end() async {
        await withCheckedContinuation { done in Self.queue.async { [self] in if stopped { done.resume() } else { ended = done } } }
    }
}
