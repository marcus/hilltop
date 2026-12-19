import XCTest
@testable import HilltopMeet

@MainActor final class SettingsTests: XCTestCase {
    func testAppearanceIsRememberedAndAnUnknownOneIsAuto() throws {
        var keep = Keepsake()
        XCTAssertEqual(keep.appearance, .auto)
        keep.appearance = .dark; keep.drafts["kart"] = "Half a thought"
        let saved = try JSONEncoder().encode(keep)
        XCTAssertEqual(try JSONDecoder().decode(Keepsake.self, from: saved).appearance, .dark)
        // A newer Hilltop may offer more. Nothing else is lost over it.
        let newer = String(decoding: saved, as: UTF8.self).replacingOccurrences(of: "\"dark\"", with: "\"sepia\"")
        let read = try JSONDecoder().decode(Keepsake.self, from: Data(newer.utf8))
        XCTAssertEqual(read.appearance, .auto); XCTAssertEqual(read.drafts["kart"], "Half a thought")
    }

    func testYourNameAndIconChangeInEveryChat() async throws {
        let store = ChatStore(source: Sample.source())
        await store.load()
        store.keep.myName = " Samantha "
        let wrong = await store.setMyName(" Samantha ")
        XCTAssertNil(wrong); XCTAssertNil(store.keep.myName); XCTAssertEqual(store.keep.name, "Samantha")
        XCTAssertEqual(Set(store.chats.compactMap(\.me?.name)), ["Samantha"])

        let robins = try XCTUnwrap(store.selected?.members.first { $0.name == "Robin" }?.icon), mine = store.selected?.me?.icon
        let problem = await store.setUsualIcon(robins)
        XCTAssertNil(problem); XCTAssertEqual(store.usualIcon(), robins)
        XCTAssertEqual(store.selected?.me?.icon, mine, "Robin is already using it here")
        XCTAssertEqual(store.chats.first { $0.title == "Mika" }?.me?.icon, robins)
    }

    func testANameThatWontDoIsKeptToFix() async {
        let store = ChatStore(source: Sample.source())
        await store.load()
        store.keep.myName = "s@m"
        let wrong = await store.setMyName("s@m")
        XCTAssertNotNil(wrong); XCTAssertEqual(store.keep.myName, "s@m"); XCTAssertEqual(store.profile.name, "Sam")
        // Nothing at all means the name stays.
        _ = await store.setMyName("  ")
        XCTAssertNil(store.keep.myName); XCTAssertEqual(store.profile.name, "Sam")
    }

    func testANameGivenToOneChatStaysThere() async {
        let source = Sample.source(), store = ChatStore(source: source)
        await store.load()
        await source.offer(Invitation(title: "Synth", inviter: "Tove", chat: "synth"), link: Sample.link)
        await store.open(link: Sample.link)
        store.keep.name = "Sam V"
        await store.join()
        XCTAssertEqual(store.selected?.me?.name, "Sam V")
        XCTAssertEqual(store.chats.first { $0.id == "kart" }?.me?.name, "Sam")
        XCTAssertEqual(store.keep.name, "Sam", "the next chat starts from the usual name")
    }
}
