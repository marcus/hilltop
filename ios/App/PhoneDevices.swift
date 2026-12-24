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
    @State private var confirmingSignOut = false

    /// What this one is called in a sentence. Hilltop runs on an iPad too.
    static var here: String { DeviceInfo.kindLabel(LocalDevice.current().kind) }

    var body: some View {
        Group {
            if store.isSignedIn { signedIn } else { signedOut }
        }
        .onChange(of: store.isSignedIn) { confirmingSignOut = false }
        #if DEBUG
        .task {
            guard ["settings-devices-out", "settings-signout", "settings-signout-one"].contains(ProcessInfo.processInfo.environment["HILLTOP_SCENE"]) else { return }
            try? await Task.sleep(for: .seconds(1)); Scenes.showEndOfForm()
            try? await Task.sleep(for: .seconds(1)); if store.isSignedIn { confirmingSignOut = true }
        }
        #endif
        .task(id: store.account.signedIn) {
            if store.account.signedIn {
                await store.refreshDevices()
                await store.refreshEmailStatus()
            }
        }
    }

    private func open(_ kind: SheetKind) { store.accountProblem = nil; sheet = kind }

    private var signedOut: some View {
        Section("Devices") {
            Text(store.devicesIntroduction)
            Button("Sign In") { open(.signIn) }.foregroundStyle(Color(theme.accent))
            Button("Create Account") { open(.createAccount) }.foregroundStyle(Color(theme.accent))
            problem
        }
    }

    @ViewBuilder private var signedIn: some View {
        Section {
            if let notice = store.deviceNotice {
                HStack(spacing: 8) {
                    Text(notice)
                    Spacer(minLength: 0)
                    Button { store.dismissDeviceNotice() } label: {
                        Image(systemName: "xmark").font(.smallSymbol.weight(.semibold)).foregroundStyle(Color(theme.secondary)).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless).padding(.trailing, -16).accessibilityLabel("Dismiss")
                }
            }
            ForEach(store.knownDevices) { PhoneDeviceRow(device: $0, now: store.now()) { open(.removeDevice($0)) } }
            Button("Add a Device") { open(.addDevice) }.foregroundStyle(Color(theme.accent))
        } header: { Text("Devices") } footer: {
            if !store.devicesLoaded && store.isOffline {
                Text("Your other devices will show when you’re online.").font(.secondaryText).foregroundStyle(Color(theme.secondary))
            }
        }
        Section {
            LabeledContent("Account") { Text(verbatim: "@\(store.account.username ?? "")").foregroundStyle(Color(theme.secondary)).textSelection(.enabled) }
            if let email = store.emailStatus, email.enabled || store.recoveryAddress != nil {
                SettingsRow(title: "Recovery Email", value: store.recoveryAddress ?? "", action: store.recoveryAddress == nil ? "Add" : nil) { open(.email) }
            }
            SettingsRow(title: "Password") { open(.changePassword) }.accessibilityLabel("Change Password")
            problem
        }
        Section {
            Button("Sign Out") { confirmingSignOut = true }.foregroundStyle(Color(theme.accent))
                // On an iPad the question points at what it hangs from.
                .confirmationDialog("Sign out of this \(Self.here)?", isPresented: $confirmingSignOut, titleVisibility: .visible) {
                    Button("Sign Out", role: .destructive) { Task { _ = await store.signOut() } }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text(store.signOutExplanation)
                }
            Button("Delete Account…") { open(.deleteAccount) }.foregroundStyle(Color(theme.alert))
        }
    }

    @ViewBuilder private var problem: some View {
        if let problem = store.accountProblem, sheet == nil {
            Text(problem).font(.secondaryText).foregroundStyle(Color(theme.alert))
        }
    }
}

