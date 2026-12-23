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
        XCTAssertEqual(groups[0].person?.name, "Sam")
        XCTAssertEqual(groups[0].agents.map(\.name), ["Wren"])
        XCTAssertEqual(groups[1].person?.name, "Robin")
        XCTAssertEqual(groups[1].agents.map(\.name), ["Finch"])
        XCTAssertEqual(groups[2].person?.name, "Lee")
        XCTAssertEqual(groups[2].agents.map(\.name), ["Juniper"])
    }

    func testGroupsRemoteAgentsByOwnerAndInvitedByFallback() {
        let sam = Member(seat: "s-sam", name: "Sam", kind: .person, mine: true)
        let robin = Member(seat: "s-robin", name: "Robin", kind: .person)
        let lee = Member(seat: "s-lee", name: "Lee", kind: .person)
        let remoteOwned = Member(seat: "s-remote-1", agent: "Finch", name: "Finch", kind: .agent, owner: "Robin", invitedBy: "Sam")
        let remoteInvitedOnly = Member(seat: "s-remote-2", agent: "Juniper", name: "Juniper", kind: .agent, owner: "", invitedBy: "Lee")
        let remoteNilOwner = Member(seat: "s-remote-3", agent: "Pixel", name: "Pixel", kind: .agent, owner: nil, invitedBy: "Sam")

        let groups = chat(members: [robin, sam, lee, remoteOwned, remoteInvitedOnly, remoteNilOwner]).groupedRoster
        XCTAssertEqual(groups.count, 3)
        XCTAssertEqual(groups[0].person?.name, "Sam")
        XCTAssertEqual(groups[0].agents.map(\.name), ["Pixel"])
        XCTAssertEqual(groups[1].person?.name, "Robin")
        XCTAssertEqual(groups[1].agents.map(\.name), ["Finch"])
        XCTAssertEqual(groups[2].person?.name, "Lee")
        XCTAssertEqual(groups[2].agents.map(\.name), ["Juniper"])
    }

    func testMultipleAgentsPeopleWithNoneAndOrphans() {
        let sam = Member(seat: "s-sam", name: "Sam", kind: .person, mine: true)
        let wren = Member(seat: "s-sam", agent: "Wren", name: "Wren", kind: .agent, owner: "Sam", mine: true, deviceName: "aerie")
        let pixel = Member(seat: "s-remote-pixel", agent: "Pixel", name: "Pixel", kind: .agent, owner: "Sam", mine: true)
        let lee = Member(seat: "s-lee", name: "Lee", kind: .person)
        let orphan1 = Member(seat: "s-mika", agent: "Comet", name: "Comet", kind: .agent, owner: "Mika")
        let orphan2 = Member(seat: "s-noor", agent: "Sorrel", name: "Sorrel", kind: .agent, owner: nil, invitedBy: "Noor")

        let groups = chat(members: [orphan1, lee, pixel, sam, wren, orphan2]).groupedRoster
        XCTAssertEqual(groups.count, 3)
        XCTAssertEqual(groups[0].person?.name, "Sam")
        XCTAssertEqual(groups[0].agents.map(\.name), ["Wren", "Pixel"])
        XCTAssertEqual(groups[1].person?.name, "Lee")
        XCTAssertTrue(groups[1].agents.isEmpty)
        XCTAssertNil(groups[2].person)
        XCTAssertEqual(groups[2].agents.map(\.name), ["Comet", "Sorrel"])
    }

    func testSameSeatAgentStaysWithOwnPersonEvenWithDuplicateNames() {
        let mySam = Member(seat: "s-me", name: "Sam", kind: .person, mine: true)
        let otherSam = Member(seat: "s-other", name: "Sam", kind: .person)
        let otherAgent = Member(seat: "s-other", agent: "Finch", name: "Finch", kind: .agent, owner: "Sam")

        let groups = chat(members: [mySam, otherSam, otherAgent]).groupedRoster
        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(groups[0].person?.seat, "s-me")
        XCTAssertTrue(groups[0].agents.isEmpty)
        XCTAssertEqual(groups[1].person?.seat, "s-other")
        XCTAssertEqual(groups[1].agents.map(\.name), ["Finch"])
    }
}
