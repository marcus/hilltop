import SwiftUI
import UIKit

// MARK: - Settings → Devices Section

struct PhoneDevicesSection: View {
    @Environment(\.theme) private var theme
    @Bindable var store: ChatStore

    enum SheetKind: Identifiable, Equatable {
        case createAccount
        case signIn
        case addDevice
        case removeDevice(DeviceInfo)
        case changePassword
        case email
        case deleteAccount

        var id: String {
            switch self {
            case .createAccount: "createAccount"
            case .signIn: "signIn"
            case .addDevice: "addDevice"
            case .removeDevice(let d): "remove-\(d.id)"
            case .changePassword: "changePassword"
            case .email: "email"
            case .deleteAccount: "deleteAccount"
            }
        }
    }

    @Binding var sheet: SheetKind?
    @Binding var confirmingSignOut: Bool

    var body: some View {
        Section("Devices") {
            if store.isSignedIn {
                signedInRows
            } else {
                signedOutRows
            }
        }
        .task(id: store.account.signedIn) {
            if store.account.signedIn {
                await store.refreshDevices()
                await store.refreshEmailStatus()
            }
        }
    }

    @ViewBuilder private var signedOutRows: some View {
        Text("Use Hilltop on your Mac and iPhone with the same chats.")
            .font(.secondaryText)
            .foregroundStyle(Color(theme.secondary))
        Button("Create Account") { store.accountProblem = nil; sheet = .createAccount }
            .foregroundStyle(Color(theme.accent))
            .frame(minHeight: 44)
        Button("Sign In") { store.accountProblem = nil; sheet = .signIn }
            .foregroundStyle(Color(theme.ink))
            .frame(minHeight: 44)
    }

    @ViewBuilder private var signedInRows: some View {
        LabeledContent {
            if store.devicesLoaded {
                Text(store.devicesList.count == 1 ? "1 device" : "\(store.devicesList.count) devices")
                    .font(.secondaryText)
                    .foregroundStyle(Color(theme.secondary))
            } else if store.isOffline {
                Text("Offline")
                    .font(.secondaryText)
                    .foregroundStyle(Color(theme.secondary))
            }
        } label: {
            Text("@\(store.account.username ?? "")")
                .font(.button)
                .foregroundStyle(Color(theme.ink))
        }

        if let notice = store.deviceNotice {
            HStack(spacing: 8) {
                Text(notice)
                    .font(.secondaryText)
                    .foregroundStyle(Color(theme.accent))
                Spacer(minLength: 0)
                Button {
                    store.dismissDeviceNotice()
                } label: {
                    Image(systemName: "xmark")
                        .font(.smallSymbol.weight(.semibold))
                        .foregroundStyle(Color(theme.secondary))
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Dismiss notice")
            }
        }

        if let problem = store.accountProblem, sheet == nil {
            Text(problem)
                .font(.secondaryText)
                .foregroundStyle(Color(theme.alert))
        }

        Button("Add a Device", systemImage: "qrcode") {
            store.accountProblem = nil
            sheet = .addDevice
        }
        .foregroundStyle(Color(theme.accent))
        .frame(minHeight: 44)

        ForEach(store.devicesList) { device in
            HStack(spacing: 12) {
                Image(systemName: device.symbolName)
                    .font(.toolSymbol)
                    .foregroundStyle(Color(theme.secondary))
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(device.displayName)
                            .font(.control)
                            .foregroundStyle(Color(theme.ink))
                        if device.isCurrent {
                            Text("This device")
                                .font(.detail)
                                .foregroundStyle(Color(theme.secondary))
                        }
                    }
                    Text(device.lastActiveDescription(now: store.now()))
                        .font(.secondaryText)
                        .foregroundStyle(Color(theme.secondary))
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                if !device.isCurrent {
                    Button("Remove") {
                        store.accountProblem = nil
                        sheet = .removeDevice(device)
                    }
                    .buttonStyle(.borderless)
                    .font(.button)
                    .foregroundStyle(Color(theme.alert))
                    .frame(minHeight: 44)
                    .accessibilityLabel("Remove \(device.displayName)")
                }
            }
            .frame(minHeight: 44)
        }

        if let email = store.emailStatus, email.enabled || (email.email != nil && !email.email!.isEmpty) {
            Button {
                store.accountProblem = nil
                sheet = .email
            } label: {
                LabeledContent("Recovery Email") {
                    Text(email.email.flatMap { $0.isEmpty ? nil : $0 } ?? "Add")
                        .foregroundStyle(Color(email.email.flatMap { $0.isEmpty ? nil : $0 } == nil ? theme.accent : theme.secondary))
                }
                .frame(minHeight: 44)
            }
            .foregroundStyle(Color(theme.ink))
        }

        Button("Change Password") {
            store.accountProblem = nil
            sheet = .changePassword
        }
        .foregroundStyle(Color(theme.ink))
        .frame(minHeight: 44)

        Button("Sign Out", role: .destructive) {
            confirmingSignOut = true
        }
        .foregroundStyle(Color(theme.alert))
        .frame(minHeight: 44)

        Button("Delete Account…", role: .destructive) {
            store.accountProblem = nil
            sheet = .deleteAccount
        }
        .foregroundStyle(Color(theme.alert))
        .frame(minHeight: 44)
    }
}

