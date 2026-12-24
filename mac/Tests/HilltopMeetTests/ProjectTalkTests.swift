import SwiftUI
import XCTest
@testable import HilltopMeet

/// Links that read like names, and code that shows what changed.
final class ProjectTalkTests: XCTestCase {
    private func name(_ address: String) -> String? { LinkName.of(URL(string: address)!) }
    private func reads(_ markdown: String) -> String { String(MessageBlock.inline(markdown).characters) }

    func testNamesOfPagesOnGitHub() {
        let at = "https://github.com/tinykart/hilltop"
        for (page, expected) in ["/pull/12": "hilltop #12", "/issues/9": "hilltop #9", "/discussions/3": "hilltop #3", "/pull/12/files": "hilltop #12 (files)", "/pull/12#issuecomment-18": "hilltop #12 (comment)", "/pull/12#discussion_r18": "hilltop #12 (comment)",
                                 "/commit/8b0a7d1c2f4e6a8b0c2d4e6f8a0b2c4d6e8f0a1b": "hilltop 8b0a7d1", "/commit/8b0a7d1": "hilltop 8b0a7d1", "/blob/main/src/Corner.swift": "Corner.swift", "/blob/main/src/Corner.swift#L40": "Corner.swift:40",
                                 "/blob/main/src/Corner.swift#L40-L52": "Corner.swift:40-52", "/blob/main/src/Corner.swift#L40C3-L52C9": "Corner.swift:40-52", "/blob/main/Makefile": "Makefile", "/blob/main/.gitignore": ".gitignore"] {
            XCTAssertEqual(name(at + page), expected)
        }
        XCTAssertEqual(name("https://www.github.com/a/next.js/pull/1"), "next.js #1")
    }
    /// Anything it isn't sure of is shown as it is.
    func testOtherAddressesStayWhole() {
        let at = "https://github.com/tinykart/hilltop"
        for address in [at, at + "/pull/12?w=1", at + "/pull/12/", at + "/pull/twelve", at + "/pull/12/commits", at + "/pull/12#files", at + "/commit/main", at + "/commit/8b0a", at + "/tree/main/src", at + "/actions/runs/12", at + "/blob/main", at + "/blob/main/Kart%20Grip.swift",
                        at + "/blob/main/bank.example", at + "/blob/main/README.md#grip", at + "/blob/main/../x.go", "http://github.com/a/b/pull/1", "https://github.com:8443/a/b/pull/1", "https://github.com@elsewhere.example/a/b/pull/1", "https://github.com.elsewhere.example/a/b/pull/1",
                        "https://robin@github.com/a/b/pull/1", "https://gist.github.com/a/b/pull/1", "https://github.com/a/bank.example/pull/1", "https://github.com/a/b%2Fc/pull/1", "https://example.org/a/b/pull/1", "mailto:robin@github.com"] {
            XCTAssertNil(name(address), address)
        }
    }
    func testOnlyAnAddressOnItsOwnIsNamed() {
        let pull = "https://github.com/tinykart/hilltop/pull/12"
        XCTAssertEqual(reads("Look at \(pull), then (**\(pull)**)."), "Look at hilltop #12, then (hilltop #12).")
        XCTAssertEqual(reads("[the new grip](\(pull)) and `\(pull)`"), "the new grip and \(pull)")
        XCTAssertEqual(reads(pull + "…"), pull + "…", "an excerpt that was cut short")
        XCTAssertEqual(MessageBlock.plainText("See \(pull)"), "See hilltop #12"); XCTAssertEqual(MessageBlock.spoken("See \(pull)"), "See hilltop #12")
        let link = MessageBlock.inline(pull).runs.first?.link
        XCTAssertEqual(link?.absoluteString, pull)
        // While writing, and in what is sent and copied, it is the address.
        XCTAssertEqual(RichText(markdown: pull).lines[0].text, pull)
        XCTAssertEqual(CopiedText.plain("See \(pull)."), "See \(pull)."); XCTAssertTrue(CopiedText.html(pull).contains(pull))
        XCTAssertEqual(NamedLink.all(in: "\(pull)\n- \(pull)\n- [plan](https://example.org/plan) [x](javascript:alert)\n```\nhttps://example.org/code\n```"), [.init(words: "hilltop #12", url: URL(string: pull)!), .init(words: "plan", url: URL(string: "https://example.org/plan")!)])
    }
    /// Nobody can borrow the look of a name to send you somewhere else.
    func testWordsThatLookLikeANameSayWhereTheyGo() {
        let bad = URL(string: "https://elsewhere.example/x")!, real = URL(string: "https://github.com/a/b/pull/3")!
        for words in ["hilltop #12", "hilltop #12 (comment)", "hilltop 8b0a7d1", "Corner.swift:40", "Corner.swift:40-52"] {
            XCTAssertEqual(Links.differs(words: words, url: bad), "elsewhere.example", words); XCTAssertNil(Links.differs(words: words, url: real), words)
        }
        for words in ["the plan", "Corner.swift", "step 2 of 12", "lap 63"] { XCTAssertNil(Links.differs(words: words, url: bad), words) }
    }

