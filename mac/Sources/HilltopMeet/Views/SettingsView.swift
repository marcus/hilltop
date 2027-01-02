#if os(macOS)
import SwiftUI

/// Hilltop → Settings…
public struct SettingsView: View {
    let store: ChatStore, version: String?
    public init(store: ChatStore, version: String?) { self.store = store; self.version = version }
    public var body: some View { Content(store: store, version: version).modifier(Themed()).environment(\.textStep, store.keep.textStep) }

    private struct Content: View {
        @Bindable var store: ChatStore
        let version: String?
        @State private var glide = WindowHeight.Glide()

        var body: some View {
            TabView(selection: $store.settingsTab) {
                page(.general) { General(store: store) }.tabItem { Label("General", systemImage: "gearshape") }
                page(.notifications) { Notices(store: store) }.tabItem { Label("Notifications", systemImage: "bell") }
                page(.devices) { DevicesPage(store: store) }.tabItem { Label("Devices", systemImage: "laptopcomputer.and.iphone") }
                page(.updates) { Version(store: store, version: version) }.tabItem { Label("Updates", systemImage: "arrow.down.circle") }
            }
        }
        private func page(_ tab: ChatStore.SettingsTab, @ViewBuilder _ content: () -> some View) -> some View {
            SettingsPage(showing: store.settingsTab == tab, glide: glide, content: content).tag(tab)
        }
    }
}

/// One plain page on the window's own background, as tall as what's on it. A very long one scrolls.
private struct SettingsPage<Content: View>: View {
    @Environment(\.theme) private var theme
    @Environment(\.motion) private var motion
    let showing: Bool, glide: WindowHeight.Glide
    @ViewBuilder let content: Content
    @State private var height: CGFloat?
    /// What the screen has room for. A page taller than this scrolls.
    @State private var room = CGFloat.infinity
    private var width: CGFloat { min(720, 540 * max(1, theme.type.chrome)).rounded() }

    var body: some View {
        let scrolls = (height ?? 0) > room
        ScrollView {
            VStack(spacing: 0) { content }.frame(maxWidth: .infinity).padding(.horizontal, 32).padding(.top, 24).padding(.bottom, 28)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        // On its way to a new height the window can be shorter than the page for a moment. That's no reason for a scroll bar.
        .scrollDisabled(!scrolls).scrollIndicators(scrolls ? .automatic : .never)
        .frame(width: width).frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
        .background(WindowHeight(height: showing ? height : nil, width: width, glide: glide, moves: !motion.reduced, room: $room))
        .buttonStyle(SettingsButton()).controlSize(theme.type.chrome > 1.1 ? .extraLarge : .large).font(theme.type.control)
        // Ordinary buttons are the system's gray. Only the one to press next is blue.
        .tint(nil)
    }
}

/// The system's own button. It keeps its words at one size, so they are given ours to grow with Text Size.
struct SettingsButton: PrimitiveButtonStyle {
    @Environment(\.theme) private var theme
    var primary = false

    @ViewBuilder func makeBody(configuration: Configuration) -> some View {
        let button = Button(role: configuration.role, action: configuration.trigger) { configuration.label.font(theme.type.control) }
        if primary { button.buttonStyle(.borderedProminent).tint(Color(theme.button)) } else { button.buttonStyle(.bordered) }
    }
}

/// Gives the window the height of the page in it, with its top edge where it was. SwiftUI makes it wider for larger text,
/// and leaves it wide when the text is small again, so that is done here too. AppKit moves the window and what's in it
/// together. When SwiftUI animates the size instead, the page trails behind the edge.
struct WindowHeight: NSViewRepresentable {
    /// The first height is where the window opens. It glides from then on.
    final class Glide { var opened = false }
    let height: CGFloat?, width: CGFloat, glide: Glide, moves: Bool
    @Binding var room: CGFloat
    func makeNSView(context: Context) -> Sizer { Sizer(glide) }
    func updateNSView(_ view: Sizer, context: Context) {
        view.moves = moves; view.width = width; view.height = height
        view.found = { if room != $0 { room = $0 } }
    }

    final class Sizer: NSView {
        private let glide: Glide
        var moves = true
        /// Told how tall a page can be on this screen.
        var found: (CGFloat) -> Void = { _ in }
        init(_ glide: Glide) { self.glide = glide; super.init(frame: .zero) }
        required init?(coder: NSCoder) { nil }
        var height: CGFloat? { didSet { if height != oldValue { fit() } } }
        var width: CGFloat? { didSet { if width != oldValue { fit() } } }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); fit() }

