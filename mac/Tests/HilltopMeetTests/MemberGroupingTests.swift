import XCTest
@testable import HilltopMeet

final class MemberGroupingTests: XCTestCase {
    private func chat(members: [Member]) -> Chat {
        Chat(id: "c1", title: "Room", state: "active", members: members, unread: 0, pending: 0, head: 1)
    }

    func testGroupsLocalAgentsWithPeopleYouFirst() {
        let robin = Member(seat: "robin", name: "Robin", kind: .person)
        let finch = Member(seat: "robin", agent: "Finch", name: "Finch", kind: .agent, owner: "Robin")
        let sam = Member(seat: "sam", name: "Sam", kind: .person, mine: true)
        let wren = Member(seat: "sam", agent: "Wren", name: "Wren", kind: .agent, owner: "Sam", mine: true)
        let lee = Member(seat: "lee", name: "Lee", kind: .person)
        let juniper = Member(seat: "lee", agent: "Juniper", name: "Juniper", kind: .agent, owner: "Lee")

        let groups = chat(members: [robin, finch, sam, wren, lee, juniper]).groupedRoster
        XCTAssertEqual(groups.count, 3)
        XCTAssertEqual(groups[0].lead.name, "Sam")
        XCTAssertEqual(groups[0].agents.map(\.name), ["Wren"])
        XCTAssertEqual(groups[1].lead.name, "Robin")
        XCTAssertEqual(groups[1].agents.map(\.name), ["Finch"])
        XCTAssertEqual(groups[2].lead.name, "Lee")
        XCTAssertEqual(groups[2].agents.map(\.name), ["Juniper"])
    }

    func testRemoteAgentsJoinTheirOwnerAfterAgentsInTheSameSeat() {
        let sam = Member(seat: "s-sam", name: "Sam", kind: .person, mine: true)
        let pixel = Member(seat: "s-remote-1", agent: "Pixel", name: "Pixel", kind: .agent, owner: "Sam", invitedBy: "Sam")
        let wren = Member(seat: "s-sam", agent: "Wren", name: "Wren", kind: .agent, owner: "Sam", mine: true)
        let robin = Member(seat: "s-robin", name: "Robin", kind: .person)
        let finch = Member(seat: "s-remote-2", agent: "Finch", name: "Finch", kind: .agent, owner: "Robin", invitedBy: "Sam")

        let groups = chat(members: [robin, sam, wren, pixel, finch]).groupedRoster
        XCTAssertEqual(groups.map(\.lead.name), ["Sam", "Robin"])
        XCTAssertEqual(groups.map { $0.agents.map(\.name) }, [["Wren", "Pixel"], ["Finch"]])
    }

    func testAgentsWhosePersonLeftStandAloneAtTheEnd() {
        let sam = Member(seat: "s-sam", name: "Sam", kind: .person, mine: true)
        let lee = Member(seat: "s-lee", name: "Lee", kind: .person)
        let comet = Member(seat: "s-comet", agent: "Comet", name: "Comet", kind: .agent, owner: "Mika")
        let sorrel = Member(seat: "s-sorrel", agent: "Sorrel", name: "Sorrel", kind: .agent)

        let groups = chat(members: [comet, lee, sam, sorrel]).groupedRoster
        XCTAssertEqual(groups.map(\.lead.name), ["Sam", "Lee", "Comet", "Sorrel"])
        XCTAssertTrue(groups.allSatisfy(\.agents.isEmpty))
        XCTAssertEqual(Set(groups.map(\.id)).count, 4)
        XCTAssertEqual(comet.detail(), "Mika’s agent")
        XCTAssertEqual(sorrel.detail(), "Agent")
    }

    func testSameNameNeverPutsAnAgentUnderTheWrongPerson() {
        let me = Member(seat: "s-me", name: "Sam", kind: .person, mine: true)
        let other = Member(seat: "s-other", name: "Sam", kind: .person)
        let finch = Member(seat: "s-other", agent: "Finch", name: "Finch", kind: .agent, owner: "Sam")
        let remote = Member(seat: "s-remote", agent: "Wren", name: "Wren", kind: .agent, owner: "Sam")

        let groups = chat(members: [me, other, finch, remote]).groupedRoster
        XCTAssertEqual(groups.map(\.lead.id), [me.id, other.id, remote.id])
        XCTAssertEqual(groups.map { $0.agents.map(\.name) }, [[], ["Finch"], []])
    }

    func testVoiceOverSaysWhoseAgentEvenWhenTheRowDoesNot() {
        let mine = Member(seat: "s", agent: "Wren", name: "Wren", kind: .agent, owner: "Sam", mine: true, deviceName: "studio")
        let theirs = Member(seat: "r", agent: "Finch", name: "Finch", kind: .agent, owner: "Robin", deviceName: "")
        XCTAssertEqual(mine.detail(nested: true), "Agent · studio")
        XCTAssertEqual(mine.spoken, "Wren, Your agent · studio")
        XCTAssertEqual(theirs.detail(nested: true), "Agent")
        XCTAssertEqual(theirs.spoken, "Finch, Robin’s agent")
        XCTAssertEqual(Member(seat: "s", name: "Sam", kind: .person, mine: true, invitedBy: "Robin").detail(), "You · Invited by Robin")
        XCTAssertNil(Member(seat: "r", name: "Robin", kind: .person).detail())
    }
}
