import SwiftUI
import UIKit

/// Light or dark, your name and icon, and notifications.
struct PhoneSettings: View {
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var type
    @Bindable var store: ChatStore
    var onJoinLink: ((String) -> Void)?
    @State private var iconProblem: String?
    /// Shown while it's being saved.
    @State private var chosen: String?
    @State private var deviceSheet: PhoneDevicesSection.SheetKind?
    @State private var pendingJoinLink: String?
    @State private var confirmingSignOut = false
    @FocusState private var naming: Bool
    private enum Page: Hashable { case icons }

    private var name: Binding<String> { Binding { store.keep.myName ?? store.profile.name } set: { store.draftMyName($0) } }
    private var icon: String { chosen ?? store.knownIcon ?? "" }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section {
                        LabeledContent("Name") {
                            TextField("Your name", text: name, prompt: Text("Your name").foregroundStyle(Color(theme.secondary)))
                                .multilineTextAlignment(.trailing).foregroundStyle(Color(theme.ink)).textContentType(.givenName).textInputAutocapitalization(.words)
                                .submitLabel(.done).focused($naming).onSubmit { Task { await store.useMyName() } }
                        }
                        if let problem = store.nameProblem { trouble(problem) }
                        NavigationLink(value: Page.icons) {
                            LabeledContent("Icon") { MemberIcon(name: icon, kind: .person, size: 36) }
                        }.accessibilityLabel("Icon").accessibilityValue(IconCatalog.entry(named: icon)?.description ?? "")
                        if let iconProblem { trouble(iconProblem) }
                    }
                    Section("Appearance") {
                        let choice = Picker("Appearance", selection: $store.keep.appearance) { ForEach(Appearance.allCases, id: \.self) { Text($0.name).tag($0) } }.labelsHidden()
                        // The segments never grow, so very large text gets a list.
                        if type.isAccessibilitySize { choice.pickerStyle(.inline) } else { choice.pickerStyle(.segmented) }
                    }
                    Section {
                        if let permission = store.permission {
                            LabeledContent("Notifications") {
                                Text(permission == .on ? "On" : "Off").foregroundStyle(Color(theme.secondary))
                            }
                            if permission == .unasked {
                                Button("Turn On") { store.notifier?.ask() }.foregroundStyle(Color(theme.accent))
                            } else {
                                Button("Open Settings") { if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) } }
                                    .foregroundStyle(Color(theme.accent))
                            }
                        }
                        SoundPicker(title: "Sound", selection: $store.keep.notificationSound)
                    } footer: {
                        Text("Set notifications for each chat in Chat Info.")
                            .font(.secondaryText).foregroundStyle(Color(theme.secondary))
                    }
                    PhoneDevicesSection(store: store, sheet: $deviceSheet, confirmingSignOut: $confirmingSignOut)
                    Section { LabeledContent("Hilltop", value: Self.version) }
                }.listRowBackground(Color(theme.field)).listRowSeparatorTint(Color(theme.outline).opacity(0.5))
            }
            .font(.control).foregroundStyle(Color(theme.ink)).tint(Color(theme.accent))
            .scrollContentBackground(.hidden).background(Color(theme.sidebar)).scrollDismissesKeyboard(.interactively).modifier(SolidEdges(page: Color(theme.sidebar)))
            .navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close Settings", systemImage: "xmark", role: .close) { dismiss() }.tint(Color(theme.ink)) } }
            .navigationDestination(for: Page.self) { _ in
                IconGrid(current: icon) { one in
                    chosen = one
                    Task { iconProblem = await store.setUsualIcon(one); chosen = nil }
                }
            }
        }
        .task { await store.refreshProfile(); _ = store.usualIcon() }
        .sheet(item: $deviceSheet, onDismiss: {
            guard let link = pendingJoinLink else { return }
            pendingJoinLink = nil
            if let onJoinLink {
                onJoinLink(link)
            } else {
                dismiss()
                Task { await store.open(link: link) }
            }
        }) { kind in
            switch kind {
            case .createAccount:
                PhoneCreateAccountSheet(store: store)
            case .signIn:
                PhoneSignInSheet(store: store) { link in
                    pendingJoinLink = link
                    deviceSheet = nil
                }
            case .addDevice:
                PhoneAddDeviceSheet(store: store)
            case .removeDevice(let device):
                PhoneRemoveDeviceSheet(store: store, device: device)
            case .changePassword:
                PhoneChangePasswordSheet(store: store)
            case .email:
                PhoneRecoveryEmailSheet(store: store)
            case .deleteAccount:
                PhoneDeleteAccountSheet(store: store)
            }
        }
        .confirmationDialog("Sign out of this iPhone?", isPresented: $confirmingSignOut, titleVisibility: .visible) {
            Button("Sign Out", role: .destructive) { Task { _ = await store.signOut() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your chats stay on your other devices and are removed from this iPhone. You don’t need a password, and this works offline.")
        }
        .onChange(of: store.isSignedIn) { was, now in
            if was && !now {
                deviceSheet = nil
                confirmingSignOut = false
            }
        }
        .onChange(of: deviceSheet) { old, new in
            if old != nil && new == nil {
                store.accountProblem = nil
            }
        }
        #if DEBUG
        .task {
            let scene = ProcessInfo.processInfo.environment["HILLTOP_SCENE"] ?? ""
            guard scene.hasPrefix("settings-"), scene != "settings-devices-in", scene != "settings-devices-out" else { return }
            while store.phase == .loading { try? await Task.sleep(for: .milliseconds(20)) }
            try? await Task.sleep(for: .milliseconds(450))
            switch scene {
            case "settings-create-account": deviceSheet = .createAccount
            case "settings-signin-merge": deviceSheet = .signIn
            case "settings-add-qr":
                while store.activePairing == nil { try? await Task.sleep(for: .milliseconds(20)) }
                deviceSheet = .addDevice
            case "settings-add-approve":
                while store.pairingStatus?.state != "requested" { try? await Task.sleep(for: .milliseconds(20)) }
                deviceSheet = .addDevice
            case "settings-remove-device":
                while store.devicesList.isEmpty { try? await Task.sleep(for: .milliseconds(20)) }
                let target = store.devicesList.first { !$0.isCurrent } ?? DeviceInfo(id: "dev-mac", name: "Sam’s Mac", kind: "mac")
                deviceSheet = .removeDevice(target)
            case "settings-change-password":
                while !store.isSignedIn { try? await Task.sleep(for: .milliseconds(20)) }
                deviceSheet = .changePassword
            case "settings-recovery-email":
                while !store.isSignedIn { try? await Task.sleep(for: .milliseconds(20)) }
                deviceSheet = .email
            case "settings-delete-account":
                while !store.isSignedIn { try? await Task.sleep(for: .milliseconds(20)) }
                deviceSheet = .deleteAccount
            default: break
            }
        }
        #endif
        .onAppear { if store.keep.myName != nil { naming = true } }
        .onChange(of: naming) { _, now in if !now { finish() } }
        .onDisappear(perform: finish)
    }

    private func finish() { Task { await store.finishMyName() } }
    private func trouble(_ words: String) -> some View { Text(words).font(.secondaryText).foregroundStyle(Color(theme.alert)) }

    private static var version: String {
        let info = Bundle.main.infoDictionary ?? [:]
        return "\(info["CFBundleShortVersionString"] as? String ?? "") (\(info["CFBundleVersion"] as? String ?? ""))"
    }
}

