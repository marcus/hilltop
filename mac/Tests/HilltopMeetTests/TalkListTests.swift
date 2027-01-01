import SwiftUI
import XCTest
@testable import HilltopMeet

/// The conversation keeps its place, whatever changes around it. Looked at every turn of the run loop, so one wrong frame fails.
@MainActor final class TalkListTests: XCTestCase {
    private func lists(_ v: NSView) -> [TalkScroll] { (v as? TalkScroll).map { [$0] } ?? v.subviews.flatMap { lists($0) } }
    private func list(_ w: NSWindow, thread: Bool = false) throws -> TalkScroll {
        let all = lists(try XCTUnwrap(w.contentView)).sorted { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }
        return try XCTUnwrap(thread ? all.count > 1 ? all.last : nil : all.first)
    }
    private func below(_ l: TalkScroll) -> CGFloat { (l.documentView?.frame.maxY ?? 0) - l.contentView.bounds.maxY }
    /// Every row showing, with where it starts on screen.
    private func shown(_ l: TalkScroll) -> [(id: String, at: CGRect)] {
        let top = l.contentView.bounds
        return l.rowFrames.filter { $0.value.intersects(top) }.map { ($0.key, $0.value.offsetBy(dx: 0, dy: -top.minY)) }.sorted { $0.1.minY < $1.1.minY }
    }
    /// What is wrong with the list this instant: a gap where there should be words, or a row over another.
    private func wrong(_ l: TalkScroll) -> String? {
        let rows = shown(l), room = l.contentView.bounds.height, whole = l.documentView?.frame.height ?? 0
        guard room > 0 else { return nil }
        guard let first = rows.first, let last = rows.last else { return "blank" }
        if whole > room + 1, first.at.minY > 0.5 || last.at.maxY < room - 0.5 { return "a gap: rows from \(first.at.minY) to \(last.at.maxY) in \(room)" }
        for (a, b) in zip(rows, rows.dropFirst()) where abs(a.at.maxY - b.at.minY) > 0.5 { return "\(a.id) ends at \(a.at.maxY) and \(b.id) starts at \(b.at.minY)" }
        return nil
    }

    /// What someone is reading: the first message that starts in the upper half, or the long one that fills it.
    private func place(_ l: TalkScroll) throws -> (id: String, at: CGRect) {
        let rows = shown(l)
        return try XCTUnwrap(rows.first { $0.at.minY >= 0 && $0.at.minY < l.contentView.bounds.height / 2 } ?? rows.first)
    }
    private func moved(_ was: (id: String, at: CGRect), _ l: TalkScroll) -> String? {
        guard let now = shown(l).first(where: { $0.id == was.id })?.at else { return "\(was.id) is gone" }
        // The same line is at the top, as near as a new width allows.
        if was.at.minY < 0 { return abs(now.minY / now.height - was.at.minY / was.at.height) * now.height > 1 ? "\(was.id) went from \(was.at) to \(now)" : nil }
        return abs(now.minY - was.at.minY) > 0.5 ? "\(was.id) went from \(was.at.minY) to \(now.minY)" : nil
    }