// MARK: - Shared Password Input

struct PhonePasswordField: View {
    @Environment(\.theme) private var theme
    let label: String
    @Binding var text: String
    @Binding var revealed: Bool
    var contentType: UITextContentType? = .password
    var onGenerate: (() -> Void)?

    var body: some View {
        HStack(spacing: 8) {
            Group {
                if revealed {
                    TextField(label, text: $text, prompt: Text(label).foregroundStyle(Color(theme.secondary)))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } else {
                    SecureField(label, text: $text, prompt: Text(label).foregroundStyle(Color(theme.secondary)))
                }
            }
            .textContentType(contentType)
            .foregroundStyle(Color(theme.ink))

            Button {
                revealed.toggle()
            } label: {
                Image(systemName: revealed ? "eye.slash" : "eye")
                    .foregroundStyle(Color(theme.secondary))
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(revealed ? "Hide Password" : "Show Password")
        }

        if let onGenerate {
            Button("Make a Strong Password") {
                text = PasswordGenerator.generate()
                revealed = true
                onGenerate()
            }
            .font(.secondaryText.weight(.medium))
            .foregroundStyle(Color(theme.accent))
            .frame(minHeight: 44)
        }
    }
}

// MARK: - Create Account Sheet

struct PhoneCreateAccountSheet: View {
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Bindable var store: ChatStore

