import XCTest
@testable import HilltopCore

/// Runs the app's client against a real `hilltop` binary in a throwaway state directory.
/// Skipped unless HILLTOP_TEST_HELPER names the binary, for example:
///
///     HILLTOP_TEST_HELPER=$PWD/../bin/hilltop swift test --filter RealHelperTests
///
/// Covers the contract the app depends on: profile before and after init, an isolated demo with
/// and without a guided message, status and the error envelope. No relay is started.
final class RealHelperTests: XCTestCase {
    func helper() throws -> URL {
        guard let path = ProcessInfo.processInfo.environment["HILLTOP_TEST_HELPER"], !path.isEmpty else {
            throw XCTSkip("Set HILLTOP_TEST_HELPER to a built hilltop binary to run contract tests.")
        }
        return URL(fileURLWithPath: path)
    }

    func testContractAgainstRealHelper() async throws {
        let binary = try helper()
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let state = root.appendingPathComponent("state")
        let client = HelperClient(runner: ProcessRunner(executable: binary), state: state)

        let empty = try await client.profile()
        XCTAssertEqual(empty, Identity(owner: "", agent: ""))

        let demo = try await client.demo()
        XCTAssertFalse(demo.messages.isEmpty)
        XCTAssertTrue(demo.messages.contains { $0.isAgent && $0.outgoing })
        XCTAssertTrue(demo.messages.contains { $0.isAgent && !$0.outgoing })
        let guided = try await client.demo(message: "A sample note from the test")
        XCTAssertTrue(guided.messages.contains { $0.body == "A sample note from the test" && !$0.isAgent })
        XCTAssertGreaterThan(guided.messages.count, demo.messages.count + 1, "includes a scripted reply")
        let again = try await client.demo()
        XCTAssertEqual(again.messages.count, demo.messages.count, "each run starts fresh")

        // The demo leaves the real (here: isolated) profile untouched.
        let untouched = try await client.profile()
        XCTAssertEqual(untouched, Identity(owner: "", agent: ""))

        try await client.initialize(owner: "Robin", agent: "Wren")
        let profile = try await client.profile()
        XCTAssertEqual(profile, Identity(owner: "Robin", agent: "Wren"))
        let chats = try await client.status()
        XCTAssertEqual(chats, [])

        do {
            _ = try await client.history("00000000000000000000000000000000")
            XCTFail("expected an error")
        } catch let e as HelperError {
            guard case .command = e else { return XCTFail("expected structured error, got \(e)") }
        }

        do {
            _ = try await client.invite(relay: "http://203.0.113.5:8787", privateFile: root.appendingPathComponent("invite.json"))
            XCTFail("public relay must be refused")
        } catch let e as HelperError {
            guard case .command = e else { return XCTFail("expected structured error, got \(e)") }
        }
    }
}
