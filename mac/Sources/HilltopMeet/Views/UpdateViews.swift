import SwiftUI

/// At the foot of the list. It waits there and never takes the keyboard.
struct UpdateNote: View {
    @Environment(\.theme) private var theme
    let store: ChatStore

    var body: some View {
        HStack {
            Text("Update ready").font(.system(size: 12.5)).foregroundStyle(Color(theme.ink))
            Spacer()
            Button("Restart") { store.restartToUpdate() }.buttonStyle(ActionButton(primary: false))
                .help(store.update.message).accessibilityLabel("Restart to update Hilltop")
        }
        .padding(.leading, 18).padding(.trailing, 12).padding(.vertical, 10)
    }
}

/// What **Check for Updates…** shows.
public struct UpdateWindow: View {
    let store: ChatStore
    public init(store: ChatStore) { self.store = store }
    public var body: some View { Content(store: store).modifier(Themed()) }

    private struct Content: View {
        @Environment(\.theme) private var theme
        @Environment(\.openWindow) private var openWindow
        let store: ChatStore

        var body: some View {
            VStack(spacing: 18) {
                Text(store.update.message).font(.system(size: 14)).foregroundStyle(Color(theme.ink))
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                switch store.update {
                case .checking, .downloading: ProgressView().controlSize(.small).frame(height: 32)
                case .ready: Button("Restart") { openWindow(id: "main"); store.restartToUpdate() }.buttonStyle(ActionButton())
                case .failed: Button("Try Again") { store.updater?.check() }.buttonStyle(ActionButton())
                case .off, .idle, .current, .misplaced: EmptyView()
                }
            }
            .padding(32).frame(width: 360).frame(minHeight: 130).background(Color(theme.page))
        }
    }
}

public struct UpdateCommands: Commands {
    let store: ChatStore
    public init(store: ChatStore) { self.store = store }
    @Environment(\.openWindow) private var openWindow

    public var body: some Commands {
        CommandGroup(after: .appInfo) {
            if store.update.isReady { Button("Restart to Update") { openWindow(id: "main"); store.restartToUpdate() } } else {
                Button("Check for Updates…") { openWindow(id: "updates"); store.updater?.check() }
            }
        }
    }
}
