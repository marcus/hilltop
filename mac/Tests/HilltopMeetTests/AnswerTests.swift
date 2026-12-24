import UserNotifications
import XCTest
@testable import HilltopMeet

@MainActor private final class Told: Notifying {
    var sent: [Answer] = [], notSent: [(answer: Answer, why: String?)] = []
    func ask() {}
    func show(_ notice: Notice) {}
    func clear(_ chat: Chat.ID) {}
    func sent(_ answer: Answer) { sent.append(answer) }
    func notSent(_ answer: Answer, why: String?) { notSent.append((answer, why)) }
}

/// What is written in a notification goes where its messages were, once, and is never lost.
@MainActor final class AnswerTests: XCTestCase {
    private let robin = Member(seat: "r", name: "Robin", kind: .person)
    private func file() -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder.appendingPathComponent("window.json")
    }

    func testItGoesWhereTheMessageWasAndReadsIt() async throws {
        let source = Sample.source(), store = ChatStore(source: source, file: file()), told = Told()
        store.notifier = told
        store.keep.drafts["kart"] = "Half a thought"
        try await source.say("Play a round?", as: robin, in: "kart")
        let asked = try await source.messages("kart", thread: nil, before: nil, limit: 1)
        let notice = try XCTUnwrap(Notice("kart", Wake(title: "Tiny Kart", reason: "message", messages: asked)))
        XCTAssertEqual(notice.seen, asked.last?.id)

        // Opened only for this, the app has no list of chats.
        XCTAssertEqual(store.phase, .loading)
        let answer = Answer(chat: notice.chat, thread: notice.thread, seen: notice.seen, title: notice.title, text: "In five minutes")
        let settled = await store.send(answer)
        XCTAssertTrue(settled)
        let last = try await source.messages("kart", thread: nil, before: nil, limit: 1).last
        XCTAssertEqual(last?.text, "In five minutes"); XCTAssertEqual(last?.id, answer.id)
        let kart = try await source.chats().first { $0.id == "kart" }
        XCTAssertEqual(kart?.isUnread, false)
        XCTAssertEqual(told.sent.map(\.id), [answer.id])
        XCTAssertTrue(store.keep.answers.isEmpty)
        XCTAssertEqual(store.keep.drafts["kart"], "Half a thought", "what was in the message box stays there")

        // In a thread, it stays in the thread.
        await store.send(Answer(chat: "kart", thread: "k1", title: "Tiny Kart", text: "Looks good"))
        let thread = try await source.messages("kart", thread: "k1", before: nil, limit: 100)
        XCTAssertEqual(thread.last?.text, "Looks good"); XCTAssertEqual(thread.last?.showsInChat, false)
        let blank = Answer(chat: "kart", title: "Tiny Kart", text: " \n")
        await store.send(blank)
        XCTAssertTrue(told.notSent.isEmpty)
    }

    func testStoppedOnTheWayItGoesOnceAfterwards() async throws {
        let file = file(), source = Sample.source(), answer = Answer(chat: "kart", title: "Tiny Kart", text: "On my way")
        await source.hold(true)
        let first = ChatStore(source: source, file: file)
        let sending = Task { await first.send(answer) }
        for _ in 0..<300 { if await source.holding > 0 { break }; try await Task.sleep(for: .milliseconds(10)) }
        // The command has it, but the app is gone before it hears that.
        XCTAssertEqual(Keepsake.load(file).answers, [answer], "saved before it was sent")
        let next = ChatStore(source: source, file: file)
        await next.load()
        for _ in 0..<300 where !next.keep.answers.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(next.keep.answers.isEmpty)
        await source.hold(false); _ = await sending.value
        let all = try await source.messages("kart", thread: nil, before: nil, limit: 200).filter { $0.text == "On my way" }
        XCTAssertEqual(all.count, 1)
    }

    func testWhatIsRefusedWaitsInTheMessageBoxAndYouHear() async throws {
        let file = file(), source = Sample.source(), store = ChatStore(source: source, file: file), told = Told()
        store.notifier = told
        await source.fail(with: ChatProblem(code: "removed", message: "You were removed from this chat."))
        store.keep.drafts["kart/k1"] = "Earlier"
        await store.send(Answer(chat: "kart", thread: "k1", title: "Tiny Kart", text: "Looks good"))
        XCTAssertEqual(told.notSent.map(\.why), ["You were removed from this chat."])
        XCTAssertEqual(Keepsake.load(file).drafts["kart/k1"], "Earlier\nLooks good")
        XCTAssertTrue(Keepsake.load(file).answers.isEmpty)
        // A thread that isn't here has no message box to wait in.
        await source.fail(with: ChatProblem(code: "no_message", message: "No message here has that ID."))
        await store.send(Answer(chat: "kart", thread: "gone", title: "Tiny Kart", text: "Still here"))
        XCTAssertEqual(store.keep.drafts["kart"], "Still here")
    }

    func testWaitingItIsKeptUntilItHasGoneOrFailed() async throws {
        let store = ChatStore(source: Sample.source()), told = Told()
        store.notifier = told
        await store.load()
        let me = try XCTUnwrap(store.selected?.me)
        for failed in [nil, "This chat has reached the server's storage ceiling."] {
            let answer = Answer(chat: "kart", title: "Tiny Kart", text: "On my way")
            store.keep.answers = [answer]
            var message = Message(id: answer.id, chat: "kart", at: 0, kind: "message", from: Author(seat: me.seat, name: me.name, label: me.label, mine: true), text: answer.text, pending: true)
            await store.apply(.message(message))
            XCTAssertEqual(store.keep.answers, [answer])
            if let failed { message.failed = failed } else { message.pos = 9_000 }
            await store.apply(.message(message))
            XCTAssertTrue(store.keep.answers.isEmpty)
        }
        XCTAssertEqual(told.sent.count, 1)
        XCTAssertEqual(told.notSent.map(\.why), ["This chat has reached the server's storage ceiling."])
    }

    func testAPhoneOffersItWhereThereAreWordsToAnswer() throws {
        func notice(_ json: String, delivered: [UNNotificationRequest] = []) throws -> (content: UNNotificationContent, remove: [String]) {
            let view: PushWakeView = try CommandSource.read(Data(json.utf8))
            return view.notification(UNMutableNotificationContent(), delivered: delivered, sound: .none)
        }
        let waiting = UNMutableNotificationContent()
        waiting.userInfo = ["answer": "kart", "waiting": "kart"]
        let earlier = UNNotificationRequest(identifier: "answer 1", content: waiting, trigger: nil)
        XCTAssertFalse(earlier.belongs(to: "kart"), "reading the chat doesn't say that an answer has gone")

        let words = #"{"id":"a","thread":"a","in_chat":true,"text":"One"},{"id":"b","thread":"t","in_chat":false,"text":"Two"},{"id":"c","thread":"c","in_chat":true,"text":"Three"}"#
        for (thread, seen) in [("", "c"), (#""thread":"t","#, "b")] {
            let made = try notice(#"{"found":true,"chat":"kart","should_notify":true,"already_read":false,"unread_total":3,"wake":{"title":"Tiny Kart",\#(thread)"messages":[\#(words)]}}"#, delivered: [earlier])
            XCTAssertEqual(made.content.categoryIdentifier, ReplyAction.category)
            XCTAssertEqual(made.content.userInfo["seen"] as? String, seen)
            XCTAssertEqual(made.remove, ["answer 1"], "fetching the chat has sent it")
        }
        // “New message” says nothing to answer.
        let offline = try notice(#"{"found":true,"chat":"kart","offline":true,"should_notify":true,"already_read":false,"unread_total":1}"#, delivered: [earlier])
        XCTAssertEqual(offline.content.categoryIdentifier, ""); XCTAssertEqual(offline.remove, [])
        let passive = try notice(#"{"found":true,"chat":"kart","should_notify":false,"already_read":false,"unread_total":1}"#)
        XCTAssertEqual(passive.content.categoryIdentifier, "")
    }
}
