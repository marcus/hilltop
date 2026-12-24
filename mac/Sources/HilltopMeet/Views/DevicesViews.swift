#if os(macOS)
import SwiftUI

// MARK: - Settings → Devices

struct DevicesPage: View {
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

    @State private var sheet: SheetKind?
    @State private var confirmingSignOut = false

    var body: some View {
        VStack(spacing: 0) {
            if store.isSignedIn { signedIn } else { signedOut }
        }
        .sheet(item: $sheet) { kind in
            Group {
                switch kind {
                case .createAccount:
                    CreateAccountSheet(store: store) { sheet = nil }
                case .signIn:
                    SignInSheet(store: store) { sheet = nil }
                case .addDevice:
                    AddDeviceSheet(store: store) { sheet = nil }
                case .removeDevice(let device):
                    RemoveDeviceSheet(store: store, device: device) { sheet = nil }
                case .changePassword:
                    ChangePasswordSheet(store: store) { sheet = nil }
                case .email:
                    RecoveryEmailSheet(store: store) { sheet = nil }
                case .deleteAccount:
                    DeleteAccountSheet(store: store) { sheet = nil }
                }
            }
            .modifier(Themed())
        }
        .confirmationDialog("Sign out of this Mac?", isPresented: $confirmingSignOut, titleVisibility: .visible) {
            Button("Sign Out", role: .destructive) { Task { _ = await store.signOut() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(store.signOutExplanation)
        }
        .task(id: store.account.signedIn) {
            if store.account.signedIn {
                await store.refreshDevices()
                await store.refreshEmailStatus()
            }
        }
        .onChange(of: store.isSignedIn) { was, now in
            if was && !now {
                sheet = nil
                confirmingSignOut = false
            }
        }
        .onChange(of: sheet) { old, new in
            if old == .addDevice && new != .addDevice {
                store.cancelPairing()
            }
            if old != nil && new == nil {
                store.accountProblem = nil
            }
        }
    }

    private func open(_ kind: SheetKind) { store.accountProblem = nil; sheet = kind }

    @ViewBuilder private var signedOut: some View {
        Image(systemName: "laptopcomputer.and.iphone").resizable().scaledToFit().fontWeight(.light).frame(height: 48).foregroundStyle(Color(theme.secondary)).accessibilityHidden(true)
        Text(store.devicesIntroduction)
            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).padding(.top, 12)
        HStack(spacing: 12) {
            Button("Sign In") { open(.signIn) }
            Button("Create Account") { open(.createAccount) }.buttonStyle(SettingsButton(primary: true))
        }
        .padding(.top, 16)
        problem
    }

    @ViewBuilder private var signedIn: some View {
        if let notice = store.deviceNotice {
            HStack(spacing: 8) {
                Text(notice).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                ToolButton("Dismiss", symbol: "xmark") { store.dismissDeviceNotice() }
            }
            .padding(.bottom, 8)
        }
        ForEach(store.knownDevices) { DeviceRow(device: $0, now: store.now()) { open(.removeDevice($0)) } }
        HStack(spacing: 12) {
            Button("Add a Device") { open(.addDevice) }
            if !store.devicesLoaded && store.isOffline {
                Text("Your other devices will show when you’re online.").font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary))
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 8)

        Divider().padding(.top, 20).padding(.bottom, 10)
        SettingsRow(title: "Account") { value("@\(store.account.username ?? "")") }
        if let email = store.emailStatus, email.enabled || store.recoveryAddress != nil {
            SettingsRow(title: "Recovery Email") {
                if let address = store.recoveryAddress { value(address) }
                Button(store.recoveryAddress == nil ? "Add…" : "Change…") { open(.email) }.accessibilityLabel(store.recoveryAddress == nil ? "Add Recovery Email" : "Change Recovery Email")
            }
        }
        SettingsRow(title: "Password") { Button("Change…") { open(.changePassword) }.accessibilityLabel("Change Password") }
        problem

        Divider().padding(.top, 10).padding(.bottom, 20)
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            Button("Sign Out") { confirmingSignOut = true }
            Button { open(.deleteAccount) } label: { Text("Delete Account…").foregroundStyle(Color(theme.alert)) }
        }
    }

    private func value(_ words: String) -> some View {
        Text(verbatim: words).foregroundStyle(Color(theme.secondary)).lineLimit(1).truncationMode(.middle).help(words).textSelection(.enabled)
    }

    @ViewBuilder private var problem: some View {
        if let problem = store.accountProblem, sheet == nil {
            Text(problem).font(theme.type.secondaryText).foregroundStyle(Color(theme.alert)).fixedSize(horizontal: false, vertical: true).padding(.top, 12)
        }
    }
}

