import AppKit
import SwiftUI
import HilltopCore

/// The main transcript remains mounted behind this surface, retaining its exact scroll offset.
/// Only visible bubbles in this view can contribute reads. There is no thread-wide acknowledgment.
struct FocusedExchangeView: View {
    @EnvironmentObject private var model: InboxModel
    let chat: ChatView
    let focus: String
    var covered = false
    let close: () -> Void
    @State private var jump: String?

    var body: some View {
        let exchange = ReplyExchange(focusing: focus, in: model.messages)
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button(action: close) { Label("Conversation", systemImage: "chevron.left") }
                    .buttonStyle(.plain).foregroundStyle(Theme.brand)
                    .help("Return to your place in the conversation (Escape)")
                Spacer()
                Text("\(exchange.replyCount) \(exchange.replyCount == 1 ? "reply" : "replies")")
                    .font(.callout.weight(.semibold))
                Spacer()
                Text("Esc")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }.padding(.horizontal, 20).padding(.vertical, 13)
            Divider()
            if exchange.original == nil {
                Label("The original message isn’t available on this Mac.", systemImage: "bubble.left")
                    .font(.caption).foregroundStyle(.secondary).padding(12)
            }
            MessageList(messages: exchange.messages, chat: chat, covered: covered, allMessages: model.messages,
                        focusedRoot: exchange.rootID, openExchange: { id in
                            jump = nil
                            DispatchQueue.main.async { jump = id }
                        }, initialTarget: exchange.original?.id,
                        persistAnchor: false, scrollRequest: jump)
                .id(exchange.rootID)
        }
        .background(Color(nsColor: .textBackgroundColor))
    }
}

struct MentionOption: Identifiable, Equatable {
    let id: String
    let name: String
    let detail: String
    let token: String

    static func list(agents: [ConversationAgent], group: GroupInfo?, query: String) -> [MentionOption] {
        var items: [MentionOption] = []
        if query.isEmpty || "agents".hasPrefix(query.lowercased()) {
            items.append(MentionOption(id: "@agents", name: "All agents", detail: "Everyone’s agents", token: "@agents"))
        }
        let roster = group.map(GroupRoster.init)
        let matches = agents.filter {
            query.isEmpty || $0.mention.lowercased().contains(query.lowercased()) || $0.name.localizedCaseInsensitiveContains(query)
        }
        for agent in matches {
            let owner = roster?.shortName(agent.ownerParticipant) ?? agent.owner
            items.append(MentionOption(
                id: agent.id,
                name: roster?.shortName(agent.id) ?? agent.name,
                detail: agent.local ? "\(owner) · This Mac" : owner,
                token: agent.mention
            ))
        }
        return items
    }
}

struct MentionPicker: View {
    let options: [MentionOption]
    var selectedIndex: Int = 0
    let select: (String) -> Void
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Mention an agent").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Text("↑↓ · Return")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
                Button(action: close) { Image(systemName: "xmark") }
                    .buttonStyle(.plain).accessibilityLabel("Close mentions")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(options.enumerated()), id: \.element.id) { index, item in
                        Button { select(item.token) } label: {
                            HStack(spacing: 9) {
                                Image(systemName: "at").foregroundStyle(Theme.brand).frame(width: 20)
                                Text(item.name).fontWeight(.medium)
                                Text(item.detail).foregroundStyle(.secondary).lineLimit(1)
                                Spacer(minLength: 5)
                                Text(item.token).foregroundStyle(Theme.brand)
                            }
                            .font(.callout)
                            .padding(.vertical, 5)
                            .padding(.horizontal, 6)
                            .background(
                                index == selectedIndex ? Theme.brand.opacity(0.12) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    if options.isEmpty {
                        Text("No matching agent").font(.callout).foregroundStyle(.secondary).padding(.vertical, 6)
                    }
                }
            }
            .frame(height: CGFloat(max(1, min(3, options.count))) * 30 + (options.count > 3 ? 14 : 0))
        }
        .padding(11)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// A remote guest can receive this before joining. Separate from every invitation capability,
/// and only shown inside the pre-join remote-guest disclosure so it never silently overwrites
/// a copied invitation link.
struct GuestSetupAction: View {
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button("Copy Remote Guest Setup Prompt") {
                NSPasteboard.general.clearContents()
                copied = NSPasteboard.general.setString(InboxModel.guestSetupPrompt, forType: .string)
            }
            if copied {
                Text("Clipboard updated with guest setup prompt. Copy the invitation link again when you’re ready to share it.")
                    .font(.caption).foregroundStyle(Theme.brand)
                    .fixedSize(horizontal: false, vertical: true)
                    .task {
                        try? await Task.sleep(for: .seconds(5))
                        if !Task.isCancelled { copied = false }
                    }
            }
        }
    }
}
