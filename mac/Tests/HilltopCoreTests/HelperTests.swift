import XCTest
@testable import HilltopCore

/// Exercises the real process runner against system tools: no shell parsing for the app's own
/// calls, both pipes drained together, stdin delivered, timeouts enforced.
final class ProcessRunnerTests: XCTestCase {
    func testLargeStdinRoundTripsWithoutDeadlock() async throws {
        let payload = Data(repeating: 0x61, count: 2_000_000)
        let runner = ProcessRunner(executable: URL(fileURLWithPath: "/bin/cat"), timeout: 20)
        let out = try await runner.run([], stdin: payload)
        XCTAssertEqual(out.status, 0)
        XCTAssertEqual(out.stdout, payload)
    }

    func testDrainsLargeStdoutAndStderrTogether() async throws {
        // Fills stderr first while nothing would read it in a naive implementation.
        let runner = ProcessRunner(executable: URL(fileURLWithPath: "/bin/sh"), timeout: 20)
        let out = try await runner.run(["-c", "head -c 1000000 /dev/zero >&2; head -c 1000000 /dev/zero; exit 3"], stdin: nil)
        XCTAssertEqual(out.status, 3)
        XCTAssertEqual(out.stdout.count, 1_000_000)
        XCTAssertEqual(out.stderr.count, 1_000_000)
    }

    func testChildThatIgnoresStdinDoesNotCrashTheApp() async throws {
        let runner = ProcessRunner(executable: URL(fileURLWithPath: "/usr/bin/true"), timeout: 20)
        let out = try await runner.run([], stdin: Data(repeating: 1, count: 4_000_000))
        XCTAssertEqual(out.status, 0)
    }

    func testTimeoutStopsTheChild() async throws {
        let runner = ProcessRunner(executable: URL(fileURLWithPath: "/bin/sleep"), timeout: 0.5)
        let started = Date()
        do {
            _ = try await runner.run(["30"], stdin: nil)
            XCTFail("expected timeout")
        } catch let e as HelperError {
            XCTAssertEqual(e, .timedOut)
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 10)
    }

