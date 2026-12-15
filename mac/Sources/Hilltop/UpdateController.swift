import AppKit
import SwiftUI
import Sparkle
import HilltopCore

@MainActor
final class UpdateController: NSObject, ObservableObject, SPUUpdaterDelegate {
    @Published var status = UpdateStatus(.unavailable, "idle", "Check for a new version of Hilltop.")
    @Published var busy = false
    var pauseSync: () -> Void = {}
    var resumeSync: () -> Void = {}
    @Published var hasDeferredInstall = false
    private var deferredInstall: (() -> Void)?
    private var sparkle: SPUStandardUpdaterController?
    var prepareForUpdate: () -> Bool = { false }
    var updateBlocker: () -> String? = { nil }

    static func installation() -> UpdateInstallation {
        UpdateProbe.installation(app: Bundle.main.bundleURL,
                                 publicKey: Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String,
                                 enabled: Bundle.main.object(forInfoDictionaryKey: "HilltopUpdatesEnabled") as? Bool == true)
    }
    func check() async {
        guard !busy else { return }
        busy = true
        status = .init(.unavailable, "checking", "Checking for updates…")
        let service = UpdateService(installation: Self.installation())
        status = await service.check()
        busy = false
        if status.channel == .direct { checkDirect() }
    }
    private func checkDirect() {
        guard Self.installation().channel == .direct else { return }
        if sparkle == nil {
            sparkle = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)
            do { try sparkle?.updater.start() }
            catch { status = .init(.direct, "failed", "Hilltop couldn't start its signed updater. Try again later."); return }
        }
        sparkle?.checkForUpdates(nil)
    }
    func update() async {
        guard !busy else { return }
        guard prepareForUpdate() else {
            let reason = updateBlocker() ?? "Your drafts must be saved before updating. Try again in a moment."
            status = .init(Self.installation().channel, "save_needed", reason)
            return
        }
        pauseSync()
        busy = true
        status = .init(.homebrew, "updating", "Updating Hilltop with Homebrew… Please keep Hilltop open.")
        status = await UpdateService(installation: Self.installation()).update()
        busy = false
        if status.state != "restart" { resumeSync() }
    }
    func restart() {
        guard !busy, prepareForUpdate() else { return }
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config) { _, error in
            Task { @MainActor in
                if error == nil { NSApp.terminate(nil) }
                else { self.status = .init(.homebrew, "failed", "Hilltop couldn't restart. Quit and open it again when you're ready.") }
            }
        }
    }
    func updater(_ updater: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
        guard Self.installation().channel == .direct else {
            throw NSError(domain: "HilltopUpdate", code: 1, userInfo: [NSLocalizedDescriptionKey: "This installation must be updated with Homebrew."])
        }
    }
    func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem,
                 untilInvokingBlock installHandler: @escaping () -> Void) -> Bool {
        // A failed save or an in-flight send postpones replacement. The person may retry later.
        guard prepareForUpdate(), Self.installation().channel == .direct else {
            deferredInstall = installHandler
            hasDeferredInstall = true
            let reason = updateBlocker() ?? "Your drafts must be saved before continuing the update."
            status = .init(.direct, "save_needed", reason)
            return true
        }
        pauseSync()
        return false
    }
    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        resumeSync()
        deferredInstall = nil
        hasDeferredInstall = false
        status = .init(.direct, "failed", "Hilltop couldn't finish the signed update. Your drafts are saved. Try again later.")
    }
    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
        // A cancelled update or a check without an update must not leave sync paused.
        if !hasDeferredInstall { resumeSync() }
    }
    func continueInstall() {
        guard Self.installation().channel == .direct, prepareForUpdate(), let install = deferredInstall else { return }
        pauseSync()
        deferredInstall = nil
        hasDeferredInstall = false
        install()
    }

}

struct UpdateCommands: Commands {
    @ObservedObject var updates: UpdateController
    @Environment(\.openWindow) private var openWindow
    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…") {
                if UpdateController.installation().channel != .direct { openWindow(id: "updates") }
                Task {
                    await updates.check()
                    if updates.status.state == "failed" { openWindow(id: "updates") }
                }
            }
            .disabled(updates.busy)
        }
    }
}

struct UpdateView: View {
    @ObservedObject var updates: UpdateController
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Hilltop Updates").font(.title2.weight(.semibold))
            Text(updates.status.message).fixedSize(horizontal: false, vertical: true)
            if let version = updates.status.version { Text("Version \(version)").foregroundStyle(.secondary) }
            if updates.busy { ProgressView().controlSize(.small) }
            HStack {
                Spacer()
                if updates.hasDeferredInstall {
                    Button("Continue Update") { updates.continueInstall() }
                        .buttonStyle(.borderedProminent).tint(Theme.brand)
                } else if updates.status.state == "available" {
                    Button("Update Hilltop") { Task { await updates.update() } }
                        .buttonStyle(.borderedProminent).tint(Theme.brand)
                } else if updates.status.state == "restart" {
                    Button("Restart Hilltop") { updates.restart() }
                        .buttonStyle(.borderedProminent).tint(Theme.brand)
                } else if !updates.busy {
                    Button("Check Again") { Task { await updates.check() } }
                }
            }
        }
        .padding(28).frame(width: 390).interactiveDismissDisabled(updates.busy)
    }
}

/// A postponed Sparkle install needs the app's save-and-continue control, even when
/// the original check came from the non-interactive command.
struct UpdateWindowObserver: ViewModifier {
    @ObservedObject var updates: UpdateController
    @Environment(\.openWindow) private var openWindow
    func body(content: Content) -> some View {
        content.onChange(of: updates.hasDeferredInstall) { _, pending in
            if pending { openWindow(id: "updates") }
        }
    }
}
