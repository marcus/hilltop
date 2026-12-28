import XCTest
@testable import HilltopMeet

@MainActor final class LinkPreviewTests: XCTestCase {
    private let corner = LinkPreview(url: "https://kartclub.example/corners", host: "kartclub.example", title: "Drawing a good corner")

    private func writing(_ words: String) async -> (ChatStore, SampleSource) {
        let source = Sample.source(), store = ChatStore(source: source)
        await source.know([corner]); await store.load(); store.show("kart")
        store.write(words, in: "kart"); await store.lookForPreview(in: "kart", typing: false)
        return (store, source)
    }

    func testGoesWithTheWords() async {
        let (store, _) = await writing("Look: https://kartclub.example/corners")
        XCTAssertEqual(store.preview(in: "kart"), corner)
        await store.send()
        XCTAssertEqual(store.messages["kart"]?.last?.preview, corner)
        XCTAssertNil(store.preview(in: "kart"))
    }

    func testStaysOffOnceTakenOffUntilTheLinkIsGone() async {
        let (store, source) = await writing("Look: https://kartclub.example/corners")
        store.takeOffPreview(in: "kart")
        store.write("Look at this: https://kartclub.example/corners", in: "kart"); await store.lookForPreview(in: "kart", typing: true)
        XCTAssertNil(store.preview(in: "kart"))
        // It comes back with the words if they couldn't be sent, still without it.
        await source.fail(with: ChatProblem(code: "offline", message: "Offline"))
        await store.send()
        XCTAssertTrue(store.goesWithoutPreview(in: "kart"))
        await source.fail(with: nil)
        await store.send()
        XCTAssertEqual(store.messages["kart"]?.last?.text, "Look at this: https://kartclub.example/corners")
        XCTAssertNil(store.messages["kart"]?.last?.preview)

        store.write("https://kartclub.example/corners", in: "kart"); await store.lookForPreview(in: "kart", typing: false)
        store.takeOffPreview(in: "kart")
        store.write("Never mind", in: "kart"); await store.lookForPreview(in: "kart", typing: true)
        store.write("https://kartclub.example/corners", in: "kart"); await store.lookForPreview(in: "kart", typing: false)
        XCTAssertEqual(store.preview(in: "kart"), corner)
    }

    func testReadsWhatTheCommandSays() throws {
        let said = #"{"id":"a","chat":"b","at":1,"kind":"message","text":"https://film.example/lap","preview":{"url":"https://film.example/lap","host":"film.example","title":"One\u202e lap","picture":{"id":"c","width":720,"height":405},"player":"https://player.vimeo.com/video/1?autoplay=1&dnt=1"}}"#
        let message: Message = try CommandSource.read(Data(said.utf8)), page = try XCTUnwrap(message.printable.preview)
        XCTAssertEqual(page.title?.contains("\u{202e}"), false)
        XCTAssertEqual(page.plays, .page(URL(string: "https://player.vimeo.com/video/1?autoplay=1&dnt=1")!))
        XCTAssertNil(LinkPreview(url: "file:///etc/hosts", video: "file:///etc/hosts").page)
        XCTAssertNil(LinkPreview(url: "file:///etc/hosts", video: "file:///etc/hosts").plays)
    }
}
