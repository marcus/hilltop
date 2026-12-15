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
                Image(systemName: "bubble.left.and.bubble.right").foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }.padding(.horizontal, 20).padding(.vertical, 13)
            Divider()
            if exchange.original == nil {
                Label("The original message isn’t available on this Mac.", systemImage: "bubble.left")
                    .font(.caption).foregroundStyle(.secondary).padding(12)
            }
            MessageList(messages: exchange.messages, chat: chat, covered: covered, allMessages: model.messages,
                        focusedRoot: exchange.rootID, openExchange: { jump = $0 }, initialTarget: exchange.original?.id,
                        persistAnchor: false, scrollRequest: jump)
                .id(exchange.rootID)
        }
        .background(Color(nsColor: .textBackgroundColor))
    }
}

struct MentionPicker: View {
    let agents: [ConversationAgent]
    var query = ""
    let select: (String) -> Void
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Mention an agent").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Button(action: close) { Image(systemName: "xmark") }
                    .buttonStyle(.plain).accessibilityLabel("Close mentions")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    if query.isEmpty || "agents".hasPrefix(query.lowercased()) {
                        option(name: "All agents", detail: "Everyone’s agents", token: "@agents")
                    }
                    ForEach(agents.filter { query.isEmpty || $0.mention.lowercased().contains(query.lowercased()) || $0.name.localizedCaseInsensitiveContains(query) }) { agent in
                        option(name: agent.name, detail: agent.local ? "\(agent.owner) · This Mac" : agent.owner, token: agent.mention)
                    }
                }
            }.frame(maxHeight: 150)
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }
    private func option(name: String, detail: String, token: String) -> some View {
        Button { select(token) } label: {
            HStack(spacing: 9) {
                Image(systemName: "at").foregroundStyle(Theme.brand).frame(width: 20)
                Text(name).fontWeight(.medium)
                Text(detail).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 5)
                Text(token).foregroundStyle(Theme.brand)
            }.font(.callout).padding(.vertical, 6).padding(.horizontal, 4).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
