import XCTest
@testable import HilltopMeet

final class RichTextTests: XCTestCase {
    /// Whatever can be written comes back the same, or at worst with its words intact.
    func testEverythingSurvivesBeingSent() {
        var seed: UInt64 = 7
        func roll(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int((seed >> 33) % UInt64(n)) }
        let bits = ["kart", " ", "a", "*", "**", "_", "`", "~", "~~", "[", "]", "(x)", "\\", "<b>", "&amp;", "!", ".", "書", "é", "1. ", "- ", "> ", "# ", "|", "https://example.org/a_b", "https://", "www.example.org/a_b*", "http://example.org/?a=1&amp;b", "robin@example.org"]
        for _ in 0..<6000 {
            let lines = (0...roll(3)).map { _ -> RichText.Line in
                let block: RichText.Block = [.text, .text, .quote, .code, .heading(1 + roll(6)), .bullet(depth: roll(3)), .number(1 + roll(20), depth: roll(3))][roll(7)]
                let runs = (0...roll(4)).map { _ in RichText.Run(text: (0...roll(3)).map { _ in bits[roll(bits.count)] }.joined(), style: block == .code ? [] : .init(rawValue: roll(3) == 0 ? roll(16) : 0), link: block != .code && roll(9) == 0 ? "https://example.org/b" : nil) }
                return .init(block: block, runs: RichText.merged(runs))
            }
            let text = RichText(lines: lines).markdown, back = RichText(markdown: text)
            guard back.lines.map(\.text) == lines.map(\.text), back.lines.map(\.block) == lines.map(\.block) else { return XCTFail("\(lines)\n\(text)\n\(back.lines)") }
        }
    }
    /// Readers take lines with none empty between them together, so a mark on one mustn't pair with a mark on the next.
    func testReadersSeeWhatWasWritten() {
        var seed: UInt64 = 11
        func roll(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int((seed >> 33) % UInt64(n)) }
        let bits = ["kart", " ", "a", "*", "**", "_", "`", "``", "~~", "[", "](x)", "\\", "<b>", "<b", ">", "&amp;", "!", ".", "書", "1. ", "- ", "> ", "# ", "https://example.org/a_b"]
        for _ in 0..<6000 {
            let lines = (0...roll(4)).map { _ -> RichText.Line in
                let block: RichText.Block = [.text, .text, .text, .quote, .quote, .code, .heading(2), .bullet(depth: 0), .number(1 + roll(20), depth: 0)][roll(9)]
                return .init(block: block, runs: RichText.merged((0...roll(3)).map { _ in RichText.Run(text: (0...roll(3)).map { _ in bits[roll(bits.count)] }.joined(), style: block == .code ? [] : .init(rawValue: roll(4) == 0 ? roll(16) : 0), link: block != .code && roll(9) == 0 ? "https://example.org/b" : nil) }))
            }
            let text = RichText(lines: lines).markdown
            let read = MessageBlock.parse(text).flatMap { block -> [String] in
                switch block {
                case .heading(let t), .paragraph(let t), .quote(let t): String(MessageBlock.inline(t).characters).components(separatedBy: "\n")
                case .list(let items): items.map { String(MessageBlock.inline($0.text).characters) }
                case .code(let c, _): c.components(separatedBy: "\n")
                case .table: []
                }
            }.filter { !$0.allSatisfy(\.isWhitespace) }
            let wrote = lines.map(\.text).filter { !$0.allSatisfy(\.isWhitespace) }
            guard read == wrote else { return XCTFail("\(wrote)\n\(text)\n\(read)") }
        }
        func sent(_ a: String, _ b: String) -> String { RichText(lines: [a, b].map { .init(runs: [.init(text: $0)]) }).markdown }
        XCTAssertEqual(sent("use 5` of tape", "and 6` of wire"), "use 5\\` of tape\nand 6\\` of wire"); XCTAssertEqual(sent("17:41 [ok] slid_wide", "17:42 [ok] slid_wide"), "17:41 [ok] slid_wide\n17:42 [ok] slid_wide", "nothing to escape")
        // Code from a README holds fences of its own, set in from the edge.
        let readme = ["1. Install it:", "   ```bash", "   npm install", "   ```", "2. Use it"]
        XCTAssertEqual(MessageBlock.parse(RichText(lines: readme.map { .init(block: .code, runs: [.init(text: $0)]) }).markdown), [.code(readme.joined(separator: "\n"), language: "")])
        XCTAssertEqual(sent("@build_bot what is 2*3*4?", "x").components(separatedBy: "\n")[0], "@build_bot what is 2\\*3\\*4?", "a mention still names its agent")
        XCTAssertEqual(MessageBlock.parse("# "), [.paragraph("# ")])
    }
    func testFormattingInsideALink() {
        for runs in [[RichText.Run(text: "the ", link: "https://example.org/a"), .init(text: "plan", style: .bold, link: "https://example.org/a")], [.init(text: "plan", style: [.bold, .italic], link: "https://example.org/a"), .init(text: " now", style: .bold)], [.init(text: "example.org", link: "http://example.org")]] {
            let text = RichText.markdown(runs); XCTAssertEqual(RichText.inline(text), runs, text)
        }
    }
    func testPlainWordsAreSentAsTheyAre() {
        for s in ["2 * 3 * 4", "snake_case_name", "a & b < c", "¯\\_(ツ)_/¯", "don’t", "- [ ] to do", "~5 kg", "[1]", "C:\\new"] {
            let text = RichText(lines: [.init(runs: [.init(text: s)])]).markdown
            XCTAssertEqual(RichText(markdown: text).lines.map(\.text), [s])
            if !s.contains("\\_"), !s.hasPrefix("- ") { XCTAssertEqual(text, s) }
        }
    }

