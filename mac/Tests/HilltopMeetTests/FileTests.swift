import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import XCTest
@testable import HilltopMeet

@MainActor final class FileTests: XCTestCase {
    private var folder: URL!
    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("hilltop-files-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    private func image(_ w: Int, _ h: Int, red: Double = 0.2) -> CGImage {
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(srgbRed: red, green: 0.5, blue: 0.4, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        return c.makeImage()!
    }
    private func data(_ image: CGImage, _ type: UTType, _ about: [CFString: Any] = [:]) -> Data {
        let out = NSMutableData(), d = CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(d, image, about as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(d))
        return out as Data
    }
    private func write(_ name: String, _ data: Data) throws -> URL { let url = folder.appendingPathComponent(name); try data.write(to: url); return url }
    private func ready(_ source: SampleSource = Sample.source(), file: String = "window.json") async -> ChatStore {
        let store = ChatStore(source: source, file: folder.appendingPathComponent("app").appendingPathComponent(file))
        await store.load()
        return store
    }
    private func wait(_ what: String, line: UInt = #line, until done: () async -> Bool) async {
        for _ in 0..<400 { if await done() { return }; try? await Task.sleep(for: .milliseconds(10)) }
        XCTFail(what, line: line)
    }
    private func left(in store: ChatStore) -> [String] { (try? FileManager.default.contentsOfDirectory(atPath: store.room.path)) ?? [] }

    // MARK: In the message box

    /// What waits is Hilltop's own copy. It outlives the original, another chat and a quit.
    func testWaitingFilesAreNotLost() async throws {
        let store = await ready(), picture = try write("corner.png", data(image(80, 50), .png)), notes = try write("notes.txt", Data("drift".utf8))
        store.attach([.file(picture), .file(notes)])
        await store.attached()
        XCTAssertNil(store.problem)
        XCTAssertEqual(store.waiting(in: "kart").map(\.name), ["corner.png", "notes.txt"])
        XCTAssertEqual(store.waiting(in: "kart").first?.attachment.shape, CGSize(width: 80, height: 50))
        XCTAssertNotNil(store.files.images[store.waiting(in: "kart")[0].id])
        try FileManager.default.createDirectory(at: store.room.appendingPathComponent(UUID().uuidString), withIntermediateDirectories: true) // left by a crash
        try FileManager.default.removeItem(at: picture); try Data("changed".utf8).write(to: notes)
        store.selection = "Mika"
        XCTAssertTrue(store.waiting(in: "Mika").isEmpty)
        store.stop()

        let again = await ready()
        await again.files.tidying?.value
        XCTAssertEqual(left(in: again).count, 2, "leftovers are cleared at launch")
        let kept = again.waiting(in: "kart")
        XCTAssertEqual(kept.map(\.name), ["corner.png", "notes.txt"])
        XCTAssertEqual(try String(contentsOf: again.place(kept[1]), encoding: .utf8), "drift")
        again.detach(kept[0], from: "kart")
        await wait("its copy goes with it") { self.left(in: again) == [kept[1].id] }
        // A file that has gone missing isn't offered.
        try FileManager.default.removeItem(at: again.room)
        again.stop()
        let third = await ready()
        XCTAssertTrue(third.waiting(in: "kart").isEmpty)
    }

    func testWhatCannotBeAdded() async throws {
        let store = await ready()
        store.attach([.file(folder.appendingPathComponent("nothing.txt"))]); await store.attached()
        XCTAssertEqual(store.problem, "Hilltop can’t read nothing.txt.")
        let small = try write("a.txt", Data("a".utf8))
        store.attach(Array(repeating: .file(small), count: 31)); await store.attached()
        XCTAssertEqual(store.waiting(in: "kart").count, 30)
        XCTAssertEqual(store.problem, "Send up to 30 files at a time.")
        XCTAssertEqual(left(in: store).count, 30, "nothing is left of what was refused")
    }

    func testWhereALargeFileComesFrom() throws {
        func about(_ from: String, _ file: String) throws -> String {
            let message = try CommandSource.decoder().decode(Message.self, from: Data(#"{"id":"1","chat":"kart","pos":4,"at":1,"kind":"message","from":\#(from),"text":"","in_chat":true,"files":[{"id":"2","name":"chicken.ply","size":1200000000\#(file)}]}"#.utf8))
            return message.files![0].about(in: message)
        }
        let max = #"{"seat":"a","name":"Max","label":"Max"}"#, me = #"{"seat":"b","name":"Sam","label":"Sam","mine":true}"#
        XCTAssertEqual(try about(max, #","straight":true"#), "1.2 GB, straight from Max")
        XCTAssertEqual(try about(max, #","straight":true,"path":"/x""#), "1.2 GB")
        XCTAssertEqual(try about(me, #","straight":true,"path":"/x""#), "1.2 GB, goes while Hilltop is open")
        XCTAssertEqual(try about(me, #","straight":true"#), "1.2 GB, straight from where you sent it")
        XCTAssertEqual(try about(max, ""), "1.2 GB")
    }

    /// A folder, or a document that is secretly one, goes as a single compressed file.
    func testAFolderIsCompressed() async throws {
        let textures = folder.appendingPathComponent("Textures")
        try FileManager.default.createDirectory(at: textures, withIntermediateDirectories: true)
        try Data("grass".utf8).write(to: textures.appendingPathComponent("grass.txt"))
        let store = await ready()
        store.attach([.file(textures)]); await store.attached()
        let file = try XCTUnwrap(store.waiting(in: "kart").first)
        XCTAssertEqual(file.name, "Textures.zip")
        XCTAssertEqual(try Data(contentsOf: store.place(file)).prefix(2), Data("PK".utf8))
    }

    /// An iPhone photo becomes one everybody can open, the right way up. Of what the camera noted, it keeps only the time.
    func testIPhonePhotosAreConverted() async throws {
        let photo = data(image(120, 80), .heic, [kCGImagePropertyOrientation: 6, kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 12.5, kCGImagePropertyGPSLatitudeRef: "N"],
                                                      kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFModel: "Pixelbox 3"],
                                                      kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2026:07:04 10:11:12", kCGImagePropertyExifOffsetTimeOriginal: "+05:45", kCGImagePropertyExifFNumber: 1.8]])
        let store = await ready()
        store.attach([.file(try write("IMG_0042.HEIC", photo)), .picture(data(image(60, 40), .tiff))]); await store.attached()
        let files = store.waiting(in: "kart")
        XCTAssertEqual(files.map(\.name), ["IMG_0042.jpg", "Picture.png"])
        XCTAssertEqual(files.map(\.attachment.shape), [CGSize(width: 80, height: 120), CGSize(width: 60, height: 40)])
        let made = try XCTUnwrap(CGImageSourceCreateWithURL(store.place(files[0]) as CFURL, nil))
        XCTAssertEqual(CGImageSourceGetType(made) as String?, UTType.jpeg.identifier)
        let about = CGImageSourceCopyPropertiesAtIndex(made, 0, nil) as? [CFString: Any]
        XCTAssertNil(about?[kCGImagePropertyGPSDictionary])
        XCTAssertNil((about?[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFModel])
        let noted = about?[kCGImagePropertyExifDictionary] as? [CFString: Any]
        XCTAssertEqual(noted?[kCGImagePropertyExifDateTimeOriginal] as? String, "2026:07:04 10:11:12")
        XCTAssertNil(noted?[kCGImagePropertyExifFNumber]); XCTAssertNil(noted?[kCGImagePropertyExifOffsetTimeOriginal])
        XCTAssertEqual(CGImageSourceGetType(CGImageSourceCreateWithURL(store.place(files[1]) as CFURL, nil)!) as String?, UTType.png.identifier)
    }

    /// A raw photo or a scan chosen as a photo becomes a JPEG so everyone can view it; chosen as a file it goes as it is.
    func testOtherPhotosAreConvertedToo() async throws {
        let scan = data(image(120, 80), .tiff, [kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 12.5, kCGImagePropertyGPSLatitudeRef: "N"],
                                                kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2026:07:04 10:11:12"]])
        func comes(_ name: String, _ data: Data) throws -> URL {
            let own = folder.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
            try data.write(to: own.appendingPathComponent(name))
            return own.appendingPathComponent(name)
        }
        func about(_ url: URL) -> [CFString: Any] { CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] } ?? [:] }
        let photo = try comes("IMG_0043.tiff", scan), film = try comes("lap.mov", Data("film".utf8)), file = try write("scan.tiff", scan)
        XCTAssertNotNil(about(file)[kCGImagePropertyGPSDictionary])
        let store = await ready()
        store.attach([.photo { photo }, .photo { film }, .file(file)]); await store.attached()
        XCTAssertNil(store.problem)
        let files = store.waiting(in: "kart")
        XCTAssertEqual(files.map(\.name), ["IMG_0043.jpg", "lap.mov", "scan.tiff"])
        let made = about(store.place(files[0]))
        XCTAssertNil(made[kCGImagePropertyGPSDictionary])
        XCTAssertEqual((made[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifDateTimeOriginal] as? String, "2026:07:04 10:11:12")
        XCTAssertEqual(try Data(contentsOf: store.place(files[2])), scan)
        // One that can't be opened doesn't go at all, because nobody knows what it says.
        let broken = try comes("IMG_0044.dng", Data("no photo".utf8))
        store.attach([.photo { broken }]); await store.attached()
        XCTAssertEqual(store.problem, "Hilltop can’t read IMG_0044.dng.")
        XCTAssertEqual(store.waiting(in: "kart").count, 3)
    }

    /// Words that were to go with a photo don't go without it.
    func testAMessageWaitsWhenItsPhotoCannotBeAdded() async throws {
        let source = Sample.source(), store = await ready(source), before = store.messages["kart"]?.count
        store.keep.drafts["kart"] = "Look at this"
        store.attach([.photo { try await Task.sleep(for: .milliseconds(50)); throw ChatProblem(code: "no_file", message: "No connection.") }])
        await store.send()
        XCTAssertEqual(store.problem, "No connection.")
        XCTAssertEqual(store.keep.drafts["kart"], "Look at this")
        XCTAssertEqual(store.messages["kart"]?.count, before)
        // Now you know. Sending again sends the words.
        await store.send()
        XCTAssertEqual(store.messages["kart"]?.last?.text, "Look at this")
        // What went wrong in a chat you have left doesn't show in the next one.
        store.attach([.photo { try await Task.sleep(for: .milliseconds(50)); throw ChatProblem(code: "no_file", message: "No connection.") }])
        store.selection = "Mika"
        await store.files.copying["kart"]?.value
        XCTAssertNil(store.problem)
        // It shows when you're back, once.
        store.selection = "kart"
        XCTAssertEqual(store.problem, "No connection.")
        store.selection = "Mika"; store.selection = "kart"
        XCTAssertNil(store.problem)
    }

    /// A file you asked for without a connection says so until there is one. Then it can be asked for again, and doesn't open by itself.
    func testAFileForgetsAProblemWithTheConnection() async throws {
        let source = Sample.source(), store = await ready(source)
        let message = Message(id: "m", chat: "kart", pos: 9, at: 0, kind: "message", text: "", files: [Attachment(id: "laps", name: "laps.csv", size: 4)]), file = message.files![0]
        await source.fail(with: ChatProblem(code: "offline", message: "No connection."))
        await store.files.open(file, of: message)
        XCTAssertEqual(store.files.states["laps"], .failed("No connection."))
        await store.apply(.connection(server: "https://chat.example.org", online: true))
        XCTAssertNil(store.files.states["laps"])
        XCTAssertNil(store.files.looking)
    }

    /// Some things take long to get here. You can leave them out without waiting, and nothing of them stays.
    func testWhatIsStillBeingAddedCanBeLeftOut() async throws {
        let store = await ready(), notes = try write("notes.txt", Data("drift".utf8)), late = folder.appendingPathComponent("late"), gate = Gate()
        store.attach([.file(notes)]); await store.attached()
        func slow(_ n: Int) throws -> Incoming {
            let own = late.appendingPathComponent("\(n)"), url = own.appendingPathComponent("IMG_\(n).png")
            try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true); try data(image(20, 10), .png).write(to: url)
            // It doesn't notice being called off, like a copy from a slow disk.
            return .photo { await gate.pass(); return url }
        }
        store.attach([try slow(1), try slow(2)]); store.attach([try slow(3)])
        XCTAssertEqual(store.files.adding["kart"], 3)
        XCTAssertTrue(store.isSending, "it has to be here before it can go")
        store.keep.drafts["kart"] = "Here are my notes"
        let sending = Task { await store.send() }
        await Task.yield()
        store.stopAdding(to: "kart")
        XCTAssertNil(store.files.adding["kart"])
        await wait("the words go with what was there") { store.messages["kart"]?.last?.files?.map(\.name) == ["notes.txt"] && store.waiting(in: "kart").isEmpty }
        // They show at once, and have gone a moment later.
        await wait("nothing is on its way any more") { !store.isSending }
        XCTAssertNil(store.problem)
        store.attach([.file(notes)])
        await wait("the next one doesn't wait for them") { store.waiting(in: "kart").count == 1 }
        await gate.open(); await sending.value
        await wait("what came late is cleared") { (try? FileManager.default.contentsOfDirectory(atPath: late.path)) == [] }
        await wait("and its copies") { self.left(in: store).count == 1 }
        XCTAssertEqual(store.waiting(in: "kart").map(\.name), ["notes.txt"])
        XCTAssertEqual(store.files.adding["kart"], 0)
    }
    private actor Gate {
        private var isOpen = false, waiting: [CheckedContinuation<Void, Never>] = []
        func pass() async { if !isOpen { await withCheckedContinuation { waiting.append($0) } } }
        func open() { isOpen = true; waiting.forEach { $0.resume() }; waiting = [] }
    }

    /// An iPhone asks for more time while something is on its way, also in a chat that isn't open.
    func testItKnowsWhatIsOnItsWayInEveryChat() async throws {
        let store = await ready()
        XCTAssertFalse(store.isSending)
        var other = try XCTUnwrap(store.chats.first { $0.id != "kart" })
        other.pending = 1; other.server = "https://chat.example.org"; other.changed = (other.changed ?? 0) + 1
        await store.apply(.changed(other))
        XCTAssertTrue(store.isSending)
        await store.apply(.connection(server: "https://chat.example.org", online: false))
        XCTAssertFalse(store.isSending, "nothing goes without a connection")
        await store.apply(.connection(server: "https://chat.example.org", online: true))
        other.pending = 0; other.changed = (other.changed ?? 0) + 1
        await store.apply(.changed(other))
        XCTAssertFalse(store.isSending)
    }

    /// Passing on someone else's picture keeps it as it came (no re-encoding) while still showing its thumbnail in the composer.
    func testForwardedHilltopFileKeepsBytesAndShowsThumbnail() async throws {
        let store = await ready()
        func marked(_ name: String, by app: String, _ type: UTType) throws -> Incoming {
            let url = try write(name, data(image(80, 50), type)), mark = "0081;6584fe1a;\(app);A1B2"
            XCTAssertEqual(setxattr(url.path, "com.apple.quarantine", mark, mark.utf8.count, 0, 0), 0)
            return .file(url)
        }
        // Its own copies, the way they leave the chat by dragging or copying.
        guard case .file(let kept) = try marked("corner.png", by: "Hilltop", .png) else { return }
        store.attach([.file(try XCTUnwrap(FileShelf.handOut(kept))), try marked("photo.heic", by: "Hilltop", .heic), try marked("sky.png", by: "Safari", .png)])
        await store.attached()
        let files = store.waiting(in: "kart")
        XCTAssertEqual(files.map(\.name), ["corner.png", "photo.heic", "sky.png"])
        XCTAssertEqual(files.map { $0.width != nil }, [true, false, true])
        XCTAssertEqual(files.map { store.files.images[$0.id] != nil }, [true, false, true])
        XCTAssertEqual(files[0].attachment.symbol, "photo")
        XCTAssertEqual(files[0].size, Int64(try Data(contentsOf: kept).count))
    }

    // MARK: Pasting, on a pasteboard of its own

    func testWhatAPasteBrings() throws {
        let board = NSPasteboard.withUniqueName(), png = data(image(10, 10), .png), file = try write("corner.png", png)
        defer { board.releaseGlobally() }
        func copied(_ fill: (NSPasteboardItem) -> Void) -> [Incoming] {
            let item = NSPasteboardItem(); fill(item)
            board.clearContents(); board.writeObjects([item])
            return Handover.copied(board)
        }
        if case .file(let url)? = copied({ $0.setString(file.absoluteString, forType: .fileURL); $0.setString("corner.png", forType: .string) }).first { XCTAssertEqual(url.lastPathComponent, "corner.png") } else { XCTFail("a file copied in the Finder") }
        if case .picture(let d)? = copied({ $0.setData(png, forType: .png) }).first { XCTAssertEqual(d, png) } else { XCTFail("a screenshot") }
        XCTAssertEqual(copied { $0.setData(png, forType: .png); $0.setString("https://example.org/corner.png", forType: .string) }.count, 1, "a picture from a browser")
        XCTAssertEqual(copied { $0.setData(png, forType: .png); $0.setString("Lap\tTime", forType: .string) }.count, 0, "cells from a spreadsheet are words")
        XCTAssertEqual(copied { $0.setString("https://example.org/corner.png", forType: .string) }.count, 0)
        XCTAssertEqual(copied { $0.setString("https://example.org", forType: .URL) }.count, 0, "a link isn't a file")
    }

    func testTheMessageBoxPastesFilesAndWords() throws {
        let yours = Clipboard.board, board = NSPasteboard.withUniqueName(); Clipboard.board = board; defer { board.releaseGlobally(); Clipboard.board = yours }
        var text = "", taken = 0
        let host = NSHostingView(rootView: ComposerText(text: Binding { text } set: { text = $0 }, now: { text }, height: .constant(34), label: "Message", theme: .light, writing: Writing(), mention: .constant(nil), completion: .constant(nil),
                                                        focusToken: nil, onSend: {}, onMenuKey: { _ in false }, onCancel: {}, onPaste: { board, doIt in let n = Handover.copied(board).count; if doIt { taken += n }; return n > 0 }))
        host.frame = NSRect(x: 0, y: 0, width: 300, height: 60); host.layoutSubtreeIfNeeded()
        func find(_ v: NSView) -> ComposerText.FocusingTextView? { v as? ComposerText.FocusingTextView ?? v.subviews.lazy.compactMap(find).first }
        let box = try XCTUnwrap(find(host))
        let paste = NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        board.clearContents(); board.setData(data(image(10, 10), .png), forType: .png)
        XCTAssertTrue(box.validateUserInterfaceItem(paste), "Paste is offered for a picture")
        box.paste(nil)
        XCTAssertEqual(taken, 1); XCTAssertEqual(text, "")
    }

    // MARK: Sending

    func testResumingAPictureReplyKeepsTheAgentItAddresses() async throws {
        let source = Sample.source(), store = await ready(source)
        store.reply(to: "k4")
        store.attach([.picture(data(image(80, 50), .png))], in: "k4")
        await store.attached()
        store.closeThread()
        store.resumeDraft("kart/k4")
        await store.send(in: store.thread)
        let replies = try await source.messages("kart", thread: "k4", before: nil, limit: 2)
        let sent = try XCTUnwrap(replies.last)
        XCTAssertEqual(sent.text.trimmingCharacters(in: .whitespaces), "@Finch")
        XCTAssertEqual(sent.files?.count, 1)
        XCTAssertFalse(store.draftPlaces.contains("kart/k4"))
    }

    func testAPictureWithoutWordsShowsAtOnceAndStaysPut() async throws {
        let source = Sample.source(), store = await ready(source)
        store.attach([.file(try write("corner.png", data(image(80, 50), .png)))])
        await source.hold(true)
        // Sent straight away, without waiting for the copy.
        let sending = Task { await store.send() }
        await wait("it shows") { store.messages["kart"]?.last?.files?.count == 1 }
        let place = try XCTUnwrap(store.messages["kart"]?.last)
        XCTAssertTrue(place.isPlaceholder)
        XCTAssertEqual(place.summary, "Picture")
        XCTAssertNotNil(store.files.images[place.files![0].id], "the picture itself, not an empty place")
        XCTAssertTrue(store.waiting(in: "kart").isEmpty)
        await wait("it has arrived") { await source.holding == 1 }
        await store.reload("kart")
        XCTAssertEqual(store.messages["kart"]?.filter { $0.files != nil }.count, 1, "once, though it arrived before the answer")
        let real = try XCTUnwrap(store.messages["kart"]?.last)
        XCTAssertFalse(real.isPlaceholder)
        XCTAssertNotNil(store.files.images[real.files![0].id], "the same picture, with nothing to wait for")
        await source.hold(false); await sending.value
        XCTAssertEqual(store.messages["kart"]?.filter { $0.files != nil }.count, 1)
        await wait("the waiting copy is gone") { self.left(in: store).isEmpty }
        let fetched = await source.fetched
        XCTAssertEqual(fetched, [])
        await store.load()
        XCTAssertEqual(store.selected?.preview, "You: Picture")
    }

    /// All of it can be there while the message still waits for one sent before it. Then nothing is moving any more.
    func testAMessageKnowsWhenItsFilesAreThere() async throws {
        let store = await ready(Sample.source())
        let message = Message(id: "m", chat: "kart", at: 0, kind: "message", text: "", pending: true, files: [Attachment(id: "a", name: "a", size: 4), Attachment(id: "b", name: "b", size: 0)])
        func went(_ file: String, _ done: Int64, _ total: Int64) async { await store.apply(.progress(.init(message: "m", file: file, done: done, total: total))) }
        XCTAssertFalse(store.files.areSent(message), "not begun")
        await went("a", 4, 4); XCTAssertFalse(store.files.areSent(message), "one of two")
        await went("b", 0, 0); XCTAssertTrue(store.files.areSent(message))
        await went("a", 2, 4); XCTAssertFalse(store.files.areSent(message), "it has to go again")
        var words = message; words.files = nil
        XCTAssertFalse(store.files.areSent(words))
    }

    func testAFailedSendGivesTheFilesBack() async throws {
        let source = Sample.source(), store = await ready(source)
        store.attach([.file(try write("notes.txt", Data("drift".utf8)))]); await store.attached()
        store.keep.drafts["kart"] = "Have a look"
        await source.fail(with: ChatProblem(code: "failed", message: "No."))
        await store.send()
        XCTAssertEqual(store.waiting(in: "kart").map(\.name), ["notes.txt"])
        XCTAssertEqual(store.keep.drafts["kart"], "Have a look")
        XCTAssertFalse(store.messages["kart"]!.contains { $0.files != nil })
        await source.fail(with: nil)
        await store.send()
        XCTAssertEqual(store.messages["kart"]?.last?.files?.map(\.name), ["notes.txt"])
        XCTAssertTrue(store.waiting(in: "kart").isEmpty)
    }

    /// What waits in a thread's message box goes in that thread, and comes back there.
    func testFilesGoWithAReply() async throws {
        let source = Sample.source(), store = await ready(source), place = "kart/k1"
        store.reply(to: "k1")
        store.writing = "kart"; store.chooseFiles(); XCTAssertEqual(store.attaching, "kart")
        store.writing = place; store.chooseFiles(); XCTAssertEqual(store.attaching, place)
        store.closeThread(); store.chooseFiles(); XCTAssertEqual(store.attaching, "kart", "not a thread that is closed")
        store.attaching = nil
        store.attach([.file(try write("corner.png", data(image(80, 50), .png)))], in: "k1")
        store.attach([.file(try write("notes.txt", Data("drift".utf8)))])
        await store.attached()
        XCTAssertEqual(store.waiting(in: place).map(\.name), ["corner.png"]); XCTAssertEqual(store.waiting(in: "kart").map(\.name), ["notes.txt"])
        store.stop()

        let again = await ready(source)
        XCTAssertEqual(again.waiting(in: place).map(\.name), ["corner.png"], "it is still there next time")
        again.reply(to: "k1"); again.keep.alsoToChat = [place]
        await wait("the thread loads") { again.messages[place]?.count == 4 }
        await source.fail(with: ChatProblem(code: "failed", message: "No."))
        await again.send(in: "k1")
        XCTAssertEqual(again.waiting(in: place).map(\.name), ["corner.png"]); XCTAssertEqual(again.keep.alsoToChat, [place])
        XCTAssertEqual(again.messages["kart"]?.count, 5); XCTAssertEqual(again.messages[place]?.count, 4)
        await source.fail(with: nil)
        await again.send(in: "k1")
        for place in ["kart", place] { XCTAssertEqual(again.messages[place]?.last?.files?.map(\.name), ["corner.png"], place) }
        XCTAssertTrue(again.waiting(in: place).isEmpty); XCTAssertEqual(again.waiting(in: "kart").map(\.name), ["notes.txt"], "the chat's own still waits")

        // Looking closely goes through the pictures where it was opened.
        again.attach([.file(try write("wide.png", data(image(90, 50), .png)))]); await again.attached()
        await again.send()
        let inThread = try XCTUnwrap(again.messages[place]?.last), picture = try XCTUnwrap(inThread.files?.first)
        again.view(picture, of: inThread, in: "k1"); XCTAssertEqual(again.gallery.map(\.file.name), ["corner.png"])
        again.view(picture, of: inThread); XCTAssertEqual(again.gallery.map(\.file.name), ["corner.png", "wide.png"])

        again.attach([.file(try write("late.txt", Data("1".utf8)))], in: "k1"); await again.attached()
        await again.leave(); await again.forget()
        XCTAssertTrue(again.keep.files.isEmpty)
        await wait("nothing is left of it") { self.left(in: again).isEmpty }
    }

    func testFrameDraftStaysOpenWhenTheVideoIsDeleted() async throws {
        let store = await ready()
        store.openThread("k4")
        await wait("original message") { store.messages["kart/k4"]?.count == 1 }
        let root = try XCTUnwrap(store.messages["kart/k4"]?.first)
        let frame = VideoFrame(message: root.id, file: "clip", ms: 3333, x: 0.58, y: 0.53)
        store.attach([.frame(image(320, 240), frame)], in: root.id)
        await store.attached()
        store.replace(root.withoutWords)
        XCTAssertEqual(store.openPlace, "kart/k4")
        XCTAssertEqual(store.waiting(in: "kart/k4").first?.frame, frame)
    }

    func testFrameWaitsWithItsOwnPicture() async throws {
        let source = Sample.source(), store = await ready(source), place = "kart/k1"
        let clip = Attachment(id: "clip", name: "turn.mp4", size: 320, video: true)
        let reply = Message(id: "nested", chat: "kart", pos: 4, at: 0, kind: "message", text: "", thread: "k1", files: [clip])
        let frame = VideoFrame(message: reply.id, file: clip.id, ms: 3333, x: 0.47, y: 0.51)
        XCTAssertEqual(Int(frame.seekTime * 24), 80, "3.333 seconds alone would be the previous frame")
        store.write("Waiting", in: place)
        store.attach([.picture(data(image(80, 50), .png)), .file(try write("laps.csv", Data("1".utf8)))], in: "k1")
        store.openFile(clip, of: reply)
        let movie = try XCTUnwrap(store.movie)
        store.reply(to: movie, image: image(320, 240), frame: frame)
        await store.attached()
        XCTAssertEqual(store.openPlace, place)
        XCTAssertEqual(store.waiting(in: place).map(\.frame), [nil, nil, frame])
        store.detach(store.waiting(in: place)[0], from: place)
        store.stop()

        let again = await ready(source)
        XCTAssertEqual(again.keep.drafts[place], "Waiting")
        XCTAssertEqual(again.waiting(in: place).map(\.frame), [nil, frame])
        again.markUp(try XCTUnwrap(again.waiting(in: place).last), in: place)
        await wait("ready to draw") { again.marking?.editor != nil }
        let editor = try XCTUnwrap(again.marking?.editor)
        editor.pick(.arrow)
        editor.press(.init(at: CGPoint(x: 20, y: 20)), reach: 4)
        editor.drag([.init(at: CGPoint(x: 90, y: 70))]); editor.lift()
        again.closeMarkUp()
        await again.send(in: "k1")
        XCTAssertEqual(again.messages[place]?.last?.files?.map(\.frame), [nil, frame])

        again.openFile(clip, of: reply)
        again.selection = "Mika"
        XCTAssertNil(again.movie)
        again.reply(to: movie, image: image(320, 240), frame: frame)
        XCTAssertTrue(again.waiting(in: place).isEmpty)
    }

    // MARK: Arriving

    private func incoming(_ n: Int, size: Int64 = 1000) -> (Message, Attachment) {
        let file = Attachment(id: "f\(n)", name: "\(n).png", size: size, picture: true, width: 40, height: 30)
        return (Message(id: "m\(n)", chat: "kart", pos: Int64(n), at: 0, kind: "message", text: "", files: [file]), file)
    }

    /// Nothing opens what a member sent. Only the command's fresh copy is drawn.
    func testOnlyTheFreshCopyIsDrawn() async throws {
        let source = Pictures(), shelf = FileShelf(source: source), (message, file) = incoming(1)
        let fresh = try write("small.png", data(image(40, 30), .png)), original = try write("original.png", data(image(7, 7), .png))
        await source.give("f1", FreshPicture(path: fresh.path, width: 40, height: 30, original: original.path))
        shelf.show(file, of: message)
        await wait("it shows") { shelf.images["f1"] != nil }
        XCTAssertEqual(shelf.images["f1"]?.width, 40)
        // Saving and dragging give the file they sent, as a copy that can be changed.
        let copy = try XCTUnwrap(shelf.copyInHand(file))
        XCTAssertEqual(try Data(contentsOf: copy), try Data(contentsOf: original))
        XCTAssertNotEqual(copy, original)
        XCTAssertTrue(FileManager.default.isWritableFile(atPath: copy.path))
    }

    func testPicturesOnScreenComeFirstAndLargeOnesWait() async throws {
        let source = Pictures(), shelf = FileShelf(source: source), fresh = try write("small.png", data(image(40, 30), .png))
        for n in 1...8 { await source.give("f\(n)", FreshPicture(path: fresh.path, width: 40, height: 30, original: fresh.path)) }
        await source.hold(true)
        for n in 1...8 { let (m, f) = incoming(n); shelf.show(f, of: m) }
        await wait("three start") { await source.asked.count == 3 }
        // Someone scrolls on before the rest have started.
        for n in 4...6 { shelf.hide(incoming(n).1) }
        await source.hold(false)
        await wait("what is still on screen arrives") { shelf.images.count == 5 }
        let asked = await source.asked
        XCTAssertEqual(asked, ["f1", "f2", "f3", "f8", "f7"], "the newest first, and nothing that has left")
        XCTAssertNil(shelf.states["f5"])

        // The same picture in the chat and in a thread. Closing the thread leaves the other.
        for n in 10...13 { await source.give("f\(n)", FreshPicture(path: fresh.path, width: 40, height: 30, original: fresh.path)) }
        await source.hold(true)
        let (both, shared) = incoming(10)
        for n in 11...13 { let (m, f) = incoming(n); shelf.show(f, of: m) }
        shelf.show(shared, of: both); shelf.show(shared, of: both, in: "m1"); shelf.hide(shared, in: "m1")
        await source.hold(false)
        await wait("it still comes") { shelf.images["f10"] != nil }

        let (m, large) = incoming(9, size: 24_000_000)
        await source.give("f9", FreshPicture(path: fresh.path, width: 40, height: 30, original: fresh.path))
        shelf.show(large, of: m)
        XCTAssertNil(shelf.states["f9"], "it waits to be asked")
        shelf.show(large, of: m, asked: true)
        await wait("then it comes") { shelf.images["f9"] != nil }
    }

    /// Paging through a chat's pictures doesn't hold on to all of them, and the ones still in the chat stay.
    func testPicturesLookedAtAreLetGo() async throws {
        let source = Pictures(), shelf = FileShelf(source: source), side = 4000 // 64 MB each
        let fresh = try write("large.png", data(image(side, side), .png))
        for n in 1...6 { await source.give("f\(n)", FreshPicture(path: fresh.path, width: side, height: side, original: fresh.path)) }
        let (m, inChat) = incoming(1)
        shelf.show(inChat, of: m)
        await wait("the one in the chat") { shelf.images["f1"] != nil }
        for n in 1...6 {
            let (m, f) = incoming(n)
            shelf.lookClosely(at: f, of: m)
            await wait("picture \(n)") { shelf.images["f\(n)"] != nil }
        }
        shelf.lookAway()
        XCTAssertNotNil(shelf.images["f1"], "it is still on screen behind")
        XCTAssertLessThanOrEqual(shelf.images.count, 3)
    }

    func testTroubleWithAPicture() async throws {
        let source = Pictures(), shelf = FileShelf(source: source), (m1, gone) = incoming(1), (m2, later) = incoming(2), (m3, bad) = incoming(3)
        await source.refuse("f1", ChatProblem(code: "file_gone", message: "Ask Robin to send it again."))
        await source.refuse("f2", ChatProblem(code: "offline", message: "Check your connection."))
        await source.give("f3", FreshPicture(path: try write("bad.png", Data("not a picture".utf8)).path, width: 1, height: 1, original: "/nowhere"))
        for (m, f) in [(m1, gone), (m2, later), (m3, bad)] { shelf.show(f, of: m) }
        await wait("all have answered") { shelf.states.values.allSatisfy { if case .loading = $0 { false } else { true } } }
        XCTAssertEqual(shelf.states["f1"], .gone("Ask Robin to send it again."))
        XCTAssertEqual(shelf.states["f2"], .failed("Check your connection."))
        XCTAssertEqual(shelf.states["f3"], .gone("This picture can’t be shown."))
        let fresh = try write("small.png", data(image(40, 30), .png))
        await source.give("f2", FreshPicture(path: fresh.path, width: 40, height: 30, original: fresh.path))
        shelf.tryAgain()
        await wait("it comes once there is a connection") { shelf.images["f2"] != nil }
        let asked = await source.asked
        XCTAssertEqual(asked.filter { $0 == "f1" }.count, 1, "what has gone isn't asked for again")
    }

    func testOneLineForAMessageWithFiles() {
        var m = incoming(1).0
        m.summary = "Picture"; m.from = Author(seat: "r", name: "Robin", label: "Robin")
        XCTAssertEqual(Notice("kart", Wake(title: "Tiny Kart", reason: "message", messages: [m]))?.text, "Robin: Picture")
        m.text = "The **new** corner"
        XCTAssertEqual(m.gist, "The new corner")
        let a = Attachment(id: "a", name: "laps.csv", size: 1), p = incoming(2).1
        XCTAssertEqual([[a], [p], [p, p], [a, p], []].map(Message.summary), ["laps.csv", "Picture", "2 pictures", "2 files", nil])
    }

    // MARK: Where pictures go

    func testPicturesSitTogether() {
        let shapes = [CGSize(width: 1600, height: 1000), CGSize(width: 900, height: 1600), CGSize(width: 4000, height: 300), CGSize(width: 10, height: 10), CGSize(width: 1200, height: 900)]
        for count in 1...30 {
            for width in [300.0, 432, 480, 600] {
                let frames = Mosaic.frames((0..<count).map { shapes[$0 % shapes.count] }, within: width)
                XCTAssertEqual(frames.count, count)
                for (i, f) in frames.enumerated() {
                    XCTAssertTrue(f.width >= 1 && f.height >= 1 && f.minX >= 0 && f.maxX <= width && f == f.integral, "\(count) in \(width): \(f)")
                    for g in frames[(i + 1)...] { XCTAssertFalse(f.intersects(g), "\(count) in \(width)") }
                }
                // Rows line up on the right too.
                if count > 3 { XCTAssertEqual(Set(Dictionary(grouping: frames, by: \.minY).values.map { $0.map(\.maxX).max()! }).count, 1, "\(count) in \(width)") }
            }
        }
        XCTAssertEqual(Mosaic.single(CGSize(width: 64, height: 64), within: 600), CGSize(width: 64, height: 64), "never enlarged")
        XCTAssertEqual(Mosaic.single(CGSize(width: 1600, height: 1000), within: 600), CGSize(width: 400, height: 250))
        XCTAssertEqual(Mosaic.single(CGSize(width: 900, height: 9000), within: 600), CGSize(width: 107, height: 320), "cropped to a third")
    }
}

/// Gives what it is told to, and notes what was asked for.
private actor Pictures: FileSource {
    private var ready: [Attachment.ID: Result<FreshPicture, ChatProblem>] = [:], held: [CheckedContinuation<Void, Never>]?
    private(set) var asked: [Attachment.ID] = []
    func give(_ id: Attachment.ID, _ picture: FreshPicture) { ready[id] = .success(picture) }
    func refuse(_ id: Attachment.ID, _ problem: ChatProblem) { ready[id] = .failure(problem) }
    func hold(_ on: Bool) { if on { held = [] } else { held?.forEach { $0.resume() }; held = nil } }
    func picture(_ file: Attachment.ID, of message: Message.ID, in chat: Chat.ID, large: Bool, progress: @escaping @Sendable (Double) -> Void) async throws -> FreshPicture {
        asked.append(file)
        if held != nil { await withCheckedContinuation { held?.append($0) } }
        return try ready[file]!.get()
    }
    func fetch(_ file: Attachment.ID, of message: Message.ID, in chat: Chat.ID, to folder: URL?, progress: @escaping @Sendable (Double) -> Void) async throws -> URL { throw ChatProblem(code: "unused", message: "") }
    func send(_ text: String, files: [URL], to chat: Chat.ID, replyingTo: Message.ID?, alsoToChat: Bool, id: Message.ID?, preview: Bool, frames: [VideoFrame?]?) async throws -> Message { throw ChatProblem(code: "unused", message: "") }
    func retry(_ message: Message.ID, in chat: Chat.ID) async throws -> Message { throw ChatProblem(code: "unused", message: "") }
    func takeBack(_ message: Message.ID, in chat: Chat.ID) async throws {}
}
