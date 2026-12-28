import UniformTypeIdentifiers
import XCTest
@testable import HilltopMeet

/// What another app shares goes into the chat you pick, in one message, once.
@MainActor final class SharingTests: XCTestCase {
    private func file(_ name: String, _ words: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent(name)
        try Data(words.utf8).write(to: url)
        return url
    }
    private func item(_ things: [NSItemProvider], says: String? = nil) -> NSExtensionItem {
        let item = NSExtensionItem(); item.attachments = things
        if let says { item.attributedContentText = NSAttributedString(string: says) }
        return item
    }
    private func provider(_ thing: Any) -> NSItemProvider {
        switch thing {
        case let url as URL: NSItemProvider(object: url as NSURL)
        default: NSItemProvider(object: thing as! NSString)
        }
    }

    func testEverythingGoesInOneMessageOnce() async throws {
        let source = Sample.source(), sharing = Sharing(source: source)
        await sharing.open()
        let page = URL(string: "https://example.org/tracks/moss-hill")!
        // Safari sends the page's title too, and some apps the same address twice.
        await sharing.take([item([provider(page), provider(page.absoluteString), provider(try file("notes.txt", "Wider kerb")), provider("The second corner")], says: "Moss Hill")])
        XCTAssertEqual(sharing.links, [page.absoluteString]); XCTAssertEqual(sharing.words, "The second corner")
        XCTAssertFalse(sharing.canSend, "no chat is chosen yet")
        sharing.chat = "kart"
        let before = try await source.messages("kart", thread: nil, before: nil, limit: 500).count

        // It fails first, and everything stays for another try.
        await source.fail(with: ChatProblem(code: "offline", message: "No room left."))
        let failed = await sharing.send()
        XCTAssertNil(failed); XCTAssertEqual(sharing.problem, "No room left."); XCTAssertTrue(sharing.canSend)
        await source.fail(with: nil)
        let first = await sharing.send(), again = await sharing.send()
        XCTAssertEqual(first?.text, "The second corner\n\(page.absoluteString)")
        XCTAssertEqual(first?.files?.map(\.name), ["notes.txt"]); XCTAssertEqual(first?.id, again?.id)
        let after = try await source.messages("kart", thread: nil, before: nil, limit: 500).count
        XCTAssertEqual(after, before + 1)
        let room = sharing.store.room
        sharing.clear()
        XCTAssertFalse(FileManager.default.fileExists(atPath: room.path), "no copies stay behind")
    }

    func testNothingGoesToAChatTheSearchHides() async throws {
        let sharing = Sharing(source: Sample.source())
        await sharing.open(); await sharing.take([item([provider("The second corner")])])
        sharing.chat = "kart"; XCTAssertTrue(sharing.canSend)
        sharing.search = "no chat has this name"
        XCTAssertFalse(sharing.canSend, "you can’t see where it would go")
        let sent = await sharing.send(); XCTAssertNil(sent)
        sharing.search = "kart"
        XCTAssertTrue(sharing.canSend, "it is still the one you picked")
    }

    func testAGroupIsFoundByItsName() async {
        let sharing = Sharing(source: Sample.groups())
        await sharing.open(); sharing.search = "tiny kart"
        XCTAssertTrue(sharing.shown.contains { $0.id == "kart" && $0.title == "General" }); XCTAssertFalse(sharing.shown.contains { $0.id == "synth" })
    }

    func testWhatItMakesOfThings() async throws {
        func made(_ item: NSExtensionItem) async -> [String] {
            await Shared.all(in: [item]).map { switch $0 { case .link(let a): "link \(a)"; case .words(let w): "words \(w)"; case .item(.file(let f)): "file \(f.lastPathComponent)"; case .item: "item" } }
        }
        var all = await made(item([provider("  https://example.org/a ")])); XCTAssertEqual(all, ["link https://example.org/a"])
        all = await made(item([provider("See https://example.org/a")])); XCTAssertEqual(all, ["words See https://example.org/a"])
        all = await made(item([], says: "Selected words")); XCTAssertEqual(all, ["words Selected words"])
        all = await made(item([provider(try file("a.txt", "a"))])); XCTAssertEqual(all, ["file a.txt"])
        all = await made(item([provider(try file("a.txt", "a"))], says: "Lap times")); XCTAssertEqual(all, ["file a.txt", "words Lap times"])
        all = await made(item([provider(URL(string: "https://example.org/a")!)], says: "A page")); XCTAssertEqual(all, ["link https://example.org/a"])
        let picture = NSItemProvider()
        picture.registerDataRepresentation(forTypeIdentifier: UTType.png.identifier, visibility: .all) { $0(Data(), nil); return nil }
        picture.registerObject(NSURL(string: "https://example.org/a.png")!, visibility: .all)
        all = await made(item([picture])); XCTAssertEqual(all, ["item"], "a picture on a page is the picture, and not its address")
    }

    func testWithoutAProfileItAsksForNothing() async {
        let source = SampleSource(), sharing = Sharing(source: source)
        await source.fail(with: ChatProblem(code: "x", message: "It asked."))
        await sharing.open(hasProfile: false)
        XCTAssertEqual(sharing.phase, .nowhere); XCTAssertFalse(sharing.canSend)
    }
}
