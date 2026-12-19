import SwiftUI
import UIKit

/// Light or dark, your name and icon, and notifications.
struct PhoneSettings: View {
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var type
    @Bindable var store: ChatStore
    @State private var iconProblem: String?
    /// Shown while it's being saved.
    @State private var chosen: String?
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
                    PhoneDevicesSection(store: store)
                    if let permission = store.permission {
                        Section {
                            LabeledContent("Notifications", value: permission == .on ? "On" : "Off")
                            if permission == .unasked { Button("Turn On") { store.notifier?.ask() } } else {
                                Button("Open Settings") { if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) } }
                            }
                        }
                    }
                    Section { LabeledContent("Hilltop", value: Self.version) }
                }.listRowBackground(Color(theme.field)).listRowSeparatorTint(Color(theme.outline).opacity(0.5))
            }
            .font(.control).foregroundStyle(Color(theme.ink))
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
        view.style = switch appearance { case .auto: .unspecified; case .light: .light; case .dark: .dark }
    }
    final class Look: UIView {
        var style = UIUserInterfaceStyle.unspecified { didSet { window?.overrideUserInterfaceStyle = style } }
        override func didMoveToWindow() { super.didMoveToWindow(); window?.overrideUserInterfaceStyle = style }
    }
}