    /// Words, lists, code, a table and pictures.
    static func talk(_ n: Int, thread: String? = nil) -> [Message] {
        (1...n).map { i in
            let who = Sample.kartTalk[(i / 2) % 2 == 0 ? 0 : 1].from
            var text = "\(i). " + String(repeating: "Lap \(i) slides wide on the last corner of the track. ", count: 1 + (i * 7) % 6), files: [Attachment]?
            switch i % 12 {
            case 3: text += "\n```swift\nlet base = 0.7\n" + String(repeating: "let lap\(i) = base * speed\n", count: 2 + i % 14) + "```\nWhat do you think?"
            case 5: text += "\n\n1. **Slow the kart down.** Simple, but the long straight feels dull.\n2. **Raise the drift grip to 0.7.** Same speed and 94% clean laps."
            case 7: text = i % 24 == 7 ? "" : text; files = [Attachment(id: "a\(i)", name: "corner \(i).png", size: 5000, picture: true, width: 1200, height: 800)]
            case 9: text += "\n\n| Idea | Clean laps |\n|---|---|\n| Slow the kart down | 91% |\n| Raise the grip | 94% |"
            default: break
            }
            let reply = thread != nil && i > 1
            return Message(id: "k\(i)", chat: "kart", pos: Int64(i), at: Sample.now.milliseconds - Int64((n - i) * 400_000), kind: "message", from: who, text: text,
                           thread: thread ?? "k\(i)", inChat: !reply, files: files)
        }
    }
    private func open(_ messages: [Message], _ size: NSSize, draft: String? = nil) async throws -> (ChatStore, NSWindow, SampleSource) {
        var kart = Sample.kart; kart.head = Int64(messages.count); kart.last = messages.last
        let source = SampleSource(name: "Sam", chats: [kart] + Sample.others, messages: Dictionary(uniqueKeysWithValues: [("kart", messages)] + Sample.others.map { ($0.id, [$0.last!]) }), now: { Sample.now })
        let store = ChatStore(source: source); store.now = { Sample.now }; await store.run(); store.selection = "kart"
        addTeardownBlock { @MainActor in store.stop() }
        if let draft { store.keep.drafts["kart"] = draft }
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        // GitHub's Macs have Reduce Motion on.
        window.contentView = NSHostingView(rootView: MainWindow(store: store).frame(maxWidth: .infinity, maxHeight: .infinity).environment(\._accessibilityReduceMotion, false))
        await settle(window); return (store, window, source)
    }
    /// Until nothing has moved for a while, looking each time.
    private func settle(_ w: NSWindow, still: Duration = .milliseconds(60), _ look: () -> Void = {}) async {
        let start = ContinuousClock.now; var last: [CGRect] = [], since = start
        while ContinuousClock.now < start + .seconds(10) {
            w.layoutIfNeeded(); look()
            let now = lists(w.contentView!).flatMap { [$0.frame, $0.contentView.bounds, $0.documentView?.frame ?? .zero] }
            if now != last { last = now; since = .now }
            if !now.isEmpty, ContinuousClock.now > since + still { return }
            try? await Task.sleep(for: .milliseconds(4))
        }
    }
    /// Over the middle of the list, or over something in it. Whatever is under the pointer gets it first, as in a real window.
    private func wheel(_ l: TalkScroll, _ by: Int32, sideways: Int32 = 0, over: NSView? = nil) throws {
        let over = over ?? l, all = try XCTUnwrap(l.window?.contentView), seen = over.convert(over.visibleRect.intersection(over.bounds), to: all.superview)
        let under = try XCTUnwrap(all.hitTest(NSPoint(x: seen.midX, y: seen.midY)))
        XCTAssert(under.isDescendant(of: over), "\(type(of: under)) is in the way")
        under.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: by, wheel2: sideways, wheel3: 0)))))
    }
    /// In one step, like a window that is resized by a double-click, or sliding. Reduce Motion has every change in one step.
    private func change(_ sliding: Bool, _ act: () -> Void) { var t = Transaction(); t.disablesAnimations = !sliding; withTransaction(t, act) }

    private struct Change { let name: String; let act: @MainActor (ChatStore, NSWindow) -> Void }
    private let changes = [
        Change(name: "Chat Info") { store, _ in store.showsInfo = true }, Change(name: "closed") { store, _ in store.closePanel() },
        Change(name: "a thread") { store, _ in store.openThread("k9") }, Change(name: "Chat Info after it") { store, _ in store.showsInfo = true },
        Change(name: "a wide window") { _, w in w.setContentSize(NSSize(width: 1300, height: 900)) }, Change(name: "a small window") { _, w in w.setContentSize(NSSize(width: 760, height: 520)) },
        Change(name: "closed again") { store, _ in store.closePanel() }, Change(name: "a low window") { _, w in w.setContentSize(NSSize(width: 1000, height: 420)) },
        Change(name: "as it was") { _, w in w.setContentSize(NSSize(width: 760, height: 520)) },
    ]
    private let words = "Let’s raise the grip to 0.7 tonight and see how the kart takes the last corner at full speed before Friday."

    func testPullingPastTheEndSettlesAtTheLastRow() async throws {
        for count in [2, 40] {
            let (store, window, _) = try await open(Self.talk(count), NSSize(width: 900, height: 600))
            let list = try list(window), clip = list.contentView
            let page = try XCTUnwrap(list.documentView), resting = clip.bounds
            XCTAssertEqual(try XCTUnwrap(list.rowFrames["end"]).maxY, resting.maxY, accuracy: 0.5)

            // AppKit allows the clip past the end, then springs back to the nearest document edge.
            clip.setBoundsOrigin(resting.offsetBy(dx: 0, dy: 64).origin)
            XCTAssertEqual(page.frame.maxY, resting.maxY, accuracy: 0.5)
            XCTAssertGreaterThanOrEqual(page.frame.height, resting.height)
            let target = clip.constrainBoundsRect(clip.bounds)
            clip.setBoundsOrigin(target.origin)
            XCTAssertEqual(try XCTUnwrap(list.rowFrames["end"]).maxY, clip.bounds.maxY, accuracy: 0.5)
            await settle(window)
            let last = try XCTUnwrap(list.rowFrames["k\(count)"]), footer = try XCTUnwrap(list.rowFrames["end"])
            XCTAssertEqual(last.maxY, footer.minY, accuracy: 0.5)
            XCTAssertEqual(footer.maxY, clip.bounds.maxY, accuracy: 0.5)
            XCTAssertTrue(store.atBottom)
            window.contentView = nil
        }
    }

    func testTheEndStaysAtTheEnd() async throws {
        for sliding in [false, true] {
            for (count, draft) in sliding ? [(60, words)] : [(20, nil), (60, words)] as [(Int, String?)] {
                let (store, window, _) = try await open(Self.talk(count), NSSize(width: 760, height: 520), draft: draft), list = try list(window)
                for change in changes {
                    var seen = Set<String>()
                    self.change(sliding) { change.act(store, window) }
                    await settle(window) { if let wrong = wrong(list) { seen.insert(wrong) }; if abs(below(list)) > 0.5 { seen.insert("\(below(list)) from the end") } }
                    XCTAssertEqual(seen, [], "\(change.name), \(sliding ? "sliding" : "in one step"), \(count) messages"); XCTAssertTrue(store.atBottom)
                }
                window.contentView = nil
            }
        }
    }

    func testTextSizeReflowsTheConversationWithoutLosingTheDraftOrReadingPlace() async throws {
        let draft = "I’ll try **both** corners."
        let (store, window, _) = try await open(Self.talk(60), NSSize(width: 980, height: 680), draft: draft)
        func view(_ size: DynamicTypeSize) -> some View { MainWindow(store: store).dynamicTypeSize(size) }
        let host = NSHostingView(rootView: view(.medium))
        window.contentView = host
        defer { window.contentView = nil }
        await settle(window)
        let list = try list(window)
        for _ in 0..<18 { try wheel(list, 100); window.layoutIfNeeded() }
        await settle(window)
        let reading = try place(list)
        XCTAssertFalse(store.atBottom)
        host.rootView = view(.accessibility2)
        await settle(window)
        XCTAssertNil(wrong(list))
        XCTAssertNil(moved(reading, list))
        XCTAssertGreaterThan(try XCTUnwrap(list.rowFrames[reading.id]).height, reading.at.height)
        XCTAssertEqual(store.keep.drafts["kart"], draft)
        list.toEnd()
        await settle(window, still: .milliseconds(300))
        host.rootView = view(.small)
        await settle(window)
        XCTAssertNil(wrong(list))
        XCTAssertEqual(below(list), 0, accuracy: 0.5)
    }

    /// At the end of a chat a taller message grows upward. Asked to show more, it grows down instead, from where you were reading.
    func testShowAllKeepsTheTopOfTheCode() async throws {
        let code = (1...140).map { "lap \($0)" }.joined(separator: "\n")
        for (n, last) in [(30, true), (30, false), (1, true)] {
            var talk = Self.talk(n + (last ? 0 : 1)); talk[n - 1].text = "Here they are.\n```\n\(code)\n```"
            let (store, window, _) = try await open(talk, NSSize(width: 980, height: 680)), list = try list(window), id = "k\(n)"
            let folded = try XCTUnwrap(shown(list).first { $0.id == id }).at
            list.openDown(id) { store.unfolded.insert(code) }
            await settle(window) { XCTAssertNil(wrong(list)) }
            let all = try XCTUnwrap(shown(list).first { $0.id == id }).at
            // The only message has nothing above it, so it begins under the title once it fills the window.
            XCTAssertEqual(all.minY, n == 1 ? 56 : folded.minY, accuracy: 0.5); XCTAssertGreaterThan(all.height, folded.height + 1000)
            XCTAssertFalse(store.atBottom)
            list.toEnd(); await settle(window, still: .milliseconds(300))
            for _ in 0..<30 { try wheel(list, 100); window.layoutIfNeeded() }
            await settle(window); XCTAssertNil(wrong(list)); XCTAssertTrue(store.unfolded == [code])
            window.contentView = nil
        }
    }

    func testMakingTextBiggerKeepsWhatYouWereReading() async throws {
        for thread in [false, true] {
            let (store, window, _) = try await open(Self.talk(60, thread: thread ? "k1" : nil), NSSize(width: 1100, height: 680))
            if thread { store.openThread("k1"); await settle(window) }
            let list = try list(window, thread: thread)
            for _ in 0..<18 { try wheel(list, 100); window.layoutIfNeeded() }
            await settle(window)
            let reading = try place(list)
            for step in [1, 2, 3, 5, 0, -1, -2, 0] {
                store.keep.textStep = step
                await settle(window) { XCTAssertNil(wrong(list)) }
                XCTAssertNil(moved(reading, list), "step \(step)\(thread ? " in a thread" : "")")
            }
            list.toEnd(); await settle(window, still: .milliseconds(300))
            store.keep.textStep = 3; await settle(window)
            XCTAssertEqual(below(list), 0, accuracy: 0.5)
            window.contentView = nil
        }
    }

    func testTheMessageBeingReadStaysWhereItWas() async throws {
        for sliding in [false, true] {
            for up in sliding ? [1900] : [700, 1900, 3100] {
                let (store, window, _) = try await open(Self.talk(60), NSSize(width: 760, height: 520), draft: up == 1900 ? words : nil), list = try list(window)
                for _ in 0..<(up / 100) { try wheel(list, 100); window.layoutIfNeeded(); XCTAssertNil(wrong(list)) }
                await settle(window)
                XCTAssertFalse(store.atBottom)
                let reading = try place(list)
                for change in changes {
                    var seen = Set<String>()
                    self.change(sliding) { change.act(store, window) }
                    await settle(window) {
                        if let wrong = wrong(list) { seen.insert(wrong) }
                        if let moved = moved(reading, list) { seen.insert(moved) }
                    }
                    XCTAssertEqual(seen, [], "\(change.name), \(sliding ? "sliding" : "in one step"), \(up) up")
                }
                window.contentView = nil
            }
        }
    }

    /// Every step moves what is on screen by as much as the fingers did, though rows further up turn out taller or shorter than guessed.
    func testScrollingMovesByWhatYouScroll() async throws {
        let (_, window, _) = try await open(Self.talk(100), NSSize(width: 900, height: 600)), list = try list(window)
        for (step, by) in (Array(repeating: 100, count: 30) + Array(repeating: 7, count: 10) + Array(repeating: 260, count: 12) + Array(repeating: -90, count: 20)).enumerated() {
            let before = shown(list); var moves: [CGFloat] = []
            try wheel(list, Int32(by))
            // The wheel is answered with the next frame.
            for _ in 0..<500 where !moves.contains(where: { $0 != 0 }) {
                try await Task.sleep(for: .milliseconds(1)); window.layoutIfNeeded()
                XCTAssertNil(wrong(list))
                let after = Dictionary(uniqueKeysWithValues: shown(list).map { ($0.id, $0.at.minY) })
                moves = before.compactMap { row in after[row.id].map { $0 - row.at.minY } }
            }
            XCTAssertFalse(moves.isEmpty, "something stays in sight")
            for move in moves where abs(move - CGFloat(by)) > 0.5 { XCTFail("step \(step) by \(by) moved \(move)"); break }
        }
        window.contentView = nil
    }

    /// Code and wide tables scroll sideways by themselves. Up and down over them still goes through the conversation.
    func testScrollingOverCodeAndWideTables() async throws {
        let code = "```swift\n" + (1...12).map { "let lap\($0) = base * speed * grip * corner * straight * tires * wind * weight * drift * boost * draft * line * apex" }.joined(separator: "\n") + "\n```"
        func cells(_ what: String) -> String { "| " + (1...9).map { "\(what) \($0) with words" }.joined(separator: " | ") + " |\n" }
        let table = cells("Idea") + "|" + String(repeating: "---|", count: 9) + "\n" + (1...6).map { cells("Lap \($0)") }.joined()
        for text in [code, table] {
            var talk = Self.talk(30); for i in 20..<30 { talk[i].text = text; talk[i].files = nil }
            let (_, window, _) = try await open(talk, NSSize(width: 900, height: 600)), list = try list(window)
            func inner(_ v: NSView) -> [NSScrollView] { v.subviews.flatMap { (($0 as? NSScrollView).map { [$0] } ?? []) + inner($0) } }
            let wide = try XCTUnwrap(inner(list).first { $0.visibleRect.height > 60 && $0.documentView!.frame.width > $0.frame.width + 100 })
            // AppKit answers the wheel with its next frame. On a busy machine it can miss that in a window that isn't on screen, and keeps what was scrolled for the next event. An empty one will do.
            func scroll(_ by: Int32, sideways: Int32 = 0, _ moved: () -> Bool) async throws {
                try wheel(list, by, sideways: sideways, over: wide); await settle(window)
                for _ in 0..<5 where !moved() { try wheel(list, 0, over: wide); await settle(window) }
            }
            try await scroll(0, sideways: -40) { wide.contentView.bounds.minX != 0 }
            XCTAssertEqual(wide.contentView.bounds.minX, 40, accuracy: 0.5); XCTAssertEqual(below(list), 0, accuracy: 0.5)
            try await scroll(50) { below(list) > 0.5 }
            XCTAssertEqual(below(list), 50, accuracy: 0.5); XCTAssertEqual(wide.contentView.bounds.minX, 40, accuracy: 0.5)
            window.contentView = nil
        }
    }

    /// Other people go on talking. A reply also adds a line under the message it answers, which may be the long one you're in the middle of.
    func testMessagesComeInWhileYouRead() async throws {
        for long in [false, true] {
            var talk = Self.talk(40)
            if long { talk[38].files = nil; talk[38].text = (1...30).map { "\($0). " + String(repeating: "The kart holds the line. ", count: 8) }.joined(separator: "\n\n") }
            let (store, window, source) = try await open(talk, NSSize(width: 900, height: 560)), list = try list(window)
            for _ in 0..<14 { try wheel(list, 50); window.layoutIfNeeded() }
            await settle(window)
            let reading = try place(list), far = below(list)
            if long { XCTAssertEqual(reading.id, "k39"); XCTAssertLessThan(reading.at.minY, -400) }
            var seen = Set<String>()
            func look() { if let wrong = wrong(list) { seen.insert(wrong) }; if let now = shown(list).first(where: { $0.id == reading.id })?.at.minY, abs(now - reading.at.minY) <= 0.5 { return }; seen.insert("\(reading.id) moved") }
            for say in 1...3 {
                try await source.say("It holds the line now.", as: Sample.room[0], in: "kart", replyingTo: say == 1 ? "k39" : nil)
                for _ in 0..<400 where say == 1 ? store.messages["kart"]?[38].replies == nil : store.messages["kart"]?.count != 39 + say { window.layoutIfNeeded(); look(); try await Task.sleep(for: .milliseconds(5)) }
                await settle(window, look)
            }
            XCTAssertEqual(seen, [], long ? "halfway a long message" : "between messages"); XCTAssertNotNil(store.messages["kart"]?[38].replies); XCTAssertGreaterThan(below(list), far + 60)
            window.contentView = nil
        }
    }

    /// Measuring a row is most of the work when a message arrives. The others still follow the window from light to dark.
    func testOnlyRowsThatChangedAreMeasuredAgain() async throws {
        let (store, window, source) = try await open(Self.talk(40), NSSize(width: 900, height: 600))
        let list = try list(window), robin = try XCTUnwrap(store.selected?.members.first { $0.name == "Robin" })
        // The rows just out of sight are made once the size has been the same for 150 ms.
        await settle(window, still: .milliseconds(300))
        XCTAssertGreaterThan(list.rowFrames.count, 5)
        func measured(_ act: () async throws -> Void) async throws -> Int { let was = list.measurements; try await act(); await settle(window, still: .milliseconds(300)); return list.measurements - was }
        let unchanged = try await measured { await store.load() }
        XCTAssertEqual(unchanged, 0)
        // The new one and the end, and a last look at one that came near.
        let arrived = try await measured { try await source.say("The last corner is clean now.", as: robin, in: "kart"); await store.load() }
        XCTAssert((2...3).contains(arrived), "\(arrived)")

        func picture() throws -> [String: Data] {
            let page = try XCTUnwrap(list.documentView)
            return try list.rowFrames.filter { $0.key.hasPrefix("k") }.mapValues { frame in
                let row = try XCTUnwrap(page.subviews.first { $0.frame == frame }), image = try XCTUnwrap(row.bitmapImageRepForCachingDisplay(in: row.bounds))
                row.cacheDisplay(in: row.bounds, to: image); return try XCTUnwrap(image.tiffRepresentation)
            }
        }
        window.appearance = NSAppearance(named: .aqua); await settle(window)
        // What a row takes from the chat, and not from its message.
        let was = try picture(), theirs = Set(try XCTUnwrap(store.messages["kart"]).filter { $0.from?.id == robin.id }.map(\.id)).intersection(was.keys)
        var chat = try XCTUnwrap(store.selected); let i = try XCTUnwrap(chat.members.firstIndex { $0.id == robin.id })
        chat.members[i].icon = Sample.room.first { $0.name == "Lee" }?.icon
        await store.apply(.changed(chat)); await settle(window)
        let light = try picture()
        XCTAssertGreaterThan(theirs.count, 1)
        for id in theirs { XCTAssertNotEqual(light[id], was[id], "\(id) kept the old icon") }
        // Nothing beside `what` is compared. Something new that can change belongs in there.
        let line = TalkLine(store: store, thread: nil, what: .top(0))
        XCTAssertEqual(Mirror(reflecting: line).children.compactMap(\.label), ["_theme", "_motion", "store", "thread", "what"])

        let turned = try await measured { window.appearance = NSAppearance(named: .darkAqua) }
        let dark = try picture()
        XCTAssertEqual(turned, 0)
        for (id, was) in light { XCTAssertNotEqual(dark[id], was, "\(id) stayed light") }
    }

    /// Someone says that a reply is coming, and it comes or it doesn’t. At the end there is room for it, and further up nothing moves.
    func testAReplyOnItsWayMovesNobody() async throws {
        let finch = Sample.room[1], day = Sample.now
        for up in [false, true] {
            let (store, window, source) = try await open(Self.talk(40), NSSize(width: 900, height: 560)), list = try list(window)
            if up { for _ in 0..<14 { try wheel(list, 50); window.layoutIfNeeded() }; await settle(window) }
            let reading = try place(list), end = try XCTUnwrap(list.rowFrames["end"] ?? .zero).height
            var seen = Set<String>()
            func look() {
                if let wrong = wrong(list) { seen.insert(wrong) }
                if up { if let moved = moved(reading, list) { seen.insert(moved) } } else if abs(below(list)) > 0.5 { seen.insert("\(below(list)) from the end") }
            }
            func until(_ what: String, _ done: () -> Bool) async throws {
                for _ in 0..<400 where !done() { window.layoutIfNeeded(); look(); try await Task.sleep(for: .milliseconds(5)) }
                XCTAssertTrue(done(), what); await settle(window, look)
            }
            func coming() -> Bool { store.selected?.replying(at: store.now()).isEmpty == false }
            try await source.expect(replyFrom: finch, in: "kart", until: day.addingTimeInterval(0.3))
            try await until("it shows") { coming() }
            if !up { XCTAssertGreaterThan(try XCTUnwrap(list.rowFrames["end"]).height, end + 38, "room for the icon") }
            XCTAssertEqual(store.atBottom, !up); XCTAssertEqual(store.selected?.unread, 0)
            store.now = { day.addingTimeInterval(1) }
            try await until("it goes") { store.selected?.members[1].replying == nil }
            if !up { XCTAssertEqual(try XCTUnwrap(list.rowFrames["end"]).height, end, accuracy: 0.5) }
            try await source.expect(replyFrom: finch, in: "kart", until: day.addingTimeInterval(60))
            try await until("it shows again") { coming() }
            try await source.say("It holds the line now.", as: finch, in: "kart")
            try await until("the message comes instead") { !coming() && store.messages["kart"]?.count == 41 }
            XCTAssertEqual(seen, [], up ? "further up" : "at the end"); XCTAssertEqual(store.atBottom, !up)
            window.contentView = nil
        }
    }

    /// Emoji come and go on messages above, on and below what is on screen. Only what is under the message makes room.
    func testReactionsMoveNobody() async throws {
        for thread in [nil, "k1"] as [String?] {
            for up in [false, true] {
                let (store, window, source) = try await open(Self.talk(60, thread: thread), NSSize(width: 900, height: 560)), place = ChatStore.place("kart", thread)
                if let thread { store.openThread(thread); while store.messages[place]?.count ?? 0 < 60 { await settle(window) } }
                let list = try list(window, thread: thread != nil)
                if up { for _ in 0..<16 { try wheel(list, 100); window.layoutIfNeeded() } }
                // Wait past lookAhead's 150 ms post-resize cooldown so off-screen rows (such as at - 1 with legacy scrollbars) are measured at the final width before recording `before`.
                await settle(window, still: .milliseconds(300))
                let reading = try self.place(list), at = try XCTUnwrap(Int(reading.id.dropFirst())), name = "\(thread ?? "chat"), \(up ? "further up" : "at the end")"
                XCTAssertEqual(up ? store.newFrom[place] : nil, nil)
                var seen = Set<String>()
                func look() {
                    if let wrong = wrong(list) { seen.insert(wrong) }
                    if up {
                        if let now = shown(list).first(where: { $0.id == reading.id })?.at.minY {
                            if abs(now - reading.at.minY) > 0.5 { seen.insert("\(reading.id) went from \(reading.at.minY) to \(now)") }
                        } else {
                            seen.insert("\(reading.id) is gone")
                        }
                    } else if abs(below(list)) > 0.5 { seen.insert("\(below(list)) from the end") }
                }
                func until(_ what: String, _ done: () -> Bool) async throws {
                    for _ in 0..<400 where !done() { window.layoutIfNeeded(); look(); try await Task.sleep(for: .milliseconds(5)) }
                    XCTAssertTrue(done(), "\(name): \(what)"); await settle(window, look)
                }
                // Just above what is being read, the message itself, and one further down.
                for i in [at - 1, at, min(at + 1, 60)] {
                    let id = "k\(i)", before = list.rowFrames[id]?.height
                    func on() -> [Message.Reaction] { store.messages[place]?.first { $0.id == id }?.reactions ?? [] }
                    try await source.react("👍", to: id, in: "kart", as: Sample.room[0]); try await until("one on \(id)") { on().count == 1 }
                    if let before, let now = list.rowFrames[id]?.height { XCTAssertEqual(now, before + 28, accuracy: 0.5, "\(name): room for one line under \(id)") }
                    let one = list.rowFrames[id]?.height
                    try await source.react("👍", to: id, in: "kart", as: Sample.room[1]); try await source.react("🎉", to: id, in: "kart", as: Sample.room[2])
                    try await until("two on \(id)") { on().count == 2 }
                    XCTAssertEqual(list.rowFrames[id]?.height, one, "\(name): a second one takes no more room")
                    for (emoji, who) in [("👍", 0), ("👍", 1), ("🎉", 2)] { try await source.react(emoji, to: id, in: "kart", as: Sample.room[who], remove: true) }
                    try await until("none on \(id)") { on().isEmpty }
                    if let before, let now = list.rowFrames[id]?.height { XCTAssertEqual(now, before, accuracy: 0.5) }
                }
                XCTAssertEqual(seen, [], name)
                window.contentView = nil
            }
        }
    }

    func testSayHelloFocusesTheBoxAndRemeasuresTheArrival() async throws {
        let app = NSApplication.shared, set = NSSelectorFromString("accessibilitySetValue:forAttribute:"), listens = "AXEnhancedUserInterface"
        app.perform(set, with: true, with: listens); defer { app.perform(set, with: false, with: listens) }
        let store = ChatStore(source: Sample.hello())
        await store.load()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 520), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: MainWindow(store: store).environment(\.offscreen, true))
        defer { window.contentView = nil }
        await settle(window)
        let list = try list(window), hello = try XCTUnwrap(store.hello(in: "kart"))
        func button() -> NSAccessibilityElement? {
            (list.documentView?.accessibilityChildren() as? [NSAccessibilityElement])?.first { $0.accessibilityLabel() == "Say Hello to Wren" }
        }
        let height = try XCTUnwrap(list.rowFrames[hello.event]?.height)
        let writing = try XCTUnwrap(store.formatting)
        writing.apply(.bullets); await settle(window)
        XCTAssertNil(button())
        writing.apply(.bullets); await settle(window)
        XCTAssertNotNil(button())
        store.write("My draft", in: "kart"); await settle(window)
        XCTAssertNil(button()); XCTAssertLessThan(try XCTUnwrap(list.rowFrames[hello.event]?.height), height)
        store.write("", in: "kart"); await settle(window)
        window.makeFirstResponder(nil)
        XCTAssertTrue(try XCTUnwrap(button()).accessibilityPerformPress())
        await settle(window)
        let box = try XCTUnwrap(window.firstResponder as? NSTextView)
        XCTAssertEqual(box.string, hello.text); XCTAssertNil(button()); XCTAssertNil(wrong(list))
        box.insertText(" Thanks!", replacementRange: box.selectedRange())
        XCTAssertEqual(store.keep.drafts["kart"], hello.text + " Thanks!")
        XCTAssertEqual(store.messages["kart"]?.last?.id, hello.event)
    }

    /// The message is one thing to VoiceOver, and each emoji on it is a button after that.
    func testVoiceOverMeetsEachReaction() async throws {
        // SwiftUI says nothing until someone listens.
        let app = NSApplication.shared, set = NSSelectorFromString("accessibilitySetValue:forAttribute:"), listens = "AXEnhancedUserInterface"
        app.perform(set, with: true, with: listens); defer { app.perform(set, with: false, with: listens) }
        let (store, window, source) = try await open(Self.talk(3), NSSize(width: 900, height: 900)), list = try list(window)
        for (emoji, who) in [("👍", 0), ("👍", 2), ("🎉", 1)] { try await source.react(emoji, to: "k2", in: "kart", as: Sample.room[who]) }
        for _ in 0..<400 where store.messages["kart"]?[1].reactions?.count != 2 { try await Task.sleep(for: .milliseconds(5)) }
        await settle(window)
        let all = (list.documentView?.accessibilityChildren() as? [NSAccessibilityElement] ?? []), labels = all.map { $0.accessibilityLabel() ?? $0.accessibilityValue() as? String ?? "" }
        let message = try XCTUnwrap(labels.firstIndex { $0.contains("Lap 2 slides") }, "\(labels)")
        XCTAssertEqual(Array(labels.dropFirst(message + 1).prefix(2)), ["👍, 2 people, including you", "🎉, Finch (Robin’s agent)"], "\(labels)")
        let thumb = try XCTUnwrap(all.first { $0.accessibilityLabel()?.hasPrefix("👍") == true })
        XCTAssertEqual(thumb.accessibilityRole(), .button); XCTAssertEqual(thumb.accessibilityHelp(), "Robin and You")
        XCTAssertTrue(thumb.accessibilityPerformPress())
        for _ in 0..<400 where store.messages["kart"]?[1].reactions?.first?.isMine != false { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(store.messages["kart"]?[1].reactions?.first?.names, "Robin", "pressing it took yours off")
        window.contentView = nil
    }

    /// The last sign can run out at any look at the clock, also halfway through drawing the chat. Then its row is there with someone in it, or it isn’t there.
    func testTheLastSignRunsOutWhileTheChatIsDrawn() async throws {
        let start = Sample.now, source = SampleSource(name: "Sam", chats: [Sample.kart], messages: ["kart": Self.talk(3)], now: { start })
        try await source.expect(replyFrom: Sample.room[1], in: "kart")
        let store = ChatStore(source: source); store.now = { start }; await store.load()
        await store.reload("kart")
        let chat = try XCTUnwrap(store.selected)
        XCTAssertEqual(chat.replying(at: start).map(\.name), ["Finch"])
        /// How high the end of the chat is at each layout when the time is up after so many looks, and how many looks there were.
        func draw(over after: Int) async throws -> (heights: Set<CGFloat>, looks: Int) {
            var looks = 0, heights = Set<CGFloat>()
            store.now = { looks += 1; return looks > after ? start.addingTimeInterval(3600) : start }
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 500), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: Transcript(store: store, chat: chat))
            await settle(window) { if let end = lists(window.contentView!).first?.rowFrames["end"] { heights.insert(end.height) } }
            window.contentView = nil
            return (heights, looks)
        }
        let there = try await draw(over: .max), gone = try await draw(over: 0)
        let with = try XCTUnwrap(there.heights.first), without = try XCTUnwrap(gone.heights.first)
        XCTAssertEqual(there.heights, [with]); XCTAssertEqual(gone.heights, [without])
        XCTAssertGreaterThan(with, without + 38, "room for the icon"); XCTAssertGreaterThan(there.looks, 1)
        for after in 1...there.looks {
            let heights = try await draw(over: after).heights
            XCTAssertFalse(heights.isEmpty); XCTAssertTrue(heights.isSubset(of: [with, without]), "\(heights) when it is over after \(after) looks")
        }
    }

    /// Wherever you were reading, what you send is there to see. The chat stays put when you only write in a thread.
    func testWhatYouSendComesIntoView() async throws {
        let (store, window, _) = try await open(Self.talk(60, thread: "k1").map { var m = $0; m.inChat = true; return m }, NSSize(width: 1100, height: 560)), chat = try list(window)
        func up(_ l: TalkScroll) async throws { for _ in 0..<12 { try wheel(l, 100); window.layoutIfNeeded() }; await settle(window); XCTAssertGreaterThan(below(l), 800) }
        try await up(chat)
        store.keep.drafts["kart"] = "I’ll try it tonight."; await store.send(); await settle(window)
        XCTAssertEqual(below(chat), 0, accuracy: 0.5); XCTAssertNil(wrong(chat)); XCTAssertTrue(store.atBottom)

        store.openThread("k1")
        while store.messages["kart/k1"]?.count ?? 0 < 40 { await settle(window) }
        await settle(window)
        let thread = try list(window, thread: true)
        try await up(chat); try await up(thread)
        let reading = try place(chat)
        store.keep.drafts["kart/k1"] = "Clean on the third lap."; await store.send(in: "k1"); await settle(window)
        XCTAssertEqual(below(thread), 0, accuracy: 0.5); XCTAssertNil(wrong(thread)); XCTAssertNil(moved(reading, chat))
        window.contentView = nil
    }

    /// Whatever moves goes one way, to where it belongs, and one who scrolls away in the middle has the conversation to themselves.
    func testWhatMovesEndsInItsPlace() async throws {
        let (store, window, source) = try await open(Self.talk(20), NSSize(width: 760, height: 520)), list = try list(window)
        list.movesUnseen = true
        let robin = try XCTUnwrap(Sample.room.first { $0.name == "Robin" })
        func send(_ words: String) async { store.keep.drafts["kart"] = words; window.layoutIfNeeded(); await store.send() }
        /// How often it was looked at in the time that what was sent takes to get there.
        var looks = 0, sentAt = ContinuousClock.now
        /// Where a message is on screen, each time it is somewhere else, until everything is still.
        func path(_ id: String) async -> [CGFloat] {
            var all: [CGFloat] = []; looks = 0
            await settle(window, still: .milliseconds(300)) {
                list.needsLayout = true; window.layoutIfNeeded()
                if .now < sentAt + .seconds(Motion.glide.duration) { looks += 1 }
                if let at = list.rowFrames[id].map({ $0.minY - list.contentView.bounds.minY }), at != all.last { all.append(at) }
            }
            return all
        }
        func ends(_ what: String, line: UInt = #line) { XCTAssertNil(wrong(list), what, line: line); XCTAssertEqual(below(list), 0, accuracy: 0.5, what, line: line); XCTAssertTrue(list.contentView.clipsToBounds, what, line: line) }

        for words in ["One.", "And two.\nWith another line.", "That makes three."] { sentAt = .now; await send(words); try await Task.sleep(for: .milliseconds(30)); list.needsLayout = true; window.layoutIfNeeded() }
        let sent = await path("k20"), last = try XCTUnwrap(store.messages["kart"]?.last?.id)
        // Seen often enough while it moved. On a busy machine it can be there before the first look.
        if looks > 10 { XCTAssertGreaterThan(sent.count, 4, "it goes there step by step") }
        XCTAssertEqual(sent, sent.sorted(by: >), "and never back"); ends("three quickly")

        // A reaction makes room, and gives it back. Taken back in the middle, it turns around.
        let was = try XCTUnwrap(shown(list).first { $0.id == "k20" }).at.minY
        try await source.react("🎉", to: last, in: "kart", as: robin); while store.messages["kart"]?.last?.reactions == nil { await Task.yield() }
        window.layoutIfNeeded(); try await Task.sleep(for: .milliseconds(60)); list.needsLayout = true; window.layoutIfNeeded()
        try await source.react("🎉", to: last, in: "kart", as: robin, remove: true); while store.messages["kart"]?.last?.reactions?.isEmpty == false { await Task.yield() }
        let back = await path("k20")
        XCTAssertEqual(try XCTUnwrap(back.last), was, accuracy: 0.5); XCTAssertLessThan(try XCTUnwrap(back.max()), was + 1); ends("taken back")

        await send("One more.")
        window.layoutIfNeeded(); try await Task.sleep(for: .milliseconds(40)); list.needsLayout = true; window.layoutIfNeeded()
        for _ in 0..<4 { try wheel(list, 100) }
        for _ in 0..<100 where below(list) < 300 { try await Task.sleep(for: .milliseconds(2)) }
        let reading = try place(list); var seen = Set<String>()
        await settle(window, still: .milliseconds(300)) { list.needsLayout = true; window.layoutIfNeeded(); if let moved = moved(reading, list) { seen.insert(moved) } }
        XCTAssertEqual(seen, [], "scrolled away in the middle"); XCTAssertNil(wrong(list)); XCTAssertFalse(store.atBottom); XCTAssertTrue(list.contentView.clipsToBounds)
        window.contentView = nil
    }

    /// Going to another chat and straight back finds the same conversation, still scrolled up, or a new one at its end. What is new is read once it has been on screen.
    func testNothingIsReadUnseenWhenYouComeStraightBack() async throws {
        for thread in [nil, "k1"] as [String?] {
            for away in [nil, 0, 400] as [Int?] {
                let (store, window, source) = try await open(Self.talk(60, thread: thread), NSSize(width: 900, height: 560)), name = "\(thread ?? "chat"), away for \(away.map(String.init) ?? "no time at all")"
                store.isWatching = true
                if let thread { store.openThread(thread); await settle(window) }
                var list = try list(window, thread: thread != nil)
                for _ in 0..<14 { try wheel(list, 100); window.layoutIfNeeded() }
                await settle(window)
                try await source.say("It holds the line now.", as: Sample.room[0], in: "kart", replyingTo: thread)
                let place = thread.map { ChatStore.place("kart", $0) } ?? "kart"
                for _ in 0..<400 where store.messages[place]?.last?.text != "It holds the line now." { try await Task.sleep(for: .milliseconds(5)) }
                let last = try XCTUnwrap(store.messages[place]?.last?.id)
                func unread() async throws -> Bool {
                    let first = try await source.messages("kart", thread: thread, before: nil, limit: 100).first
                    return thread == nil ? store.selected?.unread ?? 0 > 0 : first?.replies?.isUnread == true
                }
                var isNew = try await unread(); XCTAssertTrue(isNew, "\(name): scrolled up")
                store.selection = Sample.others[0].id
                if let away { await settle(window, still: .milliseconds(away)) }
                store.selection = "kart"
                var seen = false
                await settle(window, still: .milliseconds(300)) { if let now = try? self.list(window, thread: thread != nil) { seen = seen || shown(now).contains { $0.id == last } } }
                isNew = try await unread()
                XCTAssertNotEqual(isNew, seen, "\(name): \(isNew ? "unread" : "read"), and it was \(seen ? "" : "never ")on screen")
                list = try self.list(window, thread: thread != nil)
                for _ in 0..<60 where below(list) > 0.5 { try wheel(list, -400); await settle(window, still: .milliseconds(20)) }
                for _ in 0..<200 { isNew = try await unread(); if !isNew { break }; try await Task.sleep(for: .milliseconds(5)) }
                XCTAssertFalse(isNew, "\(name): at the end")
                window.contentView = nil
            }
        }
    }

    /// They come by themselves, long before the top. What is on screen only moves by what you scroll.
    func testEarlierMessagesComeInAboveTheOneBeingRead() async throws {
        for thread in [nil, "k1"] as [String?] {
            let (store, window, _) = try await open(Self.talk(330, thread: thread), NSSize(width: 760, height: 520)), place = ChatStore.place("kart", thread)
            if let thread { store.openThread(thread); await settle(window) }
            let list = try list(window, thread: thread != nil)
            // Once it is calm, the list goes by the messages it has measured. Until then, a hundred are 8,000 points.
            for _ in 0..<1000 where list.documentView?.frame.height ?? 0 < 10_000 { try await Task.sleep(for: .milliseconds(5)); window.layoutIfNeeded() }
            XCTAssertEqual(store.messages[place]?.count, 100, "no more than a page until you go there")
            var seen = Set<String>()
            // Straight to the top, as with Home. What was there stays, also under the message that started a thread.
            list.contentView.scroll(to: NSPoint(x: 0, y: list.documentView!.frame.minY)); window.layoutIfNeeded()
            let there = try XCTUnwrap(shown(list).last), before = store.messages[place]!.count
            for _ in 0..<400 where store.messages[place]!.count == before { try await Task.sleep(for: .milliseconds(5)) }
            await settle(window) { if let now = shown(list).first(where: { $0.id == there.id })?.at.maxY, abs(now - there.at.maxY) < 0.5 { return }; seen.insert("\(there.id) moved") }
            // From a little before each page to a little after it.
            for step in 0..<36 {
                if step % 12 == 0 { list.contentView.scroll(to: NSPoint(x: 0, y: list.documentView!.frame.minY + 1700)); await settle(window) }
                let was = shown(list), count = store.messages[place]!.count; var moved: CGFloat = 0
                // When the wheel gets to the top before the page is there, it moves by what was left.
                let left = min(250, list.contentView.bounds.minY - (list.documentView?.frame.minY ?? 0))
                try wheel(list, 250)
                // The wheel is answered with the next frame. A page may come in at any time around it.
                for look in 0..<200 where look < 3 || moved == 0 {
                    try await Task.sleep(for: .milliseconds(1)); window.layoutIfNeeded()
                    if let wrong = wrong(list) { seen.insert(wrong) }
                    // Also rows that have just gone out of sight: a page and the wheel can come in the same moment.
                    let now = list.rowFrames.mapValues { $0.maxY - list.contentView.bounds.minY }, moves = was.compactMap { row in now[row.id].map { $0 - row.at.maxY } }
                    guard let least = moves.min(), let most = moves.max() else { seen.insert("nothing stayed in sight"); break }
                    moved = most
                    let right = abs(most) < 0.5 || abs(most - left) < 0.5 || abs(most - 250) < 0.5
                    if most - least > 0.5 || !right { seen.insert("from \(count) to \(store.messages[place]!.count) messages it moved \(least) to \(most)") }
                }
            }
            XCTAssertEqual(seen, [], thread ?? "chat"); XCTAssertEqual(store.messages[place]?.count, 330); XCTAssertEqual(store.hasEarlier[place], false)
            window.contentView = nil
        }
    }

    /// A chat you come back to is where you left it, also when others went on talking and there is more than a page of it.
    func testAChatIsWhereYouLeftItWhenYouComeBack() async throws {
        for (thread, said) in [(nil, 0), (nil, 1), (nil, 130), ("k1", 0), ("k1", 1), ("k1", 130)] as [(String?, Int)] {
            let name = "\(thread ?? "chat"), \(said) said meanwhile"
            let (store, window, source) = try await open(Self.talk(60, thread: thread), NSSize(width: 900, height: 560)), place = ChatStore.place("kart", thread)
            store.isWatching = true
            if let thread { store.openThread(thread); await settle(window) }
            var list = try list(window, thread: thread != nil)
            for _ in 0..<14 { try wheel(list, 100); window.layoutIfNeeded() }
            await settle(window)
            let reading = try self.place(list), last = try XCTUnwrap(store.messages[place]?.last?.id)
            store.selection = Sample.others[0].id; await settle(window)
            for i in 0..<said { try await source.say("Lap \(i).", as: Sample.room[0], in: "kart", replyingTo: thread) }
            if said > 0 { for _ in 0..<400 where thread == nil ? store.chats.first(where: { $0.id == "kart" })?.last?.text != "Lap \(said - 1)." : false { try await Task.sleep(for: .milliseconds(5)) } }
            store.selection = "kart"
            var seen = Set<String>()
            await settle(window, still: .milliseconds(200)) {
                guard let now = try? self.list(window, thread: thread != nil), shown(now).contains(where: { $0.id == reading.id }) else { return }
                if let wrong = wrong(now) { seen.insert(wrong) }; if let moved = moved(reading, now) { seen.insert(moved) }
            }
            list = try self.list(window, thread: thread != nil)
            XCTAssertEqual(seen, [], name); XCTAssertNil(moved(reading, list), name)
            XCTAssertEqual(store.messages[place]?.last?.id == last, said == 0, name)
            XCTAssertFalse(thread == nil ? store.atBottom : store.threadAtBottom, name)
            if said > 0 { XCTAssertNotNil(store.newFrom[place], "\(name): they are new") }
            // The way down still leads to the end.
            store.turn(.end, in: place); await settle(window, still: .milliseconds(200))
            XCTAssertEqual(below(list), 0, accuracy: 0.5, name)
            // And one that was at its end is there again.
            store.selection = Sample.others[0].id; await settle(window); store.selection = "kart"; await settle(window, still: .milliseconds(200))
            XCTAssertEqual(below(try self.list(window, thread: thread != nil)), 0, accuracy: 0.5, name)
            window.contentView = nil
        }
    }

    /// Its top stays where it is, also when a page comes in above it in the same moment, or replies under the message that started a thread.
    func testShowAllWhileEarlierMessagesComeIn() async throws {
        let code = (1...140).map { "lap \($0)" }.joined(separator: "\n")
        for (thread, n) in [(nil, 131), (nil, 134), ("k1", 1), ("k1", 132), ("k1", 135)] as [(String?, Int)] {
            for early in n == 1 ? [true] : [true, false] {
                let name = "\(thread ?? "chat"), k\(n), \(early ? "opened first" : "opened after")"
                var talk = Self.talk(230, thread: thread); talk[n - 1].text = "Here they are.\n```\n\(code)\n```"; talk[n - 1].files = nil
                let (store, window, _) = try await open(talk, NSSize(width: 980, height: 680)), place = ChatStore.place("kart", thread), id = "k\(n)"
                if let thread { store.openThread(thread); await settle(window) }
                let list = try list(window, thread: thread != nil), count = store.messages[place]!.count
                list.contentView.scroll(to: NSPoint(x: 0, y: list.documentView!.frame.minY)); window.layoutIfNeeded()
                // Rows are measured as they come near, so it takes more than one look.
                for _ in 0..<6 where n != 1 { list.contentView.scroll(to: NSPoint(x: 0, y: max(list.documentView!.frame.minY, list.rowFrames[id].map { $0.minY - 100 } ?? list.contentView.bounds.minY + 500))); window.layoutIfNeeded() }
                XCTAssertEqual(store.messages[place]!.count, count, "\(name): no page yet")
                if !early { while store.messages[place]!.count == count { try await Task.sleep(for: .milliseconds(1)) } }
                // The first of a page can lose its name, the day or the number of replies above it when others come in before it. Its words stay, and the row begins lower or higher.
                let was = try XCTUnwrap(shown(list).first { $0.id == id }, name).at, above: CGFloat = early && (n == 131 || n == 132) ? 40 : 0.5
                list.openDown(id) { store.unfolded.insert(code) }
                var seen = Set<String>()
                func look() { if let wrong = wrong(list) { seen.insert(wrong) }; if let now = list.rowFrames[id], abs(now.minY - list.contentView.bounds.minY - was.minY) <= above { return }; seen.insert("its top moved from \(was.minY) to \((list.rowFrames[id]?.minY ?? .nan) - list.contentView.bounds.minY)") }
                for _ in 0..<(n == 1 ? 20 : 400) where store.messages[place]!.count == count { window.layoutIfNeeded(); look(); try await Task.sleep(for: .milliseconds(2)) }
                await settle(window, still: .milliseconds(200), look)
                XCTAssertEqual(seen, [], name); XCTAssertGreaterThan(list.rowFrames[id]!.height, was.height + 1000, name)
                if n == 1, early { XCTAssertEqual(store.messages[place]!.count, count, "\(name): replies wait until you get to them") } else { XCTAssertGreaterThan(store.messages[place]!.count, count, name) }
                window.contentView = nil
            }
        }
    }

    /// A thread can start with a message longer than the window. Earlier replies come in below it, when you get to where they belong, and carry nothing away.
    func testALongFirstMessageStaysWhileEarlierRepliesComeIn() async throws {
        var talk = Self.talk(230, thread: "k1")
        talk[0].text = (1...60).map { "\($0). " + String(repeating: "The kart holds the line. ", count: 8) }.joined(separator: "\n\n"); talk[0].files = nil
        let (store, window, _) = try await open(talk, NSSize(width: 980, height: 680))
        store.openThread("k1")
        // The opening message can settle on its own before the first page of replies arrives.
        for _ in 0..<400 where (store.messages["kart/k1"]?.count ?? 0) < ChatStore.page { try await Task.sleep(for: .milliseconds(5)) }
        await settle(window)
        let list = try list(window, thread: true), count = try XCTUnwrap(store.messages["kart/k1"]?.count)
        XCTAssertEqual(count, ChatStore.page)
        func go(_ to: () -> CGFloat) async { for _ in 0..<4 { list.contentView.scroll(to: NSPoint(x: 0, y: to())); window.layoutIfNeeded() } }
        await go { list.rowFrames["k1"].map { $0.midY } ?? list.documentView!.frame.minY }
        let reading = try XCTUnwrap(shown(list).first); XCTAssertEqual(reading.id, "k1")
        await settle(window, still: .milliseconds(300)); XCTAssertEqual(store.messages["kart/k1"]!.count, count); XCTAssertNil(moved(reading, list))
        // Down to its last lines, with the first of the replies under them.
        await go { list.rowFrames["k1"]!.maxY - 150 }
        let reply = try XCTUnwrap(shown(list).last)
        for _ in 0..<400 where store.messages["kart/k1"]!.count == count { window.layoutIfNeeded(); try await Task.sleep(for: .milliseconds(5)) }
        await settle(window, still: .milliseconds(200)); XCTAssertGreaterThan(store.messages["kart/k1"]!.count, count)
        XCTAssertEqual(try XCTUnwrap(shown(list).first { $0.id == reply.id }).at.maxY, reply.at.maxY, accuracy: 0.5); XCTAssertNil(wrong(list))
        window.contentView = nil
    }

    /// The same line is there when you come back, with a block above it opened, in another size of text or another window.
    func testAChatKeepsYourLineWhenItsRowsHaveChanged() async throws {
        let code = (1...140).map { "lap \($0)" }.joined(separator: "\n"), long = (1...40).map { "\($0). " + String(repeating: "The kart holds the line. ", count: 8) }.joined(separator: "\n\n")
        enum Away { case nothing, opened, bigger, smaller, narrower }
        for inside in [false, true] {
            for away in [Away.nothing, .opened, .bigger, .smaller, .narrower] {
                let name = "\(inside ? "halfway a long message" : "between messages"), \(away)"
                var talk = Self.talk(60)
                talk[53].text = "Here they are.\n```\n\(code)\n```"; talk[53].files = nil
                if inside { talk[57].text = long; talk[57].files = nil }
                let (store, window, _) = try await open(talk, NSSize(width: 1000, height: 600))
                var list = try list(window)
                // Another chat can have the same block, so it can be opened from there too.
                if away == .opened, !inside { store.unfolded.insert(code); await settle(window) }
                for _ in 0..<(inside ? 14 : 5) { try wheel(list, 100); window.layoutIfNeeded() }
                await settle(window, still: .milliseconds(200))
                let reading = try place(list); if inside { XCTAssertEqual(reading.id, "k58"); XCTAssertLessThan(reading.at.minY, -100) }
                store.selection = Sample.others[0].id; await settle(window)
                switch away {
                case .nothing: break
                case .opened: if inside { store.unfolded.insert(code) } else { store.unfolded.remove(code) }
                case .bigger: store.keep.textStep = 3
                case .smaller: store.keep.textStep = -2
                case .narrower: window.setContentSize(NSSize(width: 800, height: 600))
                }
                await settle(window); store.selection = "kart"
                await settle(window, still: .milliseconds(300)); list = try self.list(window)
                XCTAssertNil(moved(reading, list), name); XCTAssertNil(wrong(list), name)
                window.contentView = nil
            }
        }
    }

    /// Opened at the end of a chat, a long block is still where it was when you come back.
    func testAnOpenedBlockIsWhereYouLeftIt() async throws {
        let code = (1...140).map { "lap \($0)" }.joined(separator: "\n")
        var talk = Self.talk(30); talk[29].text = "Here they are.\n```\n\(code)\n```"; talk[29].files = nil
        let (store, window, _) = try await open(talk, NSSize(width: 980, height: 680)), list = try list(window)
        list.openDown("k30") { store.unfolded.insert(code) }; await settle(window)
        let was = try XCTUnwrap(shown(list).first { $0.id == "k30" }).at
        store.selection = Sample.others[0].id; await settle(window); store.selection = "kart"; await settle(window, still: .milliseconds(200))
        XCTAssertEqual(try XCTUnwrap(shown(try self.list(window)).first { $0.id == "k30" }).at, was); XCTAssertFalse(store.atBottom)
        window.contentView = nil
    }

    /// Page Up and Home go to the conversation, also while you write. Each leaves a little of what you saw.
    func testTheKeysThatTurnPages() async throws {
        let (store, window, _) = try await open(Self.talk(230), NSSize(width: 900, height: 600)), list = try list(window)
        func box(_ v: NSView) -> NSTextView? { (v as? NSTextView).flatMap { $0.isEditable ? $0 : nil } ?? v.subviews.lazy.compactMap(box).first }
        let words = try XCTUnwrap(box(window.contentView!))
        func press(_ key: Selector) async { words.doCommand(by: key); await settle(window, still: .milliseconds(300)) }
        let was = shown(list)
        await press(#selector(NSResponder.scrollPageUp(_:)))
        XCTAssertGreaterThan(below(list), 300); XCTAssertNil(wrong(list)); XCTAssertTrue(shown(list).contains { row in was.contains { $0.id == row.id } })
        await press(#selector(NSResponder.scrollPageDown(_:))); XCTAssertEqual(below(list), 0, accuracy: 0.5)
        for _ in 0..<5 where store.hasEarlier["kart"] == true { await press(#selector(NSResponder.scrollToBeginningOfDocument(_:))); XCTAssertNil(wrong(list)) }
        await press(#selector(NSResponder.scrollToBeginningOfDocument(_:)))
        XCTAssertEqual(store.messages["kart"]?.count, 230); XCTAssertEqual(shown(list).first?.id, "top")
        await press(#selector(NSResponder.scrollToEndOfDocument(_:))); XCTAssertEqual(below(list), 0, accuracy: 0.5)
        window.contentView = nil
    }

    /// Someone who always shows scroll bars has less width for the words, and only while there is something to scroll.
    func testAScrollBarThatTakesRoom() async throws {
        let (store, window, _) = try await open(Self.talk(6), NSSize(width: 900, height: 3000)), list = try list(window)
        list.scrollerStyle = .legacy
        for height in [3000.0, 520, 3000, 1400, 520] {
            var seen = Set<String>()
            window.setContentSize(NSSize(width: 900, height: height)); store.showsInfo.toggle()
            await settle(window) {
                if let wrong = wrong(list) { seen.insert(wrong) }
                if abs(below(list)) > 0.5 { seen.insert("\(below(list)) from the end") }
                for row in list.rowFrames.values where abs(row.width - list.contentView.bounds.width) > 0.5 && row.intersects(list.contentView.bounds) { seen.insert("a row \(row.width) wide in \(list.contentView.bounds.width)") }
            }
            XCTAssertEqual(seen, [], "\(height) high"); XCTAssertEqual(list.verticalScroller?.isHidden, (list.documentView?.frame.height ?? 0) <= list.contentView.bounds.height)
        }
        window.contentView = nil
    }

    /// A message a search found can be far back. It comes with what was said around it, and the rest follows as you scroll.
    func testGoingToAMessageFarBack() async throws {
        for thread in [nil, "k1"] as [String?] {
            let name = thread == nil ? "chat" : "thread"
            let (store, window, _) = try await open(Self.talk(500, thread: thread), NSSize(width: 1000, height: 640)), place = ChatStore.place("kart", thread)
            func ids() -> [String] { store.messages[place]!.map(\.id) }
            func go(to n: Int) async throws -> TalkScroll {
                let before = store.landing
                store.openFound(message: FoundMessage(chat: "kart", title: "Tiny Kart", id: "k\(n)", pos: Int64(n), at: 0, from: Sample.kartTalk[0].from!, thread: "k1", inChat: thread == nil, words: []))
                for _ in 0..<400 where store.landing == before { try await Task.sleep(for: .milliseconds(5)) }
                await settle(window)
                return try self.list(window, thread: thread != nil)
            }
            /// Whatever is loaded is in one piece, up to here.
            func whole(to last: Int) {
                let all = ids().dropFirst(thread == nil ? 0 : 1), first = all.first.flatMap { Int($0.dropFirst()) } ?? 0
                XCTAssertEqual(Array(all), (min(first, last)...last).map { "k\($0)" }, "\(name): something is missing or twice")
                if thread != nil { XCTAssertEqual(ids().first, "k1", name) }
            }
            let list = try await go(to: 200)
            whole(to: 250)
            XCTAssertEqual(try XCTUnwrap(shown(list).first { $0.id == "k200" }, name).at.minY, 120, accuracy: 1, name); XCTAssertNil(wrong(list), name)
            XCTAssertFalse(thread == nil ? store.atBottom : store.threadAtBottom, "\(name): the newest is still to come")

            // One that is there already, and then on to the newest.
            _ = try await go(to: 240)
            XCTAssertEqual(try XCTUnwrap(shown(list).first { $0.id == "k240" }, name).at.minY, 120, accuracy: 1, name)
            for step in 0..<4000 {
                try wheel(list, -300); window.layoutIfNeeded(); XCTAssertNil(wrong(list), name)
                try await Task.sleep(for: .milliseconds(1))
                if step % 20 == 0, store.hasLater[place] != true { await settle(window); if below(list) <= 1 { break } }
            }
            whole(to: 500); XCTAssertEqual(below(list), 0, accuracy: 1, name)
            XCTAssertTrue(thread == nil ? store.atBottom : store.threadAtBottom, name)

            // And from far back to the newest in one step.
            _ = try await go(to: 60)
            whole(to: 110)
            store.turn(.end, in: place)
            for _ in 0..<400 where store.hasLater[place] == true || ids().last != "k500" { try await Task.sleep(for: .milliseconds(5)) }
            await settle(window, still: .milliseconds(300))
            XCTAssertEqual(shown(list).last { $0.id != "end" }?.id, "k500", name); XCTAssertEqual(below(list), 0, accuracy: 1, name); XCTAssertNil(wrong(list), name)
            window.contentView = nil
        }
    }

    /// A message taller than the window shows the words you looked for. One that fits begins where it always does, and once you scroll nothing takes you back.
    func testGoingToWordsFarDownInAMessage() async throws {
        var talk = Self.talk(40)
        talk[20].text = (1...40).map { "Lap \($0) held the line." }.joined(separator: "\n\n") + "\n\nThe windmill.\n\n```\n" + (1...80).map { "gate(\($0))" }.joined(separator: "\n") + "\n```"
        let (store, window, _) = try await open(talk, NSSize(width: 1000, height: 640)), list = try list(window)
        func go(_ words: String) async throws -> CGRect {
            store.openFound(message: FoundMessage(chat: "kart", title: "Tiny Kart", id: "k21", pos: 21, at: 0, from: Sample.kartTalk[0].from!, inChat: true, words: [.init(text: "… "), .init(text: words, match: true)])); await settle(window, still: .milliseconds(150)); XCTAssertNil(wrong(list), words)
            return try XCTUnwrap(shown(list).first { $0.id == "k21" }, words).at
        }
        let start = try await go("Lap 1"), room = list.contentView.bounds.height
        XCTAssertEqual(start.minY, 120, accuracy: 1, "its beginning")
        for (words, part) in [("windmill", 0.3...0.95), ("gate(70)", 0.6...0.98)] {
            for _ in 0..<2 {
                let row = try await go(words)
                XCTAssertLessThan(row.minY, -200, words); XCTAssertGreaterThan(row.maxY, room * 0.4, words)
                XCTAssertTrue(part.contains((room * 0.4 - row.minY) / row.height), "\(words) at \((room * 0.4 - row.minY) / row.height)")
                try wheel(list, 90); await settle(window); XCTAssertEqual(try XCTUnwrap(shown(list).first { $0.id == "k21" }).at.minY, row.minY + 90, accuracy: 1, "you scrolled, and stay there")
            }
        }
        window.contentView = nil
    }

    /// Pictures load when they come near. Looked at closely, one grows out from under the title, so it has to know where the list begins.
    func testPicturesComeWithTheirRows() async throws {
        let (store, window, source) = try await open(Self.talk(60), NSSize(width: 900, height: 600)), list = try list(window), content = try XCTUnwrap(window.contentView)
        let picture = FileManager.default.temporaryDirectory.appendingPathComponent("corner-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: picture) }
        let drawn = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 120, pixelsHigh: 80, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        try XCTUnwrap(drawn.representation(using: .png, properties: [:])).write(to: picture)
        await source.put(picture, as: "a43")
        XCTAssertNil(store.files.states["a43"], "nobody has come near it")
        for _ in 0..<80 where !shown(list).contains(where: { $0.id == "k43" }) { try wheel(list, 120); await settle(window, still: .milliseconds(20)) }
        for _ in 0..<400 where store.files.images["a43"] == nil { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertNotNil(store.files.images["a43"])
        var visible = content.convert(list.bounds, from: list)
        if content.isFlipped { visible.origin.y += Metrics.header }
        visible.size.height -= Metrics.header
        XCTAssertEqual(list.edges.frame(), visible)
        // It stays while it can be seen, also once it has faded in. Far away again, it may be let go of when others need the memory.
        var stayed = true
        await settle(window, still: .milliseconds(400)) { stayed = stayed && store.files.isVisible("a43") }
        XCTAssertTrue(stayed)
        for _ in 0..<80 where below(list) > 0.5 { try wheel(list, -400); await settle(window, still: .milliseconds(20)) }
        XCTAssertNil(list.rowFrames["k43"], "its row is gone")
        for _ in 0..<200 where store.files.isVisible("a43") { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertFalse(store.files.isVisible("a43"))
        window.contentView = nil
    }

    func testAThreadKeepsItsPlaceToo() async throws {
        for sliding in [false, true] {
            let (store, window, source) = try await open(Self.talk(150, thread: "k1"), NSSize(width: 900, height: 560))
            change(sliding) { store.openThread("k1") }
            while store.messages["kart/k1"]?.count ?? 0 < 50 { await settle(window) }
            await settle(window)
            let list = try list(window, thread: true)
            XCTAssertEqual(below(list), 0, accuracy: 0.5)
            for size in [NSSize(width: 760, height: 520), NSSize(width: 1300, height: 900), NSSize(width: 900, height: 560)] {
                var seen = Set<String>()
                window.setContentSize(size)
                await settle(window) { if let wrong = wrong(list) { seen.insert(wrong) }; if abs(below(list)) > 0.5 { seen.insert("\(below(list)) from the end") } }
                XCTAssertEqual(seen, [], "at the end, \(size)")
            }
            for _ in 0..<12 { try wheel(list, 100); window.layoutIfNeeded() }
            await settle(window)
            let reading = try place(list)
            // Someone answers while you read further up.
            let count = try XCTUnwrap(store.messages["kart/k1"]?.count)
            try await source.say("It holds the line now.", as: Sample.room[0], in: "kart", replyingTo: "k1")
            for _ in 0..<400 where store.messages["kart/k1"]?.count == count { window.layoutIfNeeded(); try await Task.sleep(for: .milliseconds(5)) }
            XCTAssertEqual(store.messages["kart/k1"]?.count, count + 1); XCTAssertNil(moved(reading, list))
            for size in [NSSize(width: 760, height: 520), NSSize(width: 1300, height: 900), NSSize(width: 900, height: 560)] {
                var seen = Set<String>()
                window.setContentSize(size)
                await settle(window) {
                    if let wrong = wrong(list) { seen.insert(wrong) }
                    if let moved = moved(reading, list) { seen.insert(moved) }
                }
                XCTAssertEqual(seen, [], "further up, \(size)")
            }
            window.contentView = nil
        }
    }
}
