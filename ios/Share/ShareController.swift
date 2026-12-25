import SwiftUI
import UIKit
import UserNotifications

/// Hilltop in the share sheet. It works on the same profile as the app, which may be running or not.
final class ShareController: UIViewController {
    private let folder = sharedContainer?.appendingPathComponent("Hilltop")
    private lazy var sharing = Sharing(source: CommandSource(runner: ShareRunner(profileFolder: profile)))
    private var profile: URL { (folder ?? .temporaryDirectory).appendingPathComponent("profile") }

    override func viewDidLoad() {
        super.viewDidLoad()
        let page = UIHostingController(rootView: ShareView(sharing: sharing, cancel: { [weak self] in self?.cancel() }, send: { [weak self] in self?.send() }))
        addChild(page); view.addSubview(page.view); page.view.frame = view.bounds; page.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        page.didMove(toParent: self)
        // Pulling the sheet down would lose what you wrote.
        isModalInPresentation = true
        let items = extensionContext?.inputItems.compactMap { $0 as? NSExtensionItem } ?? []
        let hasProfile = folder != nil && FileManager.default.fileExists(atPath: profile.path)
        Task { await sharing.open(hasProfile: hasProfile) }
        Task { await sharing.take(items) }
    }

    private func cancel() {
        sharing.clear()
        extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
    }

    private func send() {
        Task {
            guard let message = await sharing.send() else { return }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            sharing.clear()
            Afterwards.finish(message, sharing, sound: folder.map { NotificationSound.saved(in: $0.appendingPathComponent("app/window.json")) } ?? .system)
            _ = await extensionContext?.completeRequest(returningItems: nil)
        }
    }
}

/// The sheet has gone and the message is kept. This sends it on for as long as iOS allows, and tells you if that isn't enough.
private enum Afterwards {
    @MainActor static func finish(_ message: Message, _ sharing: Sharing, sound: NotificationSound) {
        let answer = Answer(id: message.id, chat: message.chat, title: sharing.title(of: message), text: message.gist)
        let work = Task { @MainActor in
            let end = await sharing.finish(message) { SystemNotifications.post(notSent: answer, why: nil, sound: sound) }
            if end.gone { SystemNotifications.takeBack(notSent: answer.id) }
            else if let why = end.why { SystemNotifications.post(notSent: answer, why: why, sound: sound) }
        }
        // iOS stops an extension soon after its sheet. While this block runs, it doesn't.
        ProcessInfo.processInfo.performExpiringActivity(withReason: "Sending to a chat") { over in
            if over { work.cancel(); hilltop_give_up(); return }
            let done = DispatchSemaphore(value: 0)
            Task { await work.value; done.signal() }
            done.wait()
        }
    }
}

/// Runs the command that is linked into the extension. A sheet has nothing to listen to.
private struct ShareRunner: CommandRunner {
    let profileFolder: URL
    func run(_ arguments: [String], input: String?) async throws -> Data {
        let all = ["--profile", profileFolder.path] + arguments
        return await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async { done.resume(returning: runCommand(all, input: input)) }
        }
    }
    func lines(_ arguments: [String]) -> AsyncStream<Data> { AsyncStream { $0.finish() } }
}
