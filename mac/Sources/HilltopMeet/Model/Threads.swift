import Foundation

/// What the chat shows under a message that has replies.
public struct Replies: Codable, Equatable, Sendable {
    public var count: Int
    /// Yours that could not be sent. They aren't counted.
    public var failed: Int?
    public var lastAt: Int64
    /// Who wrote them, the latest first, at most three.
    public var from: [Author]
    /// What you haven't read, in a thread you're part of.
    public var unread: Int?
    /// The position before the first of those.
    public var readTo: Int64?

    var isUnread: Bool { (unread ?? 0) > 0 }
    var hasFailed: Bool { (failed ?? 0) > 0 }
    var label: String { Self.label(count) }
    var notSent: String { failed == 1 ? "Reply not sent" : "\(failed ?? 0) replies not sent" }
    var spoken: [String] {
        (count > 0 ? [label + (isUnread ? ", \(unread ?? 0) new" : "")] : []) + (hasFailed ? [notSent] : [])
    }
    static func label(_ count: Int) -> String { count == 1 ? "1 reply" : "\(count) replies" }
}

extension Message {
    /// The thread it is in. A message nobody has answered is the start of its own.
    public var threadID: Message.ID { thread.flatMap { $0.isEmpty ? nil : $0 } ?? id }
    /// False for a reply that shows only in its thread.
    public var showsInChat: Bool { inChat != false }
}

/// Threads open beside the chat, one at a time. What is written, loaded or new in one is kept under its `place`,
/// next to the same things for chats, which are kept under the chat's ID.
extension ChatStore {
    static func place(_ chat: Chat.ID, _ thread: Message.ID?) -> String { thread.map { chat + "/" + $0 } ?? chat }
    static func parts(_ place: String) -> (chat: Chat.ID, thread: Message.ID?) {
        let parts = place.split(separator: "/", maxSplits: 1).map(String.init)
        return (parts.first ?? place, parts.count > 1 ? parts[1] : nil)
    }

    /// The thread open beside the chat you're in.
    public var thread: Message.ID? { selection.flatMap { keep.threads[$0] } }
    var openPlace: String? { selection.flatMap { chat in thread.map { Self.place(chat, $0) } } }

    /// Threads with something new for you, apart from the one you have open.
    public var newReplies: [Message] { (selection.flatMap { unreadThreads[$0] } ?? []).filter { $0.threadID != thread } }
    public var hasNewReplies: Bool {
        !newReplies.isEmpty || chats.contains { $0.id != selection && $0.isActive && ($0.unreadThreads ?? 0) > 0 }
    }

    /// What went wrong, for one message box. The chat's own says it when the thread it happened in is closed.
    func problem(in thread: Message.ID?) -> String? {
        problemThread == thread || thread == nil && problemThread != self.thread ? problem : nil
    }

    /// Opens the thread a message is in, or starts one, ready to write in.
    public func reply(to id: Message.ID) {
        guard let chat = selection else { return }
        let message = messages[chat]?.first { $0.id == id }, thread = message?.threadID ?? id
        replying = thread
        // With replies under it, or after your own words, you go on from the last of them.
        openThread(thread, answering: message?.replies == nil && message?.from?.isMe != true ? message?.from : nil)
    }

    /// Opens the newest message's thread, then the one before it each time it is asked again.
    public func replyToPrevious() {
        guard let chat = selected, chat.isActive else { return }
        var threads: [Message.ID] = []
        for m in (messages[chat.id] ?? []).reversed() where m.isTalk && m.pos != nil && !threads.contains(m.threadID) { threads.append(m.threadID) }
        let next = (threads.firstIndex { $0 == thread } ?? -1) + 1
        if next < threads.count { openThread(threads[next]) }
    }

    /// Opens the next thread with something new, in this chat and then in the others.
    public func openNewReplies() async {
        if let next = newReplies.first { joining = nil; starting = false; return openThread(next.threadID) }
        for chat in chats where chat.id != selection && chat.isActive && (chat.unreadThreads ?? 0) > 0 {
            guard let next = try? await source.threads(in: chat.id).first(where: { $0.replies?.isUnread == true }) else { continue }
            show(chat.id)
            return openThread(next.threadID)
        }
    }

    /// Threads a chat has something new in.
    func refreshThreads(_ id: Chat.ID) async {
        guard let chat = chats.first(where: { $0.id == id }), chat.isActive, (chat.unreadThreads ?? 0) > 0 else { unreadThreads[id] = nil; return }
        if let all = try? await source.threads(in: id) { unreadThreads[id] = all.filter { $0.replies?.isUnread == true } }
    }

    /// Before threads, a reply was written in the chat's own message box. One that was waiting there goes to its thread.
    func moveOldReplies() async {
        for (chat, id) in keep.replies {
            if keep.drafts[chat] != nil || keep.files[chat] != nil {
                guard let thread = try? await source.messages(chat, thread: id, before: nil, limit: 1).first?.threadID else { continue }
                let place = Self.place(chat, thread)
                keep.drafts[place] = keep.drafts[chat]; keep.files[place] = keep.files[chat]
                keep.drafts[chat] = nil; keep.files[chat] = nil; keep.threads[chat] = thread
            }
            keep.replies[chat] = nil
        }
    }
}
