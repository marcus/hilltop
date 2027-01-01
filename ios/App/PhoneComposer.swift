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

    /// A message of yours has the box while you change its words. What you were writing waits under it.
    private var edit: Edit? { store.keep.edits[place] }
    private var text: Binding<String> {
        Binding { store.keep.edits[place]?.text ?? store.keep.drafts[place] ?? "" }
            set: { if edit != nil { store.keep.edits[place]?.text = $0 } else { store.write($0, in: place) } }
    }
    private var place: String { ChatStore.place(chat.id, thread) }
    private var label: String { edit != nil ? "Edit Message" : thread == nil ? "Message" : "Reply" }
    /// A phone on its side has the width for one row, and no height to spare.
    private var inOneRow: Bool { tall == .compact || edit != nil || (thread == nil && !chat.canHushAgents) }
    private var hasRow: Bool { link != nil || isWriting && (tall != .compact || showsFormats && !onlyMenu) }
    /// On its side with very large text, there is only room for the words.
    private var onlyMenu: Bool { tall == .compact && size.isAccessibilitySize }
    private var isEmpty: Bool { edit?.isBlank ?? store.isBlank(in: place) }
    private var names: [Mention] { mention.map { store.mentions($0, in: chat, most: 5, adding: edit == nil) } ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let problem = store.problem(in: thread) {
                Text(problem).font(.secondaryText).foregroundStyle(Color(theme.alert)).padding(.horizontal, 16).fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 0) {
                if !names.isEmpty { suggestions.padding(.top, 8).transition(.opacity) }
                if edit != nil { editing.transition(.opacity) } else { ComposerTray(store: store, place: place).dynamicTypeSize(...DynamicTypeSize.accessibility1) }
                HStack(alignment: .bottom, spacing: 0) {
                    if inOneRow, edit == nil { AddFiles(store: store, place: place) }
                    GrowingText(text: text, now: { text.wrappedValue }, goesOn: { store.goOn(in: place) }, mention: $mention, completion: $completion, label: label, takesKeyboard: store.writing == place || thread != nil && store.replying == thread, hasRow: hasRow,
                                theme: theme, writing: writing, box: box, onSend: send, onPaste: paste,
                                onFocus: focused, onLink: { link = $0 }, onUp: { edit == nil && isEmpty && store.editLast(in: thread) }, onCancel: { if edit != nil { store.cancelEdit(in: place) } })
                        .overlay(alignment: .topLeading) {
                            if text.wrappedValue.isEmpty, !writing.inBlock { Text(label).foregroundStyle(Color(theme.secondary)).padding(.top, GrowingText.inset).allowsHitTesting(false).accessibilityHidden(true)
                                .transition(.asymmetric(insertion: .opacity, removal: .identity)) }
                        }
                        // Once the words that were there are on their way.
                        .animation(motion.quick?.delay(0.08), value: store.sends[place])
                        // A box that shows only some of the words is no place for all of them to come from.
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { f in store.writtenAt[place] = f.height > box.most - 1 ? nil : CGPoint(x: f.minX, y: f.maxY - GrowingText.inset) }
                        .padding(.leading, inOneRow && edit == nil ? 0 : 16).padding(.trailing, inOneRow ? 4 : 16)
                    if inOneRow {
                        if isWriting, tall == .compact {
                            Group { if onlyMenu { FormatMenu(writing: writing) } else { FormatButton(shows: $showsFormats) } }.frame(height: 46)
                        }
                        if thread != nil, edit == nil { AlsoSend(store: store, place: place).fixedSize() }
                        if chat.canHushAgents, edit == nil { HushAgents(store: store, chat: chat) }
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
                        if chat.canHushAgents { HushAgents(store: store, chat: chat) }
                        sendButton
                    }
                }
            }
            .modifier(ComposerSurface()).modifier(LooksAtLinks(store: store, place: place))
        }
        .padding(.horizontal, 12).padding(.top, 4).padding(.bottom, 8)
        .animation(motion.quick, value: names.map(\.id))
        .animation(motion.quick, value: store.waiting(in: place).isEmpty)
        .animation(motion.quick, value: store.preview(in: place))
        .animation(motion.quick, value: chat.agentsPaused)
        .animation(motion.quick, value: isWriting)
        .animation(motion.quick, value: edit?.message)
        .animation(motion.quick, value: link)
        .animation(motion.quick, value: showsFormats)
        .sensoryFeedback(.impact(weight: .light), trigger: sent)
        .onAppear { if thread != nil { store.replying = nil } }
        // As the picture sets off for the box, so that both get there together.
        .onChange(of: store.marking?.leaving) { if store.resumesWriting(in: place) { box.view?.becomeFirstResponder() } }
        // The menu it was chosen from still has the screen for a moment.
        .onChange(of: store.asked) { if edit != nil { Task { try? await Task.sleep(for: .milliseconds(50)); box.view?.becomeFirstResponder() } } }
        .onChange(of: store.keep.greeted) { old, new in
            if let event = new[place], event != old[place], store.selection == place, store.thread == nil { box.view?.becomeFirstResponder() }
        }
        .onChange(of: link != nil || !writing.on.isEmpty, initial: true) { _, preparing in
            if thread == nil, store.selection == place { store.preparingDraft = preparing ? place : nil }
        }
        .onChange(of: store.sends[place]) { if text.wrappedValue.isEmpty { writing.clear() } }
    }

    private var sendButton: some View {
        Button(action: send) {
            SendArrow(ready: !isEmpty, size: 34, saves: edit != nil).font(.toolSymbol).dynamicTypeSize(...DynamicTypeSize.large)
                .frame(width: 46, height: 46).contentShape(Rectangle())
        }
        .buttonStyle(PressFeedback()).disabled(isEmpty).accessibilityLabel(edit == nil ? "Send" : "Save")
    }
    private var editing: some View {
        HStack(spacing: 0) {
            Text("Edit Message").font(.secondaryText.weight(.medium)).foregroundStyle(Color(theme.secondary)).lineLimit(1).dynamicTypeSize(...DynamicTypeSize.xxxLarge).accessibilityHidden(true)
            Spacer(minLength: 0)
            Button { store.cancelEdit(in: place) } label: { Image(systemName: "xmark").font(.toolSymbol).foregroundStyle(Color(theme.secondary)).dynamicTypeSize(...DynamicTypeSize.large).frame(width: 46, height: 44).contentShape(Rectangle()) }
                .buttonStyle(PressFeedback()).accessibilityLabel("Cancel Edit")
        }.padding(.leading, 16).frame(height: 36)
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
        guard doIt else { return edit == nil && Pasted.waits(on: board) }
        let files = edit == nil ? Pasted.files(on: board) : []
        if !files.isEmpty { store.attach(files, in: thread) }
        return !files.isEmpty
    }

    private func send() {
        guard !isEmpty else { return }
        if edit != nil {
            if link != nil { answer(nil, keep: true) }
            return store.saveEdit(in: place)
        }
        sent += 1
        // The words it was for are gone.
        if link != nil { answer(nil, keep: true) }
        Task { await store.send(in: thread) }
    }

    private var suggestions: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(names) { m in
                Button { completion = m.member.name; if m.adds { store.add(named: m.member, in: thread) } } label: {
                    HStack(spacing: 10) {
                        MentionIcon(member: m.member, chat: m.adds ? store.group(of: chat)?.room ?? chat : chat, size: 28)
                        Text(m.label).fontWeight(.medium).foregroundStyle(Color(theme.ink))
                        if let whose = m.member.isEveryone ? chat.everyone : m.member.whose { Text(whose).font(.secondaryText).foregroundStyle(Color(theme.secondary)) }
                        Spacer(minLength: 0)
                    }
                    .lineLimit(1).padding(.horizontal, 14).frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel(m.spoken)
            }
        }
    }
}
