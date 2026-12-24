import Foundation
import ImageIO
import Observation

/// Pictures and files on their way in, and the pictures on screen.
@MainActor @Observable
public final class FileShelf {
    public enum State: Equatable, Sendable {
        /// Nil until it is known how far.
        case loading(Double?)
        /// What went wrong. It can be tried again.
        case failed(String)
        /// Nor would trying again help.
        case gone(String)
    }

    private(set) var states: [Attachment.ID: State] = [:]
    private(set) var images: [Attachment.ID: CGImage] = [:]
    /// Your own files on their way out.
    private(set) var sending: [Attachment.ID: Double] = [:]
    /// Just saved, for a moment.
    private(set) var saved: Set<Attachment.ID> = []
    /// Files still being copied into each message box, by its `place`.
    var adding: [String: Int] = [:]
    @ObservationIgnored var copying: [String: Task<Void, Never>] = [:]
    /// How many couldn't be added to each.
    @ObservationIgnored var refused: [String: Int] = [:]
    /// Why, for a chat you had left by then. It shows when you open it again.
    @ObservationIgnored var untold: [Chat.ID: (why: String, thread: Message.ID?)] = [:]
    /// Marks being drawn into the files that go, one after another for each.
    @ObservationIgnored var drawing: [WaitingFile.ID: Task<Void, Never>] = [:]
    /// Where the picture being looked at closely is in the window.
    @ObservationIgnored var seen: CGRect?
    /// Where each waiting picture is in the window.
    var tiles: [WaitingFile.ID: CGRect] = [:]
    @ObservationIgnored var tidying: Task<Void, Never>?
    /// A file to look at in the system's own viewer.
    var looking: URL?

    private struct Want { let file: Attachment, message: Message, asked: Bool }
    private let source: any FileSource
    @ObservationIgnored private var queue: [Want] = []
    @ObservationIgnored private var running = 0
    /// One picture can be on screen in the chat and in a thread.
    private struct Spot: Hashable { let file: Attachment.ID; var thread: Message.ID? }
    @ObservationIgnored private var visible: Set<Spot> = []
    func isVisible(_ id: Attachment.ID) -> Bool { visible.contains { $0.file == id } }
    /// The one being looked at closely.
    @ObservationIgnored private var closeUp: Attachment.ID?
    @ObservationIgnored private var failed: [Attachment.ID: Want] = [:]
    @ObservationIgnored private var originals: [Attachment.ID: URL] = [:]
    /// Oldest first, to let go of pictures nobody is looking at.
    @ObservationIgnored private var recent: [Attachment.ID] = []
    @ObservationIgnored private var generation = 0
    static let atOnce = 3
    #if os(iOS)
    static let memory = 100_000_000
    #else
    static let memory = 200_000_000
    #endif
    private static let noPicture = "This picture can’t be shown."

    init(source: any FileSource) { self.source = source }

    // MARK: Pictures in the chat

    /// A picture has come on screen. Larger ones wait until they're asked for.
    func show(_ file: Attachment, of message: Message, in thread: Message.ID? = nil, asked: Bool = false) {
        visible.insert(Spot(file: file.id, thread: thread))
        get(file, of: message, asked: asked)
    }
    func hide(_ file: Attachment, in thread: Message.ID? = nil) { visible.remove(Spot(file: file.id, thread: thread)) }
    func lookClosely(at file: Attachment, of message: Message) {
        closeUp = file.id
        get(file, of: message, asked: true)
    }
    func lookAway() { closeUp = nil }

    private func get(_ file: Attachment, of message: Message, asked: Bool) {
        guard images[file.id] == nil, !message.isPlaceholder, file.gone != true, asked || !file.waitsToBeAsked else { return }
        switch states[file.id] {
        case .loading, .gone: return
        case .failed, nil: break
        }
        states[file.id] = .loading(nil)
        queue.append(Want(file: file, message: message, asked: asked))
        next()
    }

    /// The connection is back. Pictures on screen are fetched again. A file is yours to ask for again, so it shows its size instead of what went wrong.
    func tryAgain() {
        let again = failed.values.filter { isVisible($0.file.id) }
        for want in failed.values where !want.file.isPicture { if case .failed = states[want.file.id] { states[want.file.id] = nil } }
        failed = [:]
        for want in again { get(want.file, of: want.message, asked: true) }
    }

