#if os(macOS)
import SwiftUI

/// Hilltop → Settings…
public struct SettingsView: View {
    let store: ChatStore, version: String?
    public init(store: ChatStore, version: String?) { self.store = store; self.version = version }
    public var body: some View { Content(store: store, version: version).modifier(Themed()) }

    private struct Content: View {
        @Environment(\.theme) private var theme
        @Bindable var store: ChatStore
        let version: String?

        private var height: CGFloat {
            let growth = max(0, theme.type.chrome - 1)
            return switch store.settingsTab {
            case .general: 276 + 48 * growth
            case .notifications: 164 + 96 * growth
            case .devices: store.isSignedIn ? min(600, 452 + 208 * growth) : 156 + 112 * growth
            case .updates: (store.update == .misplaced || store.update.isReady ? 136 : 108) + 104 * growth
            }
        }

        var body: some View {
            TabView(selection: $store.settingsTab) {
                Form {
                    Section {
                        LabeledContent("Appearance") { AppearanceChoice(choice: $store.keep.appearance) }
                            .padding(.top, 8).padding(.bottom, 4)
                    }
                    You(store: store)
                }
                .tabItem { Label("General", systemImage: "gearshape") }.tag(ChatStore.SettingsTab.general)

                Form {
                    Section {
                        if let permission = store.permission { Notices(store: store, permission: permission).buttonStyle(ActionButton()) }
                        SoundPicker(title: "Notification Sound", selection: $store.keep.notificationSound)
                    } footer: {
                        Text("Set notifications for each chat in Chat Info.")
                            .font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary))
                    }
                }
                .tabItem { Label("Notifications", systemImage: "bell") }.tag(ChatStore.SettingsTab.notifications)

                Form { DevicesSection(store: store) }
                    .tabItem { Label("Devices", systemImage: "laptopcomputer.and.iphone") }.tag(ChatStore.SettingsTab.devices)

                Form { Section { Version(store: store, version: version).buttonStyle(ActionButton()) } }
                    .tabItem { Label("Updates", systemImage: "arrow.down.circle") }.tag(ChatStore.SettingsTab.updates)
            }
            .formStyle(.grouped).scrollContentBackground(.hidden).background(Color(theme.sidebar))
            .font(theme.type.control).foregroundStyle(Color(theme.ink))
            .frame(width: min(720, 540 * max(1, theme.type.chrome)), height: height)
        }
    }
}

/// A row with a word or two beneath its name, and something to press.
private struct Row<Control: View>: View {
    @Environment(\.theme) private var theme
    let title: String
    var detail: String?
    var problem: String?
    @ViewBuilder let control: Control

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).fixedSize()
                    if let detail { Text(detail).font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary)).fixedSize(horizontal: false, vertical: true) }
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                control
            }
            .frame(minHeight: 32)
            if let problem { Text(problem).font(theme.type.secondaryText).foregroundStyle(Color(theme.alert)).fixedSize(horizontal: false, vertical: true) }
        }
    }
}

// MARK: Appearance

/// Three small windows. The left and right arrow keys move between them.
private struct AppearanceChoice: View {
    @Environment(\.theme) private var theme
    @Binding var choice: Appearance
    @FocusState private var focused: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            ForEach(Appearance.allCases, id: \.self) { each in
                let chosen = each == choice
                VStack(spacing: 8) {
                    AppearancePicture(appearance: each)
                        .overlay { RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color(theme.accent), lineWidth: 2).padding(-4).opacity(chosen ? 1 : 0) }
                    Text(each.name).font(theme.type.secondaryText.weight(chosen ? .semibold : .regular)).foregroundStyle(Color(chosen && focused ? theme.onButton : chosen ? theme.ink : theme.secondary))
                        .padding(.horizontal, 8).padding(.vertical, 2)
                        .background(Color(theme.button).opacity(chosen && focused ? 1 : 0), in: Capsule())
                }
                .contentShape(Rectangle()).onTapGesture { choice = each }
                .accessibilityElement(children: .ignore).accessibilityLabel(each.name)
                .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
                .accessibilityAction { choice = each }
            }
        }
        .focusable(interactions: .edit).focused($focused).focusEffectDisabled()
        .onMoveCommand { way in
            let all = Appearance.allCases, i = all.firstIndex(of: choice)!
            if way == .left { choice = all[max(i - 1, 0)] } else if way == .right { choice = all[min(i + 1, all.count - 1)] }
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Appearance")
    }
}

/// Hilltop's own window, very small. Auto is half of each.
private struct AppearancePicture: View {
    @Environment(\.theme) private var theme
    let appearance: Appearance
    private static let size = CGSize(width: 88, height: 60)

    var body: some View {
        ZStack {
            if appearance != .dark { window(.light) }
            if appearance != .light {
                window(.dark).mask(alignment: .trailing) { Rectangle().frame(width: Self.size.width / (appearance == .auto ? 2 : 1)) }
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .clipShape(shape).overlay { shape.strokeBorder(Color(theme.outline).opacity(0.5), lineWidth: 0.5) }
        .accessibilityHidden(true)
    }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 8, style: .continuous) }

