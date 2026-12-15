import Foundation

struct InboxEvent: Decodable, Equatable, Sendable {
    let event: String
    let id: String?
}

/// The same JSON-lines stream used by headless clients. A pipe ties the helper's
/// lifetime to the app even when the parent exits without running cleanup.
protocol InboxEventRunner: Sendable {
    func events(_ arguments: [String]) throws -> AsyncThrowingStream<InboxEvent, Error>
}

extension ProcessRunner: InboxEventRunner {
    func events(_ arguments: [String]) throws -> AsyncThrowingStream<InboxEvent, Error> {
        let child = Process(), input = Pipe(), output = Pipe()
        child.executableURL = executable
        child.environment = environment
        child.arguments = arguments
        child.currentDirectoryURL = URL(fileURLWithPath: NSTemporaryDirectory())
        child.standardInput = input
        child.standardOutput = output
        child.standardError = FileHandle.nullDevice
        try child.run()
        return AsyncThrowingStream { stream in
            stream.onTermination = { _ in try? input.fileHandleForWriting.close() }
            DispatchQueue.global(qos: .utility).async {
                defer {
                    try? input.fileHandleForWriting.close()
                    child.waitUntilExit()
                }
                var data = Data()
                let decoder = JSONDecoder()
                while true {
                    let chunk = output.fileHandleForReading.availableData
                    if chunk.isEmpty { break }
                    data.append(chunk)
                    while let end = data.firstIndex(of: 10) {
                        guard let event = try? decoder.decode(InboxEvent.self, from: data[..<end]) else {
                            stream.finish(throwing: HelperError.unreadableOutput)
                            return
                        }
                        if case .terminated = stream.yield(event) { return }
                        data.removeSubrange(...end)
                    }
                    if data.count > 4096 {
                        stream.finish(throwing: HelperError.unreadableOutput)
                        return
                    }
                }
                stream.finish()
            }
        }
    }
}

extension HelperClient {
    func inboxEvents() throws -> AsyncThrowingStream<InboxEvent, Error> {
        guard let eventRunner = runner as? InboxEventRunner else { throw HelperError.launchFailed }
        return try eventRunner.events(arguments(["listen", "--file", "-"]))
    }
}