private struct DeviceRow: View {
    @Environment(\.theme) private var theme
    let device: DeviceInfo, now: Date
    let remove: (DeviceInfo) -> Void

    var body: some View {
        if device.isCurrent { row } else { row.contextMenu { removal } }
    }
    private var row: some View {
        HStack(spacing: 12) {
            Image(systemName: device.symbolName).font(theme.type.panelTitle.weight(.regular)).foregroundStyle(Color(theme.secondary)).frame(width: 28 * max(1, theme.type.chrome)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(device.displayName).lineLimit(1).truncationMode(.middle).help(device.displayName)
                Text(device.isCurrent ? "This Mac" : device.lastActiveDescription(now: now)).font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary))
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            if !device.isCurrent {
                Menu { removal } label: {
                    Image(systemName: "ellipsis").font(theme.type.toolSymbol).foregroundStyle(Color(theme.secondary)).frame(width: 28, height: 28).contentShape(Rectangle())
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                // The dots line up with the buttons below, not the space around them.
                .padding(.trailing, -6)
                .help("Options for \(device.displayName)").accessibilityLabel("Options for \(device.displayName)")
            }
        }
        .padding(.vertical, 8).contentShape(Rectangle())
    }
    private var removal: some View { Button("Remove…") { remove(device) } }
}

// MARK: - Shared Password Field

struct MacPasswordField: View {
    @Environment(\.theme) private var theme
    @FocusState private var focused: Bool
    let label: String
    @Binding var text: String
    @Binding var revealed: Bool
    var contentType: NSTextContentType? = .password
    var onGenerate: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                PlainField(label: label, text: $text, secure: !revealed)
                    .focused($focused)
                    .textContentType(contentType)
                    .font(theme.type.control)

                Button {
                    revealed.toggle()
                } label: {
                    Image(systemName: revealed ? "eye.slash" : "eye")
                        .font(theme.type.control)
                        .foregroundStyle(Color(theme.secondary))
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(revealed ? "Hide Password" : "Show Password")
                .accessibilityLabel(revealed ? "Hide Password" : "Show Password")
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 36)
            .modifier(FieldSurface(focused: focused)).onTapGesture { focused = true }

            if let onGenerate {
                Button("Make a Strong Password") {
                    text = PasswordGenerator.generate()
                    revealed = true
                    onGenerate()
                }
                .buttonStyle(.plain)
                .font(theme.type.secondaryText.weight(.medium))
                .foregroundStyle(Color(theme.accent))
            }
        }
    }
}

struct MacRoundedInput: View {
    @Environment(\.theme) private var theme
    @FocusState private var focused: Bool
    let label: String
    @Binding var text: String
    var contentType: NSTextContentType? = nil

    var body: some View {
        PlainField(label: label, text: $text)
            .focused($focused)
            .textContentType(contentType)
            .font(theme.type.control)
            .padding(.horizontal, 12)
            .frame(minHeight: 36)
            .modifier(FieldSurface(focused: focused)).onTapGesture { focused = true }
    }
}

// MARK: - Create Account Sheet

public struct CreateAccountSheet: View {
    @Environment(\.theme) private var theme
    @Bindable var store: ChatStore
    let close: () -> Void

    @State private var username: String
    @State private var password = ""
    @State private var revealPassword = false
    @State private var email = ""
    @State private var verificationEmail: String?
    @State private var emailNeedsRetry = false
    @State private var code = ""
    @State private var unavailableNote: String?
    @State private var usernameTaken: Bool
    @State private var signingIn = false

    public init(store: ChatStore, username: String = "", usernameTaken: Bool = false, close: @escaping () -> Void) {
        self.store = store
        self.close = close
        _username = State(initialValue: username)
        _usernameTaken = State(initialValue: usernameTaken)
    }

    public var body: some View {
        if signingIn { SignInSheet(store: store, username: username, close: close) } else { creating }
    }

