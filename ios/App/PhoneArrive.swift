import SwiftUI

/// Starting a chat, or joining one with a link, under the open sky.
struct Arrive: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.theme) private var theme
    @Environment(\.motion) private var motion
    @Bindable var store: ChatStore

    var body: some View {
        ZStack(alignment: .top) {
            // It stays where it is when the keyboard comes up.
            Valley(dark: scheme == .dark).ignoresSafeArea()
            ScrollView {
                VStack(spacing: 0) {
                    if let joining = store.joining { Join(store: store, joining: joining) } else { Start(store: store) }
                }
                .frame(maxWidth: 380).padding(.horizontal, 28).padding(.top, store.isNew ? 56 : 72).padding(.bottom, 24).frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize).scrollDismissesKeyboard(.interactively)
        }
        .overlay(alignment: .topTrailing) {
            if store.joining != nil || !store.isNew {
                Button("Close", systemImage: "xmark") { store.joining = nil; store.starting = false }
                    .labelStyle(.iconOnly).font(.button).buttonBorderShape(.circle).controlSize(.large).modifier(FloatingButton()).padding(16)
            }
        }
        .animation(motion.quick, value: store.joining?.invitation)
        .animation(motion.quick, value: store.joining == nil)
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
    var icon: String?
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 10) {
            if let icon { MemberIcon(name: icon, kind: .person, size: 36) }
            TextField(label, text: $text, prompt: Text(label).foregroundStyle(Color(theme.secondary))).foregroundStyle(Color(theme.ink)).focused($focused)
        }
        .padding(.leading, icon == nil ? 20 : 7).padding(.trailing, 16).frame(minHeight: 50)
        .background {
            Capsule().fill(Color(focused ? theme.accent : theme.outline))
            Capsule().fill(Color(theme.field)).padding(focused ? 2 : 1)
        }
        .contentShape(Capsule()).onTapGesture { focused = true }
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
        }.buttonStyle(.plain).disabled(!ready)
    }
}

private struct Start: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var store: ChatStore
    private enum Field { case name, title }
    @FocusState private var focus: Field?
    @State private var asksName = false
    @State private var asksTitle = false
    private var named: Bool { !store.keep.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        Welcome(title: store.isNew ? "Welcome to Hilltop" : "New Chat", problem: store.problem) {
            if asksName {
                Entry(label: "Your name", text: $store.keep.name, icon: store.usualIcon())
                    .textContentType(.givenName).textInputAutocapitalization(.words).submitLabel(.go).focused($focus, equals: .name).onSubmit(start)
            }
            if asksTitle { Entry(label: "Chat name (optional)", text: $store.keep.newTitle).submitLabel(.go).focused($focus, equals: .title).onSubmit(start) }
            Proceed(title: "Start Chat", ready: named && !store.isStarting, action: start)
            Button("Have a link? Join a chat") { store.joining = .init(link: "") }
                .font(.button).foregroundStyle(Color(scheme == .dark ? Valley.nightLink : Valley.dayLink)).frame(minHeight: 44)
        }
        .onAppear {
            asksName = !named || store.isNew
            asksTitle = !store.isNew || !store.keep.newTitle.isEmpty
            if !store.isNew { focus = asksName ? .name : .title }
        }
    }
    private func start() { if named { focus = nil; Task { await store.start() } } }
}

private struct Join: View {
    @Bindable var store: ChatStore
    let joining: ChatStore.Joining
    @State private var pasted = ""
    @FocusState private var focused: Bool
    private var named: Bool { !store.keep.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        if let invitation = joining.invitation {
            Welcome(title: invitation.text ?? "\(invitation.inviter) invited you to a chat", face: invitation.face, problem: joining.problem) {
                Entry(label: "Your name", text: $store.keep.name, icon: joining.icon)
                    .textContentType(.givenName).textInputAutocapitalization(.words).submitLabel(.join).focused($focused).onSubmit(join)
                Proceed(title: joining.busy ? "Joining…" : "Join", ready: named && !joining.busy, action: join)
            }
            .task { if !named { focused = true } }
        } else {
            Welcome(title: "Join with a Link", problem: joining.problem) {
                if joining.busy {
                    ProgressView().controlSize(.large).frame(minHeight: 50).accessibilityLabel("Opening the invitation")
                } else {
                    Entry(label: "Paste your link", text: $pasted).textContentType(.URL).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .submitLabel(.go).focused($focused).onSubmit(open)
                        .onChange(of: pasted) { _, text in if ChatStore.isWhole(text) { open() } }
                    if !joining.link.isEmpty, pasted.isEmpty {
                        Proceed(title: "Try Again", ready: true) { Task { await store.open(link: joining.link) } }
                    } else if pasted.isEmpty {
                        // The system's own, so iOS doesn't ask whether Hilltop may look at what was copied.
                        PasteButton(supportedContentTypes: [.url, .plainText]) { found in Task { @MainActor in if let words = await Self.words(in: found) { pasted = words; if !ChatStore.isWhole(words) { open() } } } }
                            .buttonBorderShape(.capsule).controlSize(.large)
                    } else { Proceed(title: "Open", ready: true, action: open) }
                }
            }
        }
    }
    private func join() { if named { focused = false; Task { await store.join() } } }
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
