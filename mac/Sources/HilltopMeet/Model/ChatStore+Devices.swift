import Foundation

public enum ArrivalMode: Equatable, Sendable {
    case menu
    case scanQR
    case signIn
    case forgotPassword
}

public enum CreateAccountOutcome: Equatable, Sendable {
    case done
    case verifyEmail(String)
    case emailUnavailable(String)
    case failed(String)
}

extension ChatStore {
    /// Explicit label telling someone signing in on a device that already has chats what will happen.
    public static func signInTitle(forChatCount count: Int) -> String {
        switch count {
        case ...0: "Sign In"
        case 1: "Sign In and Add 1 Chat"
        default: "Sign In and Add \(count) Chats"
        }
    }

    public var signInButtonTitle: String {
        Self.signInTitle(forChatCount: chats.count)
    }

    public var isSignedIn: Bool { account.signedIn }

    public func dismissDeviceNotice() { deviceNotice = nil }
    public func dismissRemovalNotice() { removalNotice = nil }

    // MARK: Refreshing account state

    public func refreshAccount() async {
        guard let fresh = try? await source.account() else { return }
        account = fresh
        if fresh.signedIn {
            await refreshDevices()
            await refreshEmailStatus()
        } else {
            devicesList = []
            emailStatus = nil
        }
    }

    public func refreshDevices() async {
        guard account.signedIn else { devicesList = []; return }
        do {
            let list = try await source.devices()
            devicesList = sortedDevices(list.devices)
        } catch {
            if ChatProblem.of(error).code == "device_removed" {
                clearLocalAccountState(notice: "This device was removed from your account, and its chats were cleared.")
            }
        }
    }

    func handleDevicesChanged() async {
        let previousIDs = Set(devicesList.map(\.id))
        guard account.signedIn else { return }
        do {
            let list = try await source.devices()
            let sorted = sortedDevices(list.devices)
            if !previousIDs.isEmpty, let added = sorted.first(where: { !previousIDs.contains($0.id) && !$0.isCurrent }) {
                deviceNotice = "New device added: \(added.displayName)."
            }
            devicesList = sorted
        } catch {
            if ChatProblem.of(error).code == "device_removed" {
                clearLocalAccountState(notice: "This device was removed from your account, and its chats were cleared.")
            }
        }
    }

    private func sortedDevices(_ devices: [DeviceInfo]) -> [DeviceInfo] {
        devices.sorted { a, b in
            if a.isCurrent != b.isCurrent { return a.isCurrent }
            if a.lastSeenAt != b.lastSeenAt { return a.lastSeenAt > b.lastSeenAt }
            return a.id < b.id
        }
    }

    public func refreshEmailStatus() async {
        guard account.signedIn else { emailStatus = nil; return }
        if let status = try? await source.emailStatus() {
            emailStatus = status
        }
    }

    // MARK: Creating an account, signing in, signing out

    public func createAccount(username: String, password: String, server: String = "", email: String = "") async -> CreateAccountOutcome {
        let trimmedUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedServer = server.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedUser.isEmpty else {
            let msg = "Choose a username."
            accountProblem = msg
            return .failed(msg)
        }
        guard !password.isEmpty else {
            let msg = "Choose a password."
            accountProblem = msg
            return .failed(msg)
        }
        accountBusy = true
        accountProblem = nil
        defer { accountBusy = false }
        let dev = LocalDevice.current()
        do {
            let created = try await source.createAccount(
                username: trimmedUser,
                password: password,
                server: trimmedServer.isEmpty ? profile.server : trimmedServer,
                deviceName: dev.name,
                deviceKind: dev.kind
            )
            account = created
            removalNotice = nil
            await refreshDevices()
            await refreshEmailStatus()
            if !trimmedEmail.isEmpty {
                do {
                    try await source.addEmail(trimmedEmail)
                    return .verifyEmail(trimmedEmail.lowercased())
                } catch {
                    let problem = ChatProblem.of(error)
                    if problem.code == "email_unavailable" {
                        return .emailUnavailable("Your account is ready, though this server doesn’t have email recovery turned on.")
                    }
                    accountProblem = problem.message
                    return .failed(problem.message)
                }
            }
            return .done
        } catch {
            let msg = ChatProblem.of(error).message
            accountProblem = msg
            return .failed(msg)
        }
    }

    public func signIn(username: String, password: String, server: String = "") async -> Bool {
        let trimmedUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedServer = server.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedUser.isEmpty, !password.isEmpty else {
            accountProblem = "Enter your username and password."
            return false
        }
        accountBusy = true
        accountProblem = nil
        defer { accountBusy = false }
        let dev = LocalDevice.current()
        do {
            let res = try await source.signIn(
                username: trimmedUser,
                password: password,
                server: trimmedServer.isEmpty ? profile.server : trimmedServer,
                deviceName: dev.name,
                deviceKind: dev.kind
            )
            account = res.account
            arrivalMode = nil
            removalNotice = nil
            await load()
            await refreshDevices()
            await refreshEmailStatus()
            return true
        } catch {
            accountProblem = ChatProblem.of(error).message
            return false
        }
    }

    public func signOut() async -> SignOutResult? {
        accountBusy = true
        accountProblem = nil
        defer { accountBusy = false }
        do {
            let res = try await source.signOut()
            clearLocalAccountState(notice: nil)
            return res
        } catch {
            accountProblem = ChatProblem.of(error).message
            return nil
        }
    }

    // MARK: Devices & Password

