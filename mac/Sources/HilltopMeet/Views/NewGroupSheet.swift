import SwiftUI

/// A new group: its name and who is in it. The people you know come with a press, and anyone else later with a link.
struct NewGroupSheet: View {
    @Environment(\.theme) private var theme
    @Bindable var store: ChatStore
    @FocusState private var naming: Bool

    private var rows: [Tick] { Tick.known(store.known) + Tick.agents(store.agents) }
    private var picked: Binding<[String]> {
        Binding { store.keep.newGroup.people.map { "c/" + $0 } + store.keep.newGroup.agents.map { "a/" + $0 } } set: {
            store.keep.newGroup.people = Tick.ids("c", in: $0); store.keep.newGroup.agents = Tick.ids("a", in: $0)
        }
    }
    private var ready: Bool { !store.keep.newGroup.title.trimmed.isEmpty && !store.isStarting }

    var body: some View {
        let rows = rows
        SmallSheet(title: "New Group", action: store.isStarting ? "Starting…" : "Start Group", ready: ready, act: start, close: { store.starting = false }, problem: store.problem) {
            FormLine("Name") { PlainField(label: "", text: $store.keep.newGroup.title).accessibilityLabel("Group name").focused($naming).onSubmit(start) }
            if !rows.isEmpty || store.isSignedIn {
                VStack(alignment: .leading, spacing: 6) {
                    SheetHeading("Who’s in it?")
                    if !rows.isEmpty { TickRows(rows: rows, label: "Who’s in it?", picked: picked) }
                    if store.isSignedIn { UsernameLine(text: $store.keep.newGroup.username, submit: start) }
                }
            }
            Text(rows.isEmpty && !store.isSignedIn ? "Start it now and send a link." : "Or start it now and send a link.").font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary))
        } beside: {
            Button { store.beginJoining() } label: { Text("Join with a Link").font(theme.type.button).foregroundStyle(Color(theme.accent)).frame(minHeight: 32).contentShape(Rectangle()) }.buttonStyle(.plain)
        }
        .onAppear { naming = true }
    }
    private func start() { if ready { Task { await store.startGroup() } } }
}

/// Someone who isn’t in any chat of yours, by username. Only there once you have a username yourself.
struct UsernameLine: View {
    @Binding var text: String
    let submit: () -> Void
    var body: some View {
        FormLine("Someone else") {
            PlainField(label: "Username", text: $text).autocorrectionDisabled().onSubmit(submit)
                #if os(iOS)
                .textInputAutocapitalization(.never).keyboardType(.asciiCapable)
                #endif
        }
    }
}
