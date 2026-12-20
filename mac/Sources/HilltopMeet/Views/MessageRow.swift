import SwiftUI

/// One message. Everyone, the reader included, speaks from the same column.
struct MessageRow: View {
    @Environment(\.theme) private var theme
    @Environment(\.motion) private var motion
    @Environment(ChatStore.self) private var store: ChatStore?
    @Environment(\.inThread) private var thread
    let chat: Chat
    let message: Message
    /// Follows another message from the same member, so the icon and name are left out.
    var continues = false
    var repliesToPrevious = false
    var iconSize = Metrics.icon
    var now = Date()
    /// Opens the message's thread. Nil in a thread, where you're there already.
    var onReply: (() -> Void)?
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .top, spacing: Metrics.gutter) {
            if continues { Color.clear.frame(width: iconSize, height: 1) } else { MemberIcon(author: message.from, in: chat, size: iconSize) }
            VStack(alignment: .leading, spacing: 4) {
                if !continues { byline }
                if !message.text.isEmpty { MessageText(text: message.text, names: names) }
                if message.files != nil { MessageFiles(message: message) }
                Outcome(message: message)
                if let replies = message.replies, let onReply { ThreadSummary(chat: chat, replies: replies, now: now, open: onReply) }
            }
            .frame(maxWidth: Metrics.measure, alignment: .leading)
            Spacer(minLength: 0)
        }
        .animation(motion.quick, value: message.pending == true)
        .overlay(alignment: .topTrailing) {
            if hovering, canReply, let onReply {
                // Level with Copy Code, when the two are side by side.
                ToolButton("Reply in Thread", symbol: "arrowshape.turn.up.left", action: onReply).background(Color(theme.page), in: Circle()).padding(.top, continues && message.text.hasPrefix("```") ? 3 : 0)
            }
        }
        .contentShape(Rectangle()).onHover { hovering = $0 }
        .contextMenu {
            if canReply, let onReply { Button("Reply in Thread", action: onReply) }
            if !message.text.isEmpty { Button("Copy") { Clipboard.copy(markdown: message.text) } }
            copyCode
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityActions {
            if let onReply, canReply || message.replies != nil { Button(message.replies == nil ? "Reply in Thread" : "Open Thread", action: onReply) }
            copyCode
            if let store, !message.isPlaceholder {
                ForEach((message.files ?? []).filter { $0.gone != true }) { file in
                    Button("Open \(file.name)") { if file.isPicture { store.view(file, of: message, in: thread) } else { Task { await store.files.open(file, of: message) } } }
                    #if os(macOS)
                    Button("Save \(file.name) to Downloads") { store.saveToDownloads(file, of: message) }
                    #endif
                }
                if message.failed?.isEmpty == false {
                    Button("Try Again") { store.sendAgain(message) }
                    Button("Delete") { store.delete(unsent: message) }
                }
            }
        }
    }

    private var codes: [String] {
        guard message.text.contains("```") else { return [] }
        return MessageBlock.parse(message.text).compactMap { if case .code(let code, _) = $0 { code } else { nil } }
    }
    /// One for each block of code, for the keyboard, VoiceOver and a long press.
    @ViewBuilder private var copyCode: some View {
        let codes = Array(codes.prefix(9))
        ForEach(codes.indices, id: \.self) { i in
            Button(codes.count == 1 ? "Copy Code" : "Copy Code \(i + 1)") { Clipboard.copy(codes[i]) }
        }
    }
    private var canReply: Bool { chat.isActive && message.pos != nil }
    private var names: [String] { Array(Set((message.mentions ?? []).map(\.name) + chat.members.map(\.name))) }
    private var ownership: String? { chat.members.first { $0.id == message.from?.id }?.ownership ?? (message.from?.agent == nil ? nil : "agent") }

    private var spoken: String {
        var parts = [message.from?.isMe == true ? "You" : message.from?.label ?? "", ChatTime.clock(message.date)]
        if let r = message.replyTo, onReply != nil {
            parts.append("replying to " + (r.from.map(name) ?? "an earlier message"))
            if let excerpt = r.excerpt { parts.append(MessageBlock.spoken(excerpt)) }
        }
        parts.append(MessageBlock.spoken(message.text))
        for file in message.files ?? [] { parts.append(file.isPicture ? "Picture, \(file.name)" : "\(file.name), \(file.sizeText)") }
        if let failed = message.failed, !failed.isEmpty { parts.append("Not sent. \(failed)") } else if message.pending == true { parts.append("Waiting to send") }
        if let replies = message.replies, onReply != nil { parts += replies.spoken }
        return parts.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    private var time: some View { Text(ChatTime.clock(message.date)).font(theme.type.detail) }
    private var byline: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            // Your own name is blue. Same size and weight as everyone's, and easy to find while scrolling.
            Text(message.from?.isMe == true ? "You" : message.from?.name ?? "Former member").font(theme.type.name)
                .foregroundStyle(Color(message.from?.isMe == true ? theme.accent : theme.ink)).layoutPriority(2)
            // Beside a panel in a small window there may be room for the name alone.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 6) { if let ownership { Text(ownership).font(theme.type.secondaryText) }; time }
                time
                Color.clear.frame(width: 0, height: 1)
            }.foregroundStyle(Color(theme.secondary)).layoutPriority(1)
            if let quoted = message.replyTo, let onReply { quote(quoted, onReply).layoutPriority(-1) }
        }.lineLimit(1)
    }

    private func name(_ label: String) -> String {
        let who = chat.members.first { $0.label == label }
        return who?.isMe == true ? "You" : who?.name ?? label
    }

    /// A reply that was also sent to the chat says what it answers, and leads to the thread.
    @ViewBuilder private func quote(_ quoted: Message.Reply, _ open: @escaping () -> Void) -> some View {
        if let from = quoted.from {
            Button(action: open) {
                HStack(spacing: 4) {
                    Image(systemName: "arrowshape.turn.up.left").font(theme.type.smallSymbol)
                    Text(name(from)).fontWeight(.medium)
                    if !repliesToPrevious, let excerpt = quoted.excerpt {
                        Text(MessageBlock.plainText(excerpt)).foregroundStyle(Color(theme.secondary))
                            .frame(maxWidth: 220, alignment: .leading).layoutPriority(-1)
                    }
                }
                .font(theme.type.secondaryText).foregroundStyle(Color(theme.accent)).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("Open Thread")
        } else {
            Label("Earlier message", systemImage: "arrowshape.turn.up.left")
                .font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary))
        }
    }
}

/// Something that happened, such as someone joining.
struct EventRow: View {
    @Environment(\.theme) private var theme
    let message: Message
    var body: some View {
        Text(message.text).font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary))
            .padding(.leading, Metrics.icon + Metrics.gutter).frame(maxWidth: .infinity, alignment: .leading)
    }
}
