import Foundation

/// The part of a message that you went to. A message taller than the window shows this part of it, and not only its beginning.
struct SoughtPart: Equatable, Sendable {
    /// Which of the message's blocks, and which item of a list. Nil is its files.
    var block: Int?, item: Int?
    /// How far down that is, from 0 to 1. Close enough to bring the line into view, whatever its size.
    var part = 0.0
    /// It is in code that shows only its beginning.
    var folded: String?

    static let files = SoughtPart()

    /// Where these words first begin a word, or else where they first are.
    static func of(_ words: String, in text: String) -> SoughtPart? {
        guard !words.isEmpty else { return nil }
        let blocks = MessageBlock.parse(text)
        if !MessageBlock.areDrawn(blocks) { return depth(of: words, in: text, starting: true).map { SoughtPart(block: 0, part: $0) } }
        return first(words, blocks, starting: true) ?? first(words, blocks, starting: false)
    }

    private static func first(_ words: String, _ blocks: [MessageBlock], starting: Bool) -> SoughtPart? {
        func shown(_ t: String) -> String { String(MessageBlock.inline(t).characters) }
        for (i, block) in blocks.enumerated() {
            switch block {
            case .heading(let t), .paragraph(let t), .quote(let t):
                if let part = depth(of: words, in: shown(t), starting: starting) { return SoughtPart(block: i, part: part) }
            case .list(let items):
                for (n, item) in items.enumerated() { if let part = depth(of: words, in: shown(item.text), starting: starting) { return SoughtPart(block: i, item: n, part: part) } }
            case .code(let code, _):
                let lines = code.components(separatedBy: "\n")
                if let n = lines.firstIndex(where: { place(of: words, in: $0, starting: starting) != nil }) {
                    return SoughtPart(block: i, part: (Double(n) + 0.5) / Double(lines.count), folded: lines.count > CodeBlock.most && n >= CodeBlock.first - 2 ? code : nil)
                }
            case .table(let table):
                if let n = ([table.header] + table.rows).firstIndex(where: { $0.contains { place(of: words, in: shown($0), starting: starting) != nil } }) {
                    return SoughtPart(block: i, part: (Double(n) + 0.5) / Double(table.rows.count + 1))
                }
            }
        }
        return nil
    }
    /// A long line takes several on screen, and a short one takes one.
    private static func depth(of words: String, in text: String, starting: Bool) -> Double? {
        guard let at = place(of: words, in: text, starting: starting) else { return nil }
        func tall(_ lines: some Sequence<Substring>) -> Double { lines.reduce(0) { $0 + max(1, Double($1.count) / 60) } }
        let before = text[..<at].split(separator: "\n", omittingEmptySubsequences: false)
        return min((tall(before.dropLast()) + Double(before.last?.count ?? 0) / 60) / tall(text.split(separator: "\n", omittingEmptySubsequences: false)), 1)
    }
    private static func place(of words: String, in text: String, starting: Bool) -> String.Index? {
        var from = text.startIndex
        while let hit = text.range(of: words, options: [.caseInsensitive, .diacriticInsensitive], range: from..<text.endIndex) {
            if !starting || hit.lowerBound == text.startIndex || !(text[text.index(before: hit.lowerBound)].isLetter || text[text.index(before: hit.lowerBound)].isNumber) { return hit.lowerBound }
            from = hit.upperBound
        }
        return nil
    }
}
