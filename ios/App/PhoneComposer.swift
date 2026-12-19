import SwiftUI
import UIKit

/// One field and one send button, on one piece of glass above the keyboard.
struct PhoneComposer: View {
    @Environment(\.theme) private var theme
    @Environment(\.motion) private var motion
    @Bindable var store: ChatStore
    let chat: Chat
    /// Writes in a thread. Nil writes in the chat.
    var thread: Message.ID?
    @Environment(\.verticalSizeClass) private var tall
    @State private var mention: String?
    @State private var completion: String?
    @State private var sent = 0

    private var text: Binding<String> { Binding { store.keep.drafts[place] ?? "" } set: { store.keep.drafts[place] = $0.isEmpty ? nil : $0 } }
    private var place: String { ChatStore.place(chat.id, thread) }
    private var label: String { thread == nil ? "Message" : "Reply" }
    /// A phone on its side has the width for one row, and no height to spare.
    private var inOneRow: Bool { thread == nil || tall == .compact }
    private var isEmpty: Bool {
        text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && store.waiting(in: place).isEmpty && (store.files.adding[place] ?? 0) == 0
    }
    private var names: [Member] {
        guard let mention else { return [] }
        let found = chat.others.filter { mention.isEmpty || $0.name.lowercased().hasPrefix(mention.lowercased()) }
        return found.contains { $0.name.caseInsensitiveCompare(mention) == .orderedSame } ? [] : Array(found.prefix(5))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Also in a thread, which covers the chat that says so. Both words have to stay on one line, so the largest sizes stop here.
            if chat.agentsPaused == true { PausedAgents(store: store, chat: chat).dynamicTypeSize(...DynamicTypeSize.accessibility2).transition(motion.rise) }
            if let problem = store.problem(in: thread) {
                Text(problem).font(.secondaryText).foregroundStyle(Color(theme.alert)).padding(.horizontal, 16).fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 0) {
                if !names.isEmpty { suggestions.padding(.top, 8).transition(.opacity) }
                ComposerTray(store: store, place: place).dynamicTypeSize(...DynamicTypeSize.accessibility1)
                HStack(alignment: .bottom, spacing: 0) {
                    if inOneRow { AddFiles(store: store, place: place) }
                    GrowingText(text: text, now: { text.wrappedValue }, mention: $mention, completion: $completion, label: label, takesKeyboard: thread != nil && store.replying == thread,
                                ink: UIColor(Color(theme.ink)), tint: UIColor(Color(theme.accent)), onSend: send, onPaste: { store.attach($0, in: thread) })
                        .overlay(alignment: .topLeading) {
                            if text.wrappedValue.isEmpty { Text(label).foregroundStyle(Color(theme.secondary)).padding(.top, GrowingText.inset).allowsHitTesting(false).accessibilityHidden(true) }
                        }
                        .padding(.leading, inOneRow ? 0 : 18).padding(.trailing, inOneRow ? 4 : 18)
                    if inOneRow {
                        if thread != nil { AlsoSend(store: store, place: place).fixedSize() }
                        sendButton
                    }
                }
                if !inOneRow {
                    HStack(spacing: 4) {
                        AddFiles(store: store, place: place)
                        AlsoSend(store: store, place: place)
                        Spacer(minLength: 0)
                        sendButton
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 23, style: .continuous))
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 23, style: .continuous))
        }
        .padding(.horizontal, 12).padding(.top, 4).padding(.bottom, 8)
        .animation(motion.quick, value: names.map(\.id))
        .animation(motion.quick, value: store.waiting(in: place).isEmpty)
        .animation(motion.quick, value: chat.agentsPaused)
        .sensoryFeedback(.impact(weight: .light), trigger: sent)
        .onAppear { if thread != nil { store.replying = nil } }
    }

    private var sendButton: some View {
        Button(action: send) {
            Image(systemName: "arrow.up").font(.toolSymbol).dynamicTypeSize(...DynamicTypeSize.large).foregroundStyle(Color(isEmpty ? theme.secondary : theme.onButton))
                .frame(width: 34, height: 34).background(Color(isEmpty ? theme.control : theme.button), in: Circle())
                .frame(width: 46, height: 46).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(isEmpty).accessibilityLabel("Send")
    }

    private func send() {
        guard !isEmpty else { return }
        sent += 1
        Task { await store.send(in: thread) }
    }

    private var suggestions: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(names) { m in
                Button { completion = m.name } label: {
                    HStack(spacing: 10) {
                        MemberIcon(m, in: chat, size: 28)
                        Text(m.name).fontWeight(.medium).foregroundStyle(Color(theme.ink))
                        if let whose = m.ownership { Text(whose).font(.secondaryText).foregroundStyle(Color(theme.secondary)) }
                        Spacer(minLength: 0)
                    }
                    .lineLimit(1).padding(.horizontal, 14).frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel("Mention \(m.label)")
            }
        }
    }
}