    @State private var username = ""
    @State private var password = ""
    @State private var revealPassword = false
    @State private var email = ""
    @State private var verificationEmail: String?
    @State private var emailNeedsRetry = false
    @State private var code = ""
    @State private var unavailableNote: String?

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    if let unavailableNote {
                        Section {
                            Text(unavailableNote).foregroundStyle(Color(theme.secondary))
                        }
                        Section {
                            Button("Done") { dismiss() }
                                .fontWeight(.semibold)
                                .foregroundStyle(Color(theme.accent))
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                    } else if let pending = verificationEmail {
                        Section {
                            Text("Enter the 6\u{2011}digit code sent to \(pending).")
                                .font(.secondaryText)
                                .foregroundStyle(Color(theme.secondary))
                            TextField("6\u{2011}digit code", text: $code, prompt: Text("6\u{2011}digit code").foregroundStyle(Color(theme.secondary)))
                                .keyboardType(.numberPad)
                                .textContentType(.oneTimeCode)
                                .foregroundStyle(Color(theme.ink))
                        }
                        if let problem = store.accountProblem {
                            Section { Text(problem).font(.secondaryText).foregroundStyle(Color(theme.alert)) }
                        }
                        let canConfirm = !store.accountBusy && code.trimmingCharacters(in: .whitespacesAndNewlines).count == 6
                        Section {
                            Button(store.accountBusy ? "Checking…" : "Confirm Email") {
                                Task { if await store.confirmEmail(pending, code: code) { dismiss() } }
                            }
                            .fontWeight(.semibold)
                            .foregroundStyle(Color(canConfirm ? theme.accent : theme.secondary))
                            .disabled(!canConfirm)
                            .frame(minHeight: 44)
                            Button("Skip for Now") { dismiss() }
                                .foregroundStyle(Color(theme.secondary))
                                .frame(minHeight: 44)
                        }
                    } else if emailNeedsRetry {
                        Section {
                            Text("Your account is ready. Fix your email below to add recovery, or skip for now.")
                                .font(.secondaryText)
                                .foregroundStyle(Color(theme.secondary))
                            TextField("robin@example.org", text: $email, prompt: Text("robin@example.org").foregroundStyle(Color(theme.secondary)))
                                .keyboardType(.emailAddress)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .textContentType(.emailAddress)
                                .foregroundStyle(Color(theme.ink))
                        }
                        if let problem = store.accountProblem {
                            Section { Text(problem).font(.secondaryText).foregroundStyle(Color(theme.alert)) }
                        }
                        let canSend = !store.accountBusy && email.trimmingCharacters(in: .whitespacesAndNewlines).contains("@")
                        Section {
                            Button(store.accountBusy ? "Sending…" : "Send Code") {
                                Task {
                                    if await store.startAddEmail(email) {
                                        emailNeedsRetry = false
                                        verificationEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                                    }
                                }
                            }
                            .fontWeight(.semibold)
                            .foregroundStyle(Color(canSend ? theme.accent : theme.secondary))
                            .disabled(!canSend)
                            .frame(minHeight: 44)
                            Button("Skip for Now") { dismiss() }
                                .foregroundStyle(Color(theme.secondary))
                                .frame(minHeight: 44)
                        }
                    } else {
                        Section {
                            TextField("Username", text: $username, prompt: Text("Username").foregroundStyle(Color(theme.secondary)))
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .textContentType(.username)
                                .foregroundStyle(Color(theme.ink))
                            PhonePasswordField(label: "Password", text: $password, revealed: $revealPassword, contentType: .newPassword, onGenerate: {})
                        }
                        Section {
                            TextField("Email (optional)", text: $email, prompt: Text("Email (optional)").foregroundStyle(Color(theme.secondary)))
                                .keyboardType(.emailAddress)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .textContentType(.emailAddress)
                                .foregroundStyle(Color(theme.ink))
                        } footer: {
                            Text("Add an email to recover your chats if you forget your password. Skip it if you only want your devices and password to hold the key.")
                                .foregroundStyle(Color(theme.secondary))
                        }
                        if let problem = store.accountProblem {
                            Section { Text(problem).font(.secondaryText).foregroundStyle(Color(theme.alert)) }
                        }
                        let canCreate = !store.accountBusy && !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !password.isEmpty
                        Section {
                            Button(store.accountBusy ? "Creating…" : "Create Account") {
                                Task {
                                    switch await store.createAccount(username: username, password: password, email: email) {
                                    case .done: dismiss()
                                    case .verifyEmail(let address): verificationEmail = address
                                    case .emailUnavailable(let note): unavailableNote = note
                                    case .accountCreatedEmailFailed(let address, _):
                                        email = address
                                        emailNeedsRetry = true
                                    case .failed: break
                                    }
                                }
                            }
                            .fontWeight(.semibold)
                            .foregroundStyle(Color(canCreate ? theme.accent : theme.secondary))
                            .disabled(!canCreate)
                            .frame(minHeight: 44)
                        }
                    }
                }
                .listRowBackground(Color(theme.field))
                .listRowSeparatorTint(Color(theme.outline).opacity(0.5))
            }
            .scrollContentBackground(.hidden)
            .background(Color(theme.sidebar))
            .navigationTitle(verificationEmail != nil ? "Confirm Email" : emailNeedsRetry ? "Recovery Email" : "Create Account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close", systemImage: "xmark", role: .close) { dismiss() }.tint(Color(theme.ink))
                }
            }
        }
    }
}

