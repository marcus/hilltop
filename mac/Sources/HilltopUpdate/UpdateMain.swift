import AppKit

/// Updating from a command line. Hilltop does it by itself, so this only says so or starts it off.
@main
struct UpdateMain {
    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        guard args.count == 1, ["status", "update"].contains(args[0]) else {
            finish("usage", "Use HilltopUpdate status|update. Results are JSON.", code: 2)
        }
        // Installed beside the app's own program. No caller chooses another app.
        let app = Bundle.main.executableURL!.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let bundle = Bundle(url: app), version = bundle?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        guard bundle?.object(forInfoDictionaryKey: "HilltopUpdatesEnabled") as? Bool == true else {
            finish("unavailable", "This copy was built from source and doesn't update itself.", version, code: 1)
        }
        if args[0] == "status" { finish("automatic", "Hilltop checks every day while it is open and installs updates when it quits.", version) }
        guard NSRunningApplication.runningApplications(withBundleIdentifier: "com.opentangle.Hilltop").isEmpty else {
            finish("app_running", "Hilltop is open and gets updates by itself. Quitting it installs one that is ready.", version, code: 1)
        }
        let config = NSWorkspace.OpenConfiguration()
        config.arguments = ["--check-for-updates"]
        do { _ = try await NSWorkspace.shared.openApplication(at: app, configuration: config) } catch {
            finish("failed", "Hilltop couldn't be opened.", version, code: 1)
        }
        finish("opened", "Hilltop is opening and checking for an update.", version)
    }

    static func finish(_ state: String, _ message: String, _ version: String? = nil, code: Int32 = 0) -> Never {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        print(String(decoding: try! encoder.encode(["state": state, "message": message, "version": version].compactMapValues { $0 }), as: UTF8.self))
        exit(code)
    }
}
