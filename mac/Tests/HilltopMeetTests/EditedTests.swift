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
}
