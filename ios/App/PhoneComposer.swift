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
    @Environment(\.dynamicTypeSize) private var size
    @State private var mention: String?
    @State private var completion: String?
    @State private var sent = 0
    @State private var writing = Writing()
    /// The box has the keyboard.
    @State private var isWriting = false
    /// The buttons have been asked for on a phone on its side, which has no height to spare for them.
    @State private var showsFormats = false
    /// Asking where a link should go.
    @State private var link: LinkRow.Ask?
    @State private var box = GrowingText.Box()

    private var text: Binding<String> { Binding { store.keep.drafts[place] ?? "" } set: { store.keep.drafts[place] = $0.isEmpty ? nil : $0 } }
    private var place: String { ChatStore.place(chat.id, thread) }
    private var label: String { thread == nil ? "Message" : "Reply" }
    /// A phone on its side has the width for one row, and no height to spare.
    private var inOneRow: Bool { tall == .compact || (thread == nil && !chat.canPauseAgents) }
    private var hasRow: Bool { link != nil || isWriting && (tall != .compact || showsFormats && !onlyMenu) }
    /// On its side with very large text, there is only room for the words.
    private var onlyMenu: Bool { tall == .compact && size.isAccessibilitySize }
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
            if let problem = store.problem(in: thread) {
                Text(problem).font(.secondaryText).foregroundStyle(Color(theme.alert)).padding(.horizontal, 16).fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 0) {
                if !names.isEmpty { suggestions.padding(.top, 8).transition(.opacity) }
                ComposerTray(store: store, place: place).dynamicTypeSize(...DynamicTypeSize.accessibility1)
                HStack(alignment: .bottom, spacing: 0) {
                    if inOneRow { AddFiles(store: store, place: place) }
                    GrowingText(text: text, now: { text.wrappedValue }, goesOn: { store.goOn(in: place) }, mention: $mention, completion: $completion, label: label, takesKeyboard: store.writing == place || thread != nil && store.replying == thread, hasRow: hasRow,
                                theme: theme, writing: writing, box: box, onSend: send, onPaste: paste,
                                onFocus: focused, onLink: { link = $0 })
                        .overlay(alignment: .topLeading) {
                            if text.wrappedValue.isEmpty, !writing.inBlock { Text(label).foregroundStyle(Color(theme.secondary)).padding(.top, GrowingText.inset).allowsHitTesting(false).accessibilityHidden(true)
                                .transition(.asymmetric(insertion: .opacity, removal: .identity)) }
                        }
                        // Once the words that were there are on their way.
                        .animation(motion.quick?.delay(0.08), value: store.sends[place])
                        .onGeometryChange(for: CGPoint.self) { let f = $0.frame(in: .global); return CGPoint(x: f.minX, y: f.maxY - GrowingText.inset) } action: { store.writtenAt[place] = $0 }
                        .padding(.leading, inOneRow ? 0 : 16).padding(.trailing, inOneRow ? 4 : 16)
                    if inOneRow {
                        if isWriting, tall == .compact {
                            Group { if onlyMenu { FormatMenu(writing: writing) } else { FormatButton(shows: $showsFormats) } }.frame(height: 46)
                        }
                        if thread != nil { AlsoSend(store: store, place: place).fixedSize() }
                        if chat.canPauseAgents { AgentButton(store: store, chat: chat) }
                        sendButton
                    }
                }
                if let link {
                    LinkRow(address: link.address, exists: link.exists) { answer($0) } cancel: { answer(link.address, keep: true) }.transition(.opacity)
                } else if hasRow { FormatRow(writing: writing).transition(.opacity) }
                if !inOneRow {
                    HStack(spacing: 0) {
                        AddFiles(store: store, place: place)
                        if thread != nil { AlsoSend(store: store, place: place).layoutPriority(1) }
                        Spacer(minLength: 0)
                        if chat.canPauseAgents { AgentButton(store: store, chat: chat) }
                        sendButton
                    }
                }
            }
            .modifier(ComposerSurface(paused: chat.agentsPaused == true))
        }
        .padding(.horizontal, 12).padding(.top, 4).padding(.bottom, 8)
        .animation(motion.quick, value: names.map(\.id))
        .animation(motion.quick, value: store.waiting(in: place).isEmpty)
        .animation(motion.quick, value: chat.agentsPaused)
        .animation(motion.quick, value: isWriting)
        .animation(motion.quick, value: link)
        .animation(motion.quick, value: showsFormats)
        .sensoryFeedback(.impact(weight: .light), trigger: sent)
        .onAppear { if thread != nil { store.replying = nil } }
        // As the picture sets off for the box, so that both get there together.
        .onChange(of: store.marking?.leaving) { if store.resumesWriting(in: place) { box.view?.becomeFirstResponder() } }
        .onChange(of: store.sends[place]) { if text.wrappedValue.isEmpty { writing.clear() } }
    }

    private var sendButton: some View {
        Button(action: send) {
            Image(systemName: "arrow.up").font(.toolSymbol).dynamicTypeSize(...DynamicTypeSize.large).foregroundStyle(Color(isEmpty ? theme.secondary : theme.onButton))
                .frame(width: 34, height: 34).background(Color(isEmpty ? theme.control : theme.button), in: Circle())
                .frame(width: 46, height: 46).contentShape(Rectangle())
        }
        .animation(motion.quick, value: isEmpty)
        .buttonStyle(PressFeedback()).disabled(isEmpty).accessibilityLabel("Send")
    }

    /// An iPad draws the box again when its window gets another layout. The new one takes the keyboard if this one had it.
    private func focused(_ now: Bool) {
        isWriting = now
        if now { store.writing = place } else if store.writing == place { store.writing = nil }
    }

    private func answer(_ address: String?, keep: Bool = false) {
        link = nil
        if keep { box.view?.becomeFirstResponder() } else { box.view?.setLink(address) }
    }

    private func paste(_ board: UIPasteboard, doIt: Bool) -> Bool {
        guard doIt else { return Pasted.waits(on: board) }
        let files = Pasted.files(on: board)
        if !files.isEmpty { store.attach(files, in: thread) }
        return !files.isEmpty
    }

    private func send() {
        guard !isEmpty else { return }
        sent += 1
        // The words it was for are gone.
        if link != nil { answer(nil, keep: true) }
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
