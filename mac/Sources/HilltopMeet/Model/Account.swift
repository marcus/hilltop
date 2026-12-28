import Foundation
import Security
#if os(iOS)
import UIKit
#elseif os(macOS)
import SystemConfiguration
#endif

// MARK: - Account & Device JSON Shapes

/// Public summary of this installation's account state, matching `hilltop account --json`.
public struct AccountView: Codable, Equatable, Sendable {
    public var signedIn: Bool
    public var accountId: String?
    public var username: String?
    public var homeServer: String?
    public var deviceId: String?
    public var deviceName: String?
    public var deviceKind: String?
    public var vaultVer: Int64?
    public var devicesRev: Int64?
    public var pendingRotations: Int?
    /// People who know the username can invite you with it.
    public var openToInvitations: Bool?
    /// This account is from before that, and you haven’t said yet.
    public var askInvitations: Bool?

    public init(
        signedIn: Bool,
        accountId: String? = nil,
        username: String? = nil,
        homeServer: String? = nil,
        deviceId: String? = nil,
        deviceName: String? = nil,
        deviceKind: String? = nil,
        vaultVer: Int64? = nil,
        devicesRev: Int64? = nil,
        pendingRotations: Int? = nil
    ) {
        self.signedIn = signedIn
        self.accountId = accountId
        self.username = username
        self.homeServer = homeServer
        self.deviceId = deviceId
        self.deviceName = deviceName
        self.deviceKind = deviceKind
        self.vaultVer = vaultVer
        self.devicesRev = devicesRev
        self.pendingRotations = pendingRotations
    }
}

public struct SignInResult: Codable, Equatable, Sendable {
    public var account: AccountView
    public var addedChats: Int
    public var claimedChats: Int
    public var mergedChats: Int

    public init(account: AccountView, addedChats: Int = 0, claimedChats: Int = 0, mergedChats: Int = 0) {
        self.account = account
        self.addedChats = addedChats
        self.claimedChats = claimedChats
        self.mergedChats = mergedChats
    }
}

public struct DeviceInfo: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String?
    public var kind: String?
    public var createdAt: Int64
    public var lastSeenAt: Int64
    public var current: Bool?

    public init(id: String, name: String? = nil, kind: String? = nil, createdAt: Int64 = 0, lastSeenAt: Int64 = 0, current: Bool? = nil) {
        self.id = id
        self.name = name
        self.kind = kind
        self.createdAt = createdAt
        self.lastSeenAt = lastSeenAt
        self.current = current
    }

    public var isCurrent: Bool { current == true }
    public var lastActiveDate: Date { Date(milliseconds: lastSeenAt) }

    public var displayName: String {
        if let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return name }
        return Self.kindLabel(kind)
    }

    public var symbolName: String {
        switch (kind ?? "").lowercased() {
        case "mac", "darwin", "macos": "laptopcomputer"
        case "iphone", "ios": "iphone"
        case "ipad": "ipad"
        case "linux", "windows": "desktopcomputer"
        default: "display"
        }
    }

    public static func kindLabel(_ kind: String?) -> String {
        switch (kind ?? "").lowercased() {
        case "mac", "darwin", "macos": "Mac"
        case "iphone", "ios": "iPhone"
        case "ipad": "iPad"
        case "linux": "Linux"
        case "windows": "Windows"
        default: "Device"
        }
    }

    public func lastActiveDescription(now: Date) -> String {
        if isCurrent { return "Active now" }
        guard lastSeenAt > 0 else { return "Recently active" }
        let seconds = now.timeIntervalSince(lastActiveDate)
        if seconds < 90 { return "Active just now" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return "Active \(formatter.localizedString(for: lastActiveDate, relativeTo: now))"
    }
}

public struct DevicesList: Codable, Equatable, Sendable {
    public var devices: [DeviceInfo]
    public var devicesRev: Int64

    public init(devices: [DeviceInfo], devicesRev: Int64 = 0) {
        self.devices = devices
        self.devicesRev = devicesRev
    }
}

public struct SignOutResult: Codable, Equatable, Sendable {
    public var signedOut: Bool
    public var remoteRevoked: Bool
    public var pendingRevocation: Bool?

    public init(signedOut: Bool, remoteRevoked: Bool, pendingRevocation: Bool? = nil) {
        self.signedOut = signedOut
        self.remoteRevoked = remoteRevoked
        self.pendingRevocation = pendingRevocation
    }
}

public struct RemoveDeviceResult: Codable, Equatable, Sendable {
    public var removed: String
    public var devicesRev: Int64
    public var passwordChanged: Bool?
    public var rotatedChats: Int
    public var pendingRotations: Int

    public init(removed: String, devicesRev: Int64 = 0, passwordChanged: Bool? = nil, rotatedChats: Int = 0, pendingRotations: Int = 0) {
        self.removed = removed
        self.devicesRev = devicesRev
        self.passwordChanged = passwordChanged
        self.rotatedChats = rotatedChats
        self.pendingRotations = pendingRotations
    }
}