// MARK: - Sign In Sheet (from Settings on a device that already has chats)

struct PhoneSignInSheet: View {
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Bindable var store: ChatStore

    private enum Mode { case password, qr, forgot }
    @State private var mode: Mode
    @State private var username = ""
    @State private var password = ""
    @State private var revealPassword = false
    @State private var pairingURL = ""

    init(store: ChatStore, startsWithPairing: Bool = false) {
        self.store = store
        _mode = State(initialValue: startsWithPairing ? .qr : .password)
    }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    if mode == .forgot {
                        PhoneForgotPasswordSections(store: store, onDone: { dismiss() }, onBack: { mode = .password })
                    } else {
                        Section {
                            Picker("Method", selection: $mode) {
                                Text("Password").tag(Mode.password)
                                Text("Scan QR Code").tag(Mode.qr)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                        }

                        if mode == .password {
                            Section {
                                TextField("Username", text: $username, prompt: Text("Username").foregroundStyle(Color(theme.secondary)))
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .textContentType(.username)
                                    .foregroundStyle(Color(theme.ink))
                                PhonePasswordField(label: "Password", text: $password, revealed: $revealPassword)
                            }
                            if let problem = store.accountProblem {
                                Section { Text(problem).font(.secondaryText).foregroundStyle(Color(theme.alert)) }
                            }
                            let canSignIn = !store.accountBusy && !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !password.isEmpty
                            Section {
                                Button(store.accountBusy ? "Signing In…" : store.signInButtonTitle) {
                                    Task { if await store.signIn(username: username, password: password) { dismiss() } }
                                }
                                .fontWeight(.semibold)
                                .foregroundStyle(Color(canSignIn ? theme.accent : theme.secondary))
                                .disabled(!canSignIn)
                                .frame(minHeight: 44)
                                Button("Forgot Password?") { store.accountProblem = nil; mode = .forgot }
                                    .foregroundStyle(Color(theme.secondary))
                                    .frame(minHeight: 44)
                            }
                        } else {
                            if store.pairingJoinInFlight {
                                Section {
                                    HStack(spacing: 12) {
                                        ProgressView()
                                        Text("Waiting for approval on your other device…")
                                            .foregroundStyle(Color(theme.secondary))
                                    }
                                    .padding(.vertical, 8)
                                    Button("Cancel") {
                                        store.cancelPairingJoin()
                                    }
                                    .foregroundStyle(Color(theme.secondary))
                                    .frame(minHeight: 44)
                                }
                            } else {
                                Section {
                                    PhoneQRScanner { scanned in pair(with: scanned) }
                                }
                                let canConnect = !store.accountBusy && !pairingURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                Section {
                                    TextField("Paste pairing link", text: $pairingURL, prompt: Text("Paste pairing link").foregroundStyle(Color(theme.secondary)))
                                        .textInputAutocapitalization(.never)
                                        .autocorrectionDisabled()
                                        .textContentType(.URL)
                                        .keyboardType(.URL)
                                        .foregroundStyle(Color(theme.ink))
                                    Button(store.signInButtonTitle) { pair(with: pairingURL) }
                                        .fontWeight(.semibold)
                                        .foregroundStyle(Color(canConnect ? theme.accent : theme.secondary))
                                        .disabled(!canConnect)
                                        .frame(minHeight: 44)
                                }
                            }
                            if let problem = store.accountProblem {
                                Section { Text(problem).font(.secondaryText).foregroundStyle(Color(theme.alert)) }
                            }
                        }
                    }
                }
                .listRowBackground(Color(theme.field))
                .listRowSeparatorTint(Color(theme.outline).opacity(0.5))
            }
            .scrollContentBackground(.hidden)
            .background(Color(theme.sidebar))
            .navigationTitle(mode == .forgot ? "Forgot Password" : "Sign In")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close", systemImage: "xmark", role: .close) {
                        store.cancelPairingJoin()
                        dismiss()
                    }.tint(Color(theme.ink))
                }
            }
            .onChange(of: mode) { old, new in
                store.accountProblem = nil
                if old == .qr && new != .qr {
                    store.cancelPairingJoin()
                }
            }
            .onDisappear {
                store.cancelPairingJoin()
            }
        }
    }

    private func pair(with url: String) {
        guard !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        Task {
            if await store.joinWithPairing(url: url) { dismiss() }
        }
    }
}