/// The system's text view, which grows with its words. Return starts a new line. With a keyboard attached, Return sends and Shift-Return starts a new line.
struct GrowingText: UIViewRepresentable {
    static let inset: CGFloat = 12
    @Binding var text: String
    /// The words as they are now. While SwiftUI updates the view, `text` can be older.
    var now: () -> String
    /// What follows an @ at the insertion point, or nil.
    @Binding var mention: String?
    /// Set to finish the mention being typed.
    @Binding var completion: String?
    var label = "Message"
    /// Takes the keyboard as it comes on screen.
    var takesKeyboard = false
    var ink: UIColor, tint: UIColor
    var onSend: () -> Void
    var onPaste: ([Incoming]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> Field {
        let view = Field(usingTextLayoutManager: true)
        view.delegate = context.coordinator
        view.backgroundColor = .clear; view.font = .preferredFont(forTextStyle: .body); view.adjustsFontForContentSizeCategory = true
        view.textContainerInset = UIEdgeInsets(top: Self.inset, left: 0, bottom: Self.inset, right: 0); view.textContainer.lineFragmentPadding = 0
        // iOS writes the gray word it predicts into the text, where it was sent as if you had typed it. What's above the keyboard stays.
        view.inlinePredictionType = .no
        view.showsVerticalScrollIndicator = false; view.accessibilityLabel = label; view.accessibilityIdentifier = label.lowercased(); view.takesKeyboard = takesKeyboard
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateUIView(_ view: Field, context: Context) {
        context.coordinator.parent = self
        view.textColor = ink; view.tintColor = tint; view.onSend = onSend; view.onPaste = onPaste
        // Words still being composed, as in Japanese, are left alone until they have been sent.
        let words = now()
        if !context.coordinator.isTelling, view.text != words, view.markedTextRange == nil || words.isEmpty { context.coordinator.replace(words, in: view) }
        if let name = completion { DispatchQueue.main.async { context.coordinator.complete(name, in: view) } }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView view: Field, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0, width < .infinity else { return nil }
        let line = view.font?.lineHeight ?? 20
        // A phone on its side, or very large text, has room for little more than the keyboard.
        let tight = view.traitCollection.verticalSizeClass == .compact || view.traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        let wanted = ceil(view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height)
        return CGSize(width: width, height: min(wanted, line * (tight ? 3 : 7) + Self.inset * 2))
    }

    final class Field: UITextView {
        var onSend: () -> Void = {}
        var onPaste: ([Incoming]) -> Void = { _ in }
        override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
            action == #selector(paste(_:)) && Pasted.waits(on: .general) || super.canPerformAction(action, withSender: sender)
        }
        override func paste(_ sender: Any?) {
            let files = Pasted.files(on: .general)
            if files.isEmpty { super.paste(sender) } else { onPaste(files) }
        }
        var takesKeyboard = false
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if takesKeyboard, window != nil { takesKeyboard = false; becomeFirstResponder() }
        }
        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            let returns = presses.contains { $0.key?.keyCode == .keyboardReturnOrEnter && $0.key?.modifierFlags.isDisjoint(with: [.shift, .alternate]) == true }
            if returns, markedTextRange == nil { onSend() } else { super.pressesBegan(presses, with: event) }
        }
    }

    @MainActor final class Coordinator: NSObject, UITextViewDelegate {
        var parent: GrowingText
        init(_ parent: GrowingText) { self.parent = parent }

        private var replacing = false
        /// SwiftUI can draw the box while what was typed is on its way to the store, which still has the words from before.
        /// The box keeps what it shows then. Everything else that goes by those words was drawn too early, so the store is told again.
        private var telling = false, early = false
        var isTelling: Bool { if telling { early = true }; return telling }
        func tell(_ words: String) {
            telling = true; parent.text = words; telling = false
            if early { early = false; DispatchQueue.main.async { self.parent.text = self.parent.now() } }
        }
        func textViewDidChange(_ view: UITextView) { if !replacing { tell(view.text); look(view) } }
        func replace(_ text: String, in view: UITextView) {
            replacing = true; defer { replacing = false }
            view.unmarkText(); view.text = text; view.undoManager?.removeAllActions(withTarget: view)
        }
        func textViewDidChangeSelection(_ view: UITextView) { look(view) }
        func textViewDidEndEditing(_ view: UITextView) { if parent.mention != nil { parent.mention = nil } }

        /// The range of an unfinished @name ending at the insertion point.
        private func range(_ view: UITextView) -> NSRange? {
            let at = view.selectedRange, s = view.text as NSString
            guard at.length == 0, view.markedTextRange == nil, view.isFirstResponder else { return nil }
            let found = s.range(of: "@", options: .backwards, range: NSRange(location: 0, length: at.location))
            guard found.location != NSNotFound, at.location - found.location <= 40 else { return nil }
            if found.location > 0, let before = UnicodeScalar(s.character(at: found.location - 1)), CharacterSet.alphanumerics.contains(before) { return nil }
            let typed = NSRange(location: found.location, length: at.location - found.location)
            return s.substring(with: typed).contains("\n") ? nil : typed
        }
        private func look(_ view: UITextView) {
            let found = range(view).map { String((view.text as NSString).substring(with: $0).dropFirst()) }
            if found != parent.mention { DispatchQueue.main.async { self.parent.mention = found } }
        }
        func complete(_ name: String, in view: UITextView) {
            parent.completion = nil
            guard let range = range(view), let start = view.position(from: view.beginningOfDocument, offset: range.location),
                  let end = view.position(from: start, offset: range.length), let place = view.textRange(from: start, to: end) else { return }
            view.replace(place, withText: "@\(name) ")
            tell(view.text)
        }
    }
}
