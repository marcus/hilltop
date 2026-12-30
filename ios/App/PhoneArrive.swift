import SwiftUI

/// Starting a chat, or joining one with a link, under the open sky.
struct Arrive: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.theme) private var theme
    @Environment(\.motion) private var motion
    @Bindable var store: ChatStore
    @State private var showingSettings = false
    @State private var pendingJoinLink: String?
    @State private var resetCodeSent = false

    var body: some View {
        ZStack(alignment: .top) {
            // It stays where it is when the keyboard comes up.
            Valley(dark: scheme == .dark).ignoresSafeArea()
            ScrollView {
                VStack(spacing: 0) {
                    if let joining = store.joining {
                        Join(store: store, joining: joining)
                    } else if let mode = store.arrivalMode, store.isNew {
                        PhoneAlreadyUse(store: store, mode: mode, resetCodeSent: $resetCodeSent)
                    } else {
                        Start(store: store)
                    }
                }
                .frame(maxWidth: 380).padding(.horizontal, 28).padding(.top, store.isNew ? 56 : 72).padding(.bottom, 24).frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize).scrollDismissesKeyboard(.interactively)
        }
        .overlay(alignment: .topLeading) {
            if store.joining == nil, store.isNew, let mode = store.arrivalMode, mode != .menu {
                Button("Back", systemImage: "chevron.left") {
                    store.cancelPairingJoin()
                    store.accountProblem = nil
                    if mode == .forgotPassword, resetCodeSent {
                        resetCodeSent = false
                    } else {
                        store.arrivalMode = .menu
                    }
                }
                .labelStyle(.iconOnly).font(.button).buttonBorderShape(.circle).controlSize(.large).modifier(FloatingButton(round: true)).padding(16)
            }
        }
        .overlay(alignment: .topTrailing) {
            if store.joining != nil || store.arrivalMode != nil || !store.isNew {
                Button("Close", systemImage: "xmark") {
                    store.cancelPairingJoin()
                    store.joining = nil
                    store.arrivalMode = nil
                    store.accountProblem = nil
                    store.starting = false
                    resetCodeSent = false
                }
                .labelStyle(.iconOnly).font(.button).buttonBorderShape(.circle).controlSize(.large).modifier(FloatingButton(round: true)).padding(16)
            } else if store.isSignedIn && store.isNew {
                Button("Settings", systemImage: "gearshape") {
                    showingSettings = true
                }
                .labelStyle(.iconOnly).font(.button).buttonBorderShape(.circle).controlSize(.large).modifier(FloatingButton(round: true)).padding(16)
            }
        }
        .sheet(isPresented: $showingSettings, onDismiss: {
            guard let link = pendingJoinLink else { return }
            pendingJoinLink = nil
            Task { await store.open(link: link) }
        }) {
            PhoneSettings(store: store) { link in
                pendingJoinLink = link
                showingSettings = false
            }
        }
        .onChange(of: store.arrivalMode) { _, mode in
            if mode != .forgotPassword { resetCodeSent = false }
        }
        .animation(motion.quick, value: store.joining?.invitation)
        .animation(motion.quick, value: store.joining == nil)
        .animation(motion.quick, value: store.arrivalMode)
    }
}

private struct Welcome<Content: View>: View {
    @Environment(\.theme) private var theme
    let title: String
    var face: String?
    var problem: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 20) {
            if let face { MemberIcon(name: face, kind: .person, size: 72) }
            Text(title).font(.screenTitle).foregroundStyle(Color(theme.ink)).multilineTextAlignment(.center).accessibilityAddTraits(.isHeader)
            VStack(spacing: 12) { content }
            if let problem { Text(problem).font(.secondaryText).foregroundStyle(Color(theme.alert)).multilineTextAlignment(.center) }
        }
    }
}

private struct Entry: View {
    @Environment(\.theme) private var theme
    let label: String
    @Binding var text: String
    var icon: String?, picture: String?
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 10) {
            if let icon { MemberIcon(name: icon, kind: .person, size: 36, picture: picture) }
            TextField(label, text: $text, prompt: Text(label).foregroundStyle(Color(theme.secondary))).foregroundStyle(Color(theme.ink)).focused($focused)
        }
        .padding(.leading, icon == nil ? 20 : 7).padding(.trailing, 16).frame(minHeight: 50)
        .modifier(FieldSurface(focused: focused)).onTapGesture { focused = true }
    }
}

private struct Proceed: View {
    @Environment(\.theme) private var theme
    let title: String, ready: Bool, action: () -> Void
    var body: some View {
        // Solid, because glass takes on the painting's colors and leaves the words hard to read.
        Button(action: action) {
            Text(title).fontWeight(.semibold).foregroundStyle(Color(ready ? theme.onButton : theme.secondary)).frame(maxWidth: .infinity, minHeight: 50)
                .background(Color(ready ? theme.button : theme.control), in: Capsule()).contentShape(Capsule())
        }.buttonStyle(PressFeedback()).disabled(!ready)
    }
}

