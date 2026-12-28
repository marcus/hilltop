import Foundation

public enum ArrivalMode: Equatable, Sendable {
    case menu
    case scanQR
    case signIn
    case forgotPassword
}

public enum CreateAccountOutcome: Equatable, Sendable {
    case done
    case usernameTaken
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

    // MARK: Where your chats are, in words that are true

    private static var here: String { DeviceInfo.kindLabel(LocalDevice.current().kind) }

    /// Without an account.
    public var devicesIntroduction: String {
        if chats.isEmpty { return "Use Hilltop on your Mac and iPhone with the same chats." }
        // A chat opened elsewhere with a link of its own is there too.
        let only = chats.contains { $0.onOtherDevice == true } ? "Your chats are kept on this \(Self.here)." : "Your chats are only on this \(Self.here)."
        return only + " Add a device to have them there too."
    }

    /// The list can be out of date while this device is offline, so it isn’t called the only one then.
    public var signOutExplanation: String {
        guard devicesLoaded, !isOffline else { return "Your chats are removed from this \(Self.here). You’ll need your password or another device to get them back." }
        return devicesList.contains { !$0.isCurrent }
            ? "Your chats stay on your other devices and are removed from this \(Self.here)."
            : "This is your only device. You’ll need your password to get these chats back."
    }

    /// What a username and password are for, where someone chooses them.
    public var whyAnAccount: String { "Choose a username and password. You only do this once, and they bring your chats back if you lose this \(Self.here)." }

    /// Under the code. An iPhone’s own camera opens Hilltop with it, whatever is open there.
    public var howToAddDevice: String {
        "With Hilltop on your iPhone or iPad, point its camera at this code.\nOn a Mac, choose I Already Use Hilltop, or sign in as @\(account.username ?? "") in Settings\u{A0}→ Devices."
    }

    /// On the device that has no code to show.
    public static let whereTheCodeIs = "The code is on your other device, in Settings\u{A0}→ Devices\u{A0}→ Add\u{A0}a\u{A0}Device."

    public static let stillSignedIn = "Still signed in on another device? Choose Settings\u{A0}→ Devices\u{A0}→ Add\u{A0}a\u{A0}Device there."

    /// From an invitation this person has already used somewhere else.
    public func alreadyUse() {
        joining = nil
        starting = false
        accountProblem = nil
        if isNew { arrivalMode = .menu } else { pendingPairingSheet = true }
    }

    public func dismissDeviceNotice() { deviceNotice = nil }
    public func dismissRemovalNotice() { removalNotice = nil }

    // MARK: Refreshing account state

    public func refreshAccount() async {
        guard let fresh = try? await source.account() else { return }
        account = fresh
        if fresh.signedIn {
            await refreshInvitations()
            await refreshDevices()
            await refreshEmailStatus()
        } else {
            devicesList = []
            devicesLoaded = false
            emailStatus = nil
        }
    }

    /// Until the list arrives, the device in front of you is one you know about.
    var knownDevices: [DeviceInfo] {
        guard devicesList.isEmpty else { return devicesList }
        let here = LocalDevice.current()
        return [DeviceInfo(id: account.deviceId ?? "", name: account.deviceName ?? here.name, kind: account.deviceKind ?? here.kind, current: true)]
    }
    var recoveryAddress: String? { emailStatus?.email.flatMap { $0.isEmpty ? nil : $0 } }

    public func refreshDevices() async {
        guard account.signedIn else {
            devicesList = []
            devicesLoaded = false
            return
        }
        do {
            let list = try await source.devices()
            // You may have left the account while it was on its way.
            guard account.signedIn else { return }
            devicesList = sortedDevices(list.devices)
            devicesLoaded = true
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
            devicesLoaded = true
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
        if let status = try? await source.emailStatus(), account.signedIn {
            emailStatus = status
        }
    }

    // MARK: Creating an account, signing in, signing out

    public func createAccount(username: String, password: String, server: String = "") async -> CreateAccountOutcome {
        guard !accountBusy else { return .failed(accountProblem ?? "Please wait for the current step to finish.") }
        let trimmedUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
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
            if savesPasswordsToKeychain {
                PasswordVault.save(username: created.username ?? trimmedUser, password: password, server: created.homeServer ?? (trimmedServer.isEmpty ? profile.server : trimmedServer))
            }
            await refreshDevices()
            await refreshEmailStatus()
            return .done
        } catch {
            let problem = ChatProblem.of(error)
            accountProblem = problem.message
            return problem.code == "username_taken" ? .usernameTaken : .failed(problem.message)
        }
    }

    public func signIn(username: String, password: String, server: String = "") async -> Bool {
        guard !accountBusy else { return false }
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
            pendingPairingSheet = false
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
        guard !accountBusy else { return nil }
        accountBusy = true
        accountProblem = nil
        defer { accountBusy = false }
        do {
            leftAccount = true
            let res = try await source.signOut()
            clearLocalAccountState(notice: nil)
            return res
        } catch {
            leftAccount = false
            if error is CancellationError || Task.isCancelled { return nil }
            accountProblem = ChatProblem.of(error).message
            return nil
        }
    }

    // MARK: Devices & Password

    public func removeDevice(id: String, password: String, newPassword: String? = nil) async -> Bool {
        guard !accountBusy else { return false }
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
        guard !accountBusy else { return false }
        guard !current.isEmpty, !new.isEmpty else {
            accountProblem = "Enter your current password and a new password."
            return false
        }
        accountBusy = true
        accountProblem = nil
        defer { accountBusy = false }
        do {
            try await source.changePassword(current: current, new: new)
            if savesPasswordsToKeychain {
                PasswordVault.save(username: account.username ?? "", password: new, server: account.homeServer ?? profile.server)
            }
            return true
        } catch {
            accountProblem = ChatProblem.of(error).message
            return false
        }
    }

