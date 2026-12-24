import AppKit
import HilltopMeet
import SwiftUI

/// Hilltop in the Mac's Share menu. It runs in a sandbox of its own, and works on the same profile as the app, which may be running or not.
@objc(ShareController) final class ShareController: NSViewController {
    private static let size = NSSize(width: 420, height: 460), room = NSSize(width: 820, height: 620)
    private var sharing: Sharing?
    private var hasProfile = false

    override func loadView() {
        // Where the profile is comes from the bundle, like the sandbox's leave to go there. Without it there is nowhere else to look:
        // a test build must never end up in somebody's real chats.
        let place = Bundle.main.object(forInfoDictionaryKey: "HilltopProfile") as? String
        // The sandbox has a home folder of its own, and this is the person's.
        let home = getpwuid(getuid()).flatMap { String(validatingUTF8: $0.pointee.pw_dir) }
        guard let place, !place.isEmpty, let home else { view = NSView(frame: NSRect(origin: .zero, size: Self.size)); return }
        let profile = URL(fileURLWithPath: home).appendingPathComponent(place)
        hasProfile = FileManager.default.fileExists(atPath: profile.appendingPathComponent("hilltop.db").path)
        // Hilltop.app/Contents/PlugIns/HilltopShare.appex, and the command is in Contents/Helpers.
        let helper = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Helpers/hilltop")
        let sharing = Sharing(source: CommandSource(executable: helper, profile: profile))
        self.sharing = sharing
        let host = NSHostingView(rootView: ShareView(sharing: sharing, cancel: { [weak self] in self?.cancel() }, send: { [weak self] in self?.send() }))
        host.sizingOptions = []
        host.frame = NSRect(origin: .zero, size: Self.size)
        host.autoresizingMask = [.width, .height]
        view = host
        preferredContentSize = Self.size
        grow()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        guard let sharing else { cancel(); return }
        let items = extensionContext?.inputItems.compactMap { $0 as? NSExtensionItem } ?? [], hasProfile = hasProfile
        Task { await sharing.open(hasProfile: hasProfile) }
        Task { await sharing.take(items) }
    }

    /// Drawing on a picture takes more room than choosing a chat.
    private func grow() {
        guard let sharing else { return }
        let marking = withObservationTracking { ShareView.isMarkingUp(sharing) } onChange: { [weak self] in Task { @MainActor in self?.grow() } }
        preferredContentSize = marking ? Self.room : Self.size
    }

    private func cancel() {
        sharing?.clear()
        extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
    }

    private func send() {
        guard let sharing else { return }
        Task {
            guard let message = await sharing.send() else { return }
            sharing.clear()
            // The message is in the profile now. A running Hilltop sends it by itself. If it isn't running, this does, for as long as macOS lets it.
            let time = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Sending to a chat")
            Task { _ = await sharing.finish(message); ProcessInfo.processInfo.endActivity(time) }
            extensionContext?.completeRequest(returningItems: nil)
        }
    }
}