    func testReadingADiff() {
        func kinds(_ code: String) -> [String] { Diff.parts(code.components(separatedBy: "\n")).map { "\($0.kind) \($0.lines.count)" } }
        XCTAssertEqual(kinds("-grip = 0.55\n+grip = 0.7"), ["removed 1", "added 1"])
        XCTAssertEqual(kinds("diff --git a/k.lua b/k.lua\nindex 1..2 100644\n--- a/k.lua\n+++ b/k.lua\n@@ -1,3 +1,3 @@\n a\n--- the old grip\n-b\n+++c\n+d\n\\ No newline at end of file"), ["about 5", "same 1", "removed 2", "added 2", "about 1"], "a comment in Lua that went isn't the name of a file")
        XCTAssertEqual(kinds("@@ -1 +1 @@\n-a\n+b\n@@ -9,2 +9,3 @@ func x\n a\n+b\n c"), ["about 1", "removed 1", "added 1", "about 1", "same 1", "added 1", "same 1"])
        XCTAssertTrue(Diff.isDiff("x", language: "diff")); XCTAssertTrue(Diff.isDiff("--- a/x\n+++ b/x", language: "")); XCTAssertFalse(Diff.isDiff("--- a\n- b", language: "")); XCTAssertFalse(Diff.isDiff("--- a/x\n+++ b/x", language: "yaml"))
        XCTAssertEqual(MessageBlock.spoken("```diff\n-a\n+b\n```"), "Changes: Removed: a\nAdded: b")
    }
}

#if os(macOS)
/// Selected words are copied by the system. What it leaves on the clipboard gets its addresses back.
@MainActor final class SelectedLinkTests: XCTestCase {
    func testTheAddressIsCopiedInsteadOfItsName() throws {
        let board = NSPasteboard(name: .init("hilltop-test-\(UUID().uuidString)")); defer { board.releaseGlobally() }
        let pull = "https://github.com/tinykart/hilltop/pull/12"
        func copy(_ parts: [(String, String?)]) throws -> String? {
            let words = NSMutableAttributedString()
            for (text, link) in parts { words.append(NSAttributedString(string: text, attributes: link.map { [.link: URL(string: $0)!] } ?? [:])) }
            board.clearContents(); board.setString(words.string, forType: .string)
            board.setData(try XCTUnwrap(words.rtf(from: NSRange(location: 0, length: words.length))), forType: .rtf)
            Clipboard.spellOutLinks(on: board)
            return board.string(forType: .string)
        }
        XCTAssertEqual(try copy([("See ", nil), ("hilltop #12", pull), (" and ", nil), ("hilltop #12", pull), (".", nil)]), "See \(pull) and \(pull).")
        XCTAssertEqual(try copy([("the new grip", pull)]), "the new grip"); XCTAssertEqual(try copy([("top #1", pull)]), "top #1", "a part of a name is a few letters")
        let rich = try XCTUnwrap(NSAttributedString(rtf: XCTUnwrap(board.data(forType: .rtf)), documentAttributes: nil)); XCTAssertEqual(rich.string, "top #1")
    }
}
#endif