// MARK: - Add a Device Sheet (QR Code + Approval)

struct PhoneAddDeviceSheet: View {
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Bindable var store: ChatStore

    @State private var copied = false
    @State private var startedHere = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    if let status = store.pairingStatus, status.state == "requested", let session = store.activePairing {
                        Image(systemName: status.symbolName)
                            .font(.screenTitle)
                            .foregroundStyle(Color(theme.accent))
                            .padding(.top, 24)
                        Text("Approve \(status.displayDeviceName)?")
                            .font(.panelTitle)
                            .foregroundStyle(Color(theme.ink))
                        Text("This will give \(status.displayDeviceName) access to all your chats on @\(store.account.username ?? "").")
                            .font(.secondaryText)
                            .foregroundStyle(Color(theme.secondary))
                            .multilineTextAlignment(.center)
                        Button {
                            Task {
                                if await store.approvePairing(id: session.id) {
                                    store.cancelPairing()
                                    dismiss()
                                }
                            }
                        } label: {
                            Text(store.accountBusy ? "Approving…" : "Approve")
                                .font(.button)
                                .foregroundStyle(Color(store.accountBusy ? theme.secondary : theme.onButton))
                                .frame(maxWidth: .infinity, minHeight: 50)
                                .background(Color(store.accountBusy ? theme.control : theme.button), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(store.accountBusy)
                    } else if let session = store.activePairing {
                        QRCodeView(text: session.url, size: 220)
                            .padding(.top, 12)
                        Text("On your other device, choose I Already Use Hilltop, then scan this code or paste the pairing link.")
                            .font(.secondaryText)
                            .foregroundStyle(Color(theme.secondary))
                            .multilineTextAlignment(.center)
                        Button {
                            UIPasteboard.general.string = session.url
                            copied = true
                        } label: {
                            Text(copied ? "Copied" : "Copy Pairing Link")
                                .font(.button)
                                .foregroundStyle(Color(theme.ink))
                                .frame(maxWidth: .infinity, minHeight: 50)
                                .background(Color(theme.control), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    } else if let problem = store.accountProblem {
                        Text(problem)
                            .font(.control)
                            .foregroundStyle(Color(theme.alert))
                            .multilineTextAlignment(.center)
                            .padding(.top, 32)
                        Button("Try Again") { Task { _ = await store.startPairing() } }
                            .font(.button)
                            .frame(minHeight: 44)
                    } else {
                        ProgressView().padding(.top, 64)
                    }

                    if let problem = store.accountProblem, store.activePairing != nil {
                        Text(problem).font(.secondaryText).foregroundStyle(Color(theme.alert))
                    }
                }
                .padding(24)
            }
            .background(Color(theme.page))
            .modifier(SolidEdges(page: Color(theme.page)))
            .navigationTitle("Add a Device")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close", systemImage: "xmark", role: .close) {
                        store.cancelPairing()
                        dismiss()
                    }.tint(Color(theme.ink))
                }
            }
        }
        .task {
            if store.activePairing == nil {
                startedHere = true
                _ = await store.startPairing()
            }
            while !Task.isCancelled {
                if let id = store.activePairing?.id, store.pairingStatus?.state == "waiting" {
                    await store.pollPairingStatus(id: id)
                }
                try? await Task.sleep(for: .seconds(1.5))
            }
        }
        .onDisappear {
            if startedHere { store.cancelPairing() }
        }
    }
}

