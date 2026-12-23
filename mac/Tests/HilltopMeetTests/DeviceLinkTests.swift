import XCTest
@testable import HilltopMeet

@MainActor final class DeviceLinkTests: XCTestCase {
    private func ready(_ source: SampleSource) async -> ChatStore {
        let store = ChatStore(source: source)
        store.now = { Sample.now }
        await store.load()
        return store
    }

    func testSeenByRefsDisambiguatesDuplicateNames() {
        let me = Member(seat: "seat-me", name: "Sam", icon: "bird-3", kind: .person, mine: true)
        let otherSam = Member(seat: "seat-other", name: "Sam", icon: "bird-7", kind: .person, mine: false)
        let thirdSam = Member(seat: "seat-third", name: "Sam", icon: "bird-9", kind: .person, mine: false)
        let finchRobin = Member(seat: "seat-r", agent: "Finch", name: "Finch", kind: .agent, owner: "Robin", mine: false)
        let finchLee = Member(seat: "seat-l", agent: "Finch", name: "Finch", kind: .agent, owner: "Lee", mine: false)
        let chat = Chat(id: "c", title: "Tiny Kart", state: "active", members: [me, otherSam, thirdSam, finchRobin, finchLee], unread: 0, pending: 0, head: 1)

        // When seenByRefs identifies only the second Sam, the third Sam is NOT included.
        let oneSam = Message(id: "m1", chat: "c", pos: 1, at: 1, kind: "message", text: "Hi",
                             seenBy: ["Sam"], seenByRefs: [.init(seat: otherSam.seat)])
        XCTAssertEqual(chat.seenBy(for: oneSam)?.map(\.id), [otherSam.id])

        // When seenByRefs contains both other Sams (and even if me were listed), only the two others appear.
        let bothSams = Message(id: "m2", chat: "c", pos: 2, at: 2, kind: "message", text: "Hi",
                               seenBy: ["Sam", "Sam"], seenByRefs: [.init(seat: me.seat), .init(seat: otherSam.seat), .init(seat: thirdSam.seat)])
        XCTAssertEqual(chat.seenBy(for: bothSams)?.map(\.id), [otherSam.id, thirdSam.id])

        // Fallback to seenBy labels when seenByRefs is nil (older helper/fixtures).
        let legacy = Message(id: "m3", chat: "c", pos: 3, at: 3, kind: "message", text: "Hi", seenBy: ["Finch (Robin's agent)"])
        XCTAssertEqual(chat.seenBy(for: legacy)?.map(\.id), [finchRobin.id])

        // Empty seenByRefs returns [] and does NOT fall back to seenBy labels.
        let emptyRefs = Message(id: "m4", chat: "c", pos: 4, at: 4, kind: "message", text: "Hi",
                                seenBy: ["Sam"], seenByRefs: [])
        XCTAssertEqual(chat.seenBy(for: emptyRefs)?.map(\.id), [])

        // Departed member ref is omitted cleanly.
        let departed = Message(id: "m5", chat: "c", pos: 5, at: 5, kind: "message", text: "Hi",
                               seenBy: ["Ghost"], seenByRefs: [.init(seat: "seat-gone")])
        XCTAssertEqual(chat.seenBy(for: departed)?.map(\.id), [])

        // Agent ref matches only that specific agent (not the person on the same seat or another agent with the same name).
        let robin = Member(seat: "seat-r", name: "Robin", icon: "bird-1", kind: .person, mine: false)
        let chatWithRobin = Chat(id: "c", title: "Tiny Kart", state: "active", members: [me, robin, finchRobin, finchLee], unread: 0, pending: 0, head: 1)
        let onlyAgent = Message(id: "m6", chat: "c", pos: 6, at: 6, kind: "message", text: "Hi",
                                seenBy: ["Finch (Robin's agent)"], seenByRefs: [.init(seat: finchRobin.seat, agent: finchRobin.agent)])
        XCTAssertEqual(chatWithRobin.seenBy(for: onlyAgent)?.map(\.id), [finchRobin.id])

        // Duplicate agent names are qualified in the Seen by tooltip/VoiceOver list.
        let list = chat.seenByList(for: [finchRobin, finchLee])
        XCTAssertTrue(list.contains("Finch (Robin's agent)"))
        XCTAssertTrue(list.contains("Finch (Lee's agent)"))
    }

    func testReplyAuthorDisambiguatesDuplicateNames() {
        let me = Member(seat: "seat-me", name: "Sam", icon: "bird-3", kind: .person, mine: true)
        let myAgent = Member(seat: "seat-me", agent: "Finch", name: "Finch", kind: .agent, owner: "Sam", mine: true)
        let otherSam = Member(seat: "seat-other", name: "Sam", icon: "bird-7", kind: .person, mine: false)
        let chat = Chat(id: "c", title: "Tiny Kart", state: "active", members: [me, myAgent, otherSam], unread: 0, pending: 0, head: 1)

        // Reply to the other Sam shows "Sam", never "You".
        let replyToOther = Message.Reply(id: "m1", from: "Sam", seat: otherSam.seat, excerpt: "Other Sam's message")
        XCTAssertEqual(chat.replyAuthorName(for: replyToOther), "Sam")

        // Reply to your message shows "You".
        let replyToMe = Message.Reply(id: "m2", from: "Sam", seat: me.seat, excerpt: "My message")
        XCTAssertEqual(chat.replyAuthorName(for: replyToMe), "You")

        // Reply to your own agent shows the agent's name ("Finch"), NOT "You".
        let replyToMyAgent = Message.Reply(id: "m2a", from: "Finch (Sam's agent)", seat: me.seat, agent: "Finch", excerpt: "Agent message")
        XCTAssertEqual(chat.replyAuthorName(for: replyToMyAgent), "Finch")

        // Reply to a former member who shared your name still shows "Sam", never "You".
        let replyToFormer = Message.Reply(id: "m3", from: "Sam", seat: "seat-departed", excerpt: "Old message")
        XCTAssertEqual(chat.replyAuthorName(for: replyToFormer), "Sam")

        // Legacy fallback when seat is nil or empty.
        let legacy = Message.Reply(id: "m4", from: "Sam", excerpt: "Legacy")
        XCTAssertEqual(chat.replyAuthorName(for: legacy), "You")
        let emptySeat = Message.Reply(id: "m5", from: "Sam", seat: "", excerpt: "Empty seat")
        XCTAssertNil(emptySeat.authorID)
        XCTAssertEqual(chat.replyAuthorName(for: emptySeat), "You")

        // Both seat and from missing returns nil.
        let unknown = Message.Reply(id: "m6", from: nil, seat: nil, excerpt: nil)
        XCTAssertNil(chat.replyAuthorName(for: unknown))
    }

