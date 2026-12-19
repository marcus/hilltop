#if os(macOS)
import SwiftUI

/// One thread beside the chat: the message that started it, the replies and a message box of its own.
struct ThreadPanel: View {
    @Environment(\.theme) private var theme
    @Bindable var store: ChatStore
    let chat: Chat, thread: Message.ID

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text("Thread").font(.panelTitle).foregroundStyle(Color(theme.ink)).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                // With no message box to take Esc, the button does.
                ToolButton("Close Thread", symbol: "xmark") { store.closeThread() }.keyboardShortcut(chat.isActive || store.viewing != nil ? nil : .cancelAction)
            }
            .padding(.leading, Metrics.threadSide).padding(.trailing, 12).padding(.top, 14).padding(.bottom, 2)
            VStack(spacing: 0) {
                // Code in the box lies on the box, so it keeps its usual color.
                Transcript(store: store, chat: chat, thread: thread).padding(.bottom, chat.isActive ? 0 : 12).environment(\.theme, theme.onPanel)
                if chat.isActive { Composer(store: store, chat: chat, thread: thread) }
            }
            .id(thread).environment(\.inThread, thread)
        }
        .frame(maxHeight: .infinity)
        .background(Color(theme.sidebar), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay { if chat.isActive { DropArea(store: store, thread: thread) } }
        .padding(.trailing, 10).padding(.bottom, 10).frame(minWidth: Metrics.panel, maxWidth: Metrics.threadPanel)
        .accessibilityElement(children: .contain).accessibilityLabel("Thread")
    }
}

/// Goes with a reply, under its message box.
struct AlsoToChat: View {
    @Environment(\.theme) private var theme
    @Bindable var store: ChatStore
    let place: String

    var body: some View {
        Toggle("Also send to chat", isOn: Binding { store.keep.alsoToChat.contains(place) } set: { on in
            if on { store.keep.alsoToChat.insert(place) } else { store.keep.alsoToChat.remove(place) }
        })
        .toggleStyle(.checkbox).font(.secondaryText).foregroundStyle(Color(theme.ink))
    }
}

extension Metrics {
    /// The widest a thread gets. It shares a smaller window evenly with the chat.
    static let threadPanel: CGFloat = 420
    /// Where everything in a thread starts and ends.
    static let threadSide: CGFloat = 16
}

extension Theme {
    /// Code blocks would vanish on a panel, which is nearly their color.
    var onPanel: Theme {
        Theme(page: page, sidebar: sidebar, field: field, selection: selection, ink: ink, secondary: secondary, accent: accent, button: button, code: page,
              divider: divider, outline: outline, control: control, alert: alert, codeString: codeString, codeNumber: codeNumber, codeWord: codeWord)
    }
}
#endif