public struct PairingSession: Codable, Equatable, Sendable {
    public var id: String
    public var url: String
    public var expiresAt: Int64

    public init(id: String, url: String, expiresAt: Int64) {
        self.id = id
        self.url = url
        self.expiresAt = expiresAt
    }

    public var expiryDate: Date { Date(milliseconds: expiresAt) }
    /// What the code holds. There is no web page behind a pairing link, so a camera has to go straight to the app.
    /// A local server has no https, which the short form stands for.
    public var code: String { url.hasPrefix("https://") ? "hilltop" + url.dropFirst("https".count) : "hilltop:" + url }
}

public struct PairingStatus: Codable, Equatable, Sendable {
    public var id: String
    public var state: String
    public var expiresAt: Int64
    public var deviceName: String?
    public var deviceKind: String?
    public var deviceId: String?

    public init(id: String, state: String, expiresAt: Int64 = 0, deviceName: String? = nil, deviceKind: String? = nil, deviceId: String? = nil) {
        self.id = id
        self.state = state
        self.expiresAt = expiresAt
        self.deviceName = deviceName
        self.deviceKind = deviceKind
        self.deviceId = deviceId
    }

    public var displayDeviceName: String {
        if let deviceName, !deviceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return deviceName }
        return DeviceInfo.kindLabel(deviceKind)
    }

    public var symbolName: String {
        DeviceInfo(id: "", kind: deviceKind).symbolName
    }
}

public struct ApprovePairingResult: Codable, Equatable, Sendable {
    public var deviceId: String
    public var devicesRev: Int64

    public init(deviceId: String, devicesRev: Int64 = 0) {
        self.deviceId = deviceId
        self.devicesRev = devicesRev
    }
}

public struct EmailStatus: Codable, Equatable, Sendable {
    public var email: String?
    public var enabled: Bool

    public init(email: String? = nil, enabled: Bool) {
        self.email = email
        self.enabled = enabled
    }
}

// MARK: - Device Identity

public enum LocalDevice {
    @MainActor public static func current() -> (name: String, kind: String) {
        #if os(macOS)
        let raw = (SCDynamicStoreCopyComputerName(nil, nil) as String?)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return (raw.isEmpty ? "Mac" : raw, "mac")
        #elseif os(iOS)
        let raw = UIDevice.current.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let kind = UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
        return (raw.isEmpty ? DeviceInfo.kindLabel(kind) : raw, kind)
        #else
        return ("Device", "unknown")
        #endif
    }
}

// MARK: - Password Generator

public enum PasswordGenerator {
    /// Easy-to-read alphanumeric alphabet (no 0/O or 1/l/I ambiguity).
    private static let alphabet = Array("abcdefghjkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789")

    /// Generates a strong, editable password using `SecRandomCopyBytes` without modulo bias.
    /// Default format produces 4 groups of 5 characters separated by hyphens (~114 bits of entropy).
    public static func generate(groups: Int = 4, groupLength: Int = 5) -> String {
        let count = alphabet.count
        let limit = 256 - (256 % count)
        var parts: [String] = []
        parts.reserveCapacity(groups)
        for _ in 0..<groups {
            var chars: [Character] = []
            chars.reserveCapacity(groupLength)
            var failures = 0
            while chars.count < groupLength {
                var byte: UInt8 = 0
                let status = SecRandomCopyBytes(kSecRandomDefault, 1, &byte)
                guard status == errSecSuccess else {
                    failures += 1
                    if failures >= 16 {
                        preconditionFailure("SecRandomCopyBytes failed repeatedly (OSStatus \(status))")
                    }
                    continue
                }
                failures = 0
                let value = Int(byte)
                guard value < limit else { continue }
                chars.append(alphabet[value % count])
            }
            parts.append(String(chars))
        }
        return parts.joined(separator: "-")
    }
}

// MARK: - Pairing Link Parsing

public enum PairingLink {
    /// Extracts a Hilltop pairing URL from a scanned QR code, pasted link, or `hilltop:` wrapper.
    public static func extract(from text: String) -> String? {
        // iOS writes the # as %23 when it opens an address inside the app's own scheme.
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "/pair%23", with: "/pair#")
        guard !trimmed.isEmpty else { return nil }
        let normalized: String
        if trimmed.lowercased().hasPrefix("hilltop:http://") || trimmed.lowercased().hasPrefix("hilltop:https://") {
            normalized = String(trimmed.dropFirst("hilltop:".count))
        } else if trimmed.lowercased().hasPrefix("hilltop://") {
            normalized = "https://" + String(trimmed.dropFirst("hilltop://".count))
        } else {
            normalized = trimmed
        }
        guard let found = normalized.range(of: ##"https?://[^\s<>"#?]*/pair#[A-Za-z0-9_-]+"##, options: .regularExpression) else {
            return nil
        }
        return String(normalized[found])
    }

    /// Every pairing secret is 32 random bytes encoded as base64url (43 characters).
    public static func isWhole(_ text: String) -> Bool {
        extract(from: text).flatMap(URL.init(string:))?.fragment.map { $0.count >= 43 } ?? false
    }
}
