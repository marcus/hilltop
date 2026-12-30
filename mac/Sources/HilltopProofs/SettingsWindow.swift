import AppKit
@testable import HilltopMeet
import SwiftUI

/// `HilltopProofs DIR --settings` takes pictures of the real Settings window over made-up chats. Offscreen pictures leave out the
/// toolbar, the glass and the way the window moves. It opens behind everything and never takes the keyboard.
/// Add `large` for large text, `bigger` for Make Text Bigger twice or `still` for Reduce Motion. Without DIR the window stays open to try.
struct SettingsProof: App {
    @NSApplicationDelegateAdaptor(Opener.self) private var opener
    static let words = Array(CommandLine.arguments.dropFirst())
    static let source = Sample.source()
    static let store = ChatStore(source: source)

    var body: some Scene {
        Settings {
            SettingsView(store: Self.store, version: "0.9.0")
                .environment(\.dynamicTypeSize, Self.words.contains("large") ? .accessibility3 : .large)
                .environment(\._accessibilityReduceMotion, Self.words.contains("still"))
                .environment(\.controlActiveState, .key)
        }
    }

    @MainActor final class Opener: NSObject, NSApplicationDelegate {
        private var store: ChatStore { SettingsProof.store }
        private var window: NSWindow? { NSApp.windows.first(where: \.isVisible) }

        func applicationDidFinishLaunching(_ notification: Notification) {
            Task {
                do { try await open() } catch { print(error); exit(1) }
            }
        }

        private func open() async throws {
            NSApp.applicationIconImage = NSImage(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../packaging/macos/Hilltop.png"))
            store.now = { Sample.now }
            store.permission = .on; store.update = .current
            await store.load()
            if SettingsProof.words.contains("bigger") { store.keep.textStep = 2 }
            // SwiftUI opens Settings from its own menu item, and has no other way in without a window.
            guard let menu = NSApp.mainMenu?.items.first?.submenu, let item = menu.items.firstIndex(where: { $0.keyEquivalent == "," }) else { print("no Settings in the menu"); exit(1) }
            menu.performActionForItem(at: item)
            window?.orderBack(nil)
            guard let folder = SettingsProof.words.first(where: { !$0.hasPrefix("--") && !["large", "bigger", "still"].contains($0) }) else { return await signIn() }
            try await pictures(to: URL(fileURLWithPath: folder))
            exit(0)
        }

        private func signIn() async {
            await SettingsProof.source.configureAccount(username: "sam", email: "sam@example.org", emailEnabled: true); await SettingsProof.source.setInvitations(open: true)
            await store.refreshAccount()
        }

        private func pictures(to folder: URL) async throws {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            func both(_ name: String) async throws {
                for look in ["light", "dark"] {
                    NSApp.appearance = NSAppearance(named: look == "dark" ? .darkAqua : .aqua)
                    // Wait until two in a row are the same, so nothing is caught fading. A spinner never is.
                    let file = folder.appendingPathComponent("settings-\(name)-\(look).png")
                    var before: Data?
                    for _ in 0..<12 {
                        try await Task.sleep(for: .milliseconds(150))
                        try take(file)
                        let now = try Data(contentsOf: file)
                        if now == before { break }
                        before = now
                    }
                }
            }
            try await Task.sleep(for: .milliseconds(300))
            try await both("general")
            store.shareMenu = false; try await both("general-share-off"); store.shareMenu = true
            store.draftMyName("Sam @ Tiny Kart"); await store.useMyName()
            try await both("name-refused")
            store.draftMyName("Maximiliana Alexandrina Montgomery-Rodriguez of Tiny Kart Cup"); await store.useMyName()
            try await both("name-long")
            store.draftMyName("Sam"); await store.useMyName()

            store.settingsTab = .notifications
            try await both("notifications")
            store.keep.notificationSound = .none; try await both("notifications-no-sound"); store.keep.notificationSound = .system
            store.permission = .off; try await both("notifications-off")
            store.permission = .unasked; try await both("notifications-unasked")

            store.settingsTab = .updates
            try await both("updates")
            store.update = .checking; try await both("updates-checking")
            store.update = .ready("0.9.1"); try await both("updates-ready")
            store.update = .misplaced; try await both("updates-misplaced")

            store.settingsTab = .devices
            try await both("devices-out")
            await signIn()
            try await both("devices")
            try await moving(to: folder)
            for i in 1...9 {
                let name = i == 1 ? "The very old laptop that lives on the workbench beside the 3D printer" : "Workbench \(i)"
                await SettingsProof.source.simulateDeviceJoined(DeviceInfo(id: "dev-\(i)", name: name, kind: i.isMultiple(of: 2) ? "ipad" : "mac"))
            }
            await store.refreshDevices()
            store.settingsTab = .devices
            try await both("devices-many")
        }

        /// From one tab to the next: the heights the window passed through, then pictures from the middle.
        private func moving(to folder: URL) async throws {
            for (from, to) in [(ChatStore.SettingsTab.general, ChatStore.SettingsTab.devices), (.devices, .notifications)] {
                for photographed in [false, true] {
                    store.settingsTab = from
                    try await Task.sleep(for: .milliseconds(450))
                    let start = Date()
                    store.settingsTab = to
                    var heights: [String] = [], last = 0, taken = 0
                    while Date().timeIntervalSince(start) < 0.45 {
                        let ms = Int(Date().timeIntervalSince(start) * 1000), height = Int(window?.frame.height ?? 0)
                        if height != last { heights.append("\(height) at \(ms) ms"); last = height }
                        if photographed, let next = [40, 90, 150].dropFirst(taken).first, ms > next {
                            taken += 1
                            try take(folder.appendingPathComponent("settings-to-\(to)-\(taken).png"))
                        }
                        try await Task.sleep(for: .milliseconds(4))
                    }
                    if !photographed { print("\(from) to \(to):", heights.joined(separator: ", ")) }
                }
            }
        }

        /// An app may photograph its own windows without asking. New SDKs hide this function, and its replacement needs permission.
        private func take(_ file: URL) throws {
            typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
            let thisWindow: UInt32 = 1 << 3, withoutShadow: UInt32 = 1 << 0, sharp: UInt32 = 1 << 3
            guard let window, let found = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"),
                  let image = unsafeBitCast(found, to: Capture.self)(.null, thisWindow, UInt32(window.windowNumber), withoutShadow | sharp)?.takeRetainedValue()
            else { print("no picture of", file.lastPathComponent); return }
            try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: file)
        }
    }
}
