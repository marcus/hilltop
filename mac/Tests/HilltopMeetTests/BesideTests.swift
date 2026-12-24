import SwiftUI
import XCTest
@testable import HilltopMeet

/// The buttons that show with a pointer are at the bottom right of a message, and never over its words.
@MainActor final class BesideTests: XCTestCase {
    /// Something other than the page in the corner where the buttons go, without them.
    private func inTheWay(_ text: String, _ width: CGFloat, thread: Bool) throws -> Bool {
        let from = Sample.kartTalk[0].from, message = Message(id: "k1", chat: "kart", pos: 1, at: Sample.now.milliseconds, kind: "message", from: from, text: text)
        let view = MessageRow(chat: Sample.kart, message: message, iconSize: 28).environment(\.inThread, thread ? "k1" : nil).frame(width: width).fixedSize(horizontal: false, vertical: true)
        let host = NSHostingView(rootView: view); host.appearance = NSAppearance(named: .aqua)
        host.frame = CGRect(origin: .zero, size: host.fittingSize); host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds)); host.cacheDisplay(in: host.bounds, to: rep)
        let scale = CGFloat(rep.pixelsWide) / width, room = Metrics.beside(inThread: thread) - 4
        for x in Int((width - room) * scale)..<rep.pixelsWide {
            for y in Int((host.bounds.height - 16) * scale)..<rep.pixelsHigh where rep.colorAt(x: x, y: y)?.alphaComponent ?? 0 > 0.1 { return true }
        }
        return false
    }

    func testWordsAreNeverUnderTheButtons() throws {
        let words = "Build 49 holds the inner curb on every lap we replayed last night with the new grip, and the old corner is still there."
        let kinds = ["lines": words, "a list": "1. Raise the grip.\n2. \(words)", "a quote": "> \(words)", "code": "Run it:\n```\n\(words)\n```",
                     "a table": "| Idea | What it costs |\n|---|---|\n| Raise the grip | \(words) |"]
        for thread in [false, true] {
            for (kind, text) in kinds {
                for width in stride(from: CGFloat(170), through: 900, by: 23) { XCTAssertFalse(try inTheWay(text, width, thread: thread), "\(kind) at \(width), \(thread ? "thread" : "chat")") }
            }
        }
    }

    func testSomeoneGoingOnInTheirOwnThreadIsNamedOnce() throws {
        func words(_ who: Author?, unread: Int = 1) -> String {
            var first = Sample.kartTalk[0]
            first.replies = Replies(count: 2, lastAt: first.at, from: [who].compactMap { $0 }, unread: unread)
            return NewReplies(first: first, chat: Sample.kart, now: Sample.now) {}.words
        }
        XCTAssertEqual(words(Sample.kartTalk[0].from), "Robin replied")
        XCTAssertEqual(words(Sample.kartTalk[2].from), "Lee replied to Robin")
        XCTAssertEqual(words(Sample.kartTalk[0].from, unread: 2), "2 new replies to Robin")
    }
}
