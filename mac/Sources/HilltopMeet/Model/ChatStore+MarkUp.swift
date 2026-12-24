import CoreGraphics
import Foundation
import Observation

/// A picture being drawn on, over everything else in the window.
@MainActor @Observable public final class MarkingUp {
    /// The message box it waits in, by `ChatStore.place`.
    let place: String
    /// Hilltop's copy. One made from a sent picture joins the message box with its first mark.
    fileprivate(set) var file: WaitingFile?
    /// The picture somebody sent, if this is a copy of one.
    let sent: Viewing?
    /// Where it was in the window, to grow from there.
    let from: CGRect?
    /// Its size, in pixels, as it shows now.
    fileprivate(set) var shape: CGSize
    /// Stands in until the picture itself has been read, and while it moves.
    fileprivate(set) var still: CGImage?
    fileprivate(set) var editor: MarkupEditor?
    fileprivate(set) var problem: String?
    /// On its way back.
    var leaving = false
    /// The message box had the keyboard when this began.
    @ObservationIgnored fileprivate var wasWriting = false
    /// Everything on it is kept, in the list and in the message box.
    @ObservationIgnored fileprivate var isSettled = false
    @ObservationIgnored fileprivate var saved = Markup()

    init(place: String, file: WaitingFile?, sent: Viewing? = nil, from: CGRect?, shape: CGSize, still: CGImage?) {
        self.place = place; self.file = file; self.sent = sent; self.from = from; self.shape = shape; self.still = still
    }
    /// There is something on it that wasn't sent with it.
    var isMarked: Bool { editor?.markup.isEmpty == false }
}

extension MarkupEditor {
    /// With the words that are still being written.
    var soFar: Markup {
        guard isTyping else { return markup }
        return Markup(marks: current.filter { $0.kind != .text || $0.text?.contains { !$0.isWhitespace } == true }, crop: markup.crop)
    }
}

extension ChatStore {
    // MARK: Opening

    /// Opens a picture that waits in a message box.
    func markUp(_ file: WaitingFile, in place: String, from: CGRect? = nil) {
        guard marking == nil, file.canMarkUp, waiting(in: place).contains(where: { $0.id == file.id }) else { return }
        let opened = MarkingUp(place: place, file: file, from: from ?? files.tiles[file.id], shape: file.attachment.shape, still: files.images[file.id])
        opened.wasWriting = writing == place
        marking = opened
        Task { await read(file, for: opened) }
    }

    /// Opens a copy of a picture in a message. The copy waits in a reply in that message's thread, once there is something on it.
    func markUp(_ file: Attachment, of message: Message, showing still: CGImage? = nil) {
        guard marking == nil, canMarkUp(file, of: message) else { return }
        let sent = viewing ?? Viewing(message: message.id, file: file.id)
        let opened = MarkingUp(place: Self.place(message.chat, message.threadID), file: nil, sent: sent, from: files.seen, shape: file.shape, still: still ?? files.images[file.id])
        marking = opened
        Task {
            do {
                guard let url = await files.copy(file, of: message) else { throw ChatProblem(code: "no_picture", message: "This picture can’t be shown.") }
                let copy = try await WaitingRoom.take(.file(url), into: room)
                guard marking === opened else { drop([copy]); return }
                opened.file = copy
                await read(copy, for: opened)
            } catch { opened.problem = ChatProblem.of(error).message }
        }
    }
    /// From the menu: the picture on show, or the last one waiting where you are writing.
    public func markUpPicture() {
        if let (message, file) = viewed { return markUp(file, of: message) }
        if let (place, file) = lastPicture { markUp(file, in: place) }
    }
    public var canMarkUpPicture: Bool { marking == nil && (viewed.map { canMarkUp($0.file, of: $0.message) } ?? (lastPicture != nil)) }
    private var lastPicture: (String, WaitingFile)? {
        [openPlace, selection].compactMap { $0 }.lazy.compactMap { place in self.waiting(in: place).last(where: \.canMarkUp).map { (place, $0) } }.first
    }
    func canMarkUp(_ file: Attachment, of message: Message) -> Bool {
        file.isPicture && file.gone != true && !message.isPlaceholder && selected?.isActive == true && waiting(in: Self.place(message.chat, message.threadID)).count < WaitingRoom.most
    }

    private func read(_ file: WaitingFile, for opened: MarkingUp) async {
        // Never opened as if there were none. The next mark would be saved over them, and one of them may hide something.
        guard let kept = try? marks(of: file) else {
            if marking === opened { opened.problem = "Hilltop can’t read the marks on this picture. They haven’t been changed." }
            return
        }
        let url = file.marks.map { original($0, of: file) } ?? place(file)
        guard let editor = try? await MarkupPicture.open(url, markup: kept), marking === opened else {
            if marking === opened { opened.problem = "This picture can’t be shown." }
            return
        }
        opened.saved = kept
        editor.firstNumber = 1 + waiting(in: opened.place).prefix { $0.id != file.id }.reduce(0) { $0 + ($1.marks?.numbers.count ?? 0) }
        opened.editor = editor
    }