        private func fit() {
            // A window can't be resized from inside a layout pass.
            DispatchQueue.main.async { [weak self] in
                guard let self, let window, let height else { return }
                window.styleMask.remove(.resizable)
                let extra = window.frame.height - window.contentLayoutRect.height, screen = window.screen?.visibleFrame
                let room = screen.map { $0.height - extra } ?? .infinity
                found(room)
                var frame = window.frame
                frame.size.height = min(height, room) + extra
                frame.size.width = width ?? frame.width
                frame.origin.y = window.frame.maxY - frame.height
                // Low on the screen, it moves up rather than run off the bottom.
                if let screen { frame.origin.y = max(frame.origin.y, screen.minY) }
                defer { glide.opened = true }
                // Even when it's there already: it may be on its way somewhere else.
                if moves, glide.opened {
                    NSAnimationContext.runAnimationGroup {
                        $0.duration = 0.24; $0.timingFunction = CAMediaTimingFunction(name: .default)
                        window.animator().setFrame(frame, display: true)
                    }
                } else { window.setFrame(frame, display: true) }
            }
        }
    }
}

/// What it is at the left, and what it's set to at the right.
struct SettingsRow<Control: View>: View {
    let title: String
    @ViewBuilder let control: Control

    var body: some View {
        HStack(spacing: 12) {
            Text(title).fixedSize()
            Spacer(minLength: 0)
            control
        }
        .frame(minHeight: 28).padding(.vertical, 4)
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

private struct General: View {
    @Environment(\.theme) private var theme
    let store: ChatStore

    var body: some View {
        You(store: store)
        AppearanceChoice(choice: Bindable(store).keep.appearance).padding(.top, 28)
        Group {
            // Once it's on there is nothing left to do here.
            if store.shareMenu == false {
                SettingsRow(title: "Share menu") {
                    Text("Off").foregroundStyle(Color(theme.secondary))
                    Button("Turn On…") { ShareMenu.openSettings() }
                }
                .padding(.top, 24)
            }
        }
        .onAppear(perform: look)
        // You come back from System Settings, where it was just turned on.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in look() }
    }
    private func look() { if let on = ShareMenu.isOn { store.shareMenu = on } }
}

/// Your icon and name, everywhere you are. Press either to change it. One chat's icon can still be changed in its Chat Info.
private struct You: View {
    @Environment(\.theme) private var theme
    @Environment(\.motion) private var motion
    let store: ChatStore
    @State private var choosing = false
    @State private var from: PictureSource?
    @State private var iconProblem: String?
    /// Shown while it's being saved.
    @State private var chosen: String?
    @State private var pointingAtIcon = false
    @State private var pointingAtName = false
    @FocusState private var editing: Bool

    private var name: Binding<String> {
        // A pasted name may come with a line break.
        Binding { store.keep.myName ?? store.profile.name } set: { store.draftMyName($0.replacingOccurrences(of: "\n", with: " ")) }
    }
    private var icon: String { chosen ?? store.knownIcon ?? "" }
    private var picture: String? { chosen == nil ? store.profile.picture : nil }

    var body: some View {
        VStack(spacing: 0) {
            StartsAtRest(resting: store.keep.myName == nil).frame(width: 0, height: 0)
            Button { choosing = true } label: {
                MemberIcon(name: icon, kind: .person, size: 96, picture: picture)
                    .id(picture ?? icon).transition(motion.reduced ? .identity : .scale(scale: 0.8).combined(with: .opacity))
                    .overlay(alignment: .bottom) {
                        // As on your picture in System Settings.
                        Text("Edit").font(theme.type.detail.weight(.medium)).foregroundStyle(Color(theme.onButton))
                            .frame(width: 96, height: 24).background(.black.opacity(0.6)).opacity(pointingAtIcon || choosing ? 1 : 0)
                    }
                    .clipShape(Circle()).contentShape(Circle())
            }
            .buttonStyle(PressFeedback()).onHover { pointingAtIcon = $0 }
            .animation(motion.quick, value: pointingAtIcon).animation(motion.slide, value: picture ?? icon)
            .help("Change Your Icon").accessibilityLabel("Change Your Icon")
            .popover(isPresented: $choosing, arrowEdge: .trailing) {
                IconPicker(choices: .drawn(current: picture == nil ? icon : nil)) { choosing = false; from = $0 } choose: { one in
                    choosing = false; chosen = one
                    Task { iconProblem = await store.setUsualIcon(one); chosen = nil }
                }.modifier(Themed())
            }
            .modifier(ChoosesPicture(from: $from) { file in Task { iconProblem = await store.setUsualPicture(file) } })

            // The words set the size, and the field lies over them, so its outline stays close.
            Text(name.wrappedValue.allSatisfy(\.isWhitespace) ? "Your Name" : name.wrappedValue).font(theme.type.screenTitle).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4).hidden().accessibilityHidden(true)
                .overlay {
                    TextField("", text: name, prompt: Text("Your Name").foregroundStyle(Color(theme.secondary)), axis: .vertical)
                        .textFieldStyle(.plain).labelsHidden().font(theme.type.screenTitle).multilineTextAlignment(.center)
                        .focused($editing).accessibilityLabel("Your Name")
                        .onSubmit { Task { await store.useMyName(); if store.nameProblem == nil { editing = false } } }
                        .onExitCommand { store.draftMyName(nil); editing = false }
                }
                .padding(.horizontal, 12).padding(.vertical, 4)
                .background { shape.fill(Color(theme.control).opacity(pointingAtName && !editing ? 0.7 : 0)) }
                .overlay { shape.strokeBorder(Color(theme.accent), lineWidth: 2).opacity(editing ? 1 : 0) }
                .contentShape(shape).onHover { pointingAtName = $0 }.onTapGesture { editing = true }
                .help("Change Your Name")
                .animation(motion.quick, value: pointingAtName).padding(.top, 8)

            if let problem = store.nameProblem ?? iconProblem {
                Text(problem).font(theme.type.secondaryText).foregroundStyle(Color(theme.alert)).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 8)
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

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 12, style: .continuous) }
    private func finish() { Task { await store.finishMyName() } }
}

/// A window puts the insertion point in its first field when it opens. Your name isn't waiting to be typed.
private struct StartsAtRest: NSViewRepresentable {
    let resting: Bool
    func makeNSView(context: Context) -> Rest { let view = Rest(); view.resting = resting; return view }
    func updateNSView(_ view: Rest, context: Context) {}
    final class Rest: NSView {
        var resting = true
        override var acceptsFirstResponder: Bool { resting }
        override var canBecomeKeyView: Bool { false }
        override func viewDidMoveToWindow() { if resting { window?.initialFirstResponder = self; window?.makeFirstResponder(self) } }
        /// It isn't a stop on the way round. Tab goes on to the first thing on the page that takes the keyboard.
        override func keyDown(with event: NSEvent) {
            guard event.charactersIgnoringModifiers == "\t" || event.charactersIgnoringModifiers == "\u{19}", let window else { return super.keyDown(with: event) }
            resting = false
            if event.modifierFlags.contains(.shift) { window.selectKeyView(preceding: self) } else { window.selectKeyView(following: self) }
        }
    }
}

// MARK: Notifications and updates

private struct Notices: View {
    @Environment(\.theme) private var theme
    let store: ChatStore

