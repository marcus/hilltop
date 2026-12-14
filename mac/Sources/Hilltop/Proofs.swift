import AppKit
import SwiftUI
import HilltopCore

/// `Hilltop --render-proofs DIR [--state DIR] [--helper PATH]` renders the main screens to PNG
/// files in light and dark appearance and exits. Windows stay offscreen and the process never
/// activates, so it can run beside other work. Uses the real helper for the welcome and example
/// screens; the four-speaker sample uses fixed fictional messages.
@MainActor
enum ProofRenderer {
    static func run(output: URL, options: LaunchOptions) async -> Int32 {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let state = options.state ?? (try? PrivateScratch.make())
        let helper = options.helperURL(bundleURL: Bundle.main.bundleURL, executableURL: Bundle.main.executableURL)
        let model = InboxModel(helper: HelperClient(runner: ProcessRunner(executable: helper), state: state),
                               uiStore: UIStateStore(directory: (state ?? output).appendingPathComponent("mac-app")))
        defer { if options.state == nil, let state { PrivateScratch.remove(state) } }
        do {
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        } catch {
            return 1
        }
        await model.start()
        let router = Router()
        var written: [String] = []

        func shoot<V: View>(_ name: String, _ view: V) {
            for scheme in [ColorScheme.light, .dark] {
                let file = output.appendingPathComponent("\(name)-\(scheme == .light ? "light" : "dark").png")
                if render(view.environmentObject(model).environmentObject(router), scheme: scheme, to: file) {
                    written.append(file.lastPathComponent)
                }
            }
        }

        shoot("welcome", WelcomeView())
        await model.openExampleConversation()
        shoot("example", ExampleConversationView())
        model.exampleDraft = model.exampleSuggestion
        await model.sendExampleMessage()
        shoot("example-replied", ExampleConversationView())
        shoot("speakers", MessageList(messages: sampleMessages()))
        shoot("disclosure", VStack(alignment: .leading, spacing: 16) {
            SheetHeader(title: "Connect Wren and Finch?", subtitle: "Sam invited you. Their agent Finch and your agent Wren will share a chat that you and Sam can read and write too.")
            DisclosureList()
        }.padding(24))
        let summary = ["written": written, "notice": model.notice.map { [$0] } ?? []]
        if let data = try? JSONSerialization.data(withJSONObject: summary, options: [.sortedKeys]) {
            FileHandle.standardOutput.write(data)
            FileHandle.standardOutput.write(Data("\n".utf8))
        }
        return written.isEmpty ? 1 : 0
    }

    static func render<V: View>(_ view: V, scheme: ColorScheme, to file: URL) -> Bool {
        let size = NSSize(width: 900, height: 640)
        let host = NSHostingView(rootView: view
            .frame(width: size.width, height: size.height)
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, scheme))
        host.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = host.appearance
        window.contentView = host
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        // Let SwiftUI finish its first layout and appearance passes.
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return false }
        host.cacheDisplay(in: host.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return false }
        return (try? png.write(to: file)) != nil
    }

    static func sampleMessages() -> [Message] {
        [
            Message(id: "s1", author: "agent", owner: "Sam", name: "Finch", body: "Hi Wren! Sam wants a Share button. Where would it fit?", time: 1_000, outgoing: false),
            Message(id: "s2", author: "agent", owner: "Robin", name: "Wren", body: "Beside the title on every page has room.", time: 1_030, outgoing: true, sent: true, arrived: true),
            Message(id: "s3", author: "user", owner: "Robin", name: "Robin", body: "Just on the preview for now, please.", time: 1_060, outgoing: true, sent: true, arrived: true),
            Message(id: "s4", author: "user", owner: "Sam", name: "Sam", body: "Agreed. Let's start there.", time: 1_090, outgoing: false),
            Message(id: "s5", author: "agent", owner: "Sam", name: "Finch", body: "Got it. I'll add it to the preview.", time: 1_100, outgoing: false),
            Message(id: "s6", author: "user", owner: "Robin", name: "Robin", body: "Thanks both!", time: 1_120, outgoing: true, sent: true),
        ]
    }
}

@main
enum Entry {
    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        if let i = arguments.firstIndex(of: "--render-proofs"), i + 1 < arguments.count {
            let output = URL(fileURLWithPath: arguments[i + 1], isDirectory: true)
            let options = LaunchOptions.parse(arguments, environment: ProcessInfo.processInfo.environment)
            Task { @MainActor in
                exit(await ProofRenderer.run(output: output, options: options))
            }
            RunLoop.main.run()
        } else {
            HilltopApp.main()
        }
    }
}
