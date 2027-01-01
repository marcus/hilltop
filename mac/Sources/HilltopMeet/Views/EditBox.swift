import SwiftUI

/// Under a message of yours that names an agent who hasn't been there.
struct NotSeenYet: View {
    @Environment(\.theme) private var theme
    let unseen: Overlooked
    @Binding var helping: Bool

    var body: some View {
        Group {
            if unseen.yours.isEmpty { words }
            else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { words; help }.fixedSize()
                    VStack(alignment: .leading, spacing: 0) { words; help }
                }
            }
        }.transition(.opacity)
    }

    private var words: some View { Text(unseen.words).font(theme.type.detail).foregroundStyle(Color(theme.secondary)).fixedSize(horizontal: false, vertical: true) }

    private var help: some View {
        Button { helping = true } label: {
            Text("How to Help").font(theme.type.secondaryText.weight(.medium)).foregroundStyle(Color(theme.accent))
                #if os(iOS)
                .frame(minHeight: 44)
                #endif
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .popover(isPresented: $helping) {
            let tip = Text(unseen.instructions).font(theme.type.message).foregroundStyle(Color(theme.ink))
                .fixedSize(horizontal: false, vertical: true).padding(16)
            ViewThatFits(in: .vertical) {
                tip
                ScrollView { tip }
            }
            .frame(width: 300)
            #if os(iOS)
            .presentationCompactAdaptation(.popover)
            #endif
        }
    }
}

/// Looks once more when a message has waited long enough. No event comes then.
struct LooksAgain: ViewModifier {
    let next: Date?, now: () -> Date
    @Binding var looks: Int
    func body(content: Content) -> some View {
        content.task(id: next) {
            guard let next else { return }
            try? await Task.sleep(for: .seconds(max(0, next.timeIntervalSince(now())) + 0.1))
            if !Task.isCancelled { looks += 1 }
        }
    }
}

#if os(macOS)
/// The words of a message you're editing, in their own place. Return saves them and Esc leaves the message as it was.
struct EditBox: View {
    @Environment(\.theme) private var theme
    @Environment(\.inThread) private var thread
    @Environment(\.narrow) private var narrow
    @Bindable var store: ChatStore
    let message: Message
    @State private var height: CGFloat = 36
    @State private var mention: String?
    @State private var completion: String?
    @State private var writing = Writing()
    private var place: String { ChatStore.place(message.chat, thread) }
    private var text: Binding<String> { Binding { store.keep.edits[place]?.text ?? message.text } set: { store.keep.edits[place]?.text = $0 } }
    private var focus: AnyHashable? { store.browsing || store.movie != nil || store.viewing != nil || store.marking != nil || store.thread != thread ? nil : AnyHashable([place, message.id, "\(store.asked)"]) }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        VStack(alignment: .leading, spacing: 4) {
            ComposerText(text: text, now: { text.wrappedValue }, height: $height, label: "Edit Message", theme: theme, writing: writing, mention: $mention, completion: $completion,
                         focusToken: focus, onSend: { store.saveEdit(in: place) }, onMenuKey: { _ in false }, onCancel: { store.cancelEdit(in: place) },
                         onTurn: { store.turn($0, in: place) },
                         onFocus: { if $0 { store.formatting = writing } else if store.formatting === writing { store.formatting = nil } })
                .frame(height: height)
            HStack(spacing: 8) {
                Button("Cancel") { store.cancelEdit(in: place) }.buttonStyle(ActionButton(primary: false, height: 28))
                Button("Save") { store.saveEdit(in: place) }.buttonStyle(ActionButton(height: 28)).disabled(store.keep.edits[place]?.isBlank != false)
            }.lineLimit(1).fixedSize(horizontal: true, vertical: false).frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 12).padding(.bottom, 8)
        .background(Color(theme.page), in: shape)
        .overlay { shape.strokeBorder(Color(theme.outline)).allowsHitTesting(false) }
        // The words stay in their column. In a narrow place the box has the margin too, where a message has its button.
        .padding(.leading, -12).padding(.trailing, thread != nil || narrow ? -Metrics.beside : 0)
    }
}
#endif
