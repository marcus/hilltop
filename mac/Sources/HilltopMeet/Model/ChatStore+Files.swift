import CoreGraphics
import Foundation

/// A picture seen up close.
public struct Viewing: Equatable, Sendable {
    public var message: Message.ID
    public var file: Attachment.ID
    /// The thread it was opened in, if it was. The pictures there are its neighbors.
    public var thread: Message.ID?
    /// Where it was in the window, to grow from there.
    public var from: CGRect?
    /// The part of the window that shows the chat. A picture may reach under its edge.
    public var within: CGRect?
    /// It belongs to a choice of a question. Then its neighbors are the other choices.
    var among = false
    /// Which of several questions on the card.
    var part: Int?
}

extension ChatStore {
    // MARK: What waits in a message box

    /// By `place`: the chat's own message box, or a thread's.
    func waiting(in place: String) -> [WaitingFile] { keep.files[place] ?? [] }
    func place(_ file: WaitingFile) -> URL { WaitingRoom.place(file, in: room) }

    /// Adds files to the message being written. They are copied now, so it doesn't matter what happens to them afterwards.
    public func attach(_ items: [Incoming], in thread: Message.ID? = nil) {
        guard let chat = selected, chat.canWrite, !items.isEmpty else { return items.forEach(WaitingRoom.turnAway) }
        problem = nil; browsing = false
        take(items, into: Self.place(chat.id, thread)) { [self] why in
            if selection == chat.id { problem = why; problemThread = thread } else { files.untold[chat.id] = (why, thread) }
        }
    }

    /// Adds files to what waits in a message box, one after another. `refused` hears why one couldn't be.
    func take(_ items: [Incoming], into id: String, refused: @escaping @MainActor (String) -> Void) {
        let before = files.copying[id], room = room
        files.adding[id, default: 0] += items.count
        files.copying[id] = Task {
            await withTaskCancellationHandler { await before?.value } onCancel: { before?.cancel() }
            for item in items {
                guard !Task.isCancelled else { WaitingRoom.turnAway(item); continue }
                do {
                    guard waiting(in: id).count < WaitingRoom.most else {
                        WaitingRoom.turnAway(item)
                        throw ChatProblem(code: "too_many", message: "Send up to \(WaitingRoom.most) files at a time.")
                    }
                    let file = try await WaitingRoom.take(item, into: room)
                    await files.show(file, at: place(file))
                    if Task.isCancelled { drop([file]); continue }
                    keep.files[id, default: []].append(file)
                } catch {
                    if Task.isCancelled { continue }
                    files.refused[id, default: 0] += 1
                    refused(ChatProblem.of(error).message)
                }
                files.adding[id, default: 1] -= 1
            }
        }
    }

    /// Leaves out what is still on its way into a message box. What is there already stays.
    func stopAdding(to place: String) {
        files.copying[place]?.cancel()
        files.copying[place] = nil; files.adding[place] = nil
    }

    /// Chooses files for the message box being written in.
    public func chooseFiles() {
        guard let id = selection else { return }
        attaching = writing.flatMap { $0 == id || $0 == openPlace ? $0 : nil } ?? openPlace ?? id
    }

    func detach(_ file: WaitingFile, from place: String) {
        let was = numbers(in: place)
        keep.files[place]?.removeAll { $0.id == file.id }
        if keep.files[place]?.isEmpty == true { keep.files[place] = nil }
        drop([file])
        renumber(place, was: was); drawMarks(in: place)
    }

    func drop(_ list: [WaitingFile]) {
        let folders = list.map { place($0).deletingLastPathComponent() }
        list.forEach(files.letGo)
        Task.detached { for folder in folders { try? FileManager.default.removeItem(at: folder) } }
    }

    // MARK: Messages that haven't gone

    /// Whether something of yours is on its way, in any chat, or still being added to a message.
    public var isSending: Bool {
        files.adding.values.contains { $0 > 0 }
            || chats.contains { $0.pending > 0 && !offlineServers.contains($0.server ?? "") }
            || !isOffline && messages.values.joined().contains { $0.isOnItsWay && $0.files != nil } // too new for the chat to count it
    }

