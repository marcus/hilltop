import Foundation
import HilltopMeet
import Sparkle

/// Keeps Hilltop up to date through Sparkle. Info.plist says how often it checks, that it downloads by itself,
/// and that both the feed and the download must carry Hilltop's signature.
///
/// Sparkle's own windows appear only when it needs a person, such as for an administrator's password, and only once
/// that person has chosen Restart.
@MainActor public final class Updater: NSObject, Updating, SPUUpdaterDelegate, SPUStandardUserDriverDelegate {
    private let store: ChatStore
    private var sparkle: SPUStandardUpdaterController?
    private var install: (() -> Void)?
    /// Someone asked while Sparkle was still getting ready.
    private var asked = false

    public init(store: ChatStore) { self.store = store }

    /// Begins checking, at once if the last check was more than a day ago. Does nothing in a build from source.
    public func start() {
        guard Bundle.main.object(forInfoDictionaryKey: "HilltopUpdatesEnabled") as? Bool == true else { return }
        let sparkle = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: self)
        do { try sparkle.updater.start(); self.sparkle = sparkle; store.update = .idle } catch { store.update = .failed }
    }

    public func check() {
        guard let updater = sparkle?.updater else { return start() }
        guard !updater.sessionInProgress else { asked = true; return }
        asked = false
        updater.checkForUpdatesInBackground()
    }

    public func restart() { install?() }

    // MARK: What Sparkle reports

    public func updater(_ updater: SPUUpdater, mayPerform check: SPUUpdateCheck) throws { asked = false; store.update = .checking }
    public func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) { store.update = .downloading(item.displayVersionString) }
    public func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem, immediateInstallationBlock install: @escaping () -> Void) -> Bool {
        self.install = install
        store.update = .ready(item.displayVersionString)
        // Hilltop says so itself. Otherwise Sparkle would open a window about it after a week.
        return true
    }
    // Sparkle couldn't do it alone. It waits for Hilltop's button instead of opening a window over someone's typing.
    public nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }
    public nonisolated func standardUserDriverShouldHandleShowingScheduledUpdate(_ item: SUAppcastItem, andInImmediateFocus now: Bool) -> Bool { false }
    public nonisolated func standardUserDriverWillHandleShowingUpdate(_ handled: Bool, forUpdate item: SUAppcastItem, state: SPUUserUpdateState) {
        let version = item.displayVersionString
        guard !handled else { return }
        MainActor.assumeIsolated {
            install = { [weak self] in self?.sparkle?.checkForUpdates(nil) }
            store.update = .ready(version)
        }
    }
    public func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor check: SPUUpdateCheck, error: Error?) {
        install = nil
        switch (error as NSError?)?.code {
        case nil: store.update = .idle
        case Int(SUError.noUpdateError.rawValue): store.update = .current
        case Int(SUError.runningTranslocated.rawValue), Int(SUError.runningFromDiskImageError.rawValue): store.update = .misplaced
        default: store.update = .failed
        }
    }
    public func updater(_ updater: SPUUpdater, willScheduleUpdateCheckAfterDelay delay: TimeInterval) {
        if asked { DispatchQueue.main.async { self.check() } }
    }
}
