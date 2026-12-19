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
            if hovering, canReply, let onReply { ToolButton("Reply in Thread", symbol: "arrowshape.turn.up.left", action: onReply).background(Color(theme.page), in: Circle()) }
        }
        .contentShape(Rectangle()).onHover { hovering = $0 }
        .contextMenu {
            if canReply, let onReply { Button("Reply in Thread", action: onReply) }
            if !message.text.isEmpty { Button("Copy") { Clipboard.copy(message.text) } }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityActions {
            if let onReply, canReply || message.replies != nil { Button(message.replies == nil ? "Reply in Thread" : "Open Thread", action: onReply) }
            if let store, !message.isPlaceholder {
                ForEach((message.files ?? []).filter { $0.gone != true }) { file in
                    Button("Open \(file.name)") { if file.isPicture { store.view(file, of: message, in: thread) } else { Task { await store.files.open(file, of: message) } } }
                    Button("Save \(file.name) to Downloads") { store.saveToDownloads(file, of: message) }
                }
                if message.failed?.isEmpty == false {
                    Button("Try Again") { store.sendAgain(message) }
                    Button("Delete") { store.delete(unsent: message) }
                }
            }
        }
    }

    private var canReply: Bool { chat.isActive && message.pos != nil }
    private var names: [String] { Array(Set((message.mentions ?? []).map(\.name) + chat.members.map(\.name))) }
    private var ownership: String? { chat.members.first { $0.id == message.from?.id }?.ownership ?? (message.from?.agent == nil ? nil : "agent") }

    private var spoken: String {
        var parts = [message.from?.isMe == true ? "You" : message.from?.label ?? "", ChatTime.clock(message.date)]
        if let r = message.replyTo, onReply != nil {
            parts.append("replying to " + (r.from ?? "an earlier message"))
            if let excerpt = r.excerpt { parts.append(MessageBlock.spoken(excerpt)) }
        }
        parts.append(MessageBlock.spoken(message.text))
        for file in message.files ?? [] { parts.append(file.isPicture ? "Picture, \(file.name)" : "\(file.name), \(file.sizeText)") }
        if let failed = message.failed, !failed.isEmpty { parts.append("Not sent. \(failed)") } else if message.pending == true { parts.append("Waiting to send") }
        if let replies = message.replies, onReply != nil {
            if replies.count > 0 { parts.append(replies.label + (replies.isUnread ? ", \(replies.unread ?? 0) new" : "")) }
            if replies.hasFailed { parts.append(replies.notSent) }
        }
        return parts.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    private var time: some View { Text(ChatTime.clock(message.date)).font(.detail) }
    private var byline: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            // Your own name is blue. Same size and weight as everyone's, and easy to find while scrolling.
            Text(message.from?.isMe == true ? "You" : message.from?.name ?? "Former member").font(.name)
                .foregroundStyle(Color(message.from?.isMe == true ? theme.accent : theme.ink)).layoutPriority(2)
            // Beside a panel in a small window there may be room for the name alone.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 6) { if let ownership { Text(ownership).font(.secondaryText) }; time }
                time
                Color.clear.frame(width: 0, height: 1)
            }.foregroundStyle(Color(theme.secondary)).layoutPriority(1)
            if let quoted = message.replyTo, let onReply { quote(quoted, onReply).layoutPriority(-1) }
        }.lineLimit(1)
    }

    /// A reply that was also sent to the chat says what it answers, and leads to the thread.
    @ViewBuilder private func quote(_ quoted: Message.Reply, _ open: @escaping () -> Void) -> some View {
        if let from = quoted.from {
            let who = chat.members.first { $0.label == from }
            Button(action: open) {
                HStack(spacing: 4) {
                    Image(systemName: "arrowshape.turn.up.left").font(.smallSymbol)
                    Text(who?.isMe == true ? "You" : who?.name ?? from).fontWeight(.medium)
                    if !repliesToPrevious, let excerpt = quoted.excerpt {
                        Text(MessageBlock.plainText(excerpt)).foregroundStyle(Color(theme.secondary))
                            .frame(maxWidth: 220, alignment: .leading).layoutPriority(-1)
                    }
                }
                .font(.secondaryText).foregroundStyle(Color(theme.accent)).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("Open Thread")
        } else {
            Label("Earlier message", systemImage: "arrowshape.turn.up.left")
                .font(.secondaryText).foregroundStyle(Color(theme.secondary))
        }
    }
}

/// Something that happened, such as someone joining.
struct EventRow: View {
    @Environment(\.theme) private var theme
    let message: Message
    var body: some View {
        Text(message.text).font(.secondaryText).foregroundStyle(Color(theme.secondary))
            .padding(.leading, Metrics.icon + Metrics.gutter).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Markdown laid out as paragraphs, lists and code.
struct MessageText: View {
    @Environment(\.theme) private var theme
    let text: String
    let names: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(MessageBlock.parse(text).enumerated()), id: \.offset) { _, block in
                switch block {
                case .heading(let t): Text(MessageBlock.inline(t)).font(.heading).fixedSize(horizontal: false, vertical: true)
                case .paragraph(let t): line(t)
                case .list(let items):
                    let widest = items.map(\.marker.count).max() ?? 1
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(item.marker).monospacedDigit().foregroundStyle(Color(theme.secondary)).frame(width: CGFloat(widest) * 8, alignment: .trailing)
                                line(item.text)
                            }.padding(.leading, CGFloat(item.depth) * 16)
                        }
                    }
                case .code(let code):
                    ScrollView(.horizontal, showsIndicators: false) {
                        Text(code).font(.code).lineSpacing(2).fixedSize().padding(.horizontal, 14).padding(.vertical, 9)
                    }
                    .background(Color(theme.code), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
        }
        .font(.message).foregroundStyle(Color(theme.ink)).textSelection(.enabled)
    }

    private func line(_ t: String) -> some View {
        Text(mentions(in: MessageBlock.inline(t))).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
    }

    private func mentions(in source: AttributedString) -> AttributedString {
        var s = source
        for name in names where !name.isEmpty {
            var from = s.startIndex
            while let r = s[from...].range(of: "@\(name)", options: .caseInsensitive) {
                s[r].foregroundColor = Color(theme.accent); s[r].font = .name
                from = r.upperBound
            }
        }
        return s
    }
}
