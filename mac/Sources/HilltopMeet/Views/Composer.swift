#if os(macOS)
import SwiftUI

struct Composer: View {
    @Environment(\.theme) private var theme
    @Environment(\.motion) private var motion
    @Bindable var store: ChatStore
    let chat: Chat
    /// Writes in a thread. Nil writes in the chat.
    var thread: Message.ID?
    @State private var height: CGFloat = 34
    @State private var mention: String?
    @State private var completion: String?
    @State private var choice = 0
    @State private var dismissed: String?

    private var text: Binding<String> { Binding { store.keep.drafts[place] ?? "" } set: { store.keep.drafts[place] = $0.isEmpty ? nil : $0 } }
    private var place: String { ChatStore.place(chat.id, thread) }
    private var isEmpty: Bool { text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && store.waiting(in: place).isEmpty && (store.files.adding[place] ?? 0) == 0 }
    private var label: String { thread == nil ? "Message" : "Reply" }
    /// The thread's message box has the keyboard while it is open.
    private var focus: AnyHashable? { store.browsing || store.viewing != nil || store.thread != thread ? nil : AnyHashable([place, "\(store.asked)", "\(store.waiting(in: place).count)"]) }

    private var names: [Member] {
        guard let mention, mention != dismissed else { return [] }
        let found = chat.others.filter { mention.isEmpty || $0.name.lowercased().hasPrefix(mention.lowercased()) }
        // Nothing left to finish once the whole name is there.
        return found.contains { $0.name.caseInsensitiveCompare(mention) == .orderedSame } ? [] : Array(found.prefix(6))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if chat.agentsPaused == true, thread == nil { PausedAgents(store: store, chat: chat).padding(.bottom, 2).transition(motion.rise) }
            if !names.isEmpty { suggestions.transition(motion.rise) }
            if let problem = store.problem(in: thread) {
                Text(problem).font(.secondaryText).foregroundStyle(Color(theme.alert)).padding(.horizontal, 4).fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 0) {
            ComposerTray(store: store, place: place).padding(.leading, 9).padding(.trailing, 12)
            HStack(alignment: .bottom, spacing: 8) {
                AttachButton(store: store, place: place).padding(.bottom, 3)
                ComposerText(text: text, height: $height, label: label, ink: NSColor(Color(theme.ink)), mention: $mention, completion: $completion,
                             focusToken: focus, onSend: { Task { await store.send(in: thread) } },
                             onMenuKey: key, onCancel: store.closePanel, onPaste: paste, onFocus: { store.writing = place })
                    .frame(height: height)
                    .background(alignment: .topLeading) {
                        if text.wrappedValue.isEmpty { Text(label).font(.message).foregroundStyle(Color(theme.secondary)).padding(.top, 9).accessibilityHidden(true) }
                    }
                Button { Task { await store.send(in: thread) } } label: {
                    Image(systemName: "arrow.up").font(.secondaryText.weight(.bold)).foregroundStyle(Color(isEmpty ? theme.secondary : theme.onButton))
                        .frame(width: 26, height: 26).background(Color(isEmpty ? theme.control : theme.button), in: Circle())
                }
                .buttonStyle(.plain).disabled(isEmpty).accessibilityLabel("Send").padding(.bottom, 4)
            }
            }
            .padding(.leading, 5).padding(.trailing, 5)
            .background {
                RoundedRectangle(cornerRadius: 17).fill(Color(theme.outline))
                RoundedRectangle(cornerRadius: 16).fill(Color(theme.page)).padding(1)
            }
            if thread != nil { AlsoToChat(store: store, place: place) }
        }
        .padding(.horizontal, thread == nil ? Metrics.side : Metrics.threadSide).padding(.top, 8).padding(.bottom, 14)
        .animation(motion.quick, value: chat.agentsPaused)
        .animation(motion.quick, value: names.isEmpty)
        .onChange(of: mention) { _, now in choice = 0; if now == nil { dismissed = nil } }
    }

    /// Files and pictures go in the tray. Anything else is pasted as words.
    private func paste(_ board: NSPasteboard, _ doIt: Bool) -> Bool {
        // Asked for every menu, so it only looks at what kinds of thing are there.
        guard doIt else { return Handover.carries(board) }
        let found = Handover.copied(board)
        store.attach(found, in: thread)
        return !found.isEmpty
    }

    private func key(_ key: ComposerText.MenuKey) -> Bool {
        let names = names
        guard !names.isEmpty else { return false }
        switch key {
        case .up: choice = (choice - 1 + names.count) % names.count
        case .down: choice = (choice + 1) % names.count
        case .accept: completion = names[min(choice, names.count - 1)].name
        case .cancel: dismissed = mention
        }
        return true
    }

    private var suggestions: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(names.enumerated()), id: \.element.id) { i, m in
                Button { completion = m.name } label: {
                    HStack(spacing: 8) {
                        MemberIcon(m, in: chat, size: 22)
                        Text(m.name).font(.button).foregroundStyle(Color(theme.ink))
                        if let whose = m.ownership { Text(whose).font(.secondaryText).foregroundStyle(Color(theme.secondary)) }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8).frame(height: 30)
                    .background(i == choice ? Color(theme.selection) : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous)).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel("Mention \(m.label)")
            }
        }
        .frame(maxWidth: 280)
    }
}
#endif
