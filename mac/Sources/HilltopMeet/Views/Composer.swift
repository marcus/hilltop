#if os(macOS)
import SwiftUI

struct Composer: View {
    @Environment(\.theme) private var theme
    @Environment(\.motion) private var motion
    @Bindable var store: ChatStore
    let chat: Chat
    @State private var height: CGFloat = 34
    @State private var mention: String?
    @State private var completion: String?
    @State private var choice = 0
    @State private var dismissed: String?

    private var text: Binding<String> { Binding { store.keep.drafts[chat.id] ?? "" } set: { store.keep.drafts[chat.id] = $0.isEmpty ? nil : $0 } }
    private var isEmpty: Bool { text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && store.waiting(in: chat.id).isEmpty && (store.files.adding[chat.id] ?? 0) == 0 }
    private var answering: Message? { store.keep.replies[chat.id].flatMap { id in store.messages[chat.id]?.first { $0.id == id } } }

    private var names: [Member] {
        guard let mention, mention != dismissed else { return [] }
        let found = chat.others.filter { mention.isEmpty || $0.name.lowercased().hasPrefix(mention.lowercased()) }
        // Nothing left to finish once the whole name is there.
        return found.contains { $0.name.caseInsensitiveCompare(mention) == .orderedSame } ? [] : Array(found.prefix(6))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if chat.agentsPaused == true { PausedAgents(store: store, chat: chat).padding(.bottom, 2).transition(motion.rise) }
            if !names.isEmpty { suggestions.transition(motion.rise) }
            if let answering { reply(answering).transition(.asymmetric(insertion: motion.rise, removal: .identity)) }
            if let problem = store.problem {
                Text(problem).font(.secondaryText).foregroundStyle(Color(theme.alert)).padding(.horizontal, 4).fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 0) {
            ComposerTray(store: store, chat: chat).padding(.leading, 9).padding(.trailing, 12)
            HStack(alignment: .bottom, spacing: 8) {
                AttachButton(store: store).padding(.bottom, 3)
                ComposerText(text: text, height: $height, label: "Message", ink: NSColor(Color(theme.ink)), mention: $mention, completion: $completion,
                             focusToken: store.browsing || store.viewing != nil ? nil : AnyHashable([chat.id, store.keep.replies[chat.id] ?? "", "\(store.waiting(in: chat.id).count)"]), onSend: { Task { await store.send() } },
                             onMenuKey: key, onCancel: { store.reply(to: nil) }, onPaste: paste)
                    .frame(height: height)
                    .background(alignment: .topLeading) {
                        if text.wrappedValue.isEmpty { Text("Message").font(.message).foregroundStyle(Color(theme.secondary)).padding(.top, 9).accessibilityHidden(true) }
                    }
                Button { Task { await store.send() } } label: {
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
        }
        .padding(.horizontal, Metrics.side).padding(.top, 8).padding(.bottom, 14)
        .animation(motion.quick, value: answering?.id)
        .animation(motion.quick, value: chat.agentsPaused)
        .animation(motion.quick, value: names.isEmpty)
        .onChange(of: mention) { _, now in choice = 0; if now == nil { dismissed = nil } }
    }

    /// Files and pictures go in the tray. Anything else is pasted as words.
    private func paste(_ board: NSPasteboard, _ doIt: Bool) -> Bool {
        // Asked for every menu, so it only looks at what kinds of thing are there.
        guard doIt else { return Handover.carries(board) }
        let found = Handover.copied(board)
        store.attach(found)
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

    private func reply(_ message: Message) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "arrowshape.turn.up.left").font(.smallSymbol)
            Text("Replying to \(Text(message.from?.isMe == true ? "yourself" : message.from?.name ?? "").fontWeight(.semibold))").lineLimit(1)
                .accessibilityHint(message.gist)
            if message.id != store.messages[chat.id]?.last?.id {
                Text(message.gist).lineLimit(1).layoutPriority(-1)
            }
            Spacer(minLength: 0)
            Button { store.reply(to: nil) } label: { Image(systemName: "xmark").font(.smallSymbol.weight(.semibold)).frame(width: 20, height: 20).contentShape(Rectangle()) }
                .buttonStyle(.plain).accessibilityLabel("Cancel Reply")
        }
        .font(.secondaryText).foregroundStyle(Color(theme.secondary)).padding(.horizontal, 4)
    }
}
#endif