private struct Start: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.theme) private var theme
    @Bindable var store: ChatStore
    private enum Field { case name, title }
    @FocusState private var focus: Field?
    @State private var asksName = false
    @State private var asksTitle = false
    private var named: Bool { !store.keep.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        Welcome(title: store.isNew ? "Welcome to Hilltop" : "New Chat", problem: store.problem) {
            if store.isNew, let notice = store.removalNotice {
                Text(notice)
                    .font(.secondaryText)
                    .foregroundStyle(Color(theme.secondary))
                    .multilineTextAlignment(.center)
                    .padding(.bottom, 4)
            }
            if store.isNew { ForEach(store.invitations) { InvitationRow(store: store, invitation: $0).padding(.bottom, 8) } }
            if asksName {
                Entry(label: "Your name", text: $store.keep.name, icon: store.usualIcon(), picture: store.profile.picture)
                    .textContentType(.givenName).textInputAutocapitalization(.words).submitLabel(.go).focused($focus, equals: .name).onSubmit(start)
            }
            if asksTitle { Entry(label: "Chat name (optional)", text: $store.keep.newTitle).submitLabel(.go).focused($focus, equals: .title).onSubmit(start) }
            Proceed(title: "Start Chat", ready: named && !store.isStarting, action: start)
            Button {
                store.joining = .init(link: "")
            } label: {
                Text("Have a link? Join a chat").font(.button).frame(minHeight: 44).contentShape(Rectangle())
            }
            .foregroundStyle(Color(scheme == .dark ? Valley.nightLink : Valley.dayLink))
            if store.isNew && !store.isSignedIn {
                Button {
                    store.accountProblem = nil
                    store.arrivalMode = .menu
                } label: {
                    // Inside the button, so all of it takes a tap.
                    Text("I Already Use Hilltop").font(.button).frame(minHeight: 44).contentShape(Rectangle())
                }
                .foregroundStyle(Color(scheme == .dark ? Valley.nightLink : Valley.dayLink))
            }
        }
        .onAppear {
            asksName = !named || store.isNew
            asksTitle = !store.isNew || !store.keep.newTitle.isEmpty
            if !store.isNew { focus = asksName ? .name : .title }
        }
    }
    private func start() { if named { focus = nil; Task { await store.start() } } }
}

private struct PasswordEntry: View {
    @Environment(\.theme) private var theme
    let label: String
    @Binding var text: String
    @Binding var revealed: Bool
    var contentType: UITextContentType? = .password
    @FocusState private var focused: Bool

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
            .focused($focused)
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
        .padding(.leading, 20).padding(.trailing, 4).frame(minHeight: 50)
        .modifier(FieldSurface(focused: focused)).onTapGesture { focused = true }
    }
}

