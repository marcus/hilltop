import Foundation

extension Message {
    /// Your own, once it has been sent. One that never went is deleted from here alone.
    func canDelete(in chat: Chat) -> Bool { chat.isActive && isTalk && from?.isMe == true && pos != nil && deleted != true && !isPlaceholder }
    /// What is left of it where it has replies.
    var withoutWords: Message {
        var m = self
        m.deleted = true; m.text = ""; m.question = nil; m.announcement = nil; m.invitation = nil; m.edited = nil; m.files = nil; m.summary = nil; m.mentions = nil; m.everyone = nil; m.reactions = nil; m.reactionsPending = nil
        return m
    }
    /// Taken back, and nothing was said to it.
    var isGone: Bool { deleted == true && (replies?.count ?? 0) == 0 }
}

extension ChatStore {
    /// Deletes a message of yours for everyone. You were asked already.
    func delete(_ m: Message) {
        let thread = self.thread
        problem = nil
        // Off the screen at once, and back if the command doesn't take it.
        let was = messages.filter { Self.parts($0.key).chat == m.chat }
        replace((messages[m.chat]?.first { $0.id == m.id } ?? m).withoutWords)
        Task {
            do { replace(try await source.delete(m.id, in: m.chat)) } catch {
                for (place, list) in was where list.contains(where: { $0.id == m.id }) { if let old = list.first(where: { $0.id == m.id }) { putBack(old, in: place) } }
                if selection == m.chat { problem = ChatProblem.of(error).message; problemThread = thread == self.thread ? thread : nil }
            }
        }
    }
    private func putBack(_ m: Message, in place: String) {
        guard var list = messages[place] else { return }
        list.removeAll { $0.id == m.id }; messages[place] = Self.ordered(list + [m]); quote(m)
    }
    /// Replies show what they answer.
    private func quote(_ m: Message) {
        for (place, list) in messages where Self.parts(place).chat == m.chat {
            for i in list.indices where list[i].replyTo?.id == m.id { messages[place]?[i].replyTo?.excerpt = m.gist }
        }
    }
    /// A message that has gone takes along what was only for it.
    func tidy(after m: Message) {
        guard m.deleted == true else { return }
        quote(m)
        for (place, edit) in keep.edits where edit.message == m.id { keep.edits[place] = nil }
        keep.answering[m.id] = nil
        if choosing?.message == m.id { choosing = nil }
        found?.messages.removeAll { $0.id == m.id }
        notifier?.deleted(m.id, in: m.chat)
        // Keep the thread open while a reply is being written, even if its first message goes.
        if selection == m.chat, m.id != thread || m.isGone, let place = openPlace, isBlank(in: place),
           let left = messages[place], !left.contains(where: { $0.deleted != true }) { closeThread() }
    }
}