    private var creating: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Text(verificationEmail != nil ? "Confirm Email" : emailNeedsRetry ? "Recovery Email" : "Create Account")
                    .font(theme.type.panelTitle)
                    .foregroundStyle(Color(theme.ink))
                Spacer()
                ToolButton("Close", symbol: "xmark", action: close)
                    .keyboardShortcut(.cancelAction)
            }

            if let unavailableNote {
                Text(unavailableNote)
                    .font(theme.type.control)
                    .foregroundStyle(Color(theme.secondary))
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button("Done", action: close)
                        .buttonStyle(ActionButton(primary: true))
                        .keyboardShortcut(.defaultAction)
                }
            } else if let pending = verificationEmail {
                Text("Enter the 6\u{2011}digit code sent to \(pending).")
                    .font(theme.type.control)
                    .foregroundStyle(Color(theme.secondary))
                    .fixedSize(horizontal: false, vertical: true)
                MacRoundedInput(label: "6\u{2011}digit code", text: $code, contentType: .oneTimeCode)
                if let problem = store.accountProblem {
                    Text(problem)
                        .font(theme.type.secondaryText)
                        .foregroundStyle(Color(theme.alert))
                }
                HStack(spacing: 12) {
                    Button("Skip for Now", action: close)
                        .buttonStyle(ActionButton(primary: false))
                    Spacer()
                    Button(store.accountBusy ? "Checking…" : "Confirm Email") {
                        Task {
                            if await store.confirmEmail(pending, code: code) { close() }
                        }
                    }
                    .buttonStyle(ActionButton(primary: true))
                    .keyboardShortcut(.defaultAction)
                    .disabled(store.accountBusy || code.trimmingCharacters(in: .whitespacesAndNewlines).count != 6)
                }
            } else if emailNeedsRetry {
                Text("Your account is ready. Fix your email below to add recovery, or skip for now.")
                    .font(theme.type.control)
                    .foregroundStyle(Color(theme.secondary))
                    .fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Recovery Email").font(theme.type.secondaryText.weight(.medium)).foregroundStyle(Color(theme.secondary))
                    MacRoundedInput(label: "robin@example.org", text: $email, contentType: .emailAddress)
                }
                if let problem = store.accountProblem {
                    Text(problem)
                        .font(theme.type.secondaryText)
                        .foregroundStyle(Color(theme.alert))
                }
                HStack(spacing: 12) {
                    Button("Skip for Now", action: close)
                        .buttonStyle(ActionButton(primary: false))
                    Spacer()
                    Button(store.accountBusy ? "Sending…" : "Send Code") {
                        Task {
                            if await store.startAddEmail(email) {
                                emailNeedsRetry = false
                                verificationEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                            }
                        }
                    }
                    .buttonStyle(ActionButton(primary: true))
                    .keyboardShortcut(.defaultAction)
                    .disabled(store.accountBusy || !email.trimmingCharacters(in: .whitespacesAndNewlines).contains("@"))
                }
            } else {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Username").font(theme.type.secondaryText.weight(.medium)).foregroundStyle(Color(theme.secondary))
                        MacRoundedInput(label: "robin", text: $username, contentType: .username)
                            .onChange(of: username) { usernameTaken = false; store.accountProblem = nil }
                        // Under the name it is about, and gone as soon as you change it.
                        if usernameTaken, let problem = store.accountProblem {
                            HStack(spacing: 8) {
                                Text(problem).font(theme.type.secondaryText).foregroundStyle(Color(theme.alert)).fixedSize(horizontal: false, vertical: true)
                                Button("Sign In") { store.accountProblem = nil; signingIn = true }
                                    .buttonStyle(.plain).font(theme.type.secondaryText.weight(.medium)).foregroundStyle(Color(theme.accent))
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Password").font(theme.type.secondaryText.weight(.medium)).foregroundStyle(Color(theme.secondary))
                        MacPasswordField(label: "Password", text: $password, revealed: $revealPassword, contentType: .newPassword, onGenerate: {})
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Email (optional)").font(theme.type.secondaryText.weight(.medium)).foregroundStyle(Color(theme.secondary))
                        MacRoundedInput(label: "robin@example.org", text: $email, contentType: .emailAddress)
                        Text("Add an email to recover your chats if you forget your password. Skip it if you only want your devices and password to hold the key.")
                            .font(theme.type.secondaryText)
                            .foregroundStyle(Color(theme.secondary))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                if !usernameTaken, let problem = store.accountProblem {
                    Text(problem)
                        .font(theme.type.secondaryText)
                        .foregroundStyle(Color(theme.alert))
                }

                HStack(spacing: 12) {
                    Button("Cancel", action: close)
                        .buttonStyle(ActionButton(primary: false))
                    Spacer()
                    Button(store.accountBusy ? "Creating…" : "Create Account") {
                        Task {
                            switch await store.createAccount(username: username, password: password, email: email) {
                            case .done: close()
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
                    .buttonStyle(ActionButton(primary: true))
                    .keyboardShortcut(.defaultAction)
                    .disabled(store.accountBusy || username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || password.isEmpty)
                }
            }
        }
        .padding(24)
        .frame(width: theme.type.sheetWidth)
        .background(Color(theme.page))
    }
}

// MARK: - Sign In Sheet (from Settings on a device that already has chats)

public struct SignInSheet: View {
    @Environment(\.theme) private var theme
    @Environment(\.openWindow) private var openWindow
    @Bindable var store: ChatStore
    let close: () -> Void

    private enum Mode { case password, pair, forgot }
    @State private var mode: Mode
    @State private var username: String
    @State private var password = ""
    @State private var revealPassword = false
    @State private var pairingURL = ""

    public init(store: ChatStore, startsWithPairing: Bool = false, username: String = "", close: @escaping () -> Void) {
        self.store = store
        self.close = close
        _mode = State(initialValue: startsWithPairing ? .pair : .password)
        _username = State(initialValue: username)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Text(mode == .forgot ? "Reset Password" : "Sign In")
                    .font(theme.type.panelTitle)
                    .foregroundStyle(Color(theme.ink))
                Spacer()
                ToolButton("Close", symbol: "xmark") {
                    store.cancelPairingJoin()
                    close()
                }
                .keyboardShortcut(.cancelAction)
            }

            if mode == .forgot {
                ForgotPasswordContent(store: store, onDone: close, onCancel: { mode = .password })
            } else {
                Picker("Sign In With", selection: $mode) {
                    Text("Password").tag(Mode.password)
                    Text("Pairing Link").tag(Mode.pair)
                }
                .labelsHidden().pickerStyle(.segmented).controlSize(.large)

                if mode == .password {
                    VStack(alignment: .leading, spacing: 16) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Username").font(theme.type.secondaryText.weight(.medium)).foregroundStyle(Color(theme.secondary))
                            MacRoundedInput(label: "robin", text: $username, contentType: .username)
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Password").font(theme.type.secondaryText.weight(.medium)).foregroundStyle(Color(theme.secondary))
                            MacPasswordField(label: "Password", text: $password, revealed: $revealPassword)
                        }
                        Button("Forgot Password?") { store.accountProblem = nil; mode = .forgot }
                            .buttonStyle(.plain)
                            .font(theme.type.secondaryText.weight(.medium))
                            .foregroundStyle(Color(theme.accent))
                    }

                    if let problem = store.accountProblem {
                        Text(problem).font(theme.type.secondaryText).foregroundStyle(Color(theme.alert))
                    }

                    HStack(spacing: 12) {
                        Button("Cancel") {
                            store.cancelPairingJoin()
                            close()
                        }
                        .buttonStyle(ActionButton(primary: false))
                        Spacer()
                        Button(store.accountBusy ? "Signing In…" : store.signInButtonTitle) {
                            Task { if await store.signIn(username: username, password: password) { close() } }
                        }
                        .buttonStyle(ActionButton(primary: true))
                        .keyboardShortcut(.defaultAction)
                        .disabled(store.accountBusy || username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || password.isEmpty)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        if store.pairingJoinInFlight {
                            HStack(spacing: 12) {
                                ProgressView().controlSize(.small)
                                Text("Waiting for approval on your other device…")
                                    .font(theme.type.control)
                                    .foregroundStyle(Color(theme.secondary))
                            }
                            .padding(.vertical, 8)
                        } else {
                            Text("Open Settings → Devices → Add a Device on your other device, then paste the pairing link here.")
                                .font(theme.type.secondaryText)
                                .foregroundStyle(Color(theme.secondary))
                                .fixedSize(horizontal: false, vertical: true)
                            MacRoundedInput(label: "Paste pairing link", text: $pairingURL, contentType: .URL)
                                .onSubmit(connect)
                                .onChange(of: pairingURL) { _, text in
                                    if ChatStore.isWhole(text) { connect() }
                                }
                        }
                        if let problem = store.accountProblem {
                            Text(problem).font(theme.type.secondaryText).foregroundStyle(Color(theme.alert))
                        }
                    }
                    HStack(spacing: 12) {
                        Button("Cancel") {
                            store.cancelPairingJoin()
                            close()
                        }
                        .buttonStyle(ActionButton(primary: false))
                        Spacer()
                        Button(store.pairingJoinInFlight ? "Waiting…" : store.signInButtonTitle) {
                            connect()
                        }
                        .buttonStyle(ActionButton(primary: true))
                        .keyboardShortcut(.defaultAction)
                        .disabled(store.pairingJoinInFlight || store.accountBusy || pairingURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
        }
        .padding(24)
        .frame(width: theme.type.sheetWidth)
        .background(Color(theme.page))
        .onChange(of: mode) { old, new in
            store.accountProblem = nil
            if old == .pair && new != .pair {
                store.cancelPairingJoin()
            }
        }
        .onDisappear {
            store.cancelPairingJoin()
        }
    }

    private func connect() {
        let link = pairingURL
        guard !link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if PairingLink.extract(from: link) == nil, let joinLink = ChatStore.link(in: link) {
            pairingURL = ""
            store.cancelPairingJoin()
            store.accountProblem = nil
            close()
            openWindow(id: "main")
            Task { await store.open(link: joinLink) }
            return
        }
        Task {
            if await store.joinWithPairing(url: link) { close() }
        }
    }
}

// MARK: - Add a Device Sheet (QR Code + Approval)

public struct AddDeviceSheet: View {
    @Environment(\.theme) private var theme
    @Bindable var store: ChatStore
    let close: () -> Void

    @State private var copied = false
    @State private var startedHere = false

    public init(store: ChatStore, close: @escaping () -> Void) {
        self.store = store
        self.close = close
    }

    public var body: some View {
        VStack(spacing: 20) {
            HStack {
                Text("Add a Device")
                    .font(theme.type.panelTitle)
                    .foregroundStyle(Color(theme.ink))
                Spacer()
                ToolButton("Close", symbol: "xmark") {
                    store.cancelPairing()
                    close()
                }
                .keyboardShortcut(.cancelAction)
            }

            if let status = store.pairingStatus, status.state == "requested", let session = store.activePairing {
                VStack(spacing: 16) {
                    Image(systemName: status.symbolName)
                        .font(theme.type.screenTitle)
                        .foregroundStyle(Color(theme.accent))
                    Text("Approve \(status.displayDeviceName)?")
                        .font(theme.type.heading)
                        .foregroundStyle(Color(theme.ink))
                    Text("This will give \(status.displayDeviceName) access to all your chats on @\(store.account.username ?? "").")
                        .font(theme.type.secondaryText)
                        .foregroundStyle(Color(theme.secondary))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 12) {
                        Button("Cancel") {
                            store.cancelPairing()
                            close()
                        }
                        .buttonStyle(ActionButton(primary: false))
                        Button(store.accountBusy ? "Approving…" : "Approve") {
                            Task {
                                if await store.approvePairing(id: session.id) {
                                    store.cancelPairing()
                                    close()
                                }
                            }
                        }
                        .buttonStyle(ActionButton(primary: true))
                        .keyboardShortcut(.defaultAction)
                        .disabled(store.accountBusy)
                    }
                }
                .padding(.vertical, 12)
            } else if let session = store.activePairing {
                VStack(spacing: 16) {
                    QRCodeView(text: session.url, size: 188)
                    Text("On your other device, choose I Already Use Hilltop, then scan this code or paste the pairing link.")
                        .font(theme.type.secondaryText)
                        .foregroundStyle(Color(theme.secondary))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 12) {
                        Button(copied ? "Copied" : "Copy Pairing Link") {
                            Clipboard.copy(session.url)
                            copied = true
                        }
                        .buttonStyle(ActionButton(primary: false))
                        Button("Done") {
                            store.cancelPairing()
                            close()
                        }
                        .buttonStyle(ActionButton(primary: true))
                    }
                }
            } else if let problem = store.accountProblem {
                Text(problem)
                    .font(theme.type.control)
                    .foregroundStyle(Color(theme.alert))
                    .multilineTextAlignment(.center)
                Button("Try Again") { Task { _ = await store.startPairing() } }
                    .buttonStyle(ActionButton(primary: true))
            } else {
                ProgressView()
                    .controlSize(.regular)
                    .padding(.vertical, 48)
            }

            if let problem = store.accountProblem, store.activePairing != nil {
                Text(problem)
                    .font(theme.type.secondaryText)
                    .foregroundStyle(Color(theme.alert))
            }
        }
        .padding(24)
        .frame(width: theme.type.sheetWidth)
        .background(Color(theme.page))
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
            if startedHere {
                store.cancelPairing()
            }
        }
    }
}