/// Swipe it, or open its menu, to remove it.
private struct PhoneDeviceRow: View {
    @Environment(\.theme) private var theme
    let device: DeviceInfo, now: Date
    let remove: (DeviceInfo) -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: device.symbolName).font(.panelTitle.weight(.regular)).dynamicTypeSize(...DynamicTypeSize.xxxLarge).foregroundStyle(Color(theme.secondary)).frame(width: 36).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(device.displayName).foregroundStyle(Color(theme.ink))
                Text(device.isCurrent ? "This \(PhoneDevicesSection.here)" : device.lastActiveDescription(now: now)).font(.secondaryText).foregroundStyle(Color(theme.secondary))
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            if !device.isCurrent {
                Menu { Button("Remove…") { remove(device) } } label: {
                    Image(systemName: "ellipsis").font(.toolSymbol).dynamicTypeSize(...DynamicTypeSize.xxxLarge).foregroundStyle(Color(theme.secondary)).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                // The dots line up with the arrows below, not the space around them.
                .padding(.trailing, -12).accessibilityLabel("Options for \(device.displayName)")
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            // It asks for your password first, so the row stays where it is. Its word is white in the dark too, which needs the deeper red.
            if !device.isCurrent { Button("Remove") { remove(device) }.tint(Color(Theme.light.alert)) }
        }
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

/// Form dims disabled buttons a second time, making their labels hard to read.
private struct AccountAction: ButtonStyle {
    @Environment(\.theme) private var theme
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.fontWeight(.semibold)
            .foregroundStyle(Color(enabled ? (configuration.role == .destructive ? theme.alert : configuration.isPressed ? theme.ink : theme.accent) : theme.secondary))
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
    }
}

// MARK: - Create Account Sheet

struct PhoneCreateAccountSheet: View {
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Bindable var store: ChatStore
    var onJoinLink: ((String) -> Void)?

    @State private var username = ""
    @State private var password = ""
    @State private var revealPassword = false
    @State private var email = ""
    @State private var verificationEmail: String?
    @State private var emailNeedsRetry = false
    @State private var code = ""
    @State private var unavailableNote: String?
    @State private var usernameTaken = false
    @State private var signingIn = false
    #if DEBUG
    private var scene: String { ProcessInfo.processInfo.environment["HILLTOP_SCENE"] ?? "" }
    #endif

    var body: some View {
        if signingIn { PhoneSignInSheet(store: store, username: username, onJoinLink: onJoinLink) } else { creating }
    }

    private func nameProblem(_ words: String) -> some View { Text(words).font(.secondaryText).foregroundStyle(Color(theme.alert)) }
    private var signInInstead: some View {
        Button { store.accountProblem = nil; signingIn = true } label: { Text("Sign In").frame(minHeight: 44).contentShape(Rectangle()) }
            .buttonStyle(.borderless).foregroundStyle(Color(theme.accent))
    }

