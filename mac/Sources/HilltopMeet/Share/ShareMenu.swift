#if os(macOS)
import AppKit

/// Whether Hilltop is in the Mac's Share menu. macOS leaves an app out until you turn it on in System Settings, and no app can do that for you.
@MainActor enum ShareMenu {
    /// Nil when this copy has no share extension, as in a build from source.
    static var isOn: Bool? {
        let bundle = Bundle.main.builtInPlugInsURL.flatMap { Bundle(url: $0.appendingPathComponent("HilltopShare.appex")) }
        return bundle?.bundleIdentifier.map { NSSharingService(named: .init($0)) != nil }
    }
    static func openSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.ExtensionsPreferences?extensionPointIdentifier=com.apple.share-services")!)
    }
}
#endif