// MARK: - Remove Device Sheet

public struct RemoveDeviceSheet: View {
    @Environment(\.theme) private var theme
    @Bindable var store: ChatStore
    let device: DeviceInfo
    let close: () -> Void

    @State private var password = ""
    @State private var revealPassword = false
    @State private var changePassword = false
    @State private var newPassword = ""
    @State private var revealNewPassword = false

    public init(store: ChatStore, device: DeviceInfo, close: @escaping () -> Void) {
        self.store = store
        self.device = device
        self.close = close
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Text("Remove \(device.displayName)?")
                    .font(theme.type.panelTitle)
                    .foregroundStyle(Color(theme.ink))
                Spacer()
                ToolButton("Close", symbol: "xmark", action: close)
                    .keyboardShortcut(.cancelAction)
            }

            Text("Its chats will be deleted from \(device.displayName) and it will be signed out right away.")
                .font(theme.type.control)
                .foregroundStyle(Color(theme.secondary))
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 8) {
                Text("Your password").font(theme.type.secondaryText.weight(.medium)).foregroundStyle(Color(theme.secondary))
                MacPasswordField(label: "Password", text: $password, revealed: $revealPassword)
            }

            VStack(alignment: .leading, spacing: 12) {
                Toggle("Also change my password", isOn: $changePassword)
                    .font(theme.type.control)
                    .foregroundStyle(Color(theme.ink))
                Text("Suggested if \(device.displayName) was lost or stolen.")
                    .font(theme.type.secondaryText)
                    .foregroundStyle(Color(theme.secondary))
                if changePassword {
                    MacPasswordField(label: "New password", text: $newPassword, revealed: $revealNewPassword, contentType: .newPassword, onGenerate: {})
                }
            }

            if let problem = store.accountProblem {
                Text(problem)
                    .font(theme.type.secondaryText)
                    .foregroundStyle(Color(theme.alert))
            }

            HStack(spacing: 12) {
                Button("Cancel", action: close)
                    .buttonStyle(ActionButton(primary: false))
                Spacer()
                let canRemove = !store.accountBusy && !password.isEmpty && (!changePassword || !newPassword.isEmpty)
                Button(role: .destructive) {
                    Task {
                        let np = changePassword ? newPassword : nil
                        if await store.removeDevice(id: device.id, password: password, newPassword: np) {
                            close()
                        }
                    }
                } label: {
                    Text(store.accountBusy ? "Removing…" : "Remove Device")
                }
                .buttonStyle(ActionButton())
                .disabled(!canRemove)
            }
        }
        .padding(24)
        .frame(width: theme.type.sheetWidth)
        .background(Color(theme.page))
    }
}

