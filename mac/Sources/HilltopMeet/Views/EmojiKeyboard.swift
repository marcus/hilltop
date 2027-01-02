#if os(iOS)
import SwiftUI
import UIKit

/// iOS's own emoji keyboard. No app can ask for it by itself, so a field nobody sees takes the keyboard and says that it wants emoji.
/// Someone can still switch to letters there, type on a keyboard of their own, or dictate. Those are nothing chosen, and the keyboard goes.
struct SystemEmoji: UIViewRepresentable {
    private static var mode: UITextInputMode? { UITextInputMode.activeInputModes.first { $0.primaryLanguage == "emoji" } }
    /// Not when the emoji keyboard has been taken off this iPhone in Settings.
    static var isThere: Bool { mode != nil }
    /// Nil when nothing was chosen.
    let chose: (String?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> Field {
        let field = Field()
        field.delegate = context.coordinator; field.tintColor = .clear; field.isAccessibilityElement = false
        context.coordinator.chose = chose
        return field
    }
    func updateUIView(_ field: Field, context: Context) { context.coordinator.chose = chose }

    final class Field: UITextField {
        override var textInputMode: UITextInputMode? { SystemEmoji.mode ?? super.textInputMode }
        // Without a name of its own iOS goes on with the keyboard used last.
        override var textInputContextIdentifier: String? { "emoji" }
        override func didMoveToWindow() { super.didMoveToWindow(); if window != nil { becomeFirstResponder() } }
    }
    @MainActor final class Coordinator: NSObject, UITextFieldDelegate {
        var chose: ((String?) -> Void)?
        private func end(_ emoji: String?) { let chose = chose; self.chose = nil; chose?(emoji) }
        func textField(_ field: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
            // A letter, from a keyboard of its own or one switched to, is nothing chosen, as on a Mac.
            end(string.chosenEmoji); field.resignFirstResponder()
            return false
        }
        func textFieldShouldReturn(_ field: UITextField) -> Bool { field.resignFirstResponder(); return false }
        func textFieldDidEndEditing(_ field: UITextField) { DispatchQueue.main.async { self.end(nil) } }
    }
}

/// At the top of a message's own menu: the few that people use most, and the keyboard for the rest.
struct ReactRow: View {
    let store: ChatStore, message: Message, thread: Message.ID?
    var body: some View {
        ControlGroup {
            ForEach(Message.quickEmoji, id: \.self) { emoji in
                Button { store.react(emoji, to: message, in: thread) } label: { Label { Text("React \(emoji)") } icon: { Image(uiImage: Self.drawn(emoji)) } }
            }
        }
        // Left alone, a row like this stays open for another choice.
        .controlGroupStyle(.palette).menuActionDismissBehavior(.enabled)
        if store.chat(message.chat)?.art?.isEmpty == false {
            Menu("Group Reactions", systemImage: "face.smiling") { ArtChoices(store: store, message: message, thread: thread) }
        }
        if SystemEmoji.isThere { Button("More Emoji", systemImage: "face.smiling") { store.choose(for: message, in: thread) } }
        Divider()
    }

    /// A row in a menu shows only pictures, and breaks one of words after four.
    private static func drawn(_ emoji: String) -> UIImage {
        let words = NSAttributedString(string: emoji, attributes: [.font: UIFont.preferredFont(forTextStyle: .title2)])
        return UIGraphicsImageRenderer(size: words.size()).image { _ in words.draw(at: .zero) }.withRenderingMode(.alwaysOriginal)
    }
}
#endif