    private func read(_ markdown: String) -> [AttributedString] {
        MessageBlock.parse(markdown).compactMap { if case .paragraph(let t) = $0 { MessageBlock.inline(t) } else { nil } }
    }
    /// ⌘B takes the space after a word along. A line like that keeps its bold and its link whatever is in the lines around it.
    func testAnUntidyLineKeepsItsFormattingBesideOthers() throws {
        let note = RichText.Line(runs: [.init(text: "Note ", style: .bold), .init(text: "read "), .init(text: "the plan", link: "https://example.org/plan"), .init(text: " first")])
        for around in [["use 5` of tape", "and 6` of wire"], ["a * b", "c * d"], ["see [this", "and](that)"]] {
            for lines in [[note] + around.map { .init(runs: [.init(text: $0)]) }, around.map { .init(runs: [.init(text: $0)]) } + [note]] as [[RichText.Line]] {
                let sent = RichText(lines: lines).markdown, shown = read(sent).reduce(AttributedString()) { $0 + $1 }
                XCTAssertEqual(shown.runs.compactMap { $0.link?.absoluteString }, ["https://example.org/plan"], sent)
                XCTAssertEqual(shown.runs.filter { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true }.map { String(shown[$0.range].characters) }, ["Note"], sent)
            }
        }
    }
    /// Read together, lines can turn into an address nobody sees, or a link nobody made.
    func testLinesThatMeanMoreTogetherAreReadAsWritten() {
        for lines in [["[grip]: 0.7", "is what we raised"], ["[1]: https://example.org/a", "see [1]"], ["[see", "this](https://example.org/a) first"], ["a <b", "c> d"]] {
            let sent = RichText(lines: lines.map { .init(runs: [.init(text: $0)]) }).markdown, shown = read(sent)
            XCTAssertEqual(shown.map { String($0.characters) }, [lines.joined(separator: "\n")], sent)
            XCTAssertFalse(shown.contains { $0.runs.contains { $0.link != nil && !String(shown[0][$0.range].characters).hasPrefix("https://") } }, "a link nobody made: " + sent)
        }
    }

    func testBlocks() {
        XCTAssertEqual(MessageBlock.parse("> a\n> b\n\n> c\nd"), [.quote("a\nb"), .quote("c"), .paragraph("d")])
        XCTAssertEqual(MessageBlock.parse("````\n```\n````"), [.code("```", language: "")]); XCTAssertEqual(MessageBlock.parse("```a``` and b"), [.paragraph("```a``` and b")], "marks around words aren't a block")
        XCTAssertEqual(MessageBlock.parse("Laps:\n| Kart | Time |\n|:--|--:|\n| A | `1|2` |\n| B \\| C |\nafter"),
                       [.paragraph("Laps:"), .table(.init(header: ["Kart", "Time"], edges: [.leading, .trailing], rows: [["A", "`1|2`"], ["B | C", ""]])), .paragraph("after")])
        for s in ["a | b\nc | d", "a | b\n---", "|\n|", "| a |\n| b |"] { XCTAssertFalse(MessageBlock.parse(s).contains { if case .table = $0 { true } else { false } }, s) }
        XCTAssertEqual(MessageBlock.spoken("> a\n\n| x | y |\n|-|-|\n| 1 | **2** |"), "Quote: a\nTable: x, y. 1, 2"); XCTAssertEqual(MessageBlock.plainText("> **a** b"), "a b")
    }

    func testCopying() {
        let md = "## Plan\n**Slow** the [kart](https://example.org/a) <down> & `x<y`\n- one\n  - two\n1. three\n> said\n```\nlet a = 1\n```"
        XCTAssertEqual(CopiedText.plain(md), "Plan\nSlow the kart (https://example.org/a) <down> & x<y\n- one\n  - two\n1. three\n> said\nlet a = 1")
        let html = CopiedText.html(md)
        for part in ["<h3>Plan</h3>", "<strong>Slow</strong>", "<a href=\"https://example.org/a\">kart</a> &lt;down&gt; &amp; <code>x&lt;y</code>", "<ul><li>one</li><ul><li>two</li></ul></ul><ol start=\"1\"><li>three</li></ol>", "<blockquote>said</blockquote>", "<pre><code>let a = 1</code></pre>"] { XCTAssertTrue(html.contains(part), part + "\n" + html) }
        XCTAssertFalse(CopiedText.html("[a](javascript:b) <script>").contains("javascript")); XCTAssertFalse(CopiedText.html("<script>x</script>").contains("<script"))
        XCTAssertEqual(CopiedText.plain("&#x202E;evil"), "\u{FFFD}evil")
        XCTAssertEqual(NSAttributedString(html: Data(html.utf8), documentAttributes: nil)?.string.contains("Slow the kart"), true)
    }