// MARK: - Remove Device Sheet

struct PhoneRemoveDeviceSheet: View {
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Bindable var store: ChatStore
    let device: DeviceInfo

    @State private var password = ""
    @State private var revealPassword = false
    @State private var changePassword = false
    @State private var newPassword = ""
    @State private var revealNewPassword = false

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section {
                        Text("Its chats will be deleted from \(device.displayName) and it will be signed out right away.")
                            .font(.secondaryText)
                            .foregroundStyle(Color(theme.secondary))
                    }
                    Section("Your Password") {
                        PhonePasswordField(label: "Password", text: $password, revealed: $revealPassword)
                    }
                    Section {
                        Toggle("Also change my password", isOn: $changePassword)
                            .tint(Color(theme.button))
                        if changePassword {
                            PhonePasswordField(label: "New password", text: $newPassword, revealed: $revealNewPassword, contentType: .newPassword, onGenerate: {})
                        }
                    } footer: {
                        Text("Suggested if \(device.displayName) was lost or stolen.")
                            .foregroundStyle(Color(theme.secondary))
                    }
                    if let problem = store.accountProblem {
                        Section { Text(problem).font(.secondaryText).foregroundStyle(Color(theme.alert)) }
                    }
                    let canRemove = !store.accountBusy && !password.isEmpty && (!changePassword || !newPassword.isEmpty)
                    Section {
                        Button(store.accountBusy ? "Removing…" : "Remove Device", role: .destructive) {
                            Task {
                                let np = changePassword ? newPassword : nil
                                if await store.removeDevice(id: device.id, password: password, newPassword: np) {
                                    dismiss()
                                }
                            }
                        }
                        .fontWeight(.semibold)
                        .foregroundStyle(Color(canRemove ? theme.alert : theme.secondary))
                        .disabled(!canRemove)
                        .frame(minHeight: 44)
                    }
                }
                .listRowBackground(Color(theme.field))
                .listRowSeparatorTint(Color(theme.outline).opacity(0.5))
            }
            .scrollContentBackground(.hidden)
            .background(Color(theme.sidebar))
            .navigationTitle("Remove \(device.displayName)?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close", systemImage: "xmark", role: .close) { dismiss() }.tint(Color(theme.ink))
                }
            }
        }
    }
}

// MARK: - Change Password Sheet

struct PhoneChangePasswordSheet: View {
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Bindable var store: ChatStore

    @State private var current = ""
    @State private var revealCurrent = false
    @State private var next = ""
    @State private var revealNext = false

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section("Current Password") {
                        PhonePasswordField(label: "Current password", text: $current, revealed: $revealCurrent)
                    }
                    Section("New Password") {
                        PhonePasswordField(label: "New password", text: $next, revealed: $revealNext, contentType: .newPassword, onGenerate: {})
                    }
                    if let problem = store.accountProblem {
                        Section { Text(problem).font(.secondaryText).foregroundStyle(Color(theme.alert)) }
                    }
                    let canChange = !store.accountBusy && !current.isEmpty && !next.isEmpty
                    Section {
                        Button(store.accountBusy ? "Saving…" : "Change Password") {
                            Task { if await store.changePassword(current: current, new: next) { dismiss() } }
                        }
                        .fontWeight(.semibold)
                        .foregroundStyle(Color(canChange ? theme.accent : theme.secondary))
                        .disabled(!canChange)
                        .frame(minHeight: 44)
                    }
                }
                .listRowBackground(Color(theme.field))
                .listRowSeparatorTint(Color(theme.outline).opacity(0.5))
            }
            .scrollContentBackground(.hidden)
            .background(Color(theme.sidebar))
            .navigationTitle("Change Password")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close", systemImage: "xmark", role: .close) { dismiss() }.tint(Color(theme.ink))
                }
            }
        }
    }
}

// MARK: - Delete Account Sheet

