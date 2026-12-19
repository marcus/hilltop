import Foundation

/// Runs the command that is linked into the app. It takes the same arguments and prints the same JSON as the program on a Mac.
struct LinkedRunner: CommandRunner {
    /// The command makes this folder itself, readable only by the app.
    let profileFolder: URL

    func run(_ arguments: [String], input: String?) async throws -> Data {
        let all = ["--profile", profileFolder.path] + arguments
        return await withCheckedContinuation { done in
            // It can wait on the network, so never on one of Swift's own threads.
            DispatchQueue.global(qos: .userInitiated).async {
                var text = Data((input ?? "").utf8), length = 0
                let count = text.count
                let out = withArguments(all) { argv, argc in
                    text.withUnsafeMutableBytes { hilltop_run(argv, argc, $0.baseAddress, count, &length) }
                }
                done.resume(returning: out.map { Data(bytesNoCopy: $0, count: length, deallocator: .free) } ?? Data())
            }
        }
    }

    func lines(_ arguments: [String]) -> AsyncStream<Data> {
        let all = ["--profile", profileFolder.path] + arguments
        return AsyncStream { stream in
            let listener = Listener(stream)
            stream.onTermination = { _ in listener.stop() }
            listener.start(all)
        }
    }

    /// Returns once every listener that was told to stop has let go of the profile.
    /// iOS ends an app that is suspended while it holds a lock on a shared file.
    static func settled() async {
        await withCheckedContinuation { done in Listener.queue.async { done.resume() } }
    }
}

/// One command that keeps printing. Starting and stopping happen in turn on one queue, so neither can overtake the other.
private final class Listener: @unchecked Sendable {
    static let queue = DispatchQueue(label: "com.opentangle.Hilltop.listener")
    private let stream: AsyncStream<Data>.Continuation
    private var running: UInt?
    private var stopped = false

    init(_ stream: AsyncStream<Data>.Continuation) { self.stream = stream }

    func start(_ arguments: [String]) {
        Self.queue.async { [self] in
            guard !stopped else { return }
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
        }
    }
}

private func withArguments<T>(_ arguments: [String], _ body: (UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>, Int32) -> T) -> T {
    var argv = arguments.map { strdup($0) }
    defer { argv.forEach { free($0) } }
    return argv.withUnsafeMutableBufferPointer { body($0.baseAddress!, Int32($0.count)) }
}
