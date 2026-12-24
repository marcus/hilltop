import AppKit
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

    func testTheWindowTakesThePagesHeightAndKeepsItsTop() async throws {
        let screen = try XCTUnwrap(NSScreen.main?.visibleFrame)
        let window = NSWindow(contentRect: NSRect(x: screen.minX, y: screen.maxY - 420, width: 540, height: 300), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let page = WindowHeight.Sizer(WindowHeight.Glide())
        page.moves = false
        window.contentView?.addSubview(page)
        func settled(at height: CGFloat) async {
            page.height = height
            for _ in 0..<200 where window.contentLayoutRect.height != height { try? await Task.sleep(for: .milliseconds(5)) }
            XCTAssertEqual(window.contentLayoutRect.height, height)
        }
        let top = window.frame.maxY
        await settled(at: 200)
        XCTAssertEqual(window.frame.maxY, top)
        XCTAssertFalse(window.styleMask.contains(.resizable), "its height is the page's to choose")
        // Near the bottom of the screen there's no room to grow down.
        window.setFrameOrigin(NSPoint(x: screen.minX, y: screen.minY + 10))
        await settled(at: 400)
        XCTAssertGreaterThanOrEqual(window.frame.minY, screen.minY)
        // A page taller than the screen gets all of it, and scrolls.
        var room: CGFloat = 0
        page.found = { room = $0 }
        page.height = screen.height * 2
        for _ in 0..<200 where window.frame.height != screen.height { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(window.frame, NSRect(x: screen.minX, y: screen.minY, width: 540, height: screen.height))
        XCTAssertEqual(room, window.contentLayoutRect.height)
    }

    func testGoingToAnotherTabAndStraightBackLeavesTheRightHeight() async throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 300, width: 540, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let glide = WindowHeight.Glide(), one = WindowHeight.Sizer(glide), other = WindowHeight.Sizer(glide)
        glide.opened = true
        window.contentView?.addSubview(one); window.contentView?.addSubview(other)
        for gap in [0, 5, 15, 30, 60, 120] {
            one.height = nil; other.height = 400
            try await Task.sleep(for: .milliseconds(gap))
            other.height = nil; one.height = 200
            try await Task.sleep(for: .milliseconds(400))
            XCTAssertEqual(window.contentLayoutRect.height, 200, "after \(gap) ms")
        }
    }
}