struct PhoneDeleteAccountSheet: View {
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Bindable var store: ChatStore

    @State private var password = ""
    @State private var revealPassword = false

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section {
                        Text("Deleting your account permanently removes your username, recovery email, and synced device list from the server and clears chats on this iPhone. Other people’s chats stay intact.")
                            .font(.secondaryText)
                            .foregroundStyle(Color(theme.secondary))
                    }
                    Section("Your Password") {
                        PhonePasswordField(label: "Password", text: $password, revealed: $revealPassword, contentType: .password)
                    }
                    if let problem = store.accountProblem {
                        Section { Text(problem).font(.secondaryText).foregroundStyle(Color(theme.alert)) }
                    }
                    let canDelete = !store.accountBusy && !password.isEmpty
                    Section {
                        Button(store.accountBusy ? "Deleting…" : "Delete Account", role: .destructive) {
                            Task {
                                if await store.deleteAccount(password: password) {
                                    dismiss()
                                }
                            }
                        }
                        .fontWeight(.semibold)
                        .foregroundStyle(Color(canDelete ? theme.alert : theme.secondary))
                        .disabled(!canDelete)
                        .frame(minHeight: 44)
                    }
                }
                .listRowBackground(Color(theme.field))
                .listRowSeparatorTint(Color(theme.outline).opacity(0.5))
            }
            .scrollContentBackground(.hidden)
            .background(Color(theme.sidebar))
            .navigationTitle("Delete Account?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close", systemImage: "xmark", role: .close) { dismiss() }.tint(Color(theme.ink))
                }
            }
        }
    }
}

// MARK: - Recovery Email Sheet

struct PhoneRecoveryEmailSheet: View {
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Bindable var store: ChatStore

    @State private var email = ""
    @State private var code = ""
    @State private var awaitingCode = false

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    if awaitingCode {
                        Section {
                            Text("Enter the 6\u{2011}digit code sent to \(email).")
                                .font(.secondaryText)
                                .foregroundStyle(Color(theme.secondary))
                            TextField("6\u{2011}digit code", text: $code, prompt: Text("6\u{2011}digit code").foregroundStyle(Color(theme.secondary)))
                                .keyboardType(.numberPad)
                                .textContentType(.oneTimeCode)
                                .foregroundStyle(Color(theme.ink))
                        }
                        if let problem = store.accountProblem {
                            Section { Text(problem).font(.secondaryText).foregroundStyle(Color(theme.alert)) }
                        }
                        let canConfirm = !store.accountBusy && code.trimmingCharacters(in: .whitespacesAndNewlines).count == 6
                        Section {
                            Button(store.accountBusy ? "Checking…" : "Confirm Email") {
                                Task { if await store.confirmEmail(email, code: code) { dismiss() } }
                            }
                            .fontWeight(.semibold)
                            .foregroundStyle(Color(canConfirm ? theme.accent : theme.secondary))
                            .disabled(!canConfirm)
                            .frame(minHeight: 44)
                            Button("Back") { awaitingCode = false; store.accountProblem = nil }
                                .foregroundStyle(Color(theme.secondary))
                                .frame(minHeight: 44)
                        }
                    } else {
                        Section {
                            TextField("robin@example.org", text: $email, prompt: Text("robin@example.org").foregroundStyle(Color(theme.secondary)))
                                .keyboardType(.emailAddress)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .textContentType(.emailAddress)
                                .foregroundStyle(Color(theme.ink))
                        } footer: {
                            Text("Add an email to recover your chats if you forget your password. Skip it if you only want your devices and password to hold the key.")
                                .foregroundStyle(Color(theme.secondary))
                        }
                        if let problem = store.accountProblem {
                            Section { Text(problem).font(.secondaryText).foregroundStyle(Color(theme.alert)) }
                        }
                        let canSend = !store.accountBusy && email.trimmingCharacters(in: .whitespacesAndNewlines).contains("@")
                        Section {
                            Button(store.accountBusy ? "Sending…" : "Send Code") {
                                Task { if await store.startAddEmail(email) { awaitingCode = true } }
                            }
                            .fontWeight(.semibold)
                            .foregroundStyle(Color(canSend ? theme.accent : theme.secondary))
                            .disabled(!canSend)
                            .frame(minHeight: 44)
                            if let current = store.emailStatus?.email, !current.isEmpty {
                                Button("Remove Email", role: .destructive) {
                                    Task { if await store.removeEmail() { dismiss() } }
                                }
                                .foregroundStyle(Color(store.accountBusy ? theme.secondary : theme.alert))
                                .disabled(store.accountBusy)
                                .frame(minHeight: 44)
                            }
                        }
                    }
                }
                .listRowBackground(Color(theme.field))
                .listRowSeparatorTint(Color(theme.outline).opacity(0.5))
            }
            .scrollContentBackground(.hidden)
            .background(Color(theme.sidebar))
            .navigationTitle(awaitingCode ? "Confirm Email" : "Recovery Email")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close", systemImage: "xmark", role: .close) { dismiss() }.tint(Color(theme.ink))
                }
            }
            .onAppear {
                if email.isEmpty { email = store.emailStatus?.email ?? "" }
            }
        }
    }
}

