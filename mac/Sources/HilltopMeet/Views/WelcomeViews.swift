import SwiftUI

/// Keep the form in the sky as the window grows or shrinks.
private struct Welcome<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.theme) private var theme
    let title: String
    var face: String?
    var problem: String?
    @ViewBuilder var content: Content

    var body: some View {
        GeometryReader { frame in
            let compact = frame.size.height < 600
            // On a tall display the hills sit lower. Keep the form centered in the open sky.
            let openSky = max(frame.size.height * (compact ? 0.62 : 0.58), frame.size.height - frame.size.width * 0.35)
            ZStack(alignment: .top) {
                Valley(dark: scheme == .dark)
                VStack(spacing: compact ? 14 : 20) {
                    if let face { MemberIcon(name: face, kind: .person, size: compact ? 52 : 68) }
                    Text(title).font(.system(size: 26, weight: .semibold)).foregroundStyle(Color(theme.ink))
                        .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.8)
                        .accessibilityAddTraits(.isHeader)
                    VStack(spacing: 12) { content }.frame(width: 288)
                    if let problem {
                        Text(problem).font(.system(size: 13)).foregroundStyle(Color(theme.alert))
                            .multilineTextAlignment(.center).frame(maxWidth: 420)
                    }
                }
                .padding(.horizontal, 36)
                .frame(maxWidth: .infinity).frame(height: openSky)
            }
        }
    }
}

private struct EntryField: View {
    @Environment(\.theme) private var theme
    let label: String
    @Binding var text: String
    var icon: String?
    @FocusState private var focused: Bool
    var body: some View {
        HStack(spacing: 10) {
            if let icon { MemberIcon(name: icon, kind: .person, size: 32) }
            PlainField(label: label, text: $text).font(.system(size: 15)).focused($focused)
        }
        .padding(.leading, icon == nil ? 18 : 6).padding(.trailing, 16).frame(height: 44)
        .background {
            Capsule().fill(Color(focused ? theme.accent : theme.outline))
            Capsule().fill(Color(theme.field)).padding(focused ? 2 : 1)
        }
        .contentShape(Capsule()).onTapGesture { focused = true }
    }
}

private struct Proceed: View {
    let title: String
    var ready: Bool
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity)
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
                Welcome(title: invitation.text ?? "\(invitation.inviter) invited you to a chat", face: invitation.face, problem: joining.problem) {
                    EntryField(label: "Your name", text: $store.keep.name, icon: joining.icon)
                        .focused($focused).onSubmit(join)
                    Proceed(title: joining.busy ? "Joining…" : "Join", ready: !joining.busy && !store.keep.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, action: join)
                }
            } else {
                Welcome(title: "Join with a link", problem: joining.problem) {
                    if joining.busy {
                        ProgressView().controlSize(.small).accessibilityLabel("Opening the invitation")
                    } else {
                        EntryField(label: "Paste your link", text: $pasted).focused($focused).onSubmit(open)
                            .onChange(of: pasted) { _, text in if ChatStore.isWhole(text) { open() } }
                        if joining.link.isEmpty || !pasted.isEmpty {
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
    }
    private func join() { Task { await store.join() } }
    private func open() { Task { await store.open(link: pasted) } }
}

struct StartView: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var store: ChatStore
    private enum Field { case name, title }
    @FocusState private var focus: Field?
    @State private var asksName = false
    @State private var asksTitle = false

    var body: some View {
        Welcome(title: store.isNew ? "Welcome to Hilltop" : "New chat", problem: store.problem) {
            if asksName {
                EntryField(label: "Your name", text: $store.keep.name, icon: store.usualIcon())
                    .focused($focus, equals: .name).onSubmit(start)
            }
            if asksTitle {
                EntryField(label: "Chat name (optional)", text: $store.keep.newTitle)
                    .focused($focus, equals: .title).onSubmit(start)
            }
            Proceed(title: "Start Chat", ready: !store.isStarting && !store.keep.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, action: start)
            Button("Have a link? Join a chat") { store.joining = .init(link: "") }
                .buttonStyle(.plain).font(.system(size: 13.5, weight: .medium)).foregroundStyle(Color(scheme == .dark ? Valley.nightLink : Valley.dayLink)).padding(.top, 6)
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
