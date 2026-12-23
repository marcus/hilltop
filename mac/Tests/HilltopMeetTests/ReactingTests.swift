import SwiftUI
import XCTest
@testable import HilltopMeet

/// Answers every command with what it is given, and remembers what was asked.
private actor Recorder: CommandRunner {
    private(set) var asked: [[String]] = []
    let answer: String
    init(answer: String) { self.answer = answer }
    func run(_ arguments: [String], input: String?) -> Data { asked.append(arguments); return Data(answer.utf8) }
    nonisolated func lines(_ arguments: [String]) -> AsyncStream<Data> {
        AsyncStream { $0.yield(Data(#"{"type":"reacted","chat":"kart","message":\#(self.answer)}"#.utf8)); $0.finish() }
    }
}

@MainActor final class ReactingTests: XCTestCase {
    private final class Told: Notifying {
        var shown: [Notice] = []
        func ask() {}
        func show(_ notice: Notice) { shown.append(notice) }
        func clear(_ chat: Chat.ID) {}
    }
    private func member(_ name: String) -> Member { Sample.room.first { $0.name == name }! }
    private func wait(_ what: String, line: UInt = #line, until done: () -> Bool) async {
        for _ in 0..<400 where !done() { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(done(), what, line: line)
    }
    private func listening() async -> (ChatStore, SampleSource) {
        let source = Sample.source(), store = ChatStore(source: source)
        store.now = { Sample.now }
        await store.run(); store.show("kart")
        addTeardownBlock { @MainActor in store.stop() }
        await wait("the chat loads") { store.messages["kart"]?.isEmpty == false }
        return (store, source)
    }
    private func on(_ store: ChatStore, _ id: String, _ place: String = "kart") -> [Message.Reaction] { store.messages[place]?.first { $0.id == id }?.reactions ?? [] }

    private static let said = #"{"id":"m1","chat":"kart","pos":3,"at":1,"kind":"message","text":"Hi","reactions":[{"emoji":"👍","by":[{"seat":"s1","name":"Robin","label":"Robin","mine":true,"mood":1},{"seat":"s1","agent":"Finch","name":"Finch","label":"Finch (Robin's agent)","mine":true}],"mine":true,"later":[2]},{"emoji":"👩‍💻","by":[{"seat":"s2","name":"Lee","label":"Lee"}],"mine":false}],"reactions_pending":true}"#

    func testReadingWhatTheCommandSays() throws {
        let plain: Message = try CommandSource.read(Data(#"{"id":"m1","chat":"kart","at":1,"kind":"message","text":"Hi"}"#.utf8))
        XCTAssertNil(plain.reactions); XCTAssertNil(plain.reactionsPending)
        let m: Message = try CommandSource.read(Data(Self.said.utf8)), all = try XCTUnwrap(m.printable.reactions)
        XCTAssertEqual(all.map(\.emoji), ["👍", "👩‍💻"], "an emoji of several characters stays whole")
        XCTAssertEqual(all.map(\.isMine), [true, false]); XCTAssertEqual(m.reactionsPending, true)
        XCTAssertEqual(all[0].names, "You and Finch (Robin's agent)", "your agent is not you")
        XCTAssertEqual(all.map(\.spoken), ["👍, 2 people, including you", "👩‍💻, Lee"])
    }

    func testTheCommandIsAsked() async throws {
        let runner = Recorder(answer: Self.said), source = CommandSource(runner: runner)
        let after = try await source.react("👍", to: "m1", in: "kart", remove: false)
        XCTAssertEqual(after.reactions?.count, 2)
        _ = try await source.react("👍", to: "m1", in: "kart", remove: true)
        let asked = await runner.asked
        XCTAssertEqual(asked, [["--json", "react", "kart", "m1", "--local", "--", "👍"], ["--json", "react", "kart", "m1", "--local", "--remove", "--", "👍"]])
        var events: [ChatEvent] = []
        for await event in source.events() { events.append(event) }
        XCTAssertEqual(events, [.reacted(after)])
    }

    /// `mine` decides, not the emoji, which can be written in two ways.
    func testPressingOneAddsYoursOrTakesItOff() async throws {
        let (store, source) = await listening()
        try await source.react("❤", to: "k5", in: "kart", as: member("Robin"))
        await wait("Robin's") { self.on(store, "k5").first?.by.map(\.name) == ["Robin"] }
        func press() { let m = store.messages["kart"]!.first { $0.id == "k5" }!; store.toggle(m.reactions![0], on: m) }
        press(); await wait("and yours") { self.on(store, "k5").first?.isMine == true && self.on(store, "k5").first?.by.count == 2 }
        press(); await wait("without yours") { self.on(store, "k5").first?.isMine == false && self.on(store, "k5").first?.by.count == 1 }
        XCTAssertEqual(on(store, "k5").map(\.emoji), ["❤"]); XCTAssertNil(store.problem)
    }

    func testTheWholeMessageIsReplacedWhereItShows() async throws {
        let (store, _) = await listening()
        store.openThread("k1"); await wait("the thread") { store.messages["kart/k1"]?.count == 4 }
        var first = try XCTUnwrap(store.messages["kart"]?.first), count = store.messages.mapValues(\.count)
        first.reactions = [.init(emoji: "🎉", by: [first.from!])]; first.replies?.count = 9
        await store.apply(.reacted(first))
        XCTAssertEqual(store.messages["kart"]?.first, first); XCTAssertEqual(store.messages["kart/k1"]?.first, first, "in the chat and in its thread")
        // A field that is left out is empty.
        first.reactions = nil; first.replies = nil
        await store.apply(.reacted(first))
        XCTAssertEqual(store.messages["kart"]?.first, first)
        // An old one, one that shows only in its thread, and one in a chat that isn’t loaded.
        for (id, chat, thread) in [("old", "kart", nil), ("deep", "kart", "k4"), ("m", "Mika", nil)] as [(String, String, String?)] {
            await store.apply(.reacted(Message(id: id, chat: chat, pos: 1, at: 1, kind: "message", text: "Before", thread: thread, inChat: thread == nil, reactions: first.reactions)))
        }
        count["Mika"] = store.messages["Mika"]?.count
        XCTAssertEqual(store.messages.mapValues(\.count), count, "none is put where it wasn’t")
    }

    func testWaitingAndTrouble() async throws {
        let (store, source) = await listening()
        try await source.react("👀", to: "k5", in: "kart", as: member("Sam"), pending: true)
        await wait("it waits") { store.messages["kart"]?.first { $0.id == "k5" }?.reactionsPending == true }
        try await source.react("👀", to: "k5", in: "kart", as: member("Sam"))
        await wait("it has gone") { store.messages["kart"]?.first { $0.id == "k5" }?.reactionsPending == nil }
        XCTAssertEqual(on(store, "k5").count, 1)

        // What the command says goes wrong shows where you did it.
        store.openThread("k1"); await wait("the thread") { store.messages["kart/k1"]?.count == 4 }
        await source.fail(with: ChatProblem(code: "bad_emoji", message: "A reaction is exactly one emoji, such as 👍."))
        store.choosing = Choosing(message: "k1", thread: "k1"); store.chose("ab")
        await wait("it says why") { store.problem(in: "k1") == "A reaction is exactly one emoji, such as 👍." }
        XCTAssertNil(store.problem(in: nil)); XCTAssertNil(store.choosing); XCTAssertEqual(on(store, "k1", "kart/k1"), [])
        // Nothing was chosen, or you went somewhere else first.
        await source.fail(with: nil)
        store.choosing = Choosing(message: "k1", thread: "k1"); store.chose(nil)
        XCTAssertNil(store.choosing)
        store.choosing = Choosing(message: "k1", thread: "k1"); store.closeThread(); store.chose("🎉")
        store.choosing = Choosing(message: "k5", thread: nil); store.show("Mika"); store.chose("🎉")
        await store.reacting?.value
        let after = try await source.messages("kart", thread: nil, before: nil, limit: 50)
        XCTAssertEqual(after.compactMap(\.reactions).joined().map(\.emoji), ["👀"])
    }

    /// Nobody reacts in a chat that is over, or to a message the others don’t have.
    func testWhereYouCanReact() {
        var chat = Sample.kart, m = Sample.kartTalk[0]
        XCTAssertTrue(m.canReact(in: chat))
        m.pos = nil; XCTAssertFalse(m.canReact(in: chat))
        m = Sample.kartTalk[0]; m.kind = "joined"; XCTAssertFalse(m.canReact(in: chat))
        chat.state = "left"; XCTAssertFalse(Sample.kartTalk[0].canReact(in: chat))
    }

    func testItIsNotAMessage() async throws {
        let (store, source) = await listening(), told = Told()
        store.notifier = told
        let order = store.chats.map(\.id), mika = try XCTUnwrap(store.chats.first { $0.id == "Mika" }), unread = store.unreadTotal, count = store.messages["kart"]?.count
        try await source.react("👍", to: "Mika", in: "Mika", as: mika.members[0])
        try await source.react("👍", to: "k6", in: "kart", as: member("Finch"))
        await wait("it shows") { !self.on(store, "k6").isEmpty }
        XCTAssertEqual(on(store, "k6").first?.names, "Finch (Robin's agent)")
        XCTAssertEqual(store.chats.map(\.id), order); XCTAssertEqual(store.chats.first { $0.id == "Mika" }?.preview, mika.preview)
        XCTAssertEqual(store.unreadTotal, unread); XCTAssertEqual(store.messages["kart"]?.count, count); XCTAssertEqual(told.shown, []); XCTAssertNil(store.newFrom["kart"])
    }

    /// The system's emoji go to the message, and the keyboard goes back to where it was, with anything typed meanwhile.
    func testTheKeyboardComesBack() async throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let box = NSTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 100)); window.contentView?.addSubview(box)
        func lend(_ act: (SystemEmoji.Catcher) throws -> Void) async throws -> [String?] {
            window.makeFirstResponder(box)
            var chosen: [String?] = [], opened = 0
            let view = SystemEmoji.Catcher(frame: NSRect(x: 0, y: 100, width: 28, height: 28))
            view.open = { _ in opened += 1 }; view.chose = { chosen.append($0) }
            window.contentView?.addSubview(view)
            await wait("it takes the keyboard") { window.firstResponder === view }
            XCTAssertEqual(opened, 1)
            try act(view)
            await wait("it is done") { !chosen.isEmpty }
            XCTAssertTrue(window.firstResponder === box); view.removeFromSuperview()
            try await Task.sleep(for: .milliseconds(20))
            return chosen
        }
        let family = try await lend { $0.insertText("👨‍👩‍👧", replacementRange: NSRange(location: NSNotFound, length: 0)) }
        XCTAssertEqual(family, ["👨‍👩‍👧"])
        func key(_ s: String, _ code: UInt16) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: code))
        }
        let typed = try await lend { $0.keyDown(with: try key("a", 0)) }
        XCTAssertEqual(typed, [nil]); XCTAssertEqual(box.string, "a", "nothing typed is lost")
        let left = try await lend { $0.keyDown(with: try key("\u{1b}", 53)) }
        XCTAssertEqual(left, [nil]); XCTAssertEqual(box.string, "a")
    }
}
