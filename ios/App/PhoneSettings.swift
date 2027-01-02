import PhotosUI
import SwiftUI
import UIKit

/// The same choices as on the Mac, in the same order, on one form: you, light or dark, notifications, your devices and the version.
struct PhoneSettings: View {
    @Environment(\.theme) private var theme
    @Environment(\.motion) private var motion
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.colorScheme) private var look
    @Bindable var store: ChatStore
    var onJoinLink: ((String) -> Void)?
    @State private var choosingIcon = false
    @State private var iconProblem: String?
    /// Shown while it's being saved.
    @State private var chosen: String?
    @State private var deviceSheet: PhoneDevicesSection.SheetKind?
    @State private var pendingJoinLink: String?
    @FocusState private var naming: Bool

    private var name: Binding<String> {
        Binding { store.keep.myName ?? store.profile.name } set: { new in
            // A long name takes more than one line, so Return arrives here as a line break. A pasted name may come with one too.
            guard new.contains("\n"), new.filter({ $0 != "\n" }) == name.wrappedValue else { return store.draftMyName(new.replacingOccurrences(of: "\n", with: " ")) }
            // Return also says yes to a name that was waiting. Only leaving the field doesn't.
            naming = false
            Task { await store.useMyName() }
        }
    }
    private var icon: String { chosen ?? store.knownIcon ?? "" }
    private var picture: String? { chosen == nil ? store.profile.picture : nil }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section { yourIcon }.listRowBackground(Color.clear).listRowInsets(EdgeInsets()).listSectionSpacing(16)
                    Section { yourName } footer: { if let problem = store.nameProblem { trouble(problem) } }
                    Section("Appearance") {
                        let choice = Picker("Appearance", selection: $store.keep.appearance) { ForEach(Appearance.allCases, id: \.self) { Text($0.name).tag($0) } }.labelsHidden()
                        // The segments never grow, so very large text gets a list.
                        if type.isAccessibilitySize { choice.pickerStyle(.inline) } else { choice.pickerStyle(.segmented) }
                    }
                    Section {
                        if let permission = store.permission {
                            if permission == .unasked {
                                SettingsRow(title: "Notifications", action: "Turn On") { store.notifier?.ask() }
                            } else {
                                SettingsRow(title: "Notifications", value: permission == .on ? "On" : "Off") { if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) } }
                                    .accessibilityHint("Opens Settings")
                            }
                        }
                        // On an iPad the system's menu keeps the blue it was drawn with when you go from light to dark.
                        SoundPicker(title: "Sound", selection: $store.keep.notificationSound).id(look)
                    } footer: {
                        note("Set notifications for each chat in Chat Info.")
                    }
                    PhoneDevicesSection(store: store, sheet: $deviceSheet)
                    Section {} footer: {
                        VStack(spacing: 0) {
                            Link("Privacy Policy", destination: URL(string: "https://hilltop.opentangle.com/#privacy")!)
                                .font(.secondaryText).foregroundStyle(Color(theme.accent)).frame(minHeight: 44)
                            note("Hilltop \(Self.version)")
                        }.multilineTextAlignment(.center).frame(maxWidth: .infinity)
                    }
                }.listRowBackground(Color(theme.field)).listRowSeparatorTint(Color(theme.outline).opacity(0.5))
            }
            .font(.control).foregroundStyle(Color(theme.ink)).tint(Color(theme.accent))
            .scrollContentBackground(.hidden).background(Color(theme.sidebar)).scrollDismissesKeyboard(.interactively).modifier(SolidEdges(page: Color(theme.sidebar)))
            .contentMargins(.top, 8, for: .scrollContent)
            .navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close Settings", systemImage: "xmark", role: .close) { dismiss() }.tint(Color(theme.ink)) } }
            .navigationDestination(isPresented: $choosingIcon) {
                IconGrid(choices: .drawn(current: picture == nil ? icon : nil)) { file in Task { iconProblem = await store.setUsualPicture(file) } } choose: { one in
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
            case .signIn:
                PhoneSignInSheet(store: store) { link in
                    pendingJoinLink = link
                    deviceSheet = nil
                }
            case .addDevice:
                PhoneAddDeviceSheet(store: store) { link in
                    pendingJoinLink = link
                    deviceSheet = nil
                }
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
        .onChange(of: store.isSignedIn) { was, now in
            if was && !now { deviceSheet = nil }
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
            case "settings-add-new", "settings-name-taken", "settings-name-taken-signin": deviceSheet = .addDevice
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
    private func note(_ words: String) -> some View { Text(words).font(.secondaryText).foregroundStyle(Color(theme.secondary)) }

    private var yourIcon: some View {
        VStack(spacing: 8) {
            Button { choosingIcon = true } label: {
                VStack(spacing: 8) {
                    MemberIcon(name: icon, kind: .person, size: 96, picture: picture)
                        .id(picture ?? icon).transition(motion.reduced ? .identity : .scale(scale: 0.8).combined(with: .opacity))
                    Text("Edit").font(.secondaryText).foregroundStyle(Color(theme.accent))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressFeedback()).animation(motion.slide, value: picture ?? icon)
            .accessibilityLabel("Change Your Icon").accessibilityValue(picture == nil ? IconCatalog.entry(named: icon)?.description ?? "" : "Picture")
            if let iconProblem { trouble(iconProblem).multilineTextAlignment(.center) }
        }
        .frame(maxWidth: .infinity)
    }

    private var yourName: some View {
        TextField("Your Name", text: name, prompt: Text("Your Name").foregroundStyle(Color(theme.secondary)), axis: .vertical)
            .font(.panelTitle).multilineTextAlignment(.center).foregroundStyle(Color(theme.ink)).textContentType(.givenName).textInputAutocapitalization(.words)
            .submitLabel(.done).focused($naming).accessibilityLabel("Your Name")
    }

    private static var version: String {
        let info = Bundle.main.infoDictionary ?? [:]
        return "\(info["CFBundleShortVersionString"] as? String ?? "") (\(info["CFBundleVersion"] as? String ?? ""))"
    }
}

/// One thing you can change: how it stands and an arrow, or the word that starts it.
struct SettingsRow: View {
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var type
    let title: String
    var value = "", action: String?
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 8) {
                LabeledContent(title) {
                    Text(verbatim: action ?? value).foregroundStyle(Color(action == nil ? theme.secondary : theme.accent)).lineLimit(type.isAccessibilitySize ? nil : 1).truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if action == nil { Image(systemName: "chevron.forward").font(.smallSymbol.weight(.semibold)).foregroundStyle(Color(theme.secondary)).accessibilityHidden(true) }
            }
            .contentShape(Rectangle())
        }
        .foregroundStyle(Color(theme.ink))
    }
}

/// Every icon someone can be, with the one they have marked.
struct IconGrid: View {
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    let choices: IconChoices
    /// A picture in place of an icon, as a file made for this.
    let use: (URL) -> Void
    let choose: (String) -> Void
    @State private var picking = false
    @State private var picked: PhotosPickerItem?
    @State private var shooting = false
    @State private var chosen: ChosenPicture?
    @State private var making = false

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                HStack(spacing: 12) {
                    source("Choose Picture", "photo.on.rectangle") { picking = true }
                    if Camera.isHere { source("Take Photo", "camera") { shooting = true } }
                }
                WherePicturesAreMade { source("Create a Picture", PictureMaker.symbol) { making = true } }
            }.padding([.horizontal, .top], 20)
            LazyVGrid(columns: columns, spacing: 12) { IconChoiceButtons(choices: choices, size: choices.shape.isSquare ? 64 : 54) { dismiss(); choose($0) } }.padding(20)
        }
        .background(Color(theme.page)).modifier(SolidEdges(page: Color(theme.page))).navigationTitle(choices.shape.isSquare ? "Group Icon" : "Your Icon").navigationBarTitleDisplayMode(.inline)
        // The system's own picker. Hilltop gets the one you choose and can't see the rest, so iOS has nothing to ask.
        .photosPicker(isPresented: $picking, selection: $picked, matching: .images)
        .onChange(of: picked) {
            guard let item = picked else { return }
            picked = nil; chosen = .data { try await item.loadTransferable(type: Data.self) }
        }
        .modifier(TakesPhoto(isPresented: $shooting) { photo in let data = photo.jpegData(compressionQuality: 0.95); chosen = .data { data } })
        .fullScreenCover(item: $chosen) { PictureCrop(chosen: $0, shape: choices.shape) { dismiss(); use($0) }.modifier(Themed()) }
        .sheet(isPresented: $making) { PictureMaker(shape: choices.shape) { dismiss(); use($0) }.modifier(Themed()) }
    }
    /// The eight colors of a group are two rows, however wide it is here.
    private var columns: [GridItem] { choices.shape.isSquare ? Array(repeating: GridItem(.fixed(72), spacing: 12), count: 4) : [GridItem(.adaptive(minimum: 60), spacing: 12)] }

    private func source(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol).font(.button).foregroundStyle(Color(theme.ink)).frame(maxWidth: .infinity, minHeight: 44)
                .background(Color(theme.control), in: Capsule()).contentShape(Capsule())
        }.buttonStyle(PressFeedback())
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
