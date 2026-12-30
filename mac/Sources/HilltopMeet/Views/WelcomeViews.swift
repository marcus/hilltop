import SwiftUI

/// Keep the form in the sky as the window grows or shrinks.
private struct Welcome<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.theme) private var theme
    let title: String
    var face: String?
    var problem: String?
    @ViewBuilder var content: Content

    private var fieldWidth: CGFloat {
        #if os(macOS)
        288 * max(1, theme.type.chrome)
        #else
        288
        #endif
    }

    var body: some View {
        GeometryReader { frame in
            let compact = frame.size.height < 600
            // On a tall display the hills sit lower. Keep the form centered in the open sky.
            let openSky = max(frame.size.height * (compact ? 0.62 : 0.58), frame.size.height - frame.size.width * 0.35)
            ZStack(alignment: .top) {
                Valley(dark: scheme == .dark)
                ScrollView {
                    VStack(spacing: compact ? 12 : 20) {
                        if let face { MemberIcon(name: face, kind: .person, size: compact ? 52 : 68) }
                        Text(title).font(theme.type.screenTitle).foregroundStyle(Color(theme.ink))
                            .multilineTextAlignment(.center).lineLimit(3).minimumScaleFactor(0.8)
                            .accessibilityAddTraits(.isHeader)
                        VStack(spacing: 12) { content }.frame(maxWidth: fieldWidth)
                        if let problem {
                            Text(problem).font(theme.type.control).foregroundStyle(Color(theme.alert))
                                .multilineTextAlignment(.center).frame(maxWidth: 420)
                        }
                    }
                    .padding(.horizontal, 36)
                    .frame(maxWidth: .infinity, minHeight: openSky)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
    }
}

private struct EntryField: View {
    @Environment(\.theme) private var theme
    let label: String
    @Binding var text: String
    var icon: String?, picture: String?
    #if os(macOS)
    var contentType: NSTextContentType? = nil
    #endif
    @FocusState private var focused: Bool
    var body: some View {
        HStack(spacing: 10) {
            if let icon { MemberIcon(name: icon, kind: .person, size: 32, picture: picture) }
            #if os(macOS)
            PlainField(label: label, text: $text).font(theme.type.screenControl).textContentType(contentType).focused($focused)
            #else
            PlainField(label: label, text: $text).font(theme.type.screenControl).focused($focused)
            #endif
        }
        .padding(.leading, icon == nil ? 18 : 6).padding(.trailing, 16).frame(minHeight: 44)
        .modifier(FieldSurface(focused: focused)).onTapGesture { focused = true }
    }
}

private struct Proceed: View {
    @Environment(\.theme) private var theme
    let title: String
    var ready: Bool
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(theme.type.screenControl.weight(.semibold)).frame(maxWidth: .infinity)
        }
        .controlSize(.extraLarge).modifier(FloatingButton(primary: true, large: true))
        .keyboardShortcut(.defaultAction).disabled(!ready)
    }
}

struct JoinView: View {
    @Bindable var store: ChatStore
    let joining: ChatStore.Joining
    @State private var pasted = ""
    @FocusState private var focused: Bool

