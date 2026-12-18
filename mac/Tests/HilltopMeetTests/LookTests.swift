import XCTest
@testable import HilltopMeet

final class LookTests: XCTestCase {
    /// Joining one by one, nobody shares a color or a subject in a room of three people and three agents.
    func testSixMembersLookDifferent() {
        for n in 0..<500 {
            var taken: [String] = []
            for (i, kind) in [Member.Kind.person, .agent, .person, .agent, .person, .agent].enumerated() {
                taken.append(IconCatalog.pick(for: kind, id: "\(n)-\(i)", taken: taken))
            }
            let entries = taken.map { IconCatalog.entry(named: $0)! }
            XCTAssertEqual(Set(entries.map(\.hue)).count, 6, "\(taken)")
            XCTAssertEqual(Set(entries.map(\.subject)).count, 6, "\(taken)")
        }
    }

    func testIconsRunOutGracefullyAndUnknownNamesAreIgnored() {
        var taken = ["future-1"]
        for i in 0..<16 { taken.append(IconCatalog.pick(for: .person, id: "\(i)", taken: taken)) }
        XCTAssertEqual(Set(taken).count, 17)
        XCTAssertNotNil(IconCatalog.entry(named: IconCatalog.pick(for: .person, id: "late", taken: taken)))
        XCTAssertNil(IconCatalog.entry(named: "future-1"))
    }

    func testUsualIconIsKeptUnlessTaken() {
        XCTAssertEqual(IconCatalog.pick(for: .person, id: "a", usual: "bird-3", taken: ["bird-1"]), "bird-3")
        XCTAssertNotEqual(IconCatalog.pick(for: .person, id: "a", usual: "bird-3", taken: ["bird-3"]), "bird-3")
    }

    func testBlocks() {
        XCTAssertEqual(MessageBlock.parse("Hi\nthere\n1. one\n2. two\n\nBye\n```swift\nlet a = 1\n\nlet b = 2\n```"),
                       [.paragraph("Hi\nthere"), .list([.init(marker: "1.", text: "one"), .init(marker: "2.", text: "two")]), .paragraph("Bye"), .code("let a = 1\n\nlet b = 2")])
        XCTAssertEqual(MessageBlock.parse("```\nstill code"), [.code("still code")])
        XCTAssertEqual(MessageBlock.plainText("**Bold** start"), "Bold start")
    }

    func testTextMeetsAA() {
        for (name, t, sky) in [("light", Theme.light, Valley.daySky), ("dark", Theme.dark, Valley.nightSky)] {
            let pairs: [(String, UInt32, UInt32)] = [
                ("ink/page", t.ink, t.page), ("ink/sidebar", t.ink, t.sidebar), ("ink/selection", t.ink, t.selection), ("ink/code", t.ink, t.code), ("ink/control", t.ink, t.control),
                ("secondary/page", t.secondary, t.page), ("secondary/sidebar", t.secondary, t.sidebar), ("secondary/selection", t.secondary, t.selection),
                ("secondary/field", t.secondary, t.field), ("secondary/control", t.secondary, t.control), ("accent/sky middle", t.accent, sky[1]), ("accent/page", t.accent, t.page), ("white/button", 0xFFFFFF, t.button),
                // The join text sits in the upper half of the sky.
                ("alert/page", t.alert, t.page), ("ink/sky top", t.ink, sky[0]), ("ink/sky middle", t.ink, sky[1]), ("secondary/sky top", t.secondary, sky[0]), ("secondary/sky middle", t.secondary, sky[1])]
            for (pair, a, b) in pairs { XCTAssertGreaterThanOrEqual(contrast(a, b), 4.5, "\(name) \(pair)") }
            XCTAssertGreaterThanOrEqual(contrast(t.outline, t.page), 3, "\(name) field outline")
        }
    }

    private func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        func luminance(_ hex: UInt32) -> Double {
            let c = [16, 8, 0].map { shift -> Double in
                let v = Double(hex >> UInt32(shift) & 255) / 255
                return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]
        }
        let x = luminance(a), y = luminance(b)
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }
}