    // MARK: Keeping what is drawn

    /// Something was drawn, written or taken away. It is on the disk before anything else says so.
    func marked(_ opened: MarkingUp) {
        guard let editor = opened.editor, let file = opened.file, editor.soFar != opened.saved else { return }
        do {
            var marks = try file.marks ?? setAside(file)
            try JSONEncoder().encode(editor.soFar).write(to: folder(of: file).appendingPathComponent(Self.marksName), options: .atomic)
            opened.saved = editor.soFar; opened.isSettled = false
            marks.version += 1; marks.drawn = false
            if !waiting(in: opened.place).contains(where: { $0.id == file.id }) { keep.files[opened.place, default: []].append(file) }
            change(file.id, in: opened.place) { $0.marks = marks }
            opened.file = waiting(in: opened.place).first { $0.id == file.id }
        } catch {
            problem = "Hilltop couldn’t keep the marks on \(file.name.printable()). Check that your disk isn’t full and try again."
            problemThread = Self.parts(opened.place).thread
        }
    }

    /// Everything up to now counts: the marks, the list in the message box and the picture that goes. Safe to call at any time.
    func settleMarkUp() {
        guard let opened = marking, let editor = opened.editor else { return }
        editor.settle()
        marked(opened)
        // What couldn't be kept isn't shown as if it had been.
        guard !opened.isSettled, opened.saved == editor.markup else { return }
        opened.isSettled = true
        guard let file = opened.file, file.marks != nil else { return }
        if editor.markup.isEmpty {
            putBack(file, in: opened.place, joined: opened.sent == nil)
            opened.file = waiting(in: opened.place).first { $0.id == file.id } ?? opened.file.map { var plain = $0; plain.marks = nil; return plain }
        } else {
            let was = numbers(in: opened.place), size = editor.markup.size(of: editor.size)
            change(file.id, in: opened.place) { $0.marks?.numbers = editor.numbers; $0.width = max(Int(size.width.rounded()), 1); $0.height = max(Int(size.height.rounded()), 1) }
            renumber(opened.place, was: was)
            // The message box shows it at once. The file that goes takes a moment longer.
            if let still = editor.still(maxPixels: 1200) { files.replace(still, as: file.id) }
            opened.file = waiting(in: opened.place).first { $0.id == file.id }
            drawMarks(in: opened.place)
        }
        opened.shape = opened.file?.attachment.shape ?? opened.shape
        opened.still = files.images[file.id] ?? opened.still
    }

    /// On an iPhone the keyboard comes back if it was there, or if there are numbers to write beside or a reply to finish.
    func resumesWriting(in place: String) -> Bool {
        guard let marking, marking.leaving, marking.place == place else { return false }
        return marking.wasWriting || marking.sent != nil || !numbers(in: place).isEmpty && NumberedList.blank(in: RichText(markdown: keep.drafts[place] ?? "").lines) != nil
    }

    /// Gone from the screen. Nothing is lost by it.
    func closeMarkUp() {
        guard let opened = marking else { return }
        settleMarkUp()
        marking = nil; browsing = false
        // A copy nobody drew on.
        if let file = opened.file, !waiting(in: opened.place).contains(where: { $0.id == file.id }) { drop([file]) }
    }

    /// Takes everything off a waiting picture.
    func removeMarks(from file: WaitingFile, in place: String) {
        guard file.marks != nil else { return }
        putBack(file, in: place, joined: true)
    }

    // MARK: Numbers

    /// All the numbers on what waits in a message box, in order. They carry on from one picture to the next, so 2 means one thing.
    func numbers(in place: String) -> [Mark.ID] { waiting(in: place).flatMap { $0.marks?.numbers ?? [] } }

    func renumber(_ place: String, was: [Mark.ID]) {
        var first = 1
        for file in waiting(in: place) {
            guard let marks = file.marks else { continue }
            if marks.first != first, !marks.numbers.isEmpty { change(file.id, in: place) { $0.marks?.first = first; $0.marks?.version += 1; $0.marks?.drawn = false } }
            first += marks.numbers.count
        }
        let draft = keep.drafts[place] ?? "", next = NumberedList.follow(draft, from: was, to: numbers(in: place))
        if next != draft { keep.drafts[place] = next.isEmpty ? nil : next }
    }

    // MARK: The files

    private static let marksName = "marks.json"
    private func folder(of file: WaitingFile) -> URL { place(file).deletingLastPathComponent() }
    private func original(_ marks: WaitingFile.Marks, of file: WaitingFile) -> URL { folder(of: file).appendingPathComponent("original").appendingPathComponent(marks.original) }
    private func marks(of file: WaitingFile) throws -> Markup {
        guard file.marks != nil else { return Markup() }
        return try JSONDecoder().decode(Markup.self, from: Data(contentsOf: folder(of: file).appendingPathComponent(Self.marksName)))
    }
    private func change(_ id: WaitingFile.ID, in place: String, _ edit: (inout WaitingFile) -> Void) {
        guard let i = keep.files[place]?.firstIndex(where: { $0.id == id }) else { return }
        edit(&keep.files[place]![i])
    }

