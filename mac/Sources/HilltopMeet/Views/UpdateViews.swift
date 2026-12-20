import SwiftUI

/// At the foot of the list. It waits there and never takes the keyboard.
struct UpdateNote: View {
    @Environment(\.theme) private var theme
    let store: ChatStore

    var body: some View {
        HStack {
            Text("Update ready").font(theme.type.secondaryText).foregroundStyle(Color(theme.ink))
            Spacer()
            Button("Restart") { store.restartToUpdate() }.buttonStyle(ActionButton(primary: false))
                .help(store.update.message).accessibilityLabel("Restart to update Hilltop")
        }
        .padding(.leading, 18).padding(.trailing, 12).padding(.vertical, 10)
    }
}

#if os(macOS)
public struct UpdateCommands: Commands {
    let store: ChatStore
    public init(store: ChatStore) { self.store = store }
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    public var body: some Commands {
        CommandGroup(after: .appInfo) {
            if store.update.isReady { Button("Restart to Update") { openWindow(id: "main"); store.restartToUpdate() } } else {
                Button("Check for Updates…") { store.settingsTab = .updates; openSettings(); store.updater?.check() }
            }
        }
    }
}
#endif
