import Foundation

/// How far along a newer Hilltop is. It is found, downloaded and checked without anyone being asked.
public enum AppUpdate: Equatable, Sendable {
    /// A build from source, which has nothing to update from.
    case off
    case idle, checking, current, failed
    case downloading(String)
    /// Goes in when Hilltop next quits, or now with a restart.
    case ready(String)

    public var isReady: Bool { if case .ready = self { true } else { false } }
    var message: String {
        switch self {
        case .off: "This copy was built from source and doesn’t update itself."
        case .idle: "Hilltop keeps itself up to date."
        case .checking: "Checking for a new version…"
        case .current: "You have the newest Hilltop."
        case .failed: "Hilltop couldn’t get the update. It will try again by itself."
        case .downloading(let version): "Downloading Hilltop \(version)…"
        case .ready(let version): "Hilltop \(version) is ready. Restart to use it now, or it will be there the next time you open Hilltop."
        }
    }
}

/// Finds and installs updates. The app has one, tests and renders don't.
@MainActor public protocol Updating: AnyObject {
    func check()
    func restart()
}