    private func window(_ t: Theme) -> some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 2) { ForEach(0..<3, id: \.self) { _ in Circle().fill(Color(t.outline)).frame(width: 3, height: 3) } }.padding(.leading, 2).padding(.bottom, 3)
                ForEach(0..<3, id: \.self) { i in
                    line(t.secondary, width: [14, 11, 13][i]).padding(3).frame(width: 22, alignment: .leading)
                        .background(i == 0 ? Color(t.selection) : .clear, in: RoundedRectangle(cornerRadius: 3))
                }
                Spacer(minLength: 0)
            }
            .padding(4).frame(width: 30, height: Self.size.height).background(Color(t.sidebar))
            VStack(alignment: .leading, spacing: 5) {
                said("bird-1", .person, t, [30, 22])
                said("sky-5", .agent, t, [26, 33])
                Spacer(minLength: 0)
                Capsule().strokeBorder(Color(t.outline), lineWidth: 0.5).frame(height: 7)
            }
            .padding(6).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(t.page))
        }
    }
    private func said(_ icon: String, _ kind: Member.Kind, _ t: Theme, _ widths: [CGFloat]) -> some View {
        HStack(alignment: .top, spacing: 3) {
            MemberIcon(name: icon, kind: kind, size: 10)
            VStack(alignment: .leading, spacing: 3) { ForEach(widths, id: \.self) { line(t.ink, width: $0) } }.padding(.top, 2)
        }
    }
    private func line(_ color: UInt32, width: CGFloat) -> some View { Capsule().fill(Color(color).opacity(0.7)).frame(width: width, height: 2) }
}

// MARK: You

/// Your name and icon, everywhere you are. One chat's icon can still be changed in its Chat Info.
private struct You: View {
    @Environment(\.theme) private var theme
    let store: ChatStore
    @State private var choosing = false
    @State private var iconProblem: String?
    /// Shown while it's being saved.
    @State private var chosen: String?
    @FocusState private var editing: Bool

    private var name: Binding<String> {
        Binding { store.keep.myName ?? store.profile.name } set: { store.draftMyName($0) }
    }
    private var icon: String { chosen ?? store.knownIcon ?? "" }

    var body: some View {
        Section {
            Row(title: "Name", problem: store.nameProblem) {
                PlainField(label: "Your name", text: name, edge: .trailing, resting: !editing).labelsHidden().focused($editing)
                    .onSubmit { Task { await store.useMyName() } }
                    .onExitCommand { store.draftMyName(nil); editing = false }
                    .frame(maxWidth: .infinity).padding(.leading, 12).layoutPriority(1)
            }
            Row(title: "Icon", problem: iconProblem) {
                Button { choosing = true } label: {
                    HStack(spacing: 8) {
                        MemberIcon(name: icon, kind: .person, size: 32)
                        Image(systemName: "chevron.up.chevron.down").font(theme.type.smallSymbol.weight(.medium)).foregroundStyle(Color(theme.secondary))
                    }.contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("Change Your Icon").accessibilityLabel("Change Your Icon")
                .popover(isPresented: $choosing, arrowEdge: .trailing) {
                    IconPicker(current: icon) { one in
                        choosing = false; chosen = one
                        Task { iconProblem = await store.setUsualIcon(one); chosen = nil }
                    }.modifier(Themed())
                }
            }
        }
        .task(id: store.phase) {
            guard store.phase == .ready else { return }
            await store.refreshProfile()
            _ = store.usualIcon()
        }
        // A name you were still typing when you quit is where you left it.
        .onAppear { if store.keep.myName != nil { editing = true } }
        .onChange(of: editing) { _, now in if !now { finish() } }
        .onDisappear(perform: finish)
    }

    private func finish() { Task { await store.finishMyName() } }
}

// MARK: Notifications and updates

private struct Notices: View {
    let store: ChatStore, permission: NoticePermission

    var body: some View {
        Row(title: "Notifications", detail: permission == .on ? "On" : "Off") {
            if permission == .unasked { Button("Turn On") { store.notifier?.ask() } } else { SystemNotices() }
        }
    }
}

/// The switch for all banners and sounds belongs to the Mac.
struct SystemNotices: View {
    var body: some View {
        Button("Open System Settings") {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(Bundle.main.bundleIdentifier ?? "")")!)
        }
    }
}

/// **Check for Updates…** in the app menu comes here too.
private struct Version: View {
    @Environment(\.openWindow) private var openWindow
    let store: ChatStore, version: String?

    var body: some View {
        Row(title: ["Hilltop", version].compactMap { $0 }.joined(separator: " "), detail: store.update.message) {
            switch store.update {
            case .checking, .downloading: ProgressView().controlSize(.small)
            case .ready: Button("Restart to Update") { openWindow(id: "main"); store.restartToUpdate() }
            case .idle, .current, .failed: Button("Check for Updates") { store.updater?.check() }
            case .off, .misplaced: EmptyView()
            }
        }
    }
}
#endif