    private var creating: some View {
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
                            .buttonStyle(AccountAction()).disabled(!canConfirm)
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
                            .buttonStyle(AccountAction()).disabled(!canSend)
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
                                .onChange(of: username) { usernameTaken = false; store.accountProblem = nil }
                            // Under the name it is about, and gone as soon as you change it.
                            if usernameTaken, let problem = store.accountProblem {
                                // Beside each other, or one above the other when the text is large.
                                ViewThatFits(in: .horizontal) {
                                    HStack(spacing: 8) { nameProblem(problem).lineLimit(1); Spacer(minLength: 0); signInInstead }
                                    VStack(alignment: .leading, spacing: 0) { nameProblem(problem); signInInstead }
                                }
                            }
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
                        if !usernameTaken, let problem = store.accountProblem {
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
                                    case .usernameTaken: usernameTaken = true
                                    case .failed: break
                                    }
                                }
                            }
                            .buttonStyle(AccountAction()).disabled(!canCreate)
                        }
                    }
                }
                .foregroundStyle(Color(theme.ink))
                .listRowBackground(Color(theme.field))
                .listRowSeparatorTint(Color(theme.outline).opacity(0.5))
            }
            .scrollContentBackground(.hidden)
            .background(Color(theme.sidebar)).modifier(SolidEdges(page: Color(theme.sidebar)))
            .navigationTitle(verificationEmail != nil ? "Confirm Email" : emailNeedsRetry ? "Recovery Email" : "Create Account")
            .navigationBarTitleDisplayMode(.inline)
            #if DEBUG
            .task {
                guard scene.hasPrefix("settings-name-taken") else { return }
                username = "robin"; password = "made up"
                if await store.createAccount(username: username, password: password) == .usernameTaken { usernameTaken = true }
                if scene == "settings-name-taken-signin" { try? await Task.sleep(for: .seconds(1)); store.accountProblem = nil; signingIn = true }
            }
            #endif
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
    var onJoinLink: ((String) -> Void)?

    private enum Mode { case password, qr, forgot }
    @State private var mode: Mode
    @State private var username: String
    @State private var password = ""
    @State private var revealPassword = false
    @State private var pairingURL = ""

    init(store: ChatStore, startsWithPairing: Bool = false, username: String = "", onJoinLink: ((String) -> Void)? = nil) {
        self.store = store
        self.onJoinLink = onJoinLink
        _mode = State(initialValue: startsWithPairing ? .qr : .password)
        _username = State(initialValue: username)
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
                                .buttonStyle(AccountAction()).disabled(!canSignIn)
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
                                        .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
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
                                        .buttonStyle(AccountAction()).disabled(!canConnect)
                                }
                            }
                            if let problem = store.accountProblem {
                                Section { Text(problem).font(.secondaryText).foregroundStyle(Color(theme.alert)) }
                            }
                        }
                    }
                }
                .foregroundStyle(Color(theme.ink))
                .listRowBackground(Color(theme.field))
                .listRowSeparatorTint(Color(theme.outline).opacity(0.5))
            }
            .scrollContentBackground(.hidden)
            .background(Color(theme.sidebar)).modifier(SolidEdges(page: Color(theme.sidebar)))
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
        if PairingLink.extract(from: url) == nil, let joinLink = ChatStore.link(in: url) {
            if let onJoinLink {
                onJoinLink(joinLink)
            } else {
                dismiss()
                Task { await store.open(link: joinLink) }
            }
            return
        }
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
                        .buttonStyle(PressFeedback())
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
                        .buttonStyle(AccountAction()).disabled(!canRemove)
                    }
                }
                .foregroundStyle(Color(theme.ink))
                .listRowBackground(Color(theme.field))
                .listRowSeparatorTint(Color(theme.outline).opacity(0.5))
            }
            .scrollContentBackground(.hidden)
            .background(Color(theme.sidebar)).modifier(SolidEdges(page: Color(theme.sidebar)))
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
                        .buttonStyle(AccountAction()).disabled(!canChange)
                    }
                }
                .foregroundStyle(Color(theme.ink))
                .listRowBackground(Color(theme.field))
                .listRowSeparatorTint(Color(theme.outline).opacity(0.5))
            }
            .scrollContentBackground(.hidden)
            .background(Color(theme.sidebar)).modifier(SolidEdges(page: Color(theme.sidebar)))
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
                        Text("Deleting your account permanently removes your username, recovery email, and synced device list from the server and clears chats on this \(PhoneDevicesSection.here). Other people’s chats stay intact.")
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
                        .buttonStyle(AccountAction()).disabled(!canDelete)
                    }
                }
                .foregroundStyle(Color(theme.ink))
                .listRowBackground(Color(theme.field))
                .listRowSeparatorTint(Color(theme.outline).opacity(0.5))
            }
            .scrollContentBackground(.hidden)
            .background(Color(theme.sidebar)).modifier(SolidEdges(page: Color(theme.sidebar)))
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
                            .buttonStyle(AccountAction()).disabled(!canConfirm)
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
                            .buttonStyle(AccountAction()).disabled(!canSend)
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
                .foregroundStyle(Color(theme.ink))
                .listRowBackground(Color(theme.field))
                .listRowSeparatorTint(Color(theme.outline).opacity(0.5))
            }
            .scrollContentBackground(.hidden)
            .background(Color(theme.sidebar)).modifier(SolidEdges(page: Color(theme.sidebar)))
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
        Section {} footer: { Text(ChatStore.stillSignedIn).font(.secondaryText).foregroundStyle(Color(theme.secondary)) }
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
                .buttonStyle(AccountAction()).disabled(!canReset)
            } else {
                let canSend = !store.accountBusy && !identifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                Button(store.accountBusy ? "Sending…" : "Send Code") {
                    Task { if await store.startPasswordReset(identifier: identifier) { codeSent = true } }
                }
                .buttonStyle(AccountAction()).disabled(!canSend)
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