    func testLinks() {
        XCTAssertEqual(Links.address("example.org/a"), "https://example.org/a"); XCTAssertEqual(Links.address("localhost:3000"), "https://localhost:3000"); XCTAssertEqual(Links.address("robin@example.org"), "mailto:robin@example.org")
        for s in ["javascript:alert(1)", "file:///etc/passwd", "hello", "two words.com", "", "0.7", "x-apple:thing", "data:text/html,a", "https://"] { XCTAssertNil(Links.address(s), s) }
        XCTAssertFalse(Links.isAddress("example.org")); XCTAssertTrue(Links.isAddress(" https://example.org/a?b=1 "))
        let bad = URL(string: "https://elsewhere.example/x")!
        XCTAssertEqual(Links.differs(words: "bank.example", url: bad), "elsewhere.example"); XCTAssertEqual(Links.differs(words: "https://bank.example/login", url: bad), "elsewhere.example")
        for s in ["bank.example login", "(bank.example)", "→ bank.example", "write to robin@bank.example", "192.168.0.1"] { XCTAssertEqual(Links.differs(words: s, url: bad), "elsewhere.example", s) }
        for s in ["brew.sh", "docs.rs", "install from bun.sh"] { XCTAssertEqual(Links.differs(words: s, url: bad), "elsewhere.example", "\(s) is a place too") }
        for s in ["main.go", "see README.md", "e.g. this", "v0.7", "and/or", "see elsewhere.example/x"] { XCTAssertNil(Links.differs(words: s, url: bad), s) }
        XCTAssertEqual(Links.differs(words: "robin@example.org", url: URL(string: "mailto:other@elsewhere.example?subject=x")!), "other@elsewhere.example"); XCTAssertNil(Links.differs(words: "Robin@example.org", url: URL(string: "mailto:robin@example.org")!))
        XCTAssertNil(Links.differs(words: "www.elsewhere.example", url: bad)); XCTAssertNil(Links.differs(words: "the plan", url: bad))
    }

    func testTellingCodeFromWords() {
        for s in ["kart = {\n    \"top_speed\": 28,\n    \"drift_grip\": 0.55,\n}", "func a() {\n  b()\n}", "def f(x):\n    return x", "import os\nprint(1)", "{\n  \"a\": 1\n}", "#!/bin/bash\necho hi", "const a = 1;\nlet b = 2;", "SELECT *\nFROM t\nWHERE a = 1;"] { XCTAssertTrue(CodeGuess.isCode(s), s) }
        for s in ["Hi Robin,\n\nCan we widen the corner?\nThanks", "Let me know.\nFrom now on we use 0.7.", "- one\n- two", "1. Slow down\n2. Widen", "one line;", "The plan:\nfirst this,\nthen that.", "import tax goes up on Monday\nso order the parts now", "Milk,\nEggs,\nBread", "From Robin with love\nto everyone here"] { XCTAssertFalse(CodeGuess.isCode(s), s) }
    }

    func testCodeColors() {
        func kinds(_ s: String, _ l: String = "") -> [String] { let c = Array(s); return CodeColors.spans(s, language: l).map { "\($0.kind):" + String(c[$0.range]) } }
        XCTAssertEqual(kinds("let a = \"x\\\"y\" // hi"), ["word:let", "string:\"x\\\"y\"", "comment:// hi"]); XCTAssertEqual(kinds("x = 0.55 # grip\nurl = \"https://a.b\""), ["number:0.55", "comment:# grip", "string:\"https://a.b\""])
        XCTAssertEqual(kinds("don't stop"), []); XCTAssertEqual(kinds("color: #fff"), []); XCTAssertEqual(kinds("a.in b2 in"), ["word:in"]); XCTAssertEqual(kinds("/* never ends"), ["comment:/* never ends"])
        XCTAssertEqual(kinds("\"\\"), []); XCTAssertEqual(kinds("#define X 1", "c"), ["number:1"]); XCTAssertEqual(kinds("let a = 1", "text"), [])
        XCTAssertEqual(CodeColors.spans(String(repeating: "\"", count: 20_001)).count, 0)
        let clock = ContinuousClock(); XCTAssertLessThan(clock.measure { _ = CodeColors.spans(String(repeating: "/* \"a' ` ", count: 2200)); _ = CodeColors.spans(String(repeating: "'a ", count: 6600)) }, .seconds(1))
    }
}
