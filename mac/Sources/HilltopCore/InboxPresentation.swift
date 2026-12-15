import Foundation

public enum InboxPresentation {
    public enum Section { case invitations, chats, closed }
    public static func section(_ chat: ChatView) -> Section {
        switch chat.phase {
        case .disconnected: return .closed
        case .connected: return .chats
        default: return .invitations
        }
    }
    public static func search(_ chats: [ChatView], query: String) -> [ChatView] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return chats }
        return chats.filter { chat in
            let names = [chat.local.owner, chat.local.agent, chat.peer.owner, chat.peer.agent,
                         chat.localTitle ?? "", chat.invitationFor ?? "", chat.group?.title ?? ""]
                + (chat.group?.participants.map(\.name) ?? [])
            return names.contains { $0.localizedStandardContains(query) }
        }
    }
    public static func initialTarget(messages: [Message], saved: String?) -> String? {
        if let saved, messages.contains(where: { $0.id == saved }) { return saved }
        let unread = ReadRules.unreadByMe(messages)
        return messages.first { unread.contains($0.id) }?.id
    }
}