    func sendAgain(_ message: Message) {
        problem = nil
        Task { do { insert(answer: try await source.retry(message.id, in: message.chat)) } catch { tell(error, about: message) } }
    }
    func delete(unsent message: Message) {
        problem = nil
        _ = take(message.id)
        Task {
            do { try await source.takeBack(message.id, in: message.chat); remove(message) } catch { tell(error, about: message) }
        }
    }
    /// Beside the message, wherever that shows.
    private func tell(_ error: Error, about message: Message) {
        problem = ChatProblem.of(error).message
        problemThread = message.showsInChat ? nil : message.threadID
    }

    // MARK: Looking closely

    /// Every picture in the chat, or in the thread one was opened in, in order.
    var gallery: [(message: Message, file: Attachment)] { viewing.map { $0.among ? choices(of: $0.message, $0.part) : gallery(in: $0.thread) } ?? gallery(in: nil) }
    /// The pictures of a question's choices, in their order.
    func choices(of message: Message.ID, _ part: Int? = nil) -> [(message: Message, file: Attachment)] {
        guard let m = messages.values.lazy.compactMap({ $0.first { $0.id == message } }).first, let q = m.question?.part(part) else { return [] }
        return q.options.compactMap { one in m.pictures.first { $0.id == one.file && $0.gone != true }.map { (m, $0) } }
    }
    func gallery(in thread: Message.ID?) -> [(message: Message, file: Attachment)] {
        (selection.flatMap { messages[Self.place($0, thread)] } ?? []).filter { !$0.isPlaceholder }.flatMap { m in m.pictures.filter { $0.gone != true }.map { (m, $0) } }
    }
    var viewed: (message: Message, file: Attachment)? { viewing.flatMap { v in gallery.first { $0.file.id == v.file && $0.message.id == v.message } } }

    func view(_ file: Attachment, of message: Message, in thread: Message.ID? = nil, from: CGRect? = nil, within: CGRect? = nil, among: Bool = false, part: Int? = nil) {
        if message.isPlaceholder { return }
        viewing = Viewing(message: message.id, file: file.id, thread: thread, from: from, within: within, among: among, part: part)
    }
    /// The picture before or after the one on show.
    public func viewNext(_ by: Int) {
        let all = gallery
        guard let viewing, let i = all.firstIndex(where: { $0.file.id == viewing.file && $0.message.id == viewing.message }), all.indices.contains(i + by) else { return }
        self.viewing = Viewing(message: all[i + by].message.id, file: all[i + by].file.id, thread: viewing.thread, among: viewing.among, part: viewing.part)
    }
}

/// The thread is where the reply waits. The video itself may be in any message there.
struct Movie: Identifiable {
    let id = UUID()
    let chat: Chat.ID, thread: Message.ID
    let message: Message.ID, file: Attachment.ID
    let frame: VideoFrame?
}

extension ChatStore {
    func openFile(_ file: Attachment, of message: Message) {
        guard file.video == true else { Task { await files.open(file, of: message) }; return }
        guard !message.isPlaceholder else { return }
        showMovie(of: message, file: file.id)
    }

    func showMovie(of message: Message, file: Attachment.ID, at frame: VideoFrame? = nil) {
        guard selection == message.chat else { return }
        playing = nil
        movie = Movie(chat: message.chat, thread: message.threadID, message: frame?.message ?? message.id, file: file, frame: frame)
    }

    func reply(to movie: Movie, image: CGImage, frame: VideoFrame) {
        guard self.movie?.id == movie.id, selection == movie.chat, selected?.canWrite == true else { return }
        self.movie = nil
        pauseEdit(in: Self.place(movie.chat, movie.thread))
        replying = movie.thread
        openThread(movie.thread)
        attach([.frame(image, frame)], in: movie.thread)
    }
}
