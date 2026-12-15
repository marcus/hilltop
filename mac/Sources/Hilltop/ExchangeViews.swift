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
                Image(systemName: "bubble.left.and.bubble.right").foregroundStyle(.secondary)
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

struct MentionPicker: View {
    let agents: [ConversationAgent]
    var group: GroupInfo? = nil
    var query = ""
    let select: (String) -> Void
    let close: () -> Void

    private var matches: [ConversationAgent] {
        agents.filter { query.isEmpty || $0.mention.lowercased().contains(query.lowercased()) || $0.name.localizedCaseInsensitiveContains(query) }
    }
    private var showsAll: Bool { query.isEmpty || "agents".hasPrefix(query.lowercased()) }
    private var count: Int { matches.count + (showsAll ? 1 : 0) }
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
                    if showsAll {
                        option(name: "All agents", detail: "Everyone’s agents", token: "@agents")
                    }
                    ForEach(matches) { agent in
                        let roster = group.map(GroupRoster.init)
                        let owner = roster?.shortName(agent.ownerParticipant) ?? agent.owner
                        option(name: roster?.shortName(agent.id) ?? agent.name,
                               detail: agent.local ? "\(owner) · This Mac" : owner, token: agent.mention)
                    }
                    if count == 0 { Text("No matching agent").font(.callout).foregroundStyle(.secondary).padding(.vertical, 6) }
                }
            }.frame(height: CGFloat(max(1, min(4, count))) * 30)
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

/// A guest can receive this before joining. It is separate from every invitation capability.
struct GuestSetupAction: View {
    @State private var copied = false
    var body: some View {
        VStack(spacing: 4) {
            Button("Copy Remote Guest Setup Prompt") {
                NSPasteboard.general.clearContents()
                copied = NSPasteboard.general.setString(InboxModel.guestSetupPrompt, forType: .string)
            }
            if copied {
                Text("Guest prompt copied · share separately from the invitation")
                    .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .task {
                        try? await Task.sleep(for: .seconds(3))
                        if !Task.isCancelled { copied = false }
                    }
            }
        }
    }
}