    public func removeDevice(id: String, password: String, newPassword: String? = nil) async -> Bool {
        guard !password.isEmpty else {
            accountProblem = "Enter your password."
            return false
        }
        accountBusy = true
        accountProblem = nil
        defer { accountBusy = false }
        do {
            let res = try await source.removeDevice(id: id, password: password, newPassword: newPassword)
            devicesList.removeAll { $0.id == id }
            account.devicesRev = res.devicesRev
            account.pendingRotations = res.pendingRotations
            await refreshDevices()
            return true
        } catch {
            accountProblem = ChatProblem.of(error).message
            return false
        }
    }

    public func changePassword(current: String, new: String) async -> Bool {
        guard !current.isEmpty, !new.isEmpty else {
            accountProblem = "Enter your current password and a new password."
            return false
        }
        accountBusy = true
        accountProblem = nil
        defer { accountBusy = false }
        do {
            try await source.changePassword(current: current, new: new)
            return true
        } catch {
            accountProblem = ChatProblem.of(error).message
            return false
        }
    }

    // MARK: QR Pairing

    public func startPairing() async -> PairingSession? {
        accountBusy = true
        accountProblem = nil
        defer { accountBusy = false }
        do {
            let session = try await source.startPairing()
            activePairing = session
            pairingStatus = PairingStatus(id: session.id, state: "waiting", expiresAt: session.expiresAt)
            return session
        } catch {
            accountProblem = ChatProblem.of(error).message
            return nil
        }
    }

    public func pollPairingStatus(id: String) async {
        guard activePairing?.id == id else { return }
        do {
            let status = try await source.pairingStatus(id: id)
            guard activePairing?.id == id else { return }
            pairingStatus = status
        } catch {
            let problem = ChatProblem.of(error)
            if problem.code == "pairing_expired" || problem.code == "not_found" {
                accountProblem = problem.message
            }
        }
    }

    public func approvePairing(id: String) async -> Bool {
        accountBusy = true
        accountProblem = nil
        defer { accountBusy = false }
        do {
            let label = pairingStatus?.id == id ? pairingStatus?.deviceName : nil
            _ = try await source.approvePairing(id: id, deviceName: label)
            if pairingStatus?.id == id { pairingStatus?.state = "approved" }
            await refreshDevices()
            return true
        } catch {
            accountProblem = ChatProblem.of(error).message
            return false
        }
    }

    public func cancelPairing() {
        activePairing = nil
        pairingStatus = nil
    }

    public func joinWithPairing(url raw: String, timeoutSeconds: Int = 120) async -> Bool {
        guard let extracted = PairingLink.extract(from: raw) else {
            accountProblem = "That isn’t a Hilltop pairing code. Scan the QR code or paste the whole link."
            return false
        }
        accountBusy = true
        accountProblem = nil
        defer { accountBusy = false }
        let dev = LocalDevice.current()
        do {
            let res = try await source.joinPairing(url: extracted, deviceName: dev.name, deviceKind: dev.kind, timeoutSeconds: timeoutSeconds)
            account = res.account
            arrivalMode = nil
            removalNotice = nil
            await load()
            await refreshDevices()
            await refreshEmailStatus()
            return true
        } catch {
            accountProblem = ChatProblem.of(error).message
            return false
        }
    }

    // MARK: Recovery email & Password reset

    public func startAddEmail(_ email: String) async -> Bool {
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            accountProblem = "Enter an email address."
            return false
        }
        accountBusy = true
        accountProblem = nil
        defer { accountBusy = false }
        do {
            try await source.addEmail(trimmed)
            return true
        } catch {
            accountProblem = ChatProblem.of(error).message
            return false
        }
    }

    public func confirmEmail(_ email: String, code: String) async -> Bool {
        let trimmedCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedCode.count == 6 else {
            accountProblem = "Enter the 6-digit code from your email."
            return false
        }
        accountBusy = true
        accountProblem = nil
        defer { accountBusy = false }
        do {
            let status = try await source.confirmEmail(email.trimmingCharacters(in: .whitespacesAndNewlines), code: trimmedCode)
            emailStatus = status
            return true
        } catch {
            accountProblem = ChatProblem.of(error).message
            return false
        }
    }

    public func removeEmail() async -> Bool {
        accountBusy = true
        accountProblem = nil
        defer { accountBusy = false }
        do {
            try await source.removeEmail()
            emailStatus = EmailStatus(email: nil, enabled: emailStatus?.enabled ?? true)
            return true
        } catch {
            accountProblem = ChatProblem.of(error).message
            return false
        }
    }

    public func startPasswordReset(identifier: String, server: String = "") async -> Bool {
        let trimmed = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            accountProblem = "Enter your username or email address."
            return false
        }
        accountBusy = true
        accountProblem = nil
        defer { accountBusy = false }
        do {
            try await source.startPasswordReset(identifier: trimmed, server: server.trimmingCharacters(in: .whitespacesAndNewlines))
            return true
        } catch {
            accountProblem = ChatProblem.of(error).message
            return false
        }
    }

    public func finishPasswordReset(identifier: String, code: String, newPassword: String, server: String = "") async -> Bool {
        let trimmedID = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty, trimmedCode.count == 6, !newPassword.isEmpty else {
            accountProblem = "Enter the 6-digit code and choose a new password."
            return false
        }
        accountBusy = true
        accountProblem = nil
        defer { accountBusy = false }
        let dev = LocalDevice.current()
        do {
            let res = try await source.finishPasswordReset(
                identifier: trimmedID,
                code: trimmedCode,
                newPassword: newPassword,
                server: server.trimmingCharacters(in: .whitespacesAndNewlines),
                deviceName: dev.name,
                deviceKind: dev.kind
            )
            account = res.account
            arrivalMode = nil
            removalNotice = nil
            await load()
            await refreshDevices()
            await refreshEmailStatus()
            return true
        } catch {
            accountProblem = ChatProblem.of(error).message
            return false
        }
    }
}
