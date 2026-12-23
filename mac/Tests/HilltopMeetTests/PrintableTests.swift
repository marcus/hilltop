import XCTest
@testable import HilltopMeet

/// Other people choose names, titles, icons and words, and a changed app can put anything in them.
final class PrintableTests: XCTestCase {
    func testUnsafeCharactersAreReplacedAndTheRestIsLeftAlone() {
        let marks = Array(0x00...0x1F) + Array(0x7F...0x9F) + [0x061C, 0x200E, 0x200F] + Array(0x2028...0x202E) + Array(0x2066...0x2069) + [0xFEFF]
        for value in marks where value != 0x09 && value != 0x0A {
            let c = String(Unicode.Scalar(UInt32(value))!)
            XCTAssertEqual("a\(c)b".printable(), "a\u{FFFD}b", String(value, radix: 16))
            XCTAssertEqual("a\(c)b".printable(lines: true), "a\u{FFFD}b", String(value, radix: 16))
        }
        XCTAssertEqual("a\n\tb".printable(lines: true), "a\n\tb")
        XCTAssertEqual("a\r\nb\u{202E}".printable(lines: true), "a\nb\u{FFFD}")
        XCTAssertEqual("a\n\tb".printable(), "a  b")
        for fine in ["مرحبا يا رفاق", "שלום לכולם", "👩‍👩‍👧 🏳️‍🌈", "नमस्ते", "café 日本語"] {
            XCTAssertEqual(fine.printable(), fine); XCTAssertEqual(fine.printable(lines: true), fine)
        }
    }

    func testMarkdownCannotSpellOutWhatWasCleaned() {
        XCTAssertEqual(MessageBlock.plainText("- one&#10;Robin: not me"), "one Robin: not me")
        XCTAssertEqual(MessageBlock.plainText("&#x202E;evil"), "\u{FFFD}evil")
        let shown = MessageBlock.inline("**bold&#x202E;** and [a link](https://example.org)\nnext")
        XCTAssertEqual(String(shown.characters), "bold\u{FFFD} and a link\nnext")
        XCTAssertEqual(shown.runs.compactMap(\.link).count, 1)
        XCTAssertTrue(shown.runs.contains { $0.inlinePresentationIntent == .stronglyEmphasized })
    }

