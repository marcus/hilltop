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
        store.draftMyName(" Samantha ")
        await store.finishMyName()
        XCTAssertNil(store.nameProblem); XCTAssertNil(store.keep.myName); XCTAssertEqual(store.keep.name, "Samantha")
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
        store.draftMyName("s@m")
        await store.useMyName()
        XCTAssertNotNil(store.nameProblem); XCTAssertEqual(store.keep.myName, "s@m"); XCTAssertEqual(store.profile.name, "Sam")
        // Nothing at all means the name stays.
        store.draftMyName("  ")
        await store.useMyName()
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

    func testANameLeftHalfTypedWaitsForYou() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("hilltop-settings-\(UUID().uuidString)/window.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let source = Sample.source(), before = ChatStore(source: source, file: file)
        await before.load()
        before.draftMyName("Sa")
        before.stop()
        let store = ChatStore(source: source, file: file)
        await store.load()
        // Settings opens for something else, then closes.
        await store.finishMyName()
        XCTAssertEqual(store.keep.myName, "Sa"); XCTAssertEqual(store.selected?.me?.name, "Sam")
        // Return means yes.
        await store.useMyName()
        XCTAssertNil(store.keep.myName); XCTAssertEqual(store.selected?.me?.name, "Sa")
    }

    func testRestartingToUpdateUsesTheNameYouJustTyped() async {
        final class Restarts: Updating { var count = 0; func check() {}; func restart() { count += 1 } }
        let store = ChatStore(source: Sample.source()), updates = Restarts()
        await store.load()
        store.updater = updates; store.update = .ready("0.9.1")
        store.draftMyName("Samantha")
        store.restartToUpdate()
        for _ in 0..<300 where updates.count == 0 { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(updates.count, 1); XCTAssertEqual(store.selected?.me?.name, "Samantha")
    }

    func testANameChangedFromTheCommandShowsHere() async throws {
        let source = Sample.source(), store = ChatStore(source: source)
        store.keep.name = "Samuel"
        await store.load()
        XCTAssertEqual(store.keep.name, "Sam", "what the command says wins when the app opens")
        try await source.setName("Samantha"); await source.setUsualIcon("bird-40")
        let chats = try await source.chats()
        for chat in chats { await store.apply(.changed(chat)) }
        for _ in 0..<300 where store.profile.name != "Samantha" { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(store.profile.name, "Samantha"); XCTAssertEqual(store.keep.name, "Samantha"); XCTAssertEqual(store.knownIcon, "bird-40")
    }
}