/// Every icon someone can be, with the one they have marked.
struct IconGrid: View {
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    let current: String?
    /// Others in the chat already have these.
    var taken: Set<String> = []
    let choose: (String) -> Void

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 60), spacing: 12)], spacing: 12) {
                ForEach(IconCatalog.all.filter { $0.kind == .person && !taken.contains($0.name) }) { e in
                    Button { dismiss(); choose(e.name) } label: {
                        MemberIcon(name: e.name, kind: e.kind, size: 54).padding(4).overlay { if e.name == current { Circle().strokeBorder(Color(theme.accent), lineWidth: 3) } }
                    }
                    .buttonStyle(.plain).accessibilityLabel(e.description).accessibilityAddTraits(e.name == current ? .isSelected : [])
                }
            }.padding(20)
        }
        .background(Color(theme.page)).modifier(SolidEdges(page: Color(theme.page))).navigationTitle("Your Icon").navigationBarTitleDisplayMode(.inline)
    }
}

/// Puts the whole window, with its sheets and keyboard, in the light someone chose.
struct Dressed: UIViewRepresentable {
    let appearance: Appearance
    func makeUIView(context: Context) -> Look { Look() }
    func updateUIView(_ view: Look, context: Context) {
        let next: UIUserInterfaceStyle = switch appearance { case .auto: .unspecified; case .light: .light; case .dark: .dark }
        view.set(next)
    }
    final class Look: UIView {
        private var style = UIUserInterfaceStyle.unspecified
        private var mounted = false

        func set(_ next: UIUserInterfaceStyle) {
            let changed = mounted && next != style
            style = next
            apply(animated: changed)
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            mounted = window != nil
            apply(animated: false)
        }

        private func apply(animated: Bool) {
            guard let window else { return }
            let target = style == .unspecified ? (window.windowScene?.traitCollection.userInterfaceStyle ?? .light) : style
            let changed = window.traitCollection.userInterfaceStyle != target
            guard animated, changed, !UIAccessibility.isReduceMotionEnabled else {
                window.overrideUserInterfaceStyle = style
                return
            }
            UIView.transition(with: window, duration: 0.28, options: [.transitionCrossDissolve, .allowUserInteraction]) {
                window.overrideUserInterfaceStyle = self.style
            }
        }
    }
}