    public func deleteAccount(password: String) async -> Bool {
        guard !accountBusy else { return false }
        guard !password.isEmpty else {
            accountProblem = "Enter your password."
            return false
        }
        accountBusy = true
        accountProblem = nil
        defer { accountBusy = false }
        do {
            leftAccount = true
            try await source.deleteAccount(password: password)
            clearLocalAccountState(notice: nil)
            return true
        } catch {
            leftAccount = false
            if error is CancellationError || Task.isCancelled { return false }
            accountProblem = ChatProblem.of(error).message
            return false
        }
    }

    // MARK: QR Pairing

    public func startPairing() async -> PairingSession? {
        guard !accountBusy else { return nil }
        accountBusy = true
        accountProblem = nil
        defer { accountBusy = false }
        do {
            let session = try await source.startPairing()
            activePairing = session
            pairingStatus = PairingStatus(id: session.id, state: "waiting", expiresAt: session.expiresAt)
            return session
        } catch {
            if error is CancellationError || Task.isCancelled { return nil }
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
            guard activePairing?.id == id else { return }
            let problem = ChatProblem.of(error)
            if problem.code == "device_removed" {
                clearLocalAccountState(notice: "This device was removed from your account, and its chats were cleared.")
            } else if problem.code == "pairing_expired" || problem.code == "not_found" {
                // A code lasts two minutes, and getting Hilltop on the other device can take longer. Show a new one in its place.
                guard !accountBusy, await startPairing() == nil else { return }
                activePairing = nil
                pairingStatus = nil
            }
        }
    }

    public func approvePairing(id: String) async -> Bool {
        guard !accountBusy else { return false }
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

    public func cancelPairingJoin() {
        let hadJoin = pairingJoinTask != nil || pairingJoinInFlight
        pairingJoinGeneration += 1
        pairingJoinTask?.cancel()
        pairingJoinTask = nil
        if hadJoin {
            pairingJoinInFlight = false
            accountBusy = false
        }
    }

    public func openPairingLink(_ raw: String) async {
        guard let extracted = PairingLink.extract(from: raw) else { return }
        if phase == .loading {
            pendingPairingLink = extracted
            return
        }
        if isSignedIn {
            let msg = "This device is already signed in."
            accountProblem = msg
            problem = msg
            return
        }
        joining = nil
        starting = false
        accountProblem = nil
        if isNew {
            arrivalMode = .scanQR
        } else {
            pendingPairingSheet = true
        }
        _ = await joinWithPairing(url: extracted)
    }

    public func joinWithPairing(url raw: String, timeoutSeconds: Int = 120) async -> Bool {
        guard !accountBusy, !pairingJoinInFlight else { return false }
        guard let extracted = PairingLink.extract(from: raw) else {
            accountProblem = "That isn’t a Hilltop pairing code. Scan the QR code or paste the whole link."
            return false
        }
        pairingJoinGeneration += 1
        let generation = pairingJoinGeneration
        accountBusy = true
        pairingJoinInFlight = true
        accountProblem = nil
        let dev = LocalDevice.current()
        let task = Task<Bool, Never> { @MainActor [weak self, source] in
            guard let self else { return false }
            do {
                let res = try await source.joinPairing(url: extracted, deviceName: dev.name, deviceKind: dev.kind, timeoutSeconds: timeoutSeconds)
                guard !Task.isCancelled, self.pairingJoinGeneration == generation else { return false }
                self.account = res.account
                self.arrivalMode = nil
                self.pendingPairingSheet = false
                self.removalNotice = nil
                self.pairingJoinTask = nil
                self.pairingJoinInFlight = false
                self.accountBusy = false
                await self.load()
                guard !Task.isCancelled, self.pairingJoinGeneration == generation else { return false }
                return true
            } catch is CancellationError {
                if self.pairingJoinGeneration == generation {
                    self.pairingJoinTask = nil
                    self.pairingJoinInFlight = false
                    self.accountBusy = false
                }
                return false
            } catch {
                guard self.pairingJoinGeneration == generation else { return false }
                self.pairingJoinTask = nil
                self.pairingJoinInFlight = false
                self.accountBusy = false
                if !Task.isCancelled {
                    self.accountProblem = ChatProblem.of(error).message
                }
                return false
            }
        }
        pairingJoinTask = task
        return await task.value
    }

    // MARK: Recovery email & Password reset

    public func startAddEmail(_ email: String) async -> Bool {
        guard !accountBusy else { return false }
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
        guard !accountBusy else { return false }
        let trimmedCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedCode.count == 6 else {
            accountProblem = "Enter the 6\u{2011}digit code from your email."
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
        guard !accountBusy else { return false }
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
        guard !accountBusy else { return false }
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
        guard !accountBusy else { return false }
        let trimmedID = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty, trimmedCode.count == 6, !newPassword.isEmpty else {
            accountProblem = "Enter the 6\u{2011}digit code and choose a new password."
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
            pendingPairingSheet = false
            removalNotice = nil
            if savesPasswordsToKeychain {
                PasswordVault.save(username: res.account.username ?? trimmedID, password: newPassword, server: res.account.homeServer ?? (server.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? profile.server : server))
            }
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
