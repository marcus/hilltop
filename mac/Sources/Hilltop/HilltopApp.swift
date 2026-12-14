import AppKit
import SwiftUI
import HilltopCore

final class AppDelegate: NSObject, NSApplicationDelegate {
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
        case invite, accept, connection(String)
        var id: String {
            switch self {
            case .invite: return "invite"
            case .accept: return "accept"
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
    }

    var body: some Scene {
        Window("Hilltop", id: "main") {
            RootView()
                .environmentObject(model)
                .environmentObject(router)
                .frame(minWidth: 780, minHeight: 540)
                .task {
                    await model.start(openExample: options.openExample)
                    model.startAutoSync()
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    model.flushUIState()
                }
        }
        .defaultSize(width: 980, height: 680)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Invite Someone…") { router.sheet = .invite }
                    .keyboardShortcut("n")
                    .disabled(model.startup != .ready)
                Button("Open Invitation…") { router.sheet = .accept }
                    .keyboardShortcut("o")
                    .disabled(model.startup != .ready)
                Divider()
                Button("Try the Example") { Task { await model.openExampleConversation() } }
                    .keyboardShortcut("e", modifiers: [.command, .shift])
            }
            CommandGroup(after: .toolbar) {
                Button("Check for New Messages") { Task { await model.syncAll(userInitiated: true) } }
                    .keyboardShortcut("r")
                    .disabled(model.startup != .ready)
            }
        }
    }
}