    var body: some View {
        Group {
            if let invitation = joining.invitation {
                let ownDevice = invitation.ownDevice == true
                Welcome(title: invitation.text ?? (ownDevice ? "Open this chat on this device" : "\(invitation.inviter) invited you to a chat"), face: invitation.face, problem: joining.problem) {
                    if !ownDevice {
                        EntryField(label: "Your name", text: $store.keep.name, icon: joining.icon, picture: store.profile.picture)
                            .focused($focused).onSubmit(join)
                    }
                    Proceed(
                        title: ownDevice ? (joining.busy ? "Opening…" : "Open Chat") : (joining.busy ? "Joining…" : "Join"),
                        ready: !joining.busy && (ownDevice || !store.keep.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty),
                        action: join
                    )
                }
            } else {
                Welcome(title: "Join with a Link", problem: joining.used ? nil : joining.problem) {
                    if joining.busy {
                        ProgressView().controlSize(.small).accessibilityLabel("Opening the invitation")
                    } else {
                        EntryField(label: "Paste your link", text: $pasted).focused($focused).onSubmit(open)
                            .onChange(of: pasted) { _, text in if ChatStore.isWhole(text) { open() } }
                        if joining.used, pasted.isEmpty {
                            LinkUsed(store: store, problem: joining.problem)
                        } else if joining.link.isEmpty || !pasted.isEmpty {
                            Proceed(title: "Open", ready: !pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, action: open)
                        } else {
                            Proceed(title: "Try Again", ready: true) { Task { await store.open(link: joining.link) } }
                        }
                    }
                }
            }
        }
        .overlay(alignment: .topTrailing) { ToolButton("Close", symbol: "xmark") { store.joining = nil }.keyboardShortcut(.cancelAction).padding(14) }
        .task(id: joining.busy) { focused = !joining.busy }
        // The field makes room for why, and for another link.
        .onChange(of: joining.used) { _, used in if used { pasted = "" } }
    }
    private func join() { Task { await store.join() } }
    private func open() { Task { await store.open(link: pasted) } }
}

/// The invitation may have been opened by the same person on another device, who only needs to sign in here.
private struct LinkUsed: View {
    @Environment(\.theme) private var theme
    let store: ChatStore
    let problem: String?

    var body: some View {
        if let problem {
            Text(problem).font(theme.type.control).foregroundStyle(Color(theme.alert)).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
        if !store.isSignedIn {
            Text("Was that you, on another device?").font(theme.type.control).foregroundStyle(Color(theme.ink)).multilineTextAlignment(.center).padding(.top, 8)
            Proceed(title: "I Already Use Hilltop", ready: true) { store.alreadyUse() }
        }
    }
}

struct StartView: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.theme) private var theme
    @Bindable var store: ChatStore
    private enum Field { case name, title }
    @FocusState private var focus: Field?
    @State private var asksName = false
    @State private var asksTitle = false

    var body: some View {
        Welcome(title: store.isNew ? "Welcome to Hilltop" : "New Chat", problem: store.problem) {
            if store.isNew, let notice = store.removalNotice {
                Text(notice)
                    .font(theme.type.secondaryText)
                    .foregroundStyle(Color(theme.secondary))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 4)
            }
            if store.isNew { ForEach(store.invitations) { InvitationRow(store: store, invitation: $0).padding(.bottom, 8) } }
            if asksName {
                EntryField(label: "Your name", text: $store.keep.name, icon: store.usualIcon(), picture: store.profile.picture)
                    .focused($focus, equals: .name).onSubmit(start)
            }
            if asksTitle {
                EntryField(label: "Chat name (optional)", text: $store.keep.newTitle)
                    .focused($focus, equals: .title).onSubmit(start)
            }
            Proceed(title: "Start Chat", ready: !store.isStarting && !store.keep.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, action: start)
            Button("Have a link? Join a chat") { store.joining = .init(link: "") }
                .buttonStyle(.plain).font(theme.type.button).foregroundStyle(Color(scheme == .dark ? Valley.nightLink : Valley.dayLink)).padding(.top, 6)
            if store.isNew && !store.isSignedIn {
                Button("I Already Use Hilltop") {
                    store.accountProblem = nil
                    store.arrivalMode = .menu
                }
                .buttonStyle(.plain).font(theme.type.button).foregroundStyle(Color(scheme == .dark ? Valley.nightLink : Valley.dayLink))
            }
        }
        .overlay(alignment: .topTrailing) {
            if !store.isNew { ToolButton("Close", symbol: "xmark") { store.starting = false }.keyboardShortcut(.cancelAction).padding(14) }
        }
        .onAppear {
            // Settle the fields once. Keep any draft from an earlier version editable.
            asksName = store.keep.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.isNew
            asksTitle = !store.isNew || !store.keep.newTitle.isEmpty
            focus = asksName ? .name : .title
        }
    }
    private func start() { Task { await store.start() } }
}

