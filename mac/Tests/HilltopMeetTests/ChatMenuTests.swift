import XCTest
@testable import HilltopMeet

/// The menu of a chat in the list acts on that chat, whichever one is open.
@MainActor final class ChatMenuTests: XCTestCase {
    private func ready(onList: Bool = false) async -> ChatStore {
        let store = ChatStore(source: Sample.source())
        store.restsOnList = onList
        await store.load()
        store.show("kart")
        return store
    }
    private func chat(_ id: Chat.ID, in store: ChatStore) -> Chat? { store.chats.first { $0.id == id } }

    func testLeavingAnotherChatStaysWhereYouAre() async {
        for onList in [false, true] {
            let store = await ready(onList: onList)
            store.showsInfo = true
            await store.leave("Mika")
            XCTAssertEqual(chat("Mika", in: store)?.isActive, false)
            XCTAssertEqual(chat("Mika", in: store)?.note, "You left this chat.")
            XCTAssertEqual(store.selection, "kart"); XCTAssertTrue(store.showsInfo); XCTAssertEqual(store.selected?.isActive, true)
        }
    }

    func testLeavingTheOpenChatClosesChatInfo() async {
        for id in [nil, "kart"] {
            let store = await ready()
            store.showsInfo = true
            await store.leave(id)
            XCTAssertEqual(store.selected?.isActive, false)
            XCTAssertEqual(store.selection, "kart"); XCTAssertFalse(store.showsInfo)
            XCTAssertEqual(store.chats.filter { !$0.isActive }.map(\.id), ["kart"])
        }
    }

    func testLeavingFromTheListWithNothingOpen() async {
        let store = await ready(onList: true)
        store.selection = nil
        await store.leave("Mika")
        XCTAssertEqual(chat("Mika", in: store)?.isActive, false); XCTAssertNil(store.selection)
        await store.forget("Mika")
        XCTAssertNil(chat("Mika", in: store)); XCTAssertNil(store.selection)
    }

    func testDeletingAnotherChatForgetsOnlyThatOne() async {
        let store = await ready()
        store.openThread("k1")
        for id in ["kart", "Mika"] {
            for place in [id, id + "/k1"] {
                store.keep.drafts[place] = "Half a thought"
                store.keep.files[place] = [WaitingFile(name: "laps.csv", size: 1)]
                store.keep.alsoToChat.insert(place)
            }
            store.keep.nameDrafts[id] = "Another name"; store.keep.threads[id] = "k1"; store.keep.replies[id] = "k1"
        }
        store.showsInfo = false
        await store.leave("Mika")
        let before = store.keep
        await store.forget("Mika")
        XCTAssertNil(chat("Mika", in: store)); XCTAssertNil(store.messages["Mika"])
        XCTAssertEqual(store.selection, "kart"); XCTAssertEqual(store.thread, "k1")
        XCTAssertEqual(Set(store.keep.drafts.keys), ["kart", "kart/k1"]); XCTAssertEqual(Set(store.keep.files.keys), ["kart", "kart/k1"])
        XCTAssertEqual(store.keep.alsoToChat, ["kart", "kart/k1"])
        XCTAssertEqual(store.keep.nameDrafts, ["kart": "Another name"]); XCTAssertEqual(store.keep.threads, ["kart": "k1"]); XCTAssertEqual(store.keep.replies, ["kart": "k1"])
        XCTAssertEqual(store.keep.drafts["kart"], before.drafts["kart"]); XCTAssertEqual(store.keep.selection, "kart")
        XCTAssertFalse(store.messages["kart"]?.isEmpty ?? true)
    }

    func testDeletingTheOpenChatGoesToTheNextOrTheList() async {
        for onList in [false, true] {
            let store = await ready(onList: onList)
            store.keep.drafts["kart"] = "Half a thought"; store.keep.drafts["Mika"] = "Another"
            await store.leave("kart")
            await store.forget("kart")
            XCTAssertNil(chat("kart", in: store))
            XCTAssertEqual(store.selection, onList ? nil : store.chats.first?.id)
            XCTAssertEqual(store.keep.drafts, ["Mika": "Another"])
        }
    }

    func testAnActiveChatIsNeverDeletedAndAnEndedOneIsNotLeft() async {
        let store = await ready(), count = store.chats.count
        await store.forget("Mika"); await store.forget("nobody"); await store.leave("nobody")
        XCTAssertEqual(store.chats.count, count); XCTAssertTrue(store.chats.allSatisfy(\.isActive)); XCTAssertNil(store.problem)
    }

    func testChatInfoAndInviteGoToTheChat() async {
        for onList in [false, true] {
            let store = await ready(onList: onList)
            store.adding = .both
            store.showInfo(of: "Mika")
            XCTAssertEqual(store.selection, "Mika"); XCTAssertTrue(store.showsInfo); XCTAssertNil(store.adding)
            store.showInfo(of: "Mika")
            XCTAssertTrue(store.showsInfo, "it opens Chat Info, and never closes it")
            store.showsInfo = false

            store.invite(to: "Maps API")
            XCTAssertEqual(store.selection, "Maps API"); XCTAssertEqual(store.adding, .both); XCTAssertFalse(store.showsInfo)
            store.adding = nil
            store.invite(to: "Maps API")
            XCTAssertEqual(store.adding, .both, "also when the chat is open already")
        }
    }

    func testChatInfoAndInviteComeBackFromStartingAChat() async {
        let store = await ready()
        store.beginStarting(); store.showInfo(of: "kart")
        XCTAssertFalse(store.starting); XCTAssertTrue(store.showsInfo)
        store.beginStarting(); store.invite(to: "kart")
        XCTAssertFalse(store.starting); XCTAssertEqual(store.adding, .both)
    }

    func testChatInfoTakesThePlaceOfAThread() async {
        let store = await ready()
        store.openThread("k1")
        store.showInfo(of: "kart")
        XCTAssertNil(store.thread); XCTAssertTrue(store.showsInfo)
        // A Mac keeps the thread of each chat. One panel is open at a time here too.
        store.keep.threads["Mika"] = "m1"
        store.showInfo(of: "Mika")
        XCTAssertNil(store.thread); XCTAssertTrue(store.showsInfo)
    }

    func testNobodyIsInvitedToAChatYouLeft() async {
        let store = await ready()
        await store.leave("Mika")
        store.invite(to: "Mika")
        XCTAssertEqual(store.selection, "kart"); XCTAssertNil(store.adding)
        store.showInfo(of: "Mika")
        XCTAssertEqual(store.selection, "Mika"); XCTAssertTrue(store.showsInfo)
    }
}
