import Foundation
import UserNotifications

public enum NotificationSound: String, Codable, CaseIterable, Sendable {
    case system, chirp, marimba, glass, pebble, bell, none

    var name: String { self == .system ? "System Default" : rawValue.capitalized }
    private var filename: String { "hilltop-\(rawValue).caf" }

    var sound: UNNotificationSound? {
        switch self {
        case .system: .default
        case .none: nil
        default: UNNotificationSound(named: UNNotificationSoundName(filename))
        }
    }

    var previewURL: URL? {
        guard self != .system && self != .none else { return nil }
        #if DEBUG && os(macOS)
        if Bundle.main.bundleURL.pathExtension != "app" {
            return URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Sounds").appendingPathComponent(filename)
        }
        #endif
        return Bundle.main.url(forResource: filename, withExtension: nil)
    }
}

extension NotificationSound {
    /// Read only the sound from Keepsake, without loading any drafts into the extension.
    static func saved(in file: URL) -> Self {
        struct Preference: Decodable { let notificationSound: NotificationSound }
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe),
              let keep = try? JSONDecoder().decode(Preference.self, from: data) else { return .system }
        return keep.notificationSound
    }
}