#if os(macOS)
private struct PasswordEntryField: View {
    @Environment(\.theme) private var theme
    let label: String
    @Binding var text: String
    @Binding var revealed: Bool
    var contentType: NSTextContentType? = .password
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            PlainField(label: label, text: $text, secure: !revealed)
                .font(theme.type.screenControl)
                .textContentType(contentType)
                .focused($focused)
            Button {
                revealed.toggle()
            } label: {
                Image(systemName: revealed ? "eye.slash" : "eye")
                    .font(theme.type.control)
                    .foregroundStyle(Color(theme.secondary))
            }
            .buttonStyle(.plain)
            .help(revealed ? "Hide Password" : "Show Password")
            .accessibilityLabel(revealed ? "Hide Password" : "Show Password")
        }
        .padding(.leading, 18).padding(.trailing, 12).frame(minHeight: 44)
        .modifier(FieldSurface(focused: focused)).onTapGesture { focused = true }
    }
}

struct AlreadyUseView: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.theme) private var theme
    @Bindable var store: ChatStore
    let mode: ArrivalMode

    @State private var pairingInput = ""
    @State private var username = ""
    @State private var password = ""
    @State private var revealPassword = false
    @State private var resetIdentifier = ""
    @State private var resetCode = ""
    @State private var resetPassword = ""
    @State private var revealResetPassword = false
    @State private var resetCodeSent = false

    var body: some View {
        Group {
            switch mode {
            case .menu:
                Welcome(title: "I Already Use Hilltop", problem: store.accountProblem) {
                    Proceed(title: "Use a Pairing Link", ready: true) {
                        store.accountProblem = nil
                        store.arrivalMode = .scanQR
                    }
                    Button {
                        store.accountProblem = nil
                        store.arrivalMode = .signIn
                    } label: {
                        Text("Sign In with Password")
                            .font(theme.type.screenControl.weight(.medium))
                            .foregroundStyle(Color(theme.ink))
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(Color(theme.control), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    Button("Forgot Password?") {
                        store.accountProblem = nil
                        store.arrivalMode = .forgotPassword
                    }
                    .buttonStyle(.plain)
                    .font(theme.type.button)
                    .foregroundStyle(Color(scheme == .dark ? Valley.nightLink : Valley.dayLink))
                    .padding(.top, 4)
                }
            case .scanQR:
                Welcome(title: "Add This Mac", problem: store.accountProblem) {
                    if store.pairingJoinInFlight {
                        VStack(spacing: 12) {
                            ProgressView().controlSize(.regular)
                            Text("Waiting for approval on your other device…")
                                .font(theme.type.control)
                                .foregroundStyle(Color(theme.secondary))
                                .multilineTextAlignment(.center)
                            Button("Cancel") {
                                store.cancelPairingJoin()
                            }
                            .buttonStyle(ActionButton(primary: false))
                            .padding(.top, 4)
                        }
                        .padding(.vertical, 8)
                    } else {
                        Text(ChatStore.whereTheCodeIs + " Copy its link and paste it here.")
                            .font(theme.type.secondaryText)
                            .foregroundStyle(Color(theme.secondary))
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                        EntryField(label: "Paste pairing link", text: $pairingInput, contentType: .URL)
                            .onSubmit(pair)
                            .onChange(of: pairingInput) { _, text in
                                if PairingLink.isWhole(text) || ChatStore.isWhole(text) { pair() }
                            }
                        Proceed(title: "Connect", ready: !pairingInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, action: pair)
                    }
                    Button("Sign In with Password Instead") {
                        store.cancelPairingJoin()
                        store.accountProblem = nil
                        store.arrivalMode = .signIn
                    }
                    .buttonStyle(.plain)
                    .font(theme.type.secondaryText.weight(.medium))
                    .foregroundStyle(Color(scheme == .dark ? Valley.nightLink : Valley.dayLink))
                    .padding(.top, 4)
                }
            case .signIn:
                Welcome(title: "Sign In", problem: store.accountProblem) {
                    EntryField(label: "Username", text: $username, contentType: .username)
                    PasswordEntryField(label: "Password", text: $password, revealed: $revealPassword, contentType: .password)
                    Proceed(title: store.accountBusy ? "Signing In…" : "Sign In",
                            ready: !store.accountBusy && !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !password.isEmpty,
                            action: signIn)
                    Button("Forgot Password?") {
                        store.accountProblem = nil
                        resetIdentifier = username
                        store.arrivalMode = .forgotPassword
                    }
                    .buttonStyle(.plain)
                    .font(theme.type.secondaryText.weight(.medium))
                    .foregroundStyle(Color(scheme == .dark ? Valley.nightLink : Valley.dayLink))
                    .padding(.top, 4)
                }
            case .forgotPassword:
                Welcome(title: "Forgot Password", problem: store.accountProblem) {
                    if resetCodeSent {
                        Text("If that account has a recovery email, a 6\u{2011}digit code is on its way.")
                            .font(theme.type.secondaryText)
                            .foregroundStyle(Color(theme.secondary))
                            .multilineTextAlignment(.center)
                        EntryField(label: "6\u{2011}digit code", text: $resetCode, contentType: .oneTimeCode)
                        PasswordEntryField(label: "New password", text: $resetPassword, revealed: $revealResetPassword, contentType: .newPassword)
                        Button("Make a Strong Password") {
                            resetPassword = PasswordGenerator.generate()
                            revealResetPassword = true
                        }
                        .buttonStyle(.plain)
                        .font(theme.type.secondaryText.weight(.medium))
                        .foregroundStyle(Color(scheme == .dark ? Valley.nightLink : Valley.dayLink))
                        Proceed(title: store.accountBusy ? "Resetting…" : "Reset Password",
                                ready: !store.accountBusy && resetCode.trimmingCharacters(in: .whitespacesAndNewlines).count == 6 && !resetPassword.isEmpty,
                                action: finishReset)
                        stillSignedIn
                    } else {
                        Text("Enter your username or email to get a 6\u{2011}digit reset code.")
                            .font(theme.type.secondaryText)
                            .foregroundStyle(Color(theme.secondary))
                            .multilineTextAlignment(.center)
                        EntryField(label: "Username or email", text: $resetIdentifier)
                            .onSubmit(startReset)
                        Proceed(title: store.accountBusy ? "Sending…" : "Send Code",
                                ready: !store.accountBusy && !resetIdentifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                                action: startReset)
                        stillSignedIn
                    }
                }
            }
        }
        .overlay(alignment: .topTrailing) {
            ToolButton("Close", symbol: "xmark") {
                store.cancelPairingJoin()
                store.accountProblem = nil
                store.arrivalMode = nil
            }
            .keyboardShortcut(.cancelAction)
            .padding(14)
        }
        .overlay(alignment: .topLeading) {
            if mode != .menu {
                ToolButton("Back", symbol: "chevron.left") {
                    store.cancelPairingJoin()
                    store.accountProblem = nil
                    if mode == .forgotPassword, resetCodeSent {
                        resetCodeSent = false
                    } else {
                        store.arrivalMode = .menu
                    }
                }
                .padding(14)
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
        Text(ChatStore.stillSignedIn)
            .font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary))
            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).padding(.top, 4)
    }

    private func pair() {
        let link = pairingInput
        guard !link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if PairingLink.extract(from: link) == nil, let joinLink = ChatStore.link(in: link) {
            pairingInput = ""
            store.arrivalMode = nil
            store.accountProblem = nil
            Task { await store.open(link: joinLink) }
            return
        }
        Task {
            if await store.joinWithPairing(url: link) {
                pairingInput = ""
            }
        }
    }

    private func signIn() {
        Task { _ = await store.signIn(username: username, password: password) }
    }

    private func startReset() {
        Task { if await store.startPasswordReset(identifier: resetIdentifier) { resetCodeSent = true } }
    }

    private func finishReset() {
        Task { _ = await store.finishPasswordReset(identifier: resetIdentifier, code: resetCode, newPassword: resetPassword) }
    }
}
#endif
