import XCTest
@testable import HilltopMeet

/// A message whose words were changed says so beside its time, to eyes and to VoiceOver.
@MainActor final class EditedTests: XCTestCase {
    func testAnEditedMessageSaysSo() throws {
        let decoder = JSONDecoder(); decoder.keyDecodingStrategy = .convertFromSnakeCase
        func message(_ more: String) throws -> Message {
            try decoder.decode(Message.self, from: Data(#"{"id":"m1","chat":"kart","pos":1,"at":1797622469460,"kind":"message","text":"Ten laps?"\#(more)}"#.utf8))
        }
        let plain = try message(""), edited = try message(#","edited":true"#), time = ChatTime.clock(plain.date)
        XCTAssertEqual(plain.when, [time]); XCTAssertEqual(edited.when, [time, "Edited"])
        XCTAssertEqual(MessageRow(chat: Sample.kart, message: plain).spoken, "\(time), Ten laps?")
        XCTAssertEqual(MessageRow(chat: Sample.kart, message: edited).spoken, "\(time), Edited, Ten laps?")
    }

    private func open(_ source: SampleSource) async -> ChatStore { let store = ChatStore(source: source); await store.load(); return store }
    private func wait(_ what: String, _ done: () -> Bool) async {
        for _ in 0..<200 where !done() { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(done(), what)
    }

    func testEditingYourLastMessage() async throws {
        let source = Sample.source(), store = await open(source)
        store.keep.drafts["kart"] = "Something else"
        XCTAssertTrue(store.editLast()); XCTAssertEqual(store.keep.edits["kart"]?.text, "Second one it is. @Wren, can you update the tuning?")
        store.keep.edits["kart"]?.text = " \n"; store.saveEdit(in: "kart"); XCTAssertNotNil(store.keep.edits["kart"], "a message needs words")
        store.keep.edits["kart"]?.text = "The second one."; store.saveEdit(in: "kart")
        XCTAssertEqual(store.messages["kart"]?.last?.text, "The second one.", "at once"); XCTAssertEqual(store.messages["kart"]?.last?.edited, true)
        XCTAssertNil(store.keep.edits["kart"]); XCTAssertEqual(store.keep.drafts["kart"], "Something else", "what you were writing stays")
        var kept: Message?
        for _ in 0..<200 where kept?.edited != true { try await Task.sleep(for: .milliseconds(5)); kept = try await source.messages("kart", thread: nil, before: nil, limit: 1).last }
        XCTAssertEqual(kept?.text, "The second one.")
        // One that wasn't taken goes back, with what you wrote ready to try again.
        await source.fail(with: ChatProblem(code: "failed", message: "Try again."))
        store.editLast(); store.keep.edits["kart"]?.text = "The third one."; store.saveEdit(in: "kart")
        await wait("it says why") { store.problem == "Try again." }
        XCTAssertEqual(store.messages["kart"]?.last?.text, "The second one."); XCTAssertEqual(store.keep.edits["kart"]?.text, "The third one.")
    }

    /// Another edit doesn't cost you the words of one you haven't saved.
    func testUnsavedWordsWait() async throws {
        let source = Sample.source(), store = await open(source), a = try XCTUnwrap(store.messages["kart"]?.last)
        store.keep.drafts["kart"] = "Later, then."; await store.send(); let b = try XCTUnwrap(store.messages["kart"]?.last); XCTAssertNotEqual(a.id, b.id)
        store.edit(a); store.keep.edits["kart"]?.text = "The second one."
        store.edit(b); XCTAssertEqual(store.keep.edits["kart"]?.text, "Later, then."); store.cancelEdit(in: "kart")
        store.edit(a); XCTAssertEqual(store.keep.edits["kart"]?.text, "The second one.")
        store.cancelEdit(in: "kart"); store.edit(a); XCTAssertEqual(store.keep.edits["kart"]?.text, a.text, "you let go of these")
        // Nothing changed, so nothing waits.
        store.edit(b); XCTAssertTrue(store.keep.unsaved.isEmpty)
        // One that wasn't taken while you were at the next.
        await source.fail(with: ChatProblem(code: "failed", message: "Try again."))
        store.keep.edits["kart"]?.text = "Tomorrow."; store.saveEdit(in: "kart"); store.edit(a)
        await wait("it says why") { store.problem == "Try again." }
        store.edit(b); XCTAssertEqual(store.keep.edits["kart"]?.text, "Tomorrow.")
        // They are still there the next time, like a draft.
        store.edit(a); let again = try JSONDecoder().decode(Keepsake.self, from: JSONEncoder().encode(store.keep)); XCTAssertEqual(again.unsaved, store.keep.unsaved)
    }

    func testOnlyYourOwnWords() async {
        let store = await open(Sample.source())
        store.edit(Sample.kartTalk[0]); XCTAssertTrue(store.keep.edits.isEmpty)
        XCTAssertFalse(store.editLast(in: "k1"), "you said nothing in that thread")
        var failed = Sample.kartTalk.last!; failed.failed = "No"; XCTAssertFalse(failed.canEdit(in: Sample.kart))
        var bare = Sample.kartTalk.last!; bare.text = ""; XCTAssertFalse(bare.canEdit(in: Sample.kart))
    }
}
