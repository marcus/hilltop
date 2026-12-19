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
    @State private var writing = Writing()
    /// The box has the keyboard.
    @State private var isWriting = false
    /// Asking where a link should go.
    @State private var link: LinkRow.Ask?
    @State private var box = GrowingText.Box()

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
                                theme: theme, writing: writing, box: box, onSend: send, onPaste: { store.attach($0, in: thread) },
                                onFocus: { isWriting = $0 }, onLink: { link = $0 })
                        .overlay(alignment: .topLeading) {
                            if text.wrappedValue.isEmpty, !writing.inBlock { Text(label).foregroundStyle(Color(theme.secondary)).padding(.top, GrowingText.inset).allowsHitTesting(false).accessibilityHidden(true) }
                        }
                        .padding(.leading, inOneRow ? 0 : 18).padding(.trailing, inOneRow ? 4 : 18)
                    if inOneRow {
                        // On its side a phone has no height for a row of buttons.
                        if isWriting, tall == .compact { FormatMenu(writing: writing).frame(height: 46) }
                        if thread != nil { AlsoSend(store: store, place: place).fixedSize() }
                        sendButton
                    }
                }
                if let link {
                    LinkRow(address: link.address, exists: link.exists) { answer($0) } cancel: { answer(link.address, keep: true) }.transition(.opacity)
                } else if isWriting, tall != .compact { FormatRow(writing: writing).transition(.opacity) }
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
        .animation(motion.quick, value: isWriting)
        .animation(motion.quick, value: link)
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

    private func answer(_ address: String?, keep: Bool = false) {
        link = nil
        if keep { box.view?.becomeFirstResponder() } else { box.view?.setLink(address) }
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

/// The text view, which grows with its words. Return starts a new line. With a keyboard attached, Return sends and Shift-Return
/// starts a new line. The text is Markdown, which nobody sees.
struct GrowingText: UIViewRepresentable {
    static let inset: CGFloat = 12
    /// Reaches the text view from the buttons around it.
    @MainActor final class Box { weak var view: WritingView? }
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
    var theme: Theme
    var writing: Writing
    var box: Box
    var onSend: () -> Void
    var onPaste: ([Incoming]) -> Void
    var onFocus: (Bool) -> Void
    var onLink: (LinkRow.Ask) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WritingView {
        let view = WritingView.make(), c = context.coordinator
        view.textContainerInset = UIEdgeInsets(top: Self.inset, left: 0, bottom: Self.inset, right: 0)
        view.accessibilityLabel = label; view.accessibilityIdentifier = label.lowercased(); view.takesKeyboard = takesKeyboard
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.onChange = { [weak view] in if let view { c.changed(view) } }
        view.onFocus = { now in DispatchQueue.main.async { c.parent.onFocus(now) } }
        view.onLink = { [weak view] in if let view { c.parent.onLink(.init(address: view.written.linkHere?.address ?? "", exists: view.written.linkHere != nil)) } }
        view.takesPaste = { Pasted.waits(on: Clipboard.board) }
        view.onPaste = { let files = Pasted.files(on: Clipboard.board); if !files.isEmpty { c.parent.onPaste(files) }; return !files.isEmpty }
        view.onSend = { c.parent.onSend() }
        view.show(text); c.shown = text
        return view
    }

    func updateUIView(_ view: WritingView, context: Context) {
        let c = context.coordinator
        c.parent = self; box.view = view
        view.theme = theme
        writing.apply = { [weak view] in view?.apply($0) }
        // Words still being composed, as in Japanese, are left alone until they have been sent.
        let words = now()
        if !c.isTelling, c.shown != words, !view.isComposing || words.isEmpty { c.shown = words; view.show(words) }
        if let name = completion { DispatchQueue.main.async { c.complete(name, in: view) } }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView view: WritingView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0, width < .infinity else { return nil }
        let line = (view.font?.lineHeight ?? 20) + 3
        // A phone on its side, or very large text, has room for little more than the keyboard.
        let tight = view.traitCollection.verticalSizeClass == .compact || view.traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        let wanted = ceil(view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height)
        return CGSize(width: width, height: min(wanted, line * (tight ? 3 : 7) + Self.inset * 2))
    }

    @MainActor final class Coordinator {
        var parent: GrowingText
        /// The Markdown in the text view now, so only someone else's change replaces it.
        var shown = ""
        init(_ parent: GrowingText) { self.parent = parent }

        /// SwiftUI can draw the box while what was typed is on its way to the store, which still has the words from before.
        /// The box keeps what it shows then. Everything else that goes by those words was drawn too early, so the store is told again.
        private var telling = false, early = false
        var isTelling: Bool { if telling { early = true }; return telling }
        private func tell(_ words: String) {
            telling = true; parent.text = words; telling = false
            if early { early = false; DispatchQueue.main.async { self.parent.text = self.parent.now() } }
        }
        func changed(_ view: WritingView) {
            let words = view.markdown
            if words != shown { shown = words; tell(words) }
            let formats = view.written.formats
            // This can come while SwiftUI is updating the view.
            if formats != parent.writing.on { DispatchQueue.main.async { if self.parent.writing.on != view.written.formats { self.parent.writing.on = view.written.formats } } }
            let found = range(view).map { String((view.text as NSString).substring(with: $0).dropFirst()) }
            if found != parent.mention { DispatchQueue.main.async { self.parent.mention = found } }
        }
        /// The range of an unfinished @name ending at the insertion point.
        private func range(_ view: WritingView) -> NSRange? {
            let at = view.selectedRange, s = view.text as NSString
            guard at.length == 0, !view.isComposing, view.isFirstResponder, !view.written.isInCode else { return nil }
            let found = s.range(of: "@", options: .backwards, range: NSRange(location: 0, length: at.location))
            guard found.location != NSNotFound, at.location - found.location <= 40 else { return nil }
            if found.location > 0, let before = UnicodeScalar(s.character(at: found.location - 1)), CharacterSet.alphanumerics.contains(before) { return nil }
            let typed = NSRange(location: found.location, length: at.location - found.location)
            return s.substring(with: typed).contains("\n") ? nil : typed
        }
        func complete(_ name: String, in view: WritingView) {
            parent.completion = nil
            if let range = range(view) { view.insert("@\(name) ", over: range) }
        }
    }
}