// MARK: - Reusable Forgot Password Sections

struct PhoneForgotPasswordSections: View {
    @Environment(\.theme) private var theme
    @Bindable var store: ChatStore
    let onDone: () -> Void
    let onBack: () -> Void

    @State private var identifier = ""
    @State private var code = ""
    @State private var newPassword = ""
    @State private var revealPassword = false
    @State private var codeSent = false

    var body: some View {
        if codeSent {
            Section {
                Text("If that account has a recovery email, a 6\u{2011}digit code is on its way.")
                    .font(.secondaryText)
                    .foregroundStyle(Color(theme.secondary))
                TextField("6\u{2011}digit code", text: $code, prompt: Text("6\u{2011}digit code").foregroundStyle(Color(theme.secondary)))
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode)
                    .foregroundStyle(Color(theme.ink))
                PhonePasswordField(label: "New password", text: $newPassword, revealed: $revealPassword, contentType: .newPassword, onGenerate: {})
            }
        } else {
            Section {
                Text("Enter your username or email to get a 6\u{2011}digit reset code.")
                    .font(.secondaryText)
                    .foregroundStyle(Color(theme.secondary))
                TextField("Username or email", text: $identifier, prompt: Text("Username or email").foregroundStyle(Color(theme.secondary)))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .foregroundStyle(Color(theme.ink))
            }
        }
        if let problem = store.accountProblem {
            Section { Text(problem).font(.secondaryText).foregroundStyle(Color(theme.alert)) }
        }
        Section {
            if codeSent {
                let canReset = !store.accountBusy && code.trimmingCharacters(in: .whitespacesAndNewlines).count == 6 && !newPassword.isEmpty
                Button(store.accountBusy ? "Resetting…" : "Reset Password") {
                    Task {
                        if await store.finishPasswordReset(identifier: identifier, code: code, newPassword: newPassword) {
                            onDone()
                        }
                    }
                }
                .fontWeight(.semibold)
                .foregroundStyle(Color(canReset ? theme.accent : theme.secondary))
                .disabled(!canReset)
                .frame(minHeight: 44)
            } else {
                let canSend = !store.accountBusy && !identifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                Button(store.accountBusy ? "Sending…" : "Send Code") {
                    Task { if await store.startPasswordReset(identifier: identifier) { codeSent = true } }
                }
                .fontWeight(.semibold)
                .foregroundStyle(Color(canSend ? theme.accent : theme.secondary))
                .disabled(!canSend)
                .frame(minHeight: 44)
            }
            Button("Back") {
                if codeSent { codeSent = false } else { onBack() }
                store.accountProblem = nil
            }
            .foregroundStyle(Color(theme.secondary))
            .frame(minHeight: 44)
        }
    }
}
