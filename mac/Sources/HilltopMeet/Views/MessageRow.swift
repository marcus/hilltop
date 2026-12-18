import AppKit
import SwiftUI

/// One message. Everyone, the reader included, speaks from the same column.
struct MessageRow: View {
    @Environment(\.theme) private var theme
    let chat: Chat
    let message: Message
    /// Follows another message from the same member, so the icon and name are left out.
    var continues = false
    var onReply: () -> Void = {}
    var onShowQuoted: () -> Void = {}
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .top, spacing: Metrics.gutter) {
            if continues { Color.clear.frame(width: Metrics.icon, height: 1) } else { icon(message.from, size: Metrics.icon) }
            VStack(alignment: .leading, spacing: 4) {
                if !continues { byline }
                if let quoted = message.replyTo { quote(quoted) }
                MessageText(text: message.text, names: names)
                if let failed = message.failed, !failed.isEmpty {
                    Text("Not sent. \(failed)").font(.system(size: 11.5)).foregroundStyle(Color(theme.alert))
                } else if message.pending == true, !message.id.hasPrefix("sending-") {
                    Text("Waiting to send").font(.system(size: 11.5)).foregroundStyle(Color(theme.secondary))
                }
            }
            .frame(maxWidth: Metrics.measure, alignment: .leading)
            Spacer(minLength: 0)
        }
        .opacity(message.pending == true ? 0.75 : 1)
        .overlay(alignment: .topTrailing) {
            if hovering, canReply { ToolButton("Reply", symbol: "arrowshape.turn.up.left", action: onReply).background(Color(theme.page), in: Circle()) }
        }
        .contentShape(Rectangle()).onHover { hovering = $0 }
        .contextMenu {
            if canReply { Button("Reply", action: onReply) }
            Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(message.text, forType: .string) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityAction(named: "Reply") { if canReply { onReply() } }
    }

    private var canReply: Bool { chat.isActive && message.pos != nil }
    private var names: [String] { Array(Set((message.mentions ?? []).map(\.name) + chat.members.map(\.name))) }
    private var ownership: String? { chat.members.first { $0.id == message.from?.id }?.ownership ?? (message.from?.agent == nil ? nil : "agent") }

    private var spoken: String {
        var parts = [message.from?.isMe == true ? "You" : message.from?.label ?? "", ChatTime.clock(message.date)]
        if let r = message.replyTo, let from = r.from { parts.append("replying to \(from)") }
        parts.append(MessageBlock.spoken(message.text))
        if message.pending == true { parts.append("Waiting to send") }
        return parts.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    private func icon(_ author: Author?, size: CGFloat) -> MemberIcon {
        // The icon someone has now, or the one they left with.
        MemberIcon(name: author.flatMap { chat.icons[$0.id] ?? $0.icon } ?? "", kind: author?.agent == nil ? .person : .agent, size: size)
    }

    private var byline: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            // Your own name is blue. Same size and weight as everyone's, and easy to find while scrolling.
            Text(message.from?.isMe == true ? "You" : message.from?.name ?? "Former member").font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(Color(message.from?.isMe == true ? theme.accent : theme.ink))
            if let ownership { Text(ownership).font(.system(size: 12)).foregroundStyle(Color(theme.secondary)) }
            Text(ChatTime.clock(message.date)).font(.system(size: 11)).foregroundStyle(Color(theme.secondary))
        }.lineLimit(1)
    }

    private func quote(_ quoted: Message.Reply) -> some View {
        let who = chat.members.first { $0.label == quoted.from }
        return Button(action: onShowQuoted) {
            HStack(spacing: 5) {
                Image(systemName: "arrowshape.turn.up.left").font(.system(size: 10))
                if let who { MemberIcon(who, in: chat, size: 16) }
                if let from = quoted.from { Text(who?.isMe == true ? "You" : who?.name ?? from).fontWeight(.semibold) }
                Text(quoted.excerpt.map(MessageBlock.plainText) ?? "An earlier message")
            }
            .font(.system(size: 12)).foregroundStyle(Color(theme.secondary)).lineLimit(1).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

/// Something that happened, such as someone joining.
struct EventRow: View {
    @Environment(\.theme) private var theme
    let message: Message
    var body: some View {
        Text(message.text).font(.system(size: 12)).foregroundStyle(Color(theme.secondary))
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
                case .heading(let t): Text(MessageBlock.inline(t)).font(.system(size: 14.5, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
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
                        Text(code).font(.system(size: 12, design: .monospaced)).lineSpacing(2).fixedSize().padding(.horizontal, 14).padding(.vertical, 9)
                    }
                    .background(Color(theme.code), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
        }
        .font(.system(size: 13.5)).foregroundStyle(Color(theme.ink)).textSelection(.enabled)
    }

    private func line(_ t: String) -> some View {
        Text(mentions(in: MessageBlock.inline(t))).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
    }

    private func mentions(in source: AttributedString) -> AttributedString {
        var s = source
        for name in names where !name.isEmpty {
            var from = s.startIndex
            while let r = s[from...].range(of: "@\(name)", options: .caseInsensitive) {
                s[r].foregroundColor = Color(theme.accent); s[r].font = .system(size: 13.5, weight: .semibold)
                from = r.upperBound
            }
        }
        return s
    }
}
