import UserNotifications
import XCTest
@testable import HilltopMeet

final class PushTests: XCTestCase {
    private func request(_ id: String, chat: String? = nil, thread: String = "", passive: Bool = false) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.body = "New message"
        content.userInfo["chat"] = chat
        content.threadIdentifier = thread
        content.interruptionLevel = passive ? .passive : .active
        return UNNotificationRequest(identifier: id, content: content, trigger: nil)
    }

    func testRemoteAndLocalRoutingAndForegroundPresentation() async {
        let local = request("kart"), remote = request("uuid", chat: "kart"), grouped = request("other", thread: "kart")
        XCTAssertEqual(local.chat, "kart")
        XCTAssertEqual(remote.chat, "kart")
        for item in [local, remote, grouped] {
            XCTAssertTrue(item.belongs(to: "kart"))
            XCTAssertFalse(item.belongs(to: "editor"))
        }
        let visible = await remote.presentation { $0 == "kart" }
        XCTAssertEqual(visible, [.banner, .list])
        let suppressed = await request("uuid", chat: "kart", passive: true).presentation { _ in
            XCTFail("A passive push must never ask to show a banner")
            return true
        }
        XCTAssertTrue(suppressed.isEmpty)
    }

    func testWakeUsesSavedSoundOnlyUntilYouLook() throws {
        let view: PushWakeView = try CommandSource.read(Data(#"""
        {"found":true,"should_notify":true,"already_read":false,"unread_total":8,"chat":"kart",
         "wake":{"title":"Tiny Kart","thread":"turn","messages":[{"text":"One"},{"text":"Two"},
           {"from":{"name":"Robin"},"text":"**Three**"},{"text":"","summary":"Picture"},{"text":"Five"}]}}
        """#.utf8))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("window.json")
        var keep = Keepsake()
        keep.notificationSound = .pebble
        XCTAssertTrue(keep.save(file))
        let sound = NotificationSound.saved(in: file)
        XCTAssertEqual(sound, .pebble)

        let original = request("uuid").content
        let delivered = [request("first", chat: "kart", passive: true), request("editor")]
        let (content, remove) = view.notification(original, delivered: delivered, sound: sound)
        XCTAssertEqual(content.badge, 8)
        XCTAssertEqual(content.interruptionLevel, .active)
        XCTAssertEqual(content.threadIdentifier, "kart")
        XCTAssertEqual(content.userInfo["chat"] as? String, "kart")
        XCTAssertEqual(content.userInfo["thread"] as? String, "turn")
        XCTAssertEqual(content.title, "Tiny Kart")
        XCTAssertEqual(content.body, "2 earlier\nRobin: Three\nPicture\nFive")
        XCTAssertEqual(content.sound, NotificationSound.pebble.sound)
        XCTAssertEqual(remove, ["first"])
        for previous in [request("kart"), request("uuid", chat: "kart"), request("other", thread: "kart")] {
            XCTAssertNil(view.notification(original, delivered: [previous], sound: sound).content.sound)
        }
        XCTAssertNil(view.notification(original, delivered: [], sound: .none).content.sound)
    }

    func testOfflineWakeKeepsTheOriginalWords() throws {
        let view: PushWakeView = try CommandSource.read(Data(#"""
        {"found":true,"chat":"kart","title":"Tiny Kart","offline":true,"should_notify":true,"already_read":false,"unread_total":1}
        """#.utf8))
        let content = view.notification(request("uuid").content, delivered: [], sound: .system).content
        XCTAssertEqual(content.title, "Tiny Kart")
        XCTAssertEqual(content.body, "New message")
        XCTAssertEqual(content.interruptionLevel, .active)
        XCTAssertNotNil(content.sound)
    }

    func testAChatInAGroupNamesBoth() throws {
        for json in [#"{"found":true,"chat":"kart","title":"General","group_title":"Tiny Kart","offline":true,"should_notify":true,"already_read":false,"unread_total":1}"#,
                     #"{"found":true,"chat":"kart","title":"General","group_title":"Tiny Kart","should_notify":true,"already_read":false,"unread_total":1,"wake":{"title":"General","group_title":"Tiny Kart","messages":[{"from":{"name":"Robin"},"text":"Hello"}]}}"#] {
            let view: PushWakeView = try CommandSource.read(Data(json.utf8))
            XCTAssertEqual(view.notification(request("uuid").content, delivered: [], sound: .system).content.title, "General, Tiny Kart")
        }
    }

    func testANotificationSaysWhoseWordsItHas() throws {
        let view: PushWakeView = try CommandSource.read(Data(#"""
        {"found":true,"chat":"kart","should_notify":true,"already_read":false,"unread_total":4,
         "wake":{"title":"Tiny Kart","messages":[{"id":"a","text":"One"},{"id":"b","text":"Two"},{"id":"c","text":"Three"},{"id":"d","text":"Four"}]}}
        """#.utf8))
        let push = UNNotificationRequest(identifier: "uuid", content: view.notification(request("uuid").content, delivered: [], sound: .system).content, trigger: nil)
        XCTAssertEqual(["a", "b", "c", "d"].map(push.shows), [false, true, true, true], "“1 earlier” has no words")
        // One that 0.16.3 showed.
        let old = UNMutableNotificationContent(); old.userInfo["seen"] = "d"
        XCTAssertTrue(UNNotificationRequest(identifier: "kart", content: old, trigger: nil).shows("d")); XCTAssertFalse(request("kart").shows("d"))
    }

    func testPassiveReplacesOnlyPassiveUnlessAlreadyRead() throws {
        let previous = [request("old", thread: "kart", passive: true), request("alert", chat: "kart"), request("editor")]
        for read in [false, true] {
            let view: PushWakeView = try CommandSource.read(Data(#"""
            {"found":true,"chat":"kart","should_notify":false,"already_read":\#(read),"unread_total":0}
            """#.utf8))
            let (content, remove) = view.notification(request("uuid").content, delivered: previous, sound: .bell)
            XCTAssertEqual(remove, read ? ["old", "alert"] : ["old"])
            XCTAssertEqual(content.interruptionLevel, .passive)
            XCTAssertEqual(content.userInfo["passive"] as? Bool, true)
            XCTAssertEqual(content.badge, 0)
            XCTAssertNil(content.sound)
        }
    }

    func testBackgroundReadLeavesPartlyUnreadChatsAlone() throws {
        let view: ReadMarksView = try CommandSource.read(Data(#"""
        {"chats_read":[{"chat":"kart","read_to":41,"unread":0},{"chat":"editor","read_to":9,"unread":2}],"unread_total":3}
        """#.utf8))
        XCTAssertEqual(view.cleared, ["kart"])
        XCTAssertEqual(view.unreadTotal, 3)
    }
}
