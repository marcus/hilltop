import AppKit
import SwiftUI
import HilltopCore
import HilltopUpdating

final class AppDelegate: NSObject, NSApplicationDelegate {
    var mayQuit: () -> Bool = { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        mayQuit() ? .terminateNow : .terminateCancel
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        // `swift run` starts a bare executable; give it a Dock icon and menu bar like the bundle.
        if Bundle.main.bundleURL.pathExtension != "app" {
            NSApp.setActivationPolicy(.regular)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

/// Which sheet is open. App-level so menu commands and toolbar buttons share it.
@MainActor
final class Router: ObservableObject {
    enum Sheet: Identifiable, Equatable {
        case invite, accept, newGroup, connection(String)
        var id: String {
            switch self {
            case .invite: return "invite"
            case .accept: return "accept"
            case .newGroup: return "newGroup"
            case .connection(let id): return "connection-" + id
            }
        }
    }

    @Published var sheet: Sheet?
}


struct HilltopApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model: InboxModel
    @StateObject private var router = Router()
    @StateObject private var updates = UpdateController()
    private let uiStore: UIStateStore
    private let options: LaunchOptions

    init() {
        let options = LaunchOptions.parse(Array(CommandLine.arguments.dropFirst()),
                                          environment: ProcessInfo.processInfo.environment)
        let helper = options.helperURL(bundleURL: Bundle.main.bundleURL, executableURL: Bundle.main.executableURL)
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let store = UIStateStore(directory: options.uiStateDirectory(applicationSupport: support))
        let client = HelperClient(runner: ProcessRunner(executable: helper), state: options.state)
        _model = StateObject(wrappedValue: InboxModel(helper: client, uiStore: store))
        self.options = options
        self.uiStore = store
    }

    var body: some Scene {
        Window("Hilltop", id: "main") {
            RootView()
                .environmentObject(model)
                .environmentObject(router)
                .environmentObject(updates)
                .frame(minWidth: 780, minHeight: 540)
                .disabled(updates.busy)
                .modifier(UpdateWindowObserver(updates: updates))
                .task {
                    updates.updateBlocker = {
                        if router.sheet != nil { return "Close the open sheet before updating Hilltop." }
                        if !model.exampleDraft.isEmpty { return "Finish or clear your example draft before updating Hilltop." }
                        if model.sending || model.changingMembership || model.syncing { return "Wait for messages and sync to finish, then try again." }
                        if model.startup == .loading { return "Wait for Hilltop to finish opening, then try again." }
                        return nil
                    }
                    updates.prepareForUpdate = {
                        guard updates.updateBlocker() == nil else { return false }
                        model.flushUIState()
                        guard model.uiStateIsSaved else { return false }
                        return true
                    }
                    updates.pauseSync = { model.stopAutoSync() }
                    updates.resumeSync = { model.startAutoSync() }
                    delegate.mayQuit = {
                        guard !updates.busy else { return false }
                        guard !model.sending, !model.changingMembership else { return false }
                        model.flushUIState()
                        return model.uiStateIsSaved
                    }
                    if CommandLine.arguments.contains("--check-for-updates") { await updates.check() }
                    await model.start(openExample: options.openExample)
                    model.startAutoSync()
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    model.stopAutoSync()
                    model.flushUIState()
                }
        }
        .defaultSize(width: 980, height: 680)
        .commands {
            UpdateCommands(updates: updates)
            CommandGroup(replacing: .newItem) {
                Button("Invite Someone…") { router.sheet = .invite }
                    .keyboardShortcut("n")
                    .disabled(model.startup != .ready || updates.busy || router.sheet != nil)
                Button("Paste Invitation Link") { model.openPastedInvitation(InvitationClipboard.paste()) }
                    .disabled(model.startup == .loading || updates.busy || router.sheet != nil)
                Button("Open Invitation…") { model.chooseInvitation() }
                    .keyboardShortcut("o")
                    .disabled(model.startup == .loading || updates.busy || router.sheet != nil)
                Divider()
                Button("Start a Project Group…") { router.sheet = .newGroup }
                    .disabled(model.startup != .ready || updates.busy || router.sheet != nil)
            }
            CommandGroup(after: .help) {
                Button("Try the Example") { Task { await model.openExampleConversation() } }
                    .keyboardShortcut("e", modifiers: [.command, .shift])
                    .disabled(updates.busy)
            }
            CommandGroup(after: .toolbar) {
                Button("Check for New Messages") { Task { await model.syncAll(userInitiated: true) } }
                    .keyboardShortcut("r")
                    .disabled(model.startup != .ready || updates.busy)
            }
        }
        Window("Hilltop Updates", id: "updates") {
            UpdateView(updates: updates, tint: Theme.brand)
        }
        .windowResizability(.contentSize)
    }
}
