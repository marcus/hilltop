#if os(macOS)
import SwiftUI

struct Composer: View {
    @Environment(\.theme) private var theme
    @Environment(\.motion) private var motion
    @Bindable var store: ChatStore
    let chat: Chat
    /// Writes in a thread. Nil writes in the chat.
    var thread: Message.ID?
    /// One line, until the text has been measured.
    @State private var height: CGFloat = 36
    @State private var mention: String?
    @State private var completion: String?
    @State private var choice = 0
    @State private var dismissed: String?
    @State private var writing = Writing()

    private var text: Binding<String> { Binding { store.keep.drafts[place] ?? "" } set: { store.write($0, in: place) } }
    private var place: String { ChatStore.place(chat.id, thread) }
    private var isEmpty: Bool { store.isBlank(in: place) }
    /// Its words have a box of their own, which has the keyboard then.
    private var isEditing: Bool { store.keep.edits[place].map { edit in store.messages[place]?.contains { $0.id == edit.message } == true } ?? false }
    private var label: String { thread == nil ? "Message" : "Reply" }
    /// The thread's message box has the keyboard while it is open.
    private var focus: AnyHashable? { store.browsing || store.movie != nil || store.viewing != nil || store.marking != nil || store.thread != thread || isEditing ? nil : AnyHashable([place, "\(store.asked)", "\(store.waiting(in: place).count)"]) }

    private var names: [Mention] {
        guard let mention, mention != dismissed else { return [] }
        return store.mentions(mention, in: chat, most: 6)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !names.isEmpty { suggestions.transition(motion.rise) }
            if let problem = store.problem(in: thread) {
                Text(problem).font(theme.type.secondaryText).foregroundStyle(Color(theme.alert)).padding(.horizontal, 4).fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 0) {
                ComposerTray(store: store, place: place)
                ComposerText(text: text, now: { text.wrappedValue }, goesOn: { store.goOn(in: place) }, height: $height, label: label, theme: theme, writing: writing, mention: $mention, completion: $completion,
                             focusToken: focus, onSend: { Task { await store.send(in: thread) } },
                             onMenuKey: key, onCancel: store.closePanel, onTurn: { store.turn($0, in: place) },
                             onFocus: { if $0 { store.writing = place; store.formatting = writing } else if store.formatting === writing { store.formatting = nil } }, onPaste: paste)
                    // In a small window it scrolls sooner, so the conversation keeps its half.
                    .frame(minHeight: min(height, names.isEmpty ? 80 : max(40, theme.type.textSize * 1.3 + 20)), maxHeight: height)
                    .background(alignment: .topLeading) {
                        if text.wrappedValue.isEmpty, !writing.inBlock { Text(label).font(theme.type.message).foregroundStyle(Color(theme.secondary)).padding(.top, 12).accessibilityHidden(true)
                            .transition(.asymmetric(insertion: .opacity, removal: .identity)) }
                    }
                    // Once the words that were there are on their way.
                    .animation(motion.quick?.delay(0.08), value: store.sends[place])
                    // A box that shows only some of the words is no place for all of them to come from.
                    .onGeometryChange(for: CGPoint?.self) { [height] in let f = $0.frame(in: .global); return f.height >= ComposerText.tallest - 1 || f.height < height - 1 ? nil : CGPoint(x: f.minX, y: f.maxY - 10) } action: { store.writtenAt[place] = $0 }
                    .padding(.horizontal, 16)
                HStack(spacing: 4) {
                    AttachButton(store: store, place: place)
                    FormatBar(writing: writing)
                    Spacer(minLength: 0)
                    if chat.canHushAgents, thread == nil { HushAgents(store: store, chat: chat) }
                    send.padding(.leading, 4)
                }
                .padding(.horizontal, 8).padding(.bottom, 8)
            }
            .modifier(ComposerSurface()).modifier(LooksAtLinks(store: store, place: place))
            if thread != nil { AlsoToChat(store: store, place: place) }
        }
        .padding(.horizontal, thread == nil ? Metrics.side : Metrics.threadSide).padding(.top, 8).padding(.bottom, thread == nil ? 16 : 12)
        .animation(motion.quick, value: chat.agentsPaused)
        .animation(motion.quick, value: names.isEmpty)
        .onChange(of: !writing.on.isEmpty, initial: true) { _, preparing in
            if thread == nil, store.selection == place { store.preparingDraft = preparing ? place : nil }
        }
        .onChange(of: store.sends[place]) { if text.wrappedValue.isEmpty { writing.clear() } }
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

    private var send: some View {
        Button { if !store.tookPlace { Task { await store.send(in: thread) } } } label: {
            SendArrow(ready: !isEmpty, size: 28).font(theme.type.secondaryText.weight(.bold))
        }
        .buttonStyle(PressFeedback()).disabled(isEmpty).help("Send").accessibilityLabel("Send")
    }

    private func key(_ key: ComposerText.MenuKey) -> Bool {
        let names = names
        guard !names.isEmpty else { return key == .up && isEmpty && !writing.inBlock && store.editLast(in: thread) }
        switch key {
        case .up: choice = (choice - 1 + names.count) % names.count
        case .down: choice = (choice + 1) % names.count
        case .accept: complete(names[min(choice, names.count - 1)])
        case .cancel: dismissed = mention
        }
        return true
    }

    private func complete(_ m: Mention) {
        completion = m.member.name
        if m.adds { store.add(named: m.member, in: thread) }
    }

    private var suggestions: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(names.enumerated()), id: \.element.id) { i, m in
                Button { complete(m) } label: {
                    HStack(spacing: 8) {
                        MentionIcon(member: m.member, chat: m.adds ? store.group(of: chat)?.room ?? chat : chat, size: 22)
                        Text(m.label).font(theme.type.button).foregroundStyle(Color(theme.ink))
                        if let whose = m.member.isEveryone ? chat.everyone : m.member.whose { Text(whose).font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary)) }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8).lineLimit(1).frame(minHeight: 32)
                    .background(i == choice ? Color(theme.selection) : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous)).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel(m.spoken)
            }
        }
        .frame(maxWidth: 320)
    }
}
#endif
