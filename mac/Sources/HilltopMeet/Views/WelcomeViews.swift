import SwiftUI

/// Your name with your icon beside it, as it will look in the chat.
struct NameField: View {
    @Environment(\.theme) private var theme
    @Binding var name: String
    let icon: String
    var onSubmit: () -> Void
    var body: some View {
        HStack(spacing: 10) {
            MemberIcon(name: icon, kind: .person, size: 32)
            TextField("Your name", text: $name, prompt: Text("")).textFieldStyle(.plain).font(.system(size: 16)).foregroundStyle(Color(theme.ink)).onSubmit(onSubmit).accessibilityLabel("Your name")
        }
        .padding(.leading, 6).padding(.trailing, 14).frame(width: 256, height: 44).modifier(FieldOutline())
    }
}

struct FieldOutline: ViewModifier {
    @Environment(\.theme) private var theme
    func body(content: Content) -> some View {
        content.background { Capsule().fill(Color(theme.button)); Capsule().fill(Color(theme.page)).padding(2) }
    }
}

private struct Labeled<Content: View>: View {
    @Environment(\.theme) private var theme
    let label: String
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(label).font(.system(size: 12, weight: .medium)).foregroundStyle(Color(theme.secondary)).padding(.leading, 18).accessibilityHidden(true)
            content
        }
    }
}

private struct Problem: View {
    @Environment(\.theme) private var theme
    let text: String?
    var body: some View {
        if let text { Text(text).font(.system(size: 13)).foregroundStyle(Color(theme.alert)).multilineTextAlignment(.center).frame(maxWidth: 420).padding(.top, 14) }
    }
}

/// What opening a link shows.
struct JoinView: View {
    @Environment(\.theme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Bindable var store: ChatStore
    let joining: ChatStore.Joining
    @State private var pasted = ""
    @FocusState private var focused: Bool

    var body: some View {
        ZStack(alignment: .top) {
            Valley(dark: scheme == .dark, horizon: 0.60)
            VStack(spacing: 0) {
                if let invitation = joining.invitation { invited(invitation) } else if joining.busy {
                    ProgressView().controlSize(.small).padding(.top, 120).accessibilityLabel("Opening the invitation")
                } else { paste }
                Problem(text: joining.problem)
            }.padding(.top, 78).padding(.horizontal, 40).frame(maxWidth: .infinity)
        }
        .overlay(alignment: .topTrailing) { ToolButton("Close", symbol: "xmark") { store.joining = nil }.keyboardShortcut(.cancelAction).padding(14) }
        .task(id: joining.invitation) { focused = true }
    }

    @ViewBuilder private func invited(_ invitation: Invitation) -> some View {
        MemberIcon(name: invitation.inviterIcon ?? "", kind: .person, size: 84).padding(.bottom, 18)
        Text("\(invitation.inviter) invited you to \(invitation.title)")
            .font(.system(size: 26, weight: .semibold)).foregroundStyle(Color(theme.ink)).multilineTextAlignment(.center).padding(.bottom, 24).accessibilityAddTraits(.isHeader)
        Labeled(label: "Your name") {
            HStack(spacing: 10) {
                NameField(name: $store.keep.name, icon: joining.icon) { Task { await store.join() } }.focused($focused)
                Button(joining.busy ? "Joining…" : "Join") { Task { await store.join() } }.buttonStyle(ActionButton(large: true)).keyboardShortcut(.defaultAction)
                    .disabled(joining.busy || store.keep.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    @ViewBuilder private var paste: some View {
        Text("Join with a link").font(.system(size: 26, weight: .semibold)).foregroundStyle(Color(theme.ink)).padding(.top, 60).padding(.bottom, 24).accessibilityAddTraits(.isHeader)
        HStack(spacing: 10) {
            PlainField(label: "Paste your link", text: $pasted).font(.system(size: 15)).focused($focused).onSubmit(open)
                .padding(.horizontal, 18).frame(width: 300, height: 44).modifier(FieldOutline())
            if joining.link.isEmpty || !pasted.isEmpty {
                Button("Open") { open() }.buttonStyle(ActionButton(large: true)).keyboardShortcut(.defaultAction).disabled(pasted.trimmingCharacters(in: .whitespaces).isEmpty)
            } else {
                Button("Try Again") { Task { await store.open(link: joining.link) } }.buttonStyle(ActionButton(large: true)).keyboardShortcut(.defaultAction)
            }
        }
        // A pasted link opens by itself, once all of it is there.
        .onChange(of: pasted) { _, text in if ChatStore.isWhole(text) { open() } }
    }
    private func open() { Task { await store.open(link: pasted) } }
}

/// Starting a chat. On first launch it also asks who you are and offers to open a link.
struct StartView: View {
    @Environment(\.theme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Bindable var store: ChatStore
    private enum Field { case name, title }
    @FocusState private var focus: Field?
    /// Settled when shown, so the field doesn't vanish while you type in it.
    @State private var asksName = false

    var body: some View {
        ZStack(alignment: .top) {
            if store.isNew { Valley(dark: scheme == .dark, horizon: 0.60) } else { Color(theme.page) }
            VStack(spacing: 0) {
                Text(store.isNew ? "Welcome to Hilltop" : "New chat").font(.system(size: 26, weight: .semibold)).foregroundStyle(Color(theme.ink))
                    .padding(.bottom, 24).accessibilityAddTraits(.isHeader)
                VStack(alignment: .leading, spacing: 16) {
                    if asksName {
                        Labeled(label: "Your name") { NameField(name: $store.keep.name, icon: store.usualIcon()) { focus = .title }.focused($focus, equals: .name) }
                    }
                    Labeled(label: "What’s the chat about?") {
                        HStack(spacing: 10) {
                            TextField("What’s the chat about?", text: $store.keep.newTitle, prompt: Text("")).textFieldStyle(.plain).font(.system(size: 16)).foregroundStyle(Color(theme.ink)).accessibilityLabel("What’s the chat about?")
                                .focused($focus, equals: .title).onSubmit { Task { await store.start() } }
                                .padding(.horizontal, 18).frame(width: 256, height: 44).modifier(FieldOutline())
                            Button("Start") { Task { await store.start() } }.buttonStyle(ActionButton(large: true)).keyboardShortcut(.defaultAction).disabled(!ready)
                        }
                    }
                }
                Problem(text: store.problem)
                Button("Have a link? Join a chat") { store.joining = .init(link: "") }.buttonStyle(.plain)
                    .font(.system(size: 13.5, weight: .medium)).foregroundStyle(Color(theme.accent)).padding(.top, 22)
            }.padding(.top, store.isNew ? 84 : 150).frame(maxWidth: .infinity)
        }
        .overlay(alignment: .topTrailing) {
            if !store.isNew { ToolButton("Close", symbol: "xmark") { store.starting = false }.keyboardShortcut(.cancelAction).padding(14) }
        }
        .onAppear { asksName = store.keep.name.isEmpty || store.isNew; focus = store.keep.name.isEmpty ? .name : .title }
    }
    private var ready: Bool {
        !store.isStarting && !store.keep.name.trimmingCharacters(in: .whitespaces).isEmpty && !store.keep.newTitle.trimmingCharacters(in: .whitespaces).isEmpty
    }
}
