import SwiftUI
import XCTest
@testable import HilltopMeet

/// Where a list stands when its window, its rows or a person moves it. The window is never shown.
@MainActor final class ReadingPlaceTests: XCTestCase {
    /// How far the end is below what is showing.
    private func below(_ list: NSScrollView) -> CGFloat { (list.documentView?.frame.maxY ?? 0) - list.contentView.bounds.maxY }
    private func list(in view: NSView) -> NSScrollView? { view as? NSScrollView ?? view.subviews.lazy.compactMap { self.list(in: $0) }.first }
    /// Waits until nothing has moved for a while, however long that takes to begin.
    private func settle(_ view: NSView) async {
        var last: [CGFloat] = [], same = 0
        for _ in 0..<2000 where same < 20 {
            try? await Task.sleep(for: .milliseconds(5))
            view.layoutSubtreeIfNeeded()
            guard let list = list(in: view) else { continue }
            let now = [list.documentView?.frame.height ?? 0, list.contentView.bounds.minY, list.contentView.bounds.height]
            same = now == last ? same + 1 : 0
            last = now
        }
    }

    func testTheEndStaysInViewUntilSomeoneScrollsUp() async throws {
        let source = Sample.source(), store = ChatStore(source: source)
        store.now = { Sample.now }
        await store.load()
        store.reply(to: "k1")
        for _ in 0..<2000 where store.messages["kart/k1"]?.count != 4 { try await Task.sleep(for: .milliseconds(5)) }
        let chat = try XCTUnwrap(store.selected)
        for thread in ["k1", nil] {
            let host = NSHostingView(rootView: Transcript(store: store, chat: chat, thread: thread))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 290, height: 320), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            defer { window.contentView = nil }
            var atEnd: Bool { thread == nil ? store.atBottom : store.threadAtBottom }
            // Opened, with a longer message being written, in a larger window and back in the smallest.
            for (width, height) in [(290.0, 320.0), (290, 240), (410, 450), (200, 300), (290, 240)] {
                window.setContentSize(NSSize(width: width, height: height))
                host.layoutSubtreeIfNeeded()
                await settle(host)
                let list = try XCTUnwrap(list(in: host)), size = "\(thread ?? "chat") at \(width) by \(height)"
                XCTAssertLessThanOrEqual(below(list), 12, size) // Row heights are estimates, a few points out.
                XCTAssertTrue(atEnd, size)
            }
            // The wheel, given to the list itself, until it leaves the end.
            let list = try XCTUnwrap(list(in: host))
            let turn = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: 70, wheel2: 0, wheel3: 0))
            for _ in 0..<20 where atEnd { list.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: turn))); await settle(host) }
            XCTAssertGreaterThan(below(list), 40, "someone who scrolls up stays there")
            XCTAssertFalse(atEnd)
        }
    }

    /// Opening a thread in the smallest window once left the chat beside it empty, at the right place but with no messages drawn.
    func testTheChatIsStillDrawnBesideAThread() async throws {
        let store = ChatStore(source: Sample.source())
        store.now = { Sample.now }
        let size = NSSize(width: 760, height: 520), host = NSHostingView(rootView: MainWindow(store: store).frame(width: size.width, height: size.height))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil }
        func settle() async throws { for _ in 0..<8 { window.layoutIfNeeded(); try await Task.sleep(for: .milliseconds(50)) } }
        window.layoutIfNeeded()
        await store.load()
        try await settle()
        store.reply(to: "k1")
        try await settle()
        // Between the sidebar and the thread, under the title and above the message box.
        let area = NSRect(x: 270, y: 70, width: 180, height: 380), picture = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: area))
        host.cacheDisplay(in: area, to: picture)
        var tones: [CGFloat] = []
        for x in stride(from: 0, to: picture.pixelsWide, by: 3) { for y in stride(from: 0, to: picture.pixelsHigh, by: 3) { tones.append(picture.colorAt(x: x, y: y)?.brightnessComponent ?? 0) } }
        XCTAssertGreaterThan(try XCTUnwrap(tones.max()) - XCTUnwrap(tones.min()), 0.2, "there are words and icons")
    }
}