private struct PhoneAlreadyUse: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.theme) private var theme
    @Bindable var store: ChatStore
    let mode: ArrivalMode
    @Binding var resetCodeSent: Bool

    @State private var pairingInput = ""
    @State private var username = ""
    @State private var password = ""
    @State private var revealPassword = false
    @State private var resetIdentifier = ""
    @State private var resetCode = ""
    @State private var resetPassword = ""
    @State private var revealResetPassword = false

    var body: some View {
        Group {
            switch mode {
            case .menu:
                Welcome(title: "I Already Use Hilltop", problem: store.accountProblem) {
                    Proceed(title: "Scan a QR Code", ready: true) {
                        store.accountProblem = nil
                        store.arrivalMode = .scanQR
                    }
                    Button {
                        store.accountProblem = nil
                        store.arrivalMode = .signIn
                    } label: {
                        Text("Sign In with Password")
                            .fontWeight(.semibold)
                            .foregroundStyle(Color(theme.ink))
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .background(Color(theme.control), in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    Button {
                        store.accountProblem = nil
                        store.arrivalMode = .forgotPassword
                    } label: {
                        Text("Forgot Password?").font(.button).frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .foregroundStyle(Color(scheme == .dark ? Valley.nightLink : Valley.dayLink))
                }
            case .scanQR:
                Welcome(title: "Scan a QR Code", problem: store.accountProblem) {
                    if store.pairingJoinInFlight {
                        VStack(spacing: 12) {
                            ProgressView().controlSize(.large).frame(minHeight: 50)
                            Text("Waiting for approval on your other device…")
                                .font(.control)
                                .foregroundStyle(Color(theme.secondary))
                                .multilineTextAlignment(.center)
                            Button {
                                store.cancelPairingJoin()
                            } label: {
                                Text("Cancel")
                                    .font(.button)
                                    .foregroundStyle(Color(theme.ink))
                                    .padding(.horizontal, 24)
                                    .frame(minHeight: 44)
                                    .background(Color(theme.control), in: Capsule())
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    } else {
                        Text(ChatStore.whereTheCodeIs).font(.secondaryText).foregroundStyle(Color(theme.secondary)).multilineTextAlignment(.center)
                        PhoneQRScanner { scanned in pair(with: scanned) }
                        Entry(label: "Paste pairing link", text: $pairingInput)
                            .textContentType(.URL)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.go)
                            .onSubmit { pair(with: pairingInput) }
                            .onChange(of: pairingInput) { _, text in
                                if PairingLink.isWhole(text) || ChatStore.isWhole(text) { pair(with: text) }
                            }
                        if !pairingInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Proceed(title: "Connect", ready: true) { pair(with: pairingInput) }
                        } else {
                            PasteButton(supportedContentTypes: [.url, .plainText]) { found in
                                Task { @MainActor in
                                    for one in found {
                                        if one.canLoadObject(ofClass: URL.self), let url = await withCheckedContinuation({ done in _ = one.loadObject(ofClass: URL.self) { u, _ in done.resume(returning: u) } }) {
                                            let s = url.absoluteString
                                            pairingInput = s
                                            if !PairingLink.isWhole(s) && !ChatStore.isWhole(s) { pair(with: s) }
                                            return
                                        }
                                        if one.canLoadObject(ofClass: String.self), let s = await withCheckedContinuation({ done in _ = one.loadObject(ofClass: String.self) { s, _ in done.resume(returning: s) } }) {
                                            pairingInput = s
                                            if !PairingLink.isWhole(s) && !ChatStore.isWhole(s) { pair(with: s) }
                                            return
                                        }
                                    }
                                }
                            }
                            .buttonBorderShape(.capsule).controlSize(.large).tint(Color(theme.button))
                        }
                    }
                    Button {
                        store.cancelPairingJoin()
                        store.accountProblem = nil
                        store.arrivalMode = .signIn
                    } label: {
                        Text("Sign In with Password Instead").font(.secondaryText.weight(.medium)).frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .foregroundStyle(Color(scheme == .dark ? Valley.nightLink : Valley.dayLink))
                }
            case .signIn:
                Welcome(title: "Sign In", problem: store.accountProblem) {
                    Entry(label: "Username", text: $username)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    PasswordEntry(label: "Password", text: $password, revealed: $revealPassword)
                    Proceed(title: store.accountBusy ? "Signing In…" : "Sign In",
                            ready: !store.accountBusy && !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !password.isEmpty) {
                        Task { _ = await store.signIn(username: username, password: password) }
                    }
                    Button {
                        store.accountProblem = nil
                        resetIdentifier = username
                        store.arrivalMode = .forgotPassword
                    } label: {
                        Text("Forgot Password?").font(.secondaryText.weight(.medium)).frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .foregroundStyle(Color(scheme == .dark ? Valley.nightLink : Valley.dayLink))
                }
            case .forgotPassword:
                Welcome(title: "Forgot Password", problem: store.accountProblem) {
                    if resetCodeSent {
                        Text("If that account has a recovery email, a 6\u{2011}digit code is on its way.")
                            .font(.secondaryText)
                            .foregroundStyle(Color(theme.secondary))
                            .multilineTextAlignment(.center)
                        Entry(label: "6\u{2011}digit code", text: $resetCode)
                            .keyboardType(.numberPad)
                            .textContentType(.oneTimeCode)
                        PasswordEntry(label: "New password", text: $resetPassword, revealed: $revealResetPassword, contentType: .newPassword)
                        Button {
                            resetPassword = PasswordGenerator.generate()
                            revealResetPassword = true
                        } label: {
                            Text("Make a Strong Password").font(.secondaryText.weight(.medium)).frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .foregroundStyle(Color(scheme == .dark ? Valley.nightLink : Valley.dayLink))
                        Proceed(title: store.accountBusy ? "Resetting…" : "Reset Password",
                                ready: !store.accountBusy && resetCode.trimmingCharacters(in: .whitespacesAndNewlines).count == 6 && !resetPassword.isEmpty) {
                            Task { _ = await store.finishPasswordReset(identifier: resetIdentifier, code: resetCode, newPassword: resetPassword) }
                        }
                        stillSignedIn
                    } else {
                        Text("Enter your username or email to get a 6\u{2011}digit reset code.")
                            .font(.secondaryText)
                            .foregroundStyle(Color(theme.secondary))
                            .multilineTextAlignment(.center)
                        Entry(label: "Username or email", text: $resetIdentifier)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Proceed(title: store.accountBusy ? "Sending…" : "Send Code",
                                ready: !store.accountBusy && !resetIdentifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                            Task { if await store.startPasswordReset(identifier: resetIdentifier) { resetCodeSent = true } }
                        }
                        stillSignedIn
                    }
                }
            }
        }
        .onChange(of: mode) { old, new in
            if old == .scanQR && new != .scanQR {
                store.cancelPairingJoin()
            }
        }
        .onDisappear {
            store.cancelPairingJoin()
        }
    }

    private var stillSignedIn: some View {
        Text(ChatStore.stillSignedIn).font(.secondaryText).foregroundStyle(Color(theme.secondary)).multilineTextAlignment(.center).padding(.top, 4)
    }

    private func pair(with raw: String) {
        guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if PairingLink.extract(from: raw) == nil, let joinLink = ChatStore.link(in: raw) {
            pairingInput = ""
            store.arrivalMode = nil
            store.accountProblem = nil
            Task { await store.open(link: joinLink) }
            return
        }
        Task {
            if await store.joinWithPairing(url: raw) {
                pairingInput = ""
            }
        }
    }
}

private struct Join: View {
    @Environment(\.theme) private var theme
    @Bindable var store: ChatStore
    let joining: ChatStore.Joining
    @State private var pasted = ""
    @FocusState private var focused: Bool
    private var named: Bool { !store.keep.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        if let invitation = joining.invitation {
            let ownDevice = invitation.ownDevice == true
            Welcome(title: invitation.text ?? (ownDevice ? "Open this chat on this device" : "\(invitation.inviter) invited you to a chat"), face: invitation.face, problem: joining.problem) {
                if !ownDevice {
                    Entry(label: "Your name", text: $store.keep.name, icon: joining.icon, picture: store.profile.picture)
                        .textContentType(.givenName).textInputAutocapitalization(.words).submitLabel(.join).focused($focused).onSubmit(join)
                }
                Proceed(
                    title: ownDevice ? (joining.busy ? "Opening…" : "Open Chat") : (joining.busy ? "Joining…" : "Join"),
                    ready: (ownDevice || named) && !joining.busy,
                    action: join
                )
            }
            .task { if !ownDevice && !named { focused = true } }
        } else {
            Welcome(title: "Join with a Link", problem: joining.used ? nil : joining.problem) {
                if joining.busy {
                    ProgressView().controlSize(.large).frame(minHeight: 50).accessibilityLabel("Opening the invitation")
                } else {
                    Entry(label: "Paste your link", text: $pasted).textContentType(.URL).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .submitLabel(.go).focused($focused).onSubmit(open)
                        .onChange(of: pasted) { _, text in if ChatStore.isWhole(text) { open() } }
                    if joining.used, pasted.isEmpty {
                        if let problem = joining.problem { Text(problem).font(.secondaryText).foregroundStyle(Color(theme.alert)).multilineTextAlignment(.center) }
                        // The invitation may have been opened by the same person on another device, who only needs to sign in here.
                        if !store.isSignedIn {
                            Text("Was that you, on another device?").font(.control).foregroundStyle(Color(theme.ink)).multilineTextAlignment(.center).padding(.top, 8)
                            Proceed(title: "I Already Use Hilltop", ready: true) { store.alreadyUse() }
                        }
                    } else if !joining.link.isEmpty, pasted.isEmpty {
                        Proceed(title: "Try Again", ready: true) { Task { await store.open(link: joining.link) } }
                    } else if pasted.isEmpty {
                        // The system's own, so iOS doesn't ask whether Hilltop may look at what was copied.
                        PasteButton(supportedContentTypes: [.url, .plainText]) { found in Task { @MainActor in if let words = await Self.words(in: found) { pasted = words; if !ChatStore.isWhole(words) { open() } } } }
                            .buttonBorderShape(.capsule).controlSize(.large).tint(Color(theme.button))
                    } else { Proceed(title: "Open", ready: true, action: open) }
                }
            }
            // The field makes room for why, and for another link.
            .onChange(of: joining.used) { _, used in if used { pasted = "" } }
        }
    }
    private func join() {
        if joining.invitation?.ownDevice == true || named {
            focused = false
            Task { await store.join() }
        }
    }
    private func open() { let link = pasted; Task { await store.open(link: link) } }

    /// A copied link can come as an address, as words or as both.
    private static func words(in found: [NSItemProvider]) async -> String? {
        for one in found {
            if one.canLoadObject(ofClass: URL.self), let url = await withCheckedContinuation({ done in _ = one.loadObject(ofClass: URL.self) { url, _ in done.resume(returning: url) } }) { return url.absoluteString }
            if one.canLoadObject(ofClass: String.self), let words = await withCheckedContinuation({ done in _ = one.loadObject(ofClass: String.self) { words, _ in done.resume(returning: words) } }) { return words }
        }
        return nil
    }
}
