import Foundation

/// A picture seen up close.
public struct Viewing: Equatable, Sendable {
    public var message: Message.ID
    public var file: Attachment.ID
    /// Where it was in the window, to grow from there.
    public var from: CGRect?
    /// The part of the window that shows the chat. A picture may reach under its edge.
    public var within: CGRect?
}

extension ChatStore {
    // MARK: What waits in the message box

    func waiting(in chat: Chat.ID) -> [WaitingFile] { keep.files[chat] ?? [] }
    func place(_ file: WaitingFile) -> URL { WaitingRoom.place(file, in: room) }

    /// Adds files to the message being written. They are copied now, so it doesn't matter what happens to them afterwards.
    public func attach(_ items: [Incoming]) {
        guard let chat = selected, chat.isActive, !items.isEmpty else { return }
        problem = nil; browsing = false
        let id = chat.id, before = files.copying[id], room = room
        files.adding[id, default: 0] += items.count
        files.copying[id] = Task {
            await before?.value
            for item in items {
                defer { files.adding[id, default: 1] -= 1 }
                guard waiting(in: id).count < WaitingRoom.most else { problem = "Send up to \(WaitingRoom.most) files at a time."; continue }
                do {
                    let file = try await Task.detached(priority: .userInitiated) { try WaitingRoom.take(item, into: room) }.value
                    await files.show(file, at: place(file))
                    keep.files[id, default: []].append(file)
                } catch { problem = ChatProblem.of(error).message }
            }
        }
    }

    func detach(_ file: WaitingFile, from chat: Chat.ID) {
        keep.files[chat]?.removeAll { $0.id == file.id }
        if keep.files[chat]?.isEmpty == true { keep.files[chat] = nil }
        drop([file])
    }

    func drop(_ list: [WaitingFile]) {
        let folders = list.map { place($0).deletingLastPathComponent() }
        list.forEach(files.letGo)
        Task.detached { for folder in folders { try? FileManager.default.removeItem(at: folder) } }
    }

    // MARK: Messages that haven't gone

    func sendAgain(_ message: Message) {
        problem = nil
        Task { do { insert(try await source.retry(message.id, in: message.chat)) } catch { problem = ChatProblem.of(error).message } }
    }
    func delete(unsent message: Message) {
        problem = nil
        Task {
            do { try await source.takeBack(message.id, in: message.chat); remove(message) } catch { problem = ChatProblem.of(error).message }
        }
    }

    // MARK: Looking closely

    /// Every picture in the chat, in order.
    var gallery: [(message: Message, file: Attachment)] {
        (selection.flatMap { messages[$0] } ?? []).filter { !$0.isPlaceholder }.flatMap { m in m.pictures.filter { $0.gone != true }.map { (m, $0) } }
    }
    var viewed: (message: Message, file: Attachment)? { viewing.flatMap { v in gallery.first { $0.file.id == v.file && $0.message.id == v.message } } }

    func view(_ file: Attachment, of message: Message, from: CGRect? = nil, within: CGRect? = nil) {
        if message.isPlaceholder { return }
        viewing = Viewing(message: message.id, file: file.id, from: from, within: within)
    }
    /// The picture before or after the one on show.
    public func viewNext(_ by: Int) {
        let all = gallery
        guard let viewing, let i = all.firstIndex(where: { $0.file.id == viewing.file && $0.message.id == viewing.message }), all.indices.contains(i + by) else { return }
        self.viewing = Viewing(message: all[i + by].message.id, file: all[i + by].file.id)
    }
}