    func reset() {
        generation += 1
        for task in copying.values { task.cancel() }
        copying = [:]
        tidying?.cancel()
        tidying = nil
        states = [:]
        images = [:]
        sending = [:]
        saved = []
        adding = [:]
        refused = [:]
        untold = [:]
        looking = nil
        queue = []
        visible = []
        closeUp = nil
        failed = [:]
        originals = [:]
        recent = []
    }

    /// What came on screen last goes first, and what has left again can wait.
    private func next() {
        while running < Self.atOnce, let want = queue.popLast() {
            let id = want.file.id
            guard want.asked || isVisible(id) else { states[id] = nil; continue }
            let gen = generation
            running += 1
            Task {
                do {
                    let fresh = try await source.picture(id, of: want.message.id, in: want.message.chat, large: false, progress: follow(id))
                    guard let image = await Self.read(fresh.path) else { throw ChatProblem(code: "no_picture", message: Self.noPicture) }
                    if self.generation == gen {
                        originals[id] = URL(fileURLWithPath: fresh.original)
                        keep(image, as: id)
                        states[id] = nil
                    }
                } catch {
                    if self.generation == gen { fail(want, error) }
                }
                running -= 1
                next()
            }
        }
    }

    private func fail(_ want: Want, _ error: Error) {
        let problem = ChatProblem.of(error), id = want.file.id
        states[id] = ["file_gone", "no_picture"].contains(problem.code) ? .gone(problem.message) : .failed(problem.message)
        if problem.code == "offline" { failed[id] = want }
    }

    private func follow(_ id: Attachment.ID) -> @Sendable (Double) -> Void {
        { [weak self] done in Task { @MainActor in if case .loading = self?.states[id] { self?.states[id] = .loading(done) } } }
    }

    private func keep(_ image: CGImage, as id: Attachment.ID) {
        images[id] = image
        recent.removeAll { $0 == id }; recent.append(id)
        var total = images.values.reduce(0) { $0 + $1.bytesPerRow * $1.height }
        for old in recent where total > Self.memory && !isVisible(old) && old != id && old != closeUp {
            total -= images[old].map { $0.bytesPerRow * $0.height } ?? 0
            images[old] = nil
        }
        recent.removeAll { images[$0] == nil }
    }

    /// For a closer look.
    func large(_ file: Attachment, of message: Message) async throws -> CGImage {
        let fresh = try await source.picture(file.id, of: message.id, in: message.chat, large: true, progress: { _ in })
        guard let image = await Self.read(fresh.path) else { throw ChatProblem(code: "no_picture", message: Self.noPicture) }
        originals[file.id] = URL(fileURLWithPath: fresh.original)
        return image
    }