    /// Runs the real decoding against a command that answers with a hostile chat, and looks for anything left over.
    func testEverythingTheCommandReturnsIsMadeSafe() async throws {
        let bad = #"\u202egnp.\u2066\u0007"#
        let author = #"{"seat":"s1","agent":"F\#(bad)","name":"F\#(bad)","label":"F\#(bad)","icon":"i\#(bad)"}"#
        let message = #"{"id":"m1","chat":"c1","pos":1,"at":1,"kind":"message","from":\#(author),"text":"one\n\ttwo\#(bad)","mentions":[\#(author)],"reply_to":{"id":"m0","from":"F\#(bad)","seat":"s1","agent":"F\#(bad)","excerpt":"e\#(bad)"},"replies":{"count":1,"last_at":1,"from":[\#(author)]},"failed":"f\#(bad)","seen_by":["F\#(bad)"],"seen_by_refs":[{"seat":"s1","agent":"F\#(bad)"}]}"#
        let member = #"{"seat":"s1","agent":"F\#(bad)","name":"F\#(bad)","label":"F\#(bad)","icon":"i\#(bad)","kind":"agent","owner":"o\#(bad)","mine":true,"state":"in","invited_by":"v\#(bad)","read_to":0}"#
        let chat = #"{"id":"c1","title":"t\#(bad)","state":"active","note":"n\#(bad)","members":[\#(member)],"last":\#(message),"unread":0,"pending":0,"head":1}"#
        let link = #"{"id":"l1","history":"now","state":"open","made_by":"b\#(bad)","for_agent":"a\#(bad)"}"#
        let invitation = #"{"title":"t\#(bad)","inviter":"r\#(bad)","inviter_icon":"i\#(bad)","icons_taken":["i\#(bad)"],"chat":"c1","own_device":true,"person":"p\#(bad)"}"#

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("hilltop-printable-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func source(_ answer: String) throws -> CommandSource {
            let file = folder.appendingPathComponent(UUID().uuidString), script = folder.appendingPathComponent(UUID().uuidString)
            try Data((answer + "\n").utf8).write(to: file)
            try Data("#!/bin/sh\n/bin/cat '\(file.path)'\n".utf8).write(to: script)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
            return CommandSource(executable: script, profile: nil)
        }
        func check(_ value: Any, _ what: String, line: UInt = #line) {
            // `agent` goes back to the command, so it stays as it was. No view shows it.
            func walk(_ value: Any, _ path: String) {
                if let s = value as? String { XCTAssertEqual(s.printable(lines: true), s, path, line: line); return }
                for child in Mirror(reflecting: value).children where child.label != "agent" { walk(child.value, path + "." + (child.label ?? "")) }
            }
            walk(value, what)
        }

        let one = try source(chat)
        let renamed = try await one.rename("c1", to: "x")
        check(renamed, "rename")
        XCTAssertEqual(renamed.members[0].agent, "F\u{202E}gnp.\u{2066}\u{07}", "the command needs the name it knows")
        XCTAssertEqual(renamed.members[0].name, "F\u{FFFD}gnp.\u{FFFD}\u{FFFD}")
        XCTAssertEqual(renamed.last?.text, "one\n\ttwo\u{FFFD}gnp.\u{FFFD}\u{FFFD}")
        XCTAssertEqual(renamed.last?.seenBy, [renamed.members[0].label], "who has seen it is still matched by label")
        check(try await one.start("x", name: "x", icon: "x"), "start")
        check(try await one.join("x", name: "x", icon: "x"), "join")
        check(try await one.read("c1", to: 1), "read")
        check(try await one.setIcon("x", in: "c1", agent: nil), "icon")
        check(try await one.leave("c1"), "leave")
        check(try await one.remove(seat: "s1", from: "c1"), "remove")
        check(try await one.dismiss(agent: "x", from: "c1"), "dismiss")
        check(try await source("[\(chat)]").chats(), "chats")
        check(try await source("[\(message)]").messages("c1", thread: "m0", before: nil, limit: 1), "messages")
        check(try await source("[\(message)]").threads(in: "c1"), "threads")
        check(try await one.read(thread: "m0", in: "c1", to: 1), "read a thread")
        check(try await source(message).send("x", to: "c1", replyingTo: "m0", alsoToChat: true), "send")
        check(try await source(link).invite(to: "c1", sharingEverything: false), "invite")
        check(try await source(link).deviceLink(for: "c1"), "deviceLink")
        check(try await source("[\(link)]").links(in: "c1"), "links")
        let looked = try await source(invitation).look(at: "x")
        check(looked, "look")
        XCTAssertEqual(looked.person, "p\u{FFFD}gnp.\u{FFFD}\u{FFFD}")
        check(try await source(#"{"name":"p\#(bad)","server":"https://chat.example.org"}"#).profile(), "profile")
        let prompt = try await source(#"{"prompt":"Join t\#(bad)\nThen say hello."}"#).agentPrompt(for: "c1", onAnotherComputer: false)
        XCTAssertEqual(prompt, "Join t\u{FFFD}gnp.\u{FFFD}\u{FFFD}\nThen say hello.")
        do {
            _ = try await source(#"{"error":{"code":"x","message":"e\#(bad)"}}"#).chats()
            XCTFail("a failure is thrown")
        } catch { check(ChatProblem.of(error).message, "error") }

        var events: [ChatEvent] = []
        for await event in try source(#"{"type":"changed","view":\#(chat)}"# + "\n" + #"{"type":"message","message":\#(message)}"#).events() { events.append(event) }
        XCTAssertEqual(events.count, 2)
        check(events, "events")
    }
}
