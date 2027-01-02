import XCTest
import SwiftUI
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
                       [.paragraph("Hi\nthere"), .list([.init(marker: "1.", text: "one"), .init(marker: "2.", text: "two")]), .paragraph("Bye"), .code("let a = 1\n\nlet b = 2", language: "swift")])
        XCTAssertEqual(MessageBlock.parse("```\nstill code"), [.code("still code", language: "")])
        XCTAssertEqual(MessageBlock.plainText("**Bold** start"), "Bold start")
    }

    /// Sizes and colors have names in Theme, so every screen uses the same few. See DESIGN.md.
    func testViewsTakeTypeAndColorFromTheme() throws {
        let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let files = try ["../../Sources/HilltopMeet/Views", "../../../ios/App"]
            .flatMap { try FileManager.default.contentsOfDirectory(at: here.appendingPathComponent($0).standardized, includingPropertiesForKeys: nil) }
            .filter { $0.pathExtension == "swift" && !["Theme.swift", "Valley.swift"].contains($0.lastPathComponent) }
        XCTAssertGreaterThan(files.count, 8)
        let stray = try Regex(#"ystem(Font)?\((size|ofSize):|Color\((0x|red:|white:)|\bColor\.(white|red|blue|gray|yellow|green|orange)\b|[(: ]\.(white|red|blue|gray)\b"#)
        for file in files {
            for (n, line) in try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n").enumerated() where line.contains(stray) {
                XCTFail("\(file.lastPathComponent):\(n + 1) has its own size or color. Name it in Theme: \(line.trimmingCharacters(in: .whitespaces))")
            }
        }
    }

    @MainActor func testScaledTypeMatchesTheEditor() {
        let normal = MacType()
        XCTAssertEqual(MacType(category: "DEFAULT"), normal)
        XCTAssertEqual(MacType(category: "unknown"), normal)
        let sizes = ["XXXS", "XXS", "XS", "S", "M", "L", "XL", "XXL", "XXXL", "AX1", "AX2", "AX3", "AX4", "AX5"]
        var previous: CGFloat = 0
        for size in sizes {
            let type = MacType(category: size), fonts = type.writing
            XCTAssertGreaterThan(type.textSize, previous)
            XCTAssertEqual(fonts.message.pointSize, type.textSize)
            XCTAssertEqual(fonts.name.pointSize, type.textSize)
            XCTAssertEqual(fonts.code.pointSize / normal.writing.code.pointSize, type.scale, accuracy: 0.001)
            XCTAssertEqual(fonts.codeBold.pointSize, fonts.code.pointSize)
            XCTAssertGreaterThan(fonts.heading.pointSize, fonts.message.pointSize)
            previous = type.textSize
        }
    }

    /// Hilltop's size goes on top of the one macOS has, and never past the largest or smallest that macOS offers.
    @MainActor func testTextStepsGoOnTopOfTheSystemSize() {
        for size in ["XXXS", "M", "XXL", "AX3", "AX5"] {
            let system = MacType(category: size)
            XCTAssertEqual(system.stepped(0), system)
            var step = 0, sizes = [system.scale]
            while let next = system.next(1, from: step) { step = next; sizes.append(system.stepped(step).scale) }
            XCTAssertEqual(sizes, sizes.sorted()); XCTAssertEqual(Set(sizes).count, sizes.count, "every press shows")
            XCTAssertLessThanOrEqual(sizes.last!, MacType(category: "AX5").scale)
            step = 0
            while let next = system.next(-1, from: step) { step = next }
            XCTAssertGreaterThanOrEqual(system.stepped(step).scale, MacType(category: "XXXS").scale)
        }
        XCTAssertNil(MacType(category: "AX5").next(1, from: 0))
        XCTAssertEqual(MacType().stepped(99), MacType().stepped(TextStep.all.upperBound), "a step from a newer Hilltop")
    }

    @MainActor func testTextSizeIsKept() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("hilltop-text-\(UUID().uuidString)/window.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let before = ChatStore(source: Sample.source(), file: file); await before.load()
        before.keep.textStep = 2; before.stop()
        let after = ChatStore(source: Sample.source(), file: file); await after.load()
        XCTAssertEqual(after.keep.textStep, 2); after.stop()
        let odd = try JSONDecoder().decode(Keepsake.self, from: Data(#"{"textStep":"big","drafts":{"kart":"Old draft"}}"#.utf8))
        XCTAssertEqual(odd.textStep, 0); XCTAssertEqual(odd.drafts["kart"], "Old draft")
    }

    func testTextMeetsAA() {
        for (name, t) in [("light", Theme.light), ("dark", Theme.dark)] {
            let pairs: [(String, UInt32, UInt32)] = [
                ("ink/page", t.ink, t.page), ("ink/sidebar", t.ink, t.sidebar), ("ink/selection", t.ink, t.selection), ("ink/code", t.ink, t.code), ("ink/control", t.ink, t.control),
                ("secondary/page", t.secondary, t.page), ("secondary/sidebar", t.secondary, t.sidebar), ("secondary/selection", t.secondary, t.selection),
                ("secondary/field", t.secondary, t.field), ("secondary/control", t.secondary, t.control), ("accent/page", t.accent, t.page), ("onButton/button", t.onButton, t.button),
                ("onButton/destructive", t.onButton, t.destructiveButton), ("accent/field", t.accent, t.field), ("alert/field", t.alert, t.field),
                ("alert/page", t.alert, t.page), ("alert/sidebar", t.alert, t.sidebar), ("accent/sidebar", t.accent, t.sidebar),
                ("secondary/code", t.secondary, t.code), ("string/code", t.codeString, t.code), ("number/code", t.codeNumber, t.code), ("word/code", t.codeWord, t.code),
                ("ink/added", t.ink, t.codeAdded), ("sign/added", t.codeString, t.codeAdded), ("secondary/removed", t.secondary, t.codeRemoved), ("sign/removed", t.codeNumber, t.codeRemoved)]
            for (pair, a, b) in pairs { XCTAssertGreaterThanOrEqual(contrast(a, b), 4.5, "\(name) \(pair)") }
            XCTAssertGreaterThanOrEqual(contrast(t.ink, t.page), 7, "\(name) message")
            XCTAssertGreaterThanOrEqual(contrast(t.outline, t.page), 3, "\(name) field outline")
            XCTAssertGreaterThanOrEqual(contrast(t.accent, t.selection), 4.5, "\(name) formatting button that is on")
        }
    }

    /// Sample the painted backgrounds beneath the form, including the fade between layers.
    @MainActor func testValleyContrast() throws {
        for dark in [false, true] {
            let theme = dark ? Theme.dark : Theme.light
            let art = dark ? Valley.night : Valley.day
            XCTAssertNotNil(art.hills)
            XCTAssertNotNil(art.sky)
            for (w, h) in [(980, 680), (1600, 600), (760, 520), (496, 920)] {
                let scene = Valley(dark: dark).frame(width: CGFloat(w), height: CGFloat(h))
                let image = try XCTUnwrap(ImageRenderer(content: scene).cgImage)
                let bitmap = NSBitmapImageRep(cgImage: image)
                let center = max(Double(h) * (h < 600 ? 0.31 : 0.29), (Double(h) - Double(w) * 0.35) / 2)
                var worst = 21.0
                for (color, width, range) in [(theme.ink, w - 72, -105...0),
                                               (dark ? Valley.nightLink : Valley.dayLink, 160, 72...96)] {
                    for y in stride(from: range.lowerBound, through: range.upperBound, by: 3) {
                        for x in stride(from: (w - width) / 2, through: (w + width) / 2, by: 4) {
                            let pixel = try XCTUnwrap(bitmap.colorAt(x: x, y: Int(center) + y)?.usingColorSpace(.sRGB))
                            let rgb = UInt32(pixel.redComponent * 255) << 16 | UInt32(pixel.greenComponent * 255) << 8 | UInt32(pixel.blueComponent * 255)
                            worst = min(worst, contrast(color, rgb))
                        }
                    }
                }
                XCTAssertGreaterThanOrEqual(worst, 4.5, "Valley \(w)×\(h), dark \(dark)")
            }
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
