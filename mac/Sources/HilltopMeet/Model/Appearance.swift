import Foundation

/// Light, dark, or whichever the system is using.
public enum Appearance: String, Codable, CaseIterable, Sendable {
    case auto, light, dark

    var name: String {
        switch self {
        case .auto: "Auto"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
}