    /// Keeps the picture as it came, beside the one that goes.
    private func setAside(_ file: WaitingFile) throws -> WaitingFile.Marks {
        let marks = WaitingFile.Marks(original: file.name, width: file.width ?? 0, height: file.height ?? 0), to = original(marks, of: file)
        try FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if !FileManager.default.fileExists(atPath: to.path) { try FileManager.default.copyItem(at: place(file), to: to) }
        return marks
    }

    /// The picture as it came, with nothing on it. A copy of a sent one leaves the message box again.
    private func putBack(_ file: WaitingFile, in place: String, joined: Bool) {
        guard let marks = file.marks else { return }
        let was = numbers(in: place), folder = self.folder(of: file), before = self.place(file)
        guard joined else {
            keep.files[place]?.removeAll { $0.id == file.id }
            if keep.files[place]?.isEmpty == true { keep.files[place] = nil }
            return renumber(place, was: was)
        }
        let to = folder.appendingPathComponent(marks.original), new = folder.appendingPathComponent(UUID().uuidString)
        do {
            try FileManager.default.copyItem(at: original(marks, of: file), to: new)
            if FileManager.default.fileExists(atPath: to.path) { _ = try FileManager.default.replaceItemAt(to, withItemAt: new) } else { try FileManager.default.moveItem(at: new, to: to) }
        } catch { problem = "Hilltop couldn’t take the marks off \(file.name.printable()). Check that your disk isn’t full and try again."; return }
        change(file.id, in: place) {
            $0.name = marks.original; $0.width = marks.width; $0.height = marks.height; $0.marks = nil
            $0.size = Int64((try? to.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        }
        if saveNow() {
            for old in [folder.appendingPathComponent("original"), folder.appendingPathComponent(Self.marksName)] + (before == to ? [] : [before]) { try? FileManager.default.removeItem(at: old) }
        }
        renumber(place, was: was)
        if let plain = waiting(in: place).first(where: { $0.id == file.id }) { Task { await files.showAgain(plain, at: to) } }
    }

    /// Draws the marks into the files that go, wherever they have changed.
    func drawMarks(in place: String) {
        for file in waiting(in: place) where file.marks?.drawn == false {
            let before = files.drawing[file.id]
            files.drawing[file.id] = Task { await before?.value; await draw(file.id, in: place) }
        }
    }
    private func draw(_ id: WaitingFile.ID, in place: String) async {
        guard let file = waiting(in: place).first(where: { $0.id == id }), let marks = file.marks, !marks.drawn else { return }
        let folder = self.folder(of: file), work = folder.appendingPathComponent("drawing"), before = self.place(file)
        try? FileManager.default.removeItem(at: work)
        defer { try? FileManager.default.removeItem(at: work) }
        do {
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let made = try await MarkupPicture.flatten(original(marks, of: file), try self.marks(of: file), firstNumber: marks.first, to: work.appendingPathComponent(marks.original))
            // More was drawn meanwhile. That has its own turn.
            guard waiting(in: place).first(where: { $0.id == id })?.marks == marks else { return }
            let to = folder.appendingPathComponent(made.file.lastPathComponent)
            if FileManager.default.fileExists(atPath: to.path) { _ = try FileManager.default.replaceItemAt(to, withItemAt: made.file) } else { try FileManager.default.moveItem(at: made.file, to: to) }
            let size = Int64((try? to.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
            change(id, in: place) { $0.name = to.lastPathComponent; $0.size = size; $0.width = made.width; $0.height = made.height; $0.marks?.drawn = true }
            // Under another ending, the old one goes only once the new one is written down.
            if before != to, saveNow() { try? FileManager.default.removeItem(at: before) }
            await files.showAgain(waiting(in: place).first { $0.id == id } ?? file, at: to)
        } catch {}
    }

    /// Whether every picture that waits shows its marks. One that doesn't stays, because what should be hidden would still be in it.
    func finishMarks(in place: String) async -> Bool {
        drawMarks(in: place)
        for file in waiting(in: place) { await files.drawing[file.id]?.value }
        guard let left = waiting(in: place).first(where: { $0.marks?.drawn == false }) else { return true }
        problem = (try? marks(of: left)) == nil ? "Hilltop can’t read the marks on \(left.name.printable()), so it wasn’t sent. Remove the marks, or take the picture out."
            : "Hilltop couldn’t finish the marks on \(left.name.printable()). Check that your disk isn’t full and try again."
        problemThread = Self.parts(place).thread
        return false
    }
}