// MARK: - Change Password Sheet

public struct ChangePasswordSheet: View {
    @Environment(\.theme) private var theme
    @Bindable var store: ChatStore
    let close: () -> Void

    @State private var current = ""
    @State private var revealCurrent = false
    @State private var next = ""
    @State private var revealNext = false

    public init(store: ChatStore, close: @escaping () -> Void) {
        self.store = store
        self.close = close
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Text("Change Password")
                    .font(theme.type.panelTitle)
                    .foregroundStyle(Color(theme.ink))
                Spacer()
                ToolButton("Close", symbol: "xmark", action: close)
                    .keyboardShortcut(.cancelAction)
            }

            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Current password").font(theme.type.secondaryText.weight(.medium)).foregroundStyle(Color(theme.secondary))
                    MacPasswordField(label: "Current password", text: $current, revealed: $revealCurrent)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("New password").font(theme.type.secondaryText.weight(.medium)).foregroundStyle(Color(theme.secondary))
                    MacPasswordField(label: "New password", text: $next, revealed: $revealNext, contentType: .newPassword, onGenerate: {})
                }
            }

            if let problem = store.accountProblem {
                Text(problem).font(theme.type.secondaryText).foregroundStyle(Color(theme.alert))
            }

            HStack(spacing: 12) {
                Button("Cancel", action: close)
                    .buttonStyle(ActionButton(primary: false))
                Spacer()
                Button(store.accountBusy ? "Saving…" : "Change Password") {
                    Task { if await store.changePassword(current: current, new: next) { close() } }
                }
                .buttonStyle(ActionButton(primary: true))
                .keyboardShortcut(.defaultAction)
                .disabled(store.accountBusy || current.isEmpty || next.isEmpty)
            }
        }
        .padding(24)
        .frame(width: theme.type.sheetWidth)
        .background(Color(theme.page))
    }
}