    func testInviteLinkFormattingForDeviceLinkAndFriendLink() {
        let now = Sample.now
        let device = InviteLink(id: "d1", url: Sample.deviceLink, history: "seat", state: "open",
                                expires: now.addingTimeInterval(600).milliseconds, madeBy: "Sam", mine: true)
        XCTAssertTrue(device.isDeviceLink)
        XCTAssertEqual(device.audienceLabel, "For another device")
        XCTAssertEqual(device.detail(now: now), "From you, until \(ChatTime.until(now.addingTimeInterval(600), now: now))")

        let friend = InviteLink(id: "l1", url: Sample.link, history: "now", state: "open",
                                expires: now.addingTimeInterval(14 * 86_400).milliseconds, madeBy: "Sam", mine: true)
        XCTAssertFalse(friend.isDeviceLink)
        XCTAssertEqual(friend.audienceLabel, "For a friend")
        XCTAssertTrue(friend.detail(now: now).hasPrefix("From you, until "))

        let agent = InviteLink(id: "a1", url: Sample.link, history: "all", state: "open",
                               expires: now.addingTimeInterval(14 * 86_400).milliseconds, madeBy: "Robin", mine: false, forAgent: "Finch")
        XCTAssertFalse(agent.isDeviceLink)
        XCTAssertEqual(agent.audienceLabel, "For an agent")
    }

    func testMakeDeviceLinkAndJoinWithoutName() async throws {
        let source = Sample.source()
        let first = await ready(source)
        first.showsInfo = true

        let link = await first.makeDeviceLink(for: "kart")
        let url = try XCTUnwrap(link?.url)
        XCTAssertEqual(link?.history, "seat")
        XCTAssertEqual(link?.isDeviceLink, true)
        XCTAssertNil(first.problem)

        // Second device has no name drafted and opens the device link directly.
        let secondSource = SampleSource(now: { Sample.now })
        await secondSource.offer(try await source.look(at: url), link: url)
        let second = await ready(secondSource)
        XCTAssertTrue(second.keep.name.isEmpty)

        await second.open(link: url)
        XCTAssertEqual(second.joining?.invitation?.ownDevice, true)
        XCTAssertEqual(second.joining?.invitation?.person, "Sam")

        await second.join()
        XCTAssertNil(second.joining)
        XCTAssertEqual(second.selected?.id, "kart")
        XCTAssertEqual(second.selected?.me?.name, "Sam")
        XCTAssertTrue(second.keep.name.isEmpty, "opening a device link does not overwrite an empty name draft")
    }

    func testMakeDeviceLinkRefusedWhenSignedIn() async {
        let source = Sample.source()
        await source.configureAccount(username: "sam")
        let store = await ready(source)
        XCTAssertTrue(store.isSignedIn)

        // Sheet-local createDeviceLink throws without polluting store.problem.
        do {
            _ = try await store.createDeviceLink(for: "kart")
            XCTFail("expected signed-in error")
        } catch {
            XCTAssertFalse(ChatProblem.of(error).message.isEmpty)
        }
        XCTAssertNil(store.problem, "sheet errors stay local and do not leak into store.problem")

        let link = await store.makeDeviceLink(for: "kart")
        XCTAssertNil(link)
        XCTAssertNotNil(store.problem)
    }

    func testDeviceLinkEdgePaths() async throws {
        // 1. Opening a device link for a chat you are already active in selects it without consuming the link.
        let source = Sample.source()
        let first = await ready(source)
        let link = try await first.createDeviceLink(for: "kart")
        let url = try XCTUnwrap(link.url)
        first.selection = Sample.others.first?.id
        await first.open(link: url)
        XCTAssertNil(first.joining)
        XCTAssertEqual(first.selection, "kart")
        // Link was not consumed, so look() still finds it.
        let stillThere = try await source.look(at: url)
        XCTAssertEqual(stillThere.ownDevice, true)

        // 2. Joining a device link while signed in sets joining.problem.
        let signedInSource = SampleSource(now: { Sample.now })
        await signedInSource.configureAccount(username: "sam")
        await signedInSource.offer(stillThere, link: url)
        let signedIn = await ready(signedInSource)
        await signedIn.open(link: url)
        XCTAssertEqual(signedIn.joining?.invitation?.ownDevice, true)
        await signedIn.join()
        XCTAssertNotNil(signedIn.joining?.problem)
        XCTAssertFalse(signedIn.joining?.busy ?? true)

        // 3. Opening a used or unknown device link sets joining.problem and leaves invitation nil.
        let fresh = await ready(SampleSource(now: { Sample.now }))
        await fresh.open(link: Sample.deviceLink)
        XCTAssertNil(fresh.joining?.invitation)
        XCTAssertNotNil(fresh.joining?.problem)
    }
}