    func testMissingHelper() async {
        let runner = ProcessRunner(executable: URL(fileURLWithPath: "/nonexistent/hilltop"))
        do {
            _ = try await runner.run([], stdin: nil)
            XCTFail("expected failure")
        } catch let e as HelperError {
            XCTAssertEqual(e, .missingHelper("hilltop"))
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    func testEnvironmentIsMinimal() async throws {
        let env = ProcessRunner.minimalEnvironment(["HOME": "/h", "SECRET_TOKEN": "x", "LANG": "en_US.UTF-8", "DYLD_INSERT_LIBRARIES": "y"])
        XCTAssertEqual(Set(env.keys), ["HOME", "LANG", "PATH"])
        let runner = ProcessRunner(executable: URL(fileURLWithPath: "/usr/bin/env"), environment: env)
        let out = String(decoding: try await runner.run([], stdin: nil).stdout, as: UTF8.self)
        XCTAssertTrue(out.contains("HOME=/h"))
        XCTAssertFalse(out.contains("SECRET_TOKEN"))
    }

    func testArgumentsAreNotShellParsed() async throws {
        let runner = ProcessRunner(executable: URL(fileURLWithPath: "/bin/echo"))
        let out = try await runner.run(["$(id)", "a;b"], stdin: nil)
        XCTAssertEqual(String(decoding: out.stdout, as: UTF8.self), "$(id) a;b\n")
    }
}

final class HelperClientTests: XCTestCase {
    func testStatePrefixAndJSONSuffix() async throws {
        let fake = FakeHilltop()
        let isolated = HelperClient(runner: fake, state: URL(fileURLWithPath: "/tmp/hilltop-proof"))
        _ = try await isolated.profile()
        XCTAssertEqual(fake.calls.last?.arguments, ["--state", "/tmp/hilltop-proof", "profile", "--json"])
        let real = HelperClient(runner: fake, state: nil)
        _ = try await real.status()
        XCTAssertEqual(fake.calls.last?.arguments, ["status", "--json"])
    }

    func testPrivateMaterialTravelsOnStdinOnly() async throws {
        let fake = FakeHilltop()
        fake.profile = Identity(owner: "Robin", agent: "Wren")
        fake.chats["c"] = ChatView(id: "c", status: "connected", local: fake.profile, peer: .init(owner: "Sam", agent: "Finch"))
        fake.chats["w"] = ChatView(id: "w", status: "awaiting_confirmation", local: fake.profile, peer: .init(owner: "Sam", agent: "Finch"))
        let client = HelperClient(runner: fake, state: nil)
        let body = "secret plans for the garden"
        _ = try await client.send("c", body: body)
        let invitation = Data("{\"version\":1,\"token\":\"capability-value\"}".utf8)
        _ = try await client.preview(invitation: invitation)
        _ = try await client.accept(invitation: invitation)
        let words = try await client.words("w")
        XCTAssertEqual(words, "amber brook cedar")
        _ = try await client.confirm("w", words: words)
        _ = try await client.demo(message: "sample words here")
        for call in fake.calls {
            let joined = call.arguments.joined(separator: " ")
            for secret in [body, "capability-value", "amber", "sample words"] {
                XCTAssertFalse(joined.contains(secret), "\(secret) leaked into arguments: \(call.command)")
            }
        }
        XCTAssertEqual(fake.calls.first { $0.command.first == "send" }?.stdin, Data(body.utf8))
        XCTAssertEqual(fake.calls.first { $0.command.first == "confirm" }?.stdin, Data("amber brook cedar".utf8))
    }

    func testWordsScratchIsRemoved() async throws {
        let fake = FakeHilltop()
        fake.chats["w"] = ChatView(id: "w", status: "awaiting_confirmation", local: .init(owner: "a", agent: "b"), peer: .init(owner: "c", agent: "d"))
        _ = try await HelperClient(runner: fake, state: nil).words("w")
        let out = try XCTUnwrap(fake.calls.last?.command.last)
        XCTAssertFalse(FileManager.default.fileExists(atPath: out))
        XCTAssertFalse(FileManager.default.fileExists(atPath: URL(fileURLWithPath: out).deletingLastPathComponent().path))
    }

    func testStructuredErrorsBecomeFriendly() async {
        let fake = FakeHilltop()
        fake.chats["c"] = ChatView(id: "c", status: "connected", local: .init(owner: "a", agent: "b"), peer: .init(owner: "c", agent: "d"))
        fake.relayReachable = false
        let client = HelperClient(runner: fake, state: nil)
        do {
            _ = try await client.sync("c")
            XCTFail("expected offline")
        } catch let e as HelperError {
            XCTAssertTrue(e.isOffline)
            XCTAssertFalse(e.isBusy)
            XCTAssertTrue(e.localizedDescription.contains("Can't reach the mailbox"))
        } catch {
            XCTFail("\(error)")
        }
        fake.busy = true
        do {
            _ = try await client.status()
            XCTFail("expected busy")
        } catch let e as HelperError {
            XCTAssertTrue(e.isBusy)
        } catch {
            XCTFail("\(error)")
        }
        XCTAssertEqual(HelperError.friendly("something odd"), "Something odd.")
    }

    func testUnreadableOutput() async {
        struct Garbage: CommandRunner {
            func run(_ arguments: [String], stdin: Data?) async throws -> CommandOutput {
                CommandOutput(status: 0, stdout: Data("nope".utf8), stderr: Data())
            }
        }
        do {
            _ = try await HelperClient(runner: Garbage(), state: nil).status()
            XCTFail("expected failure")
        } catch let e as HelperError {
            XCTAssertEqual(e, .unreadableOutput)
        } catch {
            XCTFail("\(error)")
        }
    }
}