// MARK: - Delete Account Sheet

public struct DeleteAccountSheet: View {
    @Environment(\.theme) private var theme
    @Bindable var store: ChatStore
    let close: () -> Void

    @State private var password = ""
    @State private var revealPassword = false

    public init(store: ChatStore, close: @escaping () -> Void) {
        self.store = store
        self.close = close
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Text("Delete Account?")
                    .font(theme.type.panelTitle)
                    .foregroundStyle(Color(theme.ink))
                Spacer()
                ToolButton("Close", symbol: "xmark", action: close)
                    .keyboardShortcut(.cancelAction)
            }

            Text("Deleting your account permanently removes your username, recovery email, and synced device list from the server and clears chats on this Mac. Other people’s chats stay intact.")
                .font(theme.type.control)
                .foregroundStyle(Color(theme.secondary))
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 8) {
                Text("Your password").font(theme.type.secondaryText.weight(.medium)).foregroundStyle(Color(theme.secondary))
                MacPasswordField(label: "Password", text: $password, revealed: $revealPassword, contentType: .password)
            }

            if let problem = store.accountProblem {
                Text(problem)
                    .font(theme.type.secondaryText)
                    .foregroundStyle(Color(theme.alert))
            }

            HStack(spacing: 12) {
                Button("Cancel", action: close)
                    .buttonStyle(ActionButton(primary: false))
                Spacer()
                let canDelete = !store.accountBusy && !password.isEmpty
                Button(role: .destructive) {
                    Task {
                        if await store.deleteAccount(password: password) {
                            close()
                        }
                    }
                } label: {
                    Text(store.accountBusy ? "Deleting…" : "Delete Account")
                }
                .buttonStyle(ActionButton())
                .disabled(!canDelete)
            }
        }
        .padding(24)
        .frame(width: theme.type.sheetWidth)
        .background(Color(theme.page))
    }
}

