import SwiftUI

/// One thread on top of its chat: the message that started it, the replies and a message box of its own.
struct PhoneThread: View {
    @Environment(\.theme) private var theme
    @Bindable var store: ChatStore
    let id: Chat.ID, thread: Message.ID

    var body: some View {
        if let chat = store.chats.first(where: { $0.id == id }) {
            ZStack {
                Color(theme.page).ignoresSafeArea()
                Transcript(store: store, chat: chat, thread: thread)
            }
            .safeAreaBar(edge: .bottom) {
                if chat.isActive { PhoneComposer(store: store, chat: chat, thread: thread) } else { Ended(store: store, chat: chat, deletes: false) }
            }
            .modifier(OverTheBox())
            .navigationTitle("Thread").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 0) {
                        Text("Thread").font(.heading).foregroundStyle(Color(theme.ink)).accessibilityAddTraits(.isHeader)
                        Text(chat.title).font(.detail).foregroundStyle(Color(theme.secondary))
                    }.lineLimit(1)
                }
            }
        } else { Color(theme.page).ignoresSafeArea() }
    }
}

/// Goes with a reply, beside its send button.
struct AlsoSend: View {
    @Environment(\.theme) private var theme
    @Bindable var store: ChatStore
    let place: String
    private var on: Bool { store.keep.alsoToChat.contains(place) }

    var body: some View {
        Button { if on { store.keep.alsoToChat.remove(place) } else { store.keep.alsoToChat.insert(place) } } label: {
            HStack(spacing: 8) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.toolSymbol).foregroundStyle(Color(on ? theme.accent : theme.secondary))
                Text("Also send to chat").font(.secondaryText).foregroundStyle(Color(theme.ink))
            }
            .lineLimit(1).frame(minHeight: 46).contentShape(Rectangle())
            // It has to stay on one line beside the send button, so the largest sizes stop here.
            .dynamicTypeSize(...DynamicTypeSize.accessibility1).minimumScaleFactor(0.8)
        }
        .buttonStyle(.plain).accessibilityAddTraits(.isToggle).accessibilityValue(on ? "On" : "Off")
    }
}
