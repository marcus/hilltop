import XCTest
import Darwin
@testable import HilltopInstall

private actor UpdateMockRunner: UpdateRunning {
    var commands: [UpdateCommand] = []
    var results: [UpdateCommandResult]
    init(_ results: [UpdateCommandResult]) { self.results = results }
    func run(_ command: UpdateCommand) async throws -> UpdateCommandResult {
        commands.append(command)
        return results.removeFirst()
    }
    func recorded() -> [UpdateCommand] { commands }
}

final class UpdateTests: XCTestCase {
    private func info(outdated: Bool = true, tap: String = "marcus/tap", pinned: Bool = false) -> UpdateCommandResult {
        .init(code: 0, output: Data("{\"casks\":[{\"token\":\"hilltop\",\"tap\":\"\(tap)\",\"installed\":\"0.1.0\",\"version\":\"0.2.0\",\"outdated\":\(outdated),\"pinned\":\(pinned)}]}".utf8))
    }
    func testCaskJourneyUsesOnlyFixedScopeAndCustomAppdir() async {
        let runner = UpdateMockRunner([.init(code: 0), .init(code: 0), info(), .init(code: 0), .init(code: 0), info(), .init(code: 0)])
        let service = UpdateService(installation: .init(channel: .homebrew, brew: URL(fileURLWithPath: "/fixture/brew"), app: URL(fileURLWithPath: "/fixture/Apps with space/Hilltop.app")), runner: runner)
        let checked = await service.check()
        XCTAssertEqual(checked.state, "available")
        let updated = await service.update()
        XCTAssertEqual(updated.state, "restart")
        let commands = await runner.recorded()
        XCTAssertEqual(commands.filter { $0.executable.lastPathComponent == "brew" }.map(\.arguments), [
            ["info", "--json=v2", "--cask", "marcus/tap/hilltop"],
            ["info", "--json=v2", "--cask", "marcus/tap/hilltop"],
            ["upgrade", "--cask", "--appdir=/fixture/Apps with space", "marcus/tap/hilltop"]])
        let refresh = commands.filter { $0.executable.lastPathComponent == "git" }
        XCTAssertEqual(refresh.count, 4)
        XCTAssertTrue(refresh.allSatisfy { $0.arguments.contains("core.hooksPath=/dev/null") && !$0.arguments.contains("reset") })
        XCTAssertTrue(refresh[0].arguments.contains("https://github.com/marcus/homebrew-tap.git"))
        XCTAssertTrue(commands.allSatisfy { $0.environment["HOMEBREW_NO_AUTO_UPDATE"] == "1" && $0.environment["SUDO_ASKPASS"] == nil })
    }
    func testCurrentPinnedWrongTapAndMalformedNeverUpgrade() async {
        for result in [info(outdated: false), info(tap: "different/tap"), info(pinned: true), .init(code: 0, output: Data("{}".utf8)), .init(code: 1)] {
            let runner = UpdateMockRunner([.init(code: 0), .init(code: 0), result])
            let service = UpdateService(installation: .init(channel: .homebrew, brew: URL(fileURLWithPath: "/fixture/brew"), app: URL(fileURLWithPath: "/fixture/Hilltop.app")), runner: runner)
            let status = await service.update()
            XCTAssertNotEqual(status.state, "restart")
            let count = await runner.recorded().count
            XCTAssertEqual(count, 3)
        }
    }
    func testTapRefreshFailureNeverChecksOrUpgrades() async {
        let runner = UpdateMockRunner([.init(code: 1)])
        let service = UpdateService(installation: .init(channel: .homebrew, brew: URL(fileURLWithPath: "/fixture/brew"), app: URL(fileURLWithPath: "/fixture/Hilltop.app")), runner: runner)
        let status = await service.update()
        XCTAssertEqual(status.state, "unavailable")
        let commands = await runner.recorded()
        XCTAssertEqual(commands.count, 1)
        XCTAssertEqual(commands.first?.executable.path, "/usr/bin/git")
    }
    func testDirectAndUnavailableNeverRunHomebrew() async {
        let runner = UpdateMockRunner([])
        for channel in [UpdateChannel.direct, .unavailable] {
            let service = UpdateService(installation: .init(channel: channel, app: URL(fileURLWithPath: "/fixture/Hilltop.app")), runner: runner)
            let status = await service.update()
            XCTAssertEqual(status.state, channel == .direct ? "requires_app" : "unavailable")
        }
        let count = await runner.recorded().count
        XCTAssertEqual(count, 0)
    }
    func testProbeFailsClosedForMissingReceiptAndSupportsSeparateDirectCopy() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        let app = root.appendingPathComponent("Apps/Hilltop.app")
        let prefix = root.appendingPathComponent("brew")
        let key = Data(repeating: 42, count: 32).base64EncodedString()
        let direct = UpdateProbe.installation(app: app, publicKey: key, enabled: true, prefixes: [prefix])
        XCTAssertEqual(direct.channel, .direct)
        let metadata = prefix.appendingPathComponent("Caskroom/hilltop/.metadata")
        try FileManager.default.createDirectory(at: metadata, withIntermediateDirectories: true)
        XCTAssertEqual(UpdateProbe.installation(app: app, publicKey: key, enabled: true, prefixes: [prefix]).channel, .unavailable)
        let config: [String: Any] = ["explicit": ["appdir": app.deletingLastPathComponent().path]]
        try JSONSerialization.data(withJSONObject: config).write(to: metadata.appendingPathComponent("config.json"))
        // A receipt matching this app with missing brew must never fall through to Sparkle.
        XCTAssertEqual(UpdateProbe.installation(app: app, publicKey: key, enabled: true, prefixes: [prefix]).channel, .unavailable)
        let other = root.appendingPathComponent("Other/Hilltop.app")
        XCTAssertEqual(UpdateProbe.installation(app: other, publicKey: key, enabled: true, prefixes: [prefix]).channel, .direct)
        XCTAssertEqual(UpdateProbe.installation(app: other, publicKey: nil, enabled: true, prefixes: []).channel, .unavailable)
        XCTAssertEqual(UpdateProbe.installation(app: other, publicKey: key, enabled: false, prefixes: []).channel, .unavailable)
    }
    func testConfirmedCustomAppdirRoutesToHomebrew() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let app = root.appendingPathComponent("Apps with space/Hilltop.app")
        let prefix = root.appendingPathComponent("brew")
        let metadata = prefix.appendingPathComponent("Caskroom/hilltop/.metadata")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try FileManager.default.createDirectory(at: metadata, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let config: [String: Any] = ["default": ["appdir": "/Applications"], "explicit": ["appdir": app.deletingLastPathComponent().path]]
        try JSONSerialization.data(withJSONObject: config).write(to: metadata.appendingPathComponent("config.json"))
        let result = UpdateProbe.probe(app: app, publicKey: nil, enabled: true, prefixes: [prefix], trustBrew: { $0 == prefix.appendingPathComponent("bin/brew") })
        XCTAssertEqual(result.channel, .homebrew)
        XCTAssertEqual(result.app, app.resolvingSymlinksInPath())
        XCTAssertEqual(result.brew, prefix.appendingPathComponent("bin/brew"))
    }
    func testStandardBrewDirectoryPermissions() {
        XCTAssertTrue(UpdateProbe.permitsMode(0o775, directory: true, group: "admin"))
        XCTAssertTrue(UpdateProbe.permitsMode(0o755, directory: false, group: "admin"))
        XCTAssertFalse(UpdateProbe.permitsMode(0o775, directory: false, group: "admin"))
        XCTAssertFalse(UpdateProbe.permitsMode(0o775, directory: true, group: "staff"))
        XCTAssertFalse(UpdateProbe.permitsMode(0o777, directory: true, group: "admin"))
        XCTAssertFalse(UpdateProbe.permitsMode(0o757, directory: false, group: "wheel"))
    }

    func testProcessTimeoutReapsItsOwnChild() async throws {
        let runner = UpdateProcessRunner(checkTimeout: 0.05, upgradeTimeout: 0.05)
        let result = try await runner.run(.init(executable: URL(fileURLWithPath: "/bin/sleep"), arguments: ["30"]))
        XCTAssertNotEqual(result.code, 0)
    }
    func testManagedMarkerBlocksSparkleWhenHomebrewIsMissing() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let app = root.appendingPathComponent("Hilltop.app")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        let marker = Array("homebrew".utf8)
        let code = marker.withUnsafeBytes { setxattr(app.path, "com.opentangle.Hilltop.install-channel", $0.baseAddress, $0.count, 0, 0) }
        XCTAssertEqual(code, 0)
        let result = UpdateProbe.installation(app: app, publicKey: Data(repeating: 42, count: 32).base64EncodedString(), enabled: true, prefixes: [])
        XCTAssertEqual(result.channel, .unavailable)
    }
    func testProcessAdapterKeepsArgumentsLiteralAndDoesNotInheritEnvironment() async throws {
        let runner = UpdateProcessRunner()
        let result = try await runner.run(.init(executable: URL(fileURLWithPath: "/usr/bin/printf"), arguments: ["%s", "literal $(no-command)"]))
        XCTAssertEqual(result.code, 0)
        XCTAssertEqual(String(data: result.output, encoding: .utf8), "literal $(no-command)")
        let env = try await runner.run(.init(executable: URL(fileURLWithPath: "/usr/bin/env"), arguments: []))
        let values = String(data: env.output, encoding: .utf8)!
        XCTAssertTrue(values.contains("HOMEBREW_NO_AUTO_UPDATE=1"))
        XCTAssertFalse(values.contains("SPARKLE_PUBLIC_KEY="))
    }
    func testUpgradeFailureHasScopedErrorAndNoPrivateOutput() async throws {
        let runner = UpdateMockRunner([.init(code: 0), .init(code: 0), info(), .init(code: 1, output: Data("private diagnostic".utf8))])
        let service = UpdateService(installation: .init(channel: .homebrew, brew: URL(fileURLWithPath: "/fixture/brew"), app: URL(fileURLWithPath: "/fixture/Hilltop.app")), runner: runner)
        let result = await service.update()
        let output = String(data: try JSONEncoder().encode(result), encoding: .utf8)!
        XCTAssertEqual(result.state, "failed")
        XCTAssertFalse(output.contains("private diagnostic"))
        XCTAssertFalse(output.contains("/fixture"))
    }
}
