import AppKit
import HilltopInstall

@main
struct UpdateMain {
    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        guard args.count == 1, ["status", "update"].contains(args[0]) else {
            print("{\"state\":\"usage\",\"message\":\"Use HilltopUpdate status|update. Results are JSON.\"}")
            exit(2)
        }
        // Installed beside the app binary; no caller-supplied command, bundle or cask.
        let app = Bundle.main.executableURL!.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let bundle = Bundle(url: app)
        let installation = UpdateProbe.installation(app: app, publicKey: bundle?.object(forInfoDictionaryKey: "SUPublicEDKey") as? String,
                                                   enabled: bundle?.object(forInfoDictionaryKey: "HilltopUpdatesEnabled") as? Bool == true)
        let service = UpdateService(installation: installation)
        var status: UpdateStatus
        if args[0] == "status" { status = await service.check() }
        else if !NSRunningApplication.runningApplications(withBundleIdentifier: "com.opentangle.Hilltop").isEmpty {
            status = .init(installation.channel, "app_running", "Use Check for Updates in Hilltop, or quit Hilltop before running this command.")
        } else {
            status = await service.update()
            if status.state == "requires_app" {
                let config = NSWorkspace.OpenConfiguration()
                config.arguments = ["--check-for-updates"]
                do {
                    _ = try await NSWorkspace.shared.openApplication(at: app, configuration: config)
                    status = .init(.direct, "opened_direct_updater", "Hilltop's signed update window is opening.")
                } catch { status = .init(.direct, "failed", "Hilltop couldn't open its update window.") }
            }
        }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        if let data = try? encoder.encode(status), let json = String(data: data, encoding: .utf8) { print(json) }
        exit(["failed", "unavailable", "app_running", "pinned"].contains(status.state) ? 1 : 0)
    }
}
