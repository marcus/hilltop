import XCTest
@testable import HilltopMeet

@MainActor final class SidebarTests: XCTestCase {
    func testSidebarCollapsedPersistsAndDefaultsSafely() throws {
        var keep = Keepsake()
        XCTAssertFalse(keep.sidebarCollapsed)

        keep.sidebarCollapsed = true
        keep.drafts["kart"] = "Keep this draft"
        let saved = try JSONEncoder().encode(keep)
        let restored = try JSONDecoder().decode(Keepsake.self, from: saved)
        XCTAssertTrue(restored.sidebarCollapsed)
        XCTAssertEqual(restored.drafts["kart"], "Keep this draft")

        // Older keepsakes without the sidebarCollapsed key default cleanly to expanded.
        let older = #"{"selection":"kart","drafts":{"kart":"Old draft"}}"#
        let fromOlder = try JSONDecoder().decode(Keepsake.self, from: Data(older.utf8))
        XCTAssertFalse(fromOlder.sidebarCollapsed)
        XCTAssertEqual(fromOlder.drafts["kart"], "Old draft")

        // An unexpected value for sidebarCollapsed must not lose drafts or break decoding.
        let newer = #"{"sidebarCollapsed":"rail","drafts":{"kart":"Future draft"}}"#
        let fromNewer = try JSONDecoder().decode(Keepsake.self, from: Data(newer.utf8))
        XCTAssertFalse(fromNewer.sidebarCollapsed)
        XCTAssertEqual(fromNewer.drafts["kart"], "Future draft")
    }

    func testSidebarCollapsedPersistsThroughChatStoreFile() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("hilltop-sidebar-\(UUID().uuidString)/window.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }

        let before = ChatStore(source: Sample.source(), file: file)
        await before.load()
        XCTAssertFalse(before.keep.sidebarCollapsed)
        before.keep.sidebarCollapsed = true
        before.stop()

        let after = ChatStore(source: Sample.source(), file: file)
        await after.load()
        XCTAssertTrue(after.keep.sidebarCollapsed)
    }

    func testCollapsedSidebarShowsAllChatsRegardlessOfSearchAndStepsThroughAll() async {
        let store = ChatStore(source: Sample.source())
        await store.load()
        let total = store.chats.count
        XCTAssertGreaterThan(total, 2)

        store.search = "Mika"
        XCTAssertEqual(store.visibleChats.map(\.title), ["Mika"])

        store.keep.sidebarCollapsed = true
        XCTAssertEqual(store.visibleChats.count, total)

        let first = store.selection
        store.step(1, browsing: true)
        XCTAssertNotEqual(store.selection, first)

        store.keep.sidebarCollapsed = false
        XCTAssertEqual(store.search, "Mika")
        XCTAssertEqual(store.visibleChats.map(\.title), ["Mika"])
    }
}
