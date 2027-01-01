import Foundation

/// New words for a message you sent, until you save them. They are kept like a draft, one for each chat and thread.
public struct Edit: Codable, Equatable, Sendable {
    let message: Message.ID
    public var text: String
    var isBlank: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

extension Message {
    /// Your own words, once they have been sent. Files stay as they are, and so do a question, because answers go by its choices, and an announcement or invitation.
    func canEdit(in chat: Chat) -> Bool { chat.isActive && isTalk && from?.isMe == true && !isCard && !text.isEmpty && !isPlaceholder && (failed ?? "").isEmpty }
}

extension ChatStore {
    func edit(_ m: Message, in thread: Message.ID? = nil) {
        guard let chat = chats.first(where: { $0.id == m.chat }), m.canEdit(in: chat) else { return }
        let place = Self.place(m.chat, thread)
        problem = nil
        if keep.edits[place]?.message != m.id {
            if let other = keep.edits[place] { setAside(other, in: place) }
            keep.edits[place] = keep.unsaved[place]?.first { $0.message == m.id } ?? Edit(message: m.id, text: m.text)
            forget(m.id, in: place)
        }
        asked += 1
    }
    /// Words you haven't saved wait while you edit another message.
    private func setAside(_ edit: Edit, in place: String) {
        forget(edit.message, in: place)
        if !edit.isBlank, messages[place]?.first(where: { $0.id == edit.message })?.text != edit.text { keep.unsaved[place, default: []].append(edit) }
    }
    private func forget(_ message: Message.ID, in place: String) {
        keep.unsaved[place]?.removeAll { $0.message == message }
        if keep.unsaved[place]?.isEmpty == true { keep.unsaved[place] = nil }
    }
    /// The last thing you said in the chat or the thread. False if there is nothing to edit.
    @discardableResult public func editLast(in thread: Message.ID? = nil) -> Bool {
        guard let chat = selected, let last = lastOfMine(in: thread, chat) else { return false }
        edit(last, in: thread)
        return true
    }
    var canEditLast: Bool { selected.map { lastOfMine(in: thread, $0) != nil } ?? false }
    private func lastOfMine(in thread: Message.ID?, _ chat: Chat) -> Message? { messages[Self.place(chat.id, thread)]?.last { $0.canEdit(in: chat) } }

    func pauseEdit(in place: String) {
        if let edit = keep.edits.removeValue(forKey: place) { setAside(edit, in: place) }
    }

    public func cancelEdit(in place: String) { keep.edits[place] = nil }

    public func saveEdit(in place: String) {
        guard let edit = keep.edits[place], !edit.isBlank else { return }
        let (chat, thread) = Self.parts(place), was = messages[place]?.first { $0.id == edit.message }
        problem = nil; keep.edits[place] = nil
        guard edit.text != was?.text else { return }
        // On screen at once, and as it was if the command doesn't take it.
        if var now = was { now.text = edit.text.printable(lines: true); now.edited = true; replace(now) }
        Task {
            do { replace(try await source.edit(edit.text, message: edit.message, in: chat)) } catch {
                if let was { replace(was) }
                if keep.edits[place] == nil { keep.edits[place] = edit } else if keep.edits[place]?.message != edit.message { setAside(edit, in: place) }
                if selection == chat { problem = ChatProblem.of(error).message; problemThread = thread }
            }
        }
    }
}