    var body: some View {
        if let permission = store.permission {
            SettingsRow(title: "Notifications") {
                Text(permission == .on ? "On" : "Off").foregroundStyle(Color(theme.secondary))
                if permission == .unasked { Button("Turn On") { store.notifier?.ask() } } else { SystemNotices() }
            }
        }
        SettingsRow(title: "Sound") { SoundPicker(title: "Sound", selection: Bindable(store).keep.notificationSound) }
        Text("Set notifications for each chat in Chat Info.").font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary))
            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 12)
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
    @Environment(\.theme) private var theme
    @Environment(\.openWindow) private var openWindow
    let store: ChatStore, version: String?

    var body: some View {
        Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 80, height: 80).accessibilityHidden(true)
        Text(["Hilltop", version].compactMap { $0 }.joined(separator: " ")).font(theme.type.panelTitle).padding(.top, 8)
        Text(store.update.message).font(theme.type.control).foregroundStyle(Color(theme.secondary)).multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 400 * max(1, theme.type.chrome)).padding(.top, 4)
        Group {
            switch store.update {
            case .ready: Button("Restart to Update") { openWindow(id: "main"); store.restartToUpdate() }.buttonStyle(SettingsButton(primary: true))
            case .idle, .current, .failed: Button("Check for Updates") { store.updater?.check() }
            // In the button's place, at its height, so nothing moves.
            case .checking, .downloading: Button("Check for Updates") {}.hidden().overlay { ProgressView().controlSize(.small) }
            case .off, .misplaced: EmptyView()
            }
        }
        .padding(.top, 16)
        Link("Privacy Policy", destination: URL(string: "https://hilltop.opentangle.com/#privacy")!)
            .buttonStyle(.link).font(theme.type.control).padding(.top, 16)
    }
}
#endif
