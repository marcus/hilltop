import Foundation
#if os(iOS)
import AuthenticationServices
import Security
import UIKit
#elseif os(macOS)
import Security
#endif

/// Saves Hilltop account credentials to Apple Passwords / Keychain for the hosted server.
/// Custom servers and local loopback servers are skipped silently so nothing unexpected is saved.
public enum PasswordVault {
    public static let hostedHost = "hilltop.opentangle.com"

    public static func allowedHost(for server: String) -> String? {
        guard let host = URL(string: server.trimmingCharacters(in: .whitespacesAndNewlines))?.host?.lowercased(),
              host == hostedHost else { return nil }
        return host
    }

    public static func save(username: String, password: String, server: String) {
        let trimmedUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedUser.isEmpty, !password.isEmpty,
              let host = allowedHost(for: server) else { return }
        #if os(iOS)
        if #available(iOS 26.2, *) {
            Task { @MainActor in
                let window = UIApplication.shared.connectedScenes
                    .compactMap { $0 as? UIWindowScene }
                    .first { $0.activationState == .foregroundActive }?
                    .windows.first(where: \.isKeyWindow)
                if let window {
                    do {
                        let scope = ASAutoFillURLScope(host: host)
                        let credential = ASPasswordCredential(user: trimmedUser, password: password)
                        try await ASCredentialDataManager().save(password: credential, for: scope, title: "Hilltop", anchor: window)
                        return
                    } catch {
                        // Ignore cancellation or unsupported environments silently.
                        return
                    }
                }
                saveSharedCredential(host: host, username: trimmedUser, password: password)
            }
        } else {
            saveSharedCredential(host: host, username: trimmedUser, password: password)
        }
        #elseif os(macOS)
        saveSharedCredential(host: host, username: trimmedUser, password: password)
        #endif
    }

    private nonisolated static func saveSharedCredential(host: String, username: String, password: String) {
        #if os(macOS) || os(iOS)
        SecAddSharedWebCredential(host as CFString, username as CFString, password as CFString) { _ in }
        #endif
    }
}