    private struct Drawn: @unchecked Sendable { let image: CGImage? }
    /// Given a fresh copy from the command, a file of your own, or a forwarded Hilltop photo for its composer thumbnail.
    static func read(_ path: String, atMost size: Int? = nil) async -> CGImage? {
        await Task.detached(priority: .userInitiated) {
            guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return Drawn(image: nil) }
            guard let size else { return Drawn(image: CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)) }
            return Drawn(image: CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                                                kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: size] as CFDictionary))
        }.value.image
    }

    // MARK: Your own, on the way out

    func show(_ waiting: WaitingFile, at url: URL) async {
        guard waiting.width != nil, images[waiting.id] == nil, let image = await Self.read(url.path, atMost: 1200) else { return }
        visible.insert(Spot(file: waiting.id))
        keep(image, as: waiting.id)
    }
    /// It looks different now.
    func replace(_ image: CGImage, as id: WaitingFile.ID) { visible.insert(Spot(file: id)); keep(image, as: id) }
    func showAgain(_ waiting: WaitingFile, at url: URL) async {
        // It may have been sent or taken out while it was read.
        guard images[waiting.id] != nil, let image = await Self.read(url.path, atMost: 1200), images[waiting.id] != nil else { return }
        replace(image, as: waiting.id)
    }
    func letGo(_ waiting: WaitingFile) { drawing[waiting.id] = nil; tiles[waiting.id] = nil; visible.remove(Spot(file: waiting.id)); images[waiting.id] = nil; recent.removeAll { $0 == waiting.id } }

    /// A message has taken the place of the one shown while it was being sent. Its pictures stay where they are.
    /// `last` is false while the other still shows, in the chat or in a thread.
    func carry(_ place: Message, to real: Message, last: Bool = true) {
        for (from, to) in zip(place.files ?? [], real.files ?? []) {
            if let path = to.path { originals[to.id] = URL(fileURLWithPath: path) }
            guard let image = images[from.id] else { continue }
            for spot in visible where spot.file == from.id { visible.insert(Spot(file: to.id, thread: spot.thread)) }
            if images[to.id] == nil { keep(image, as: to.id) }
            guard last else { continue }
            visible = visible.filter { $0.file != from.id }
            images[from.id] = nil; recent.removeAll { $0 == from.id }
        }
    }
    func sent(_ progress: FileProgress) { sending[progress.file] = progress.fraction }
    /// Whether the files of a message are all there. It then goes at once, or after the ones you sent before it.
    func areSent(_ message: Message) -> Bool { message.files?.allSatisfy { sending[$0.id] ?? 0 >= 1 } ?? false }
    func arrived(_ message: Message) {
        guard message.pos != nil, !sending.isEmpty else { return }
        for file in message.files ?? [] { sending[file.id] = nil }
    }

    // MARK: Opening, saving and handing out

    /// The file itself, fetched if it isn't here.
    private func original(_ file: Attachment, of message: Message) async -> URL? {
        if let here = originals[file.id] ?? file.path.map(URL.init(fileURLWithPath:)), FileManager.default.fileExists(atPath: here.path) { return here }
        if case .loading = states[file.id] { return nil }
        states[file.id] = .loading(nil)
        do {
            let url = try await source.fetch(file.id, of: message.id, in: message.chat, to: nil, progress: follow(file.id))
            originals[file.id] = url; states[file.id] = nil
            if file.isPicture { get(file, of: message, asked: true) }
            return url
        } catch { fail(Want(file: file, message: message, asked: true), error); return nil }
    }

    /// A copy of its own, to open, drag or paste. The one Hilltop keeps stays as it arrived.
    nonisolated static func handOut(_ url: URL) -> URL? {
        let folder = outbox.appendingPathComponent(UUID().uuidString), copy = folder.appendingPathComponent(url.lastPathComponent)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try FileManager.default.copyItem(at: url, to: copy)
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: copy.path)
            return copy
        } catch { return nil }
    }
    private nonisolated static let outbox = FileManager.default.temporaryDirectory.appendingPathComponent("Hilltop files")
    /// Where photos and pasted files land before they're copied into a message box. Nothing is on its way when the app starts.
    nonisolated static let arriving = FileManager.default.temporaryDirectory.appendingPathComponent("Hilltop arriving")

    /// A copy to hand out right now, if the file is here.
    func copyInHand(_ file: Attachment) -> URL? {
        let here = originals[file.id] ?? file.path.map(URL.init(fileURLWithPath:))
        return here.flatMap(Self.handOut)
    }
    func copy(_ file: Attachment, of message: Message) async -> URL? { await original(file, of: message).flatMap(Self.handOut) }
    func open(_ file: Attachment, of message: Message) async { if let url = await copy(file, of: message) { looking = url } }

    func save(_ file: Attachment, of message: Message, to folder: URL) async -> URL? {
        guard await original(file, of: message) != nil else { return nil }
        do {
            let url = try await source.fetch(file.id, of: message.id, in: message.chat, to: folder, progress: { _ in })
            saved.insert(file.id)
            Task { try? await Task.sleep(for: .seconds(2)); saved.remove(file.id) }
            return url
        } catch { fail(Want(file: file, message: message, asked: true), error); return nil }
    }

    /// Copies handed out last time, and anything in the waiting room that no message box has.
    nonisolated static func tidy(_ room: URL, keeping: Set<String>) -> Task<Void, Never> {
        // Listed now, so that nothing added while this runs is taken for a leftover.
        let left = ((try? FileManager.default.contentsOfDirectory(atPath: room.path)) ?? []).filter { UUID(uuidString: $0) != nil && !keeping.contains($0) }
        let lost = (try? FileManager.default.contentsOfDirectory(at: arriving, includingPropertiesForKeys: nil)) ?? []
        // Not any lower. On a busy Mac that can wait for minutes, and the files with it.
        return Task.detached(priority: .utility) {
            let files = FileManager.default
            for old in lost { try? files.removeItem(at: old) }
            for old in (try? files.contentsOfDirectory(at: outbox, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
                let made = (try? old.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .now
                if made.timeIntervalSinceNow < -86_400 { try? files.removeItem(at: old) }
            }
            for old in left { try? files.removeItem(at: room.appendingPathComponent(old)) }
        }
    }
}