// MARK: - Recovery Email Sheet

public struct RecoveryEmailSheet: View {
    @Environment(\.theme) private var theme
    @Bindable var store: ChatStore
    let close: () -> Void

    @State private var email = ""
    @State private var code = ""
    @State private var awaitingCode = false

    public init(store: ChatStore, close: @escaping () -> Void) {
        self.store = store
        self.close = close
        _email = State(initialValue: store.emailStatus?.email ?? "")
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Text(awaitingCode ? "Confirm Email" : "Recovery Email")
                    .font(theme.type.panelTitle)
                    .foregroundStyle(Color(theme.ink))
                Spacer()
                ToolButton("Close", symbol: "xmark", action: close)
                    .keyboardShortcut(.cancelAction)
            }

            if awaitingCode {
                Text("Enter the 6\u{2011}digit code sent to \(email).")
                    .font(theme.type.control)
                    .foregroundStyle(Color(theme.secondary))
                MacRoundedInput(label: "6\u{2011}digit code", text: $code, contentType: .oneTimeCode)
                if let problem = store.accountProblem {
                    Text(problem).font(theme.type.secondaryText).foregroundStyle(Color(theme.alert))
                }
                HStack(spacing: 12) {
                    Button("Back") { awaitingCode = false; store.accountProblem = nil }
                        .buttonStyle(ActionButton(primary: false))
                    Spacer()
                    Button(store.accountBusy ? "Checking…" : "Confirm Email") {
                        Task { if await store.confirmEmail(email, code: code) { close() } }
                    }
                    .buttonStyle(ActionButton(primary: true))
                    .keyboardShortcut(.defaultAction)
                    .disabled(store.accountBusy || code.trimmingCharacters(in: .whitespacesAndNewlines).count != 6)
                }
            } else {
                Text("Add an email to recover your chats if you forget your password. Skip it if you only want your devices and password to hold the key.")
                    .font(theme.type.secondaryText)
                    .foregroundStyle(Color(theme.secondary))
                    .fixedSize(horizontal: false, vertical: true)
                MacRoundedInput(label: "robin@example.org", text: $email, contentType: .emailAddress)
                if let problem = store.accountProblem {
                    Text(problem).font(theme.type.secondaryText).foregroundStyle(Color(theme.alert))
                }
                HStack(spacing: 12) {
                    if let current = store.emailStatus?.email, !current.isEmpty {
                        Button("Remove Email") {
                            Task { if await store.removeEmail() { close() } }
                        }
                        .buttonStyle(ActionButton(primary: false))
                    } else {
                        Button("Cancel", action: close)
                            .buttonStyle(ActionButton(primary: false))
                    }
                    Spacer()
                    Button(store.accountBusy ? "Sending…" : "Send Code") {
                        Task { if await store.startAddEmail(email) { awaitingCode = true } }
                    }
                    .buttonStyle(ActionButton(primary: true))
                    .keyboardShortcut(.defaultAction)
                    .disabled(store.accountBusy || !email.trimmingCharacters(in: .whitespacesAndNewlines).contains("@"))
                }
            }
        }
        .padding(24)
        .frame(width: theme.type.sheetWidth)
        .background(Color(theme.page))
    }
}

// MARK: - Forgot Password Reusable Form

struct ForgotPasswordContent: View {
    @Environment(\.theme) private var theme
    @Bindable var store: ChatStore
    let onDone: () -> Void
    let onCancel: () -> Void

    @State private var identifier = ""
    @State private var code = ""
    @State private var newPassword = ""
    @State private var revealPassword = false
    @State private var codeSent = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if codeSent {
                Text("If that account has a recovery email, a 6\u{2011}digit code is on its way.")
                    .font(theme.type.secondaryText)
                    .foregroundStyle(Color(theme.secondary))
                    .fixedSize(horizontal: false, vertical: true)
                MacRoundedInput(label: "6\u{2011}digit code", text: $code, contentType: .oneTimeCode)
                MacPasswordField(label: "New password", text: $newPassword, revealed: $revealPassword, contentType: .newPassword, onGenerate: {})
            } else {
                Text("Enter your username or email to get a 6\u{2011}digit reset code.")
                    .font(theme.type.secondaryText)
                    .foregroundStyle(Color(theme.secondary))
                    .fixedSize(horizontal: false, vertical: true)
                MacRoundedInput(label: "Username or email", text: $identifier)
            }
            Text(ChatStore.stillSignedIn)
                .font(theme.type.secondaryText)
                .foregroundStyle(Color(theme.secondary))
                .fixedSize(horizontal: false, vertical: true)

            if let problem = store.accountProblem {
                Text(problem).font(theme.type.secondaryText).foregroundStyle(Color(theme.alert))
            }

            HStack(spacing: 12) {
                Button("Back") {
                    if codeSent { codeSent = false } else { onCancel() }
                    store.accountProblem = nil
                }
                .buttonStyle(ActionButton(primary: false))
                Spacer()
                if codeSent {
                    Button(store.accountBusy ? "Resetting…" : "Reset Password") {
                        Task {
                            if await store.finishPasswordReset(identifier: identifier, code: code, newPassword: newPassword) {
                                onDone()
                            }
                        }
                    }
                    .buttonStyle(ActionButton(primary: true))
                    .keyboardShortcut(.defaultAction)
                    .disabled(store.accountBusy || code.trimmingCharacters(in: .whitespacesAndNewlines).count != 6 || newPassword.isEmpty)
                } else {
                    Button(store.accountBusy ? "Sending…" : "Send Code") {
                        Task { if await store.startPasswordReset(identifier: identifier) { codeSent = true } }
                    }
                    .buttonStyle(ActionButton(primary: true))
                    .keyboardShortcut(.defaultAction)
                    .disabled(store.accountBusy || identifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
#endif
