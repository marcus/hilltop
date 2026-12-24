import Foundation

/// The list in a message box that goes with the numbers on its pictures. Item 2 says what number 2 is about.
enum NumberedList {
    typealias Line = RichText.Line

    /// Makes room for new numbers and takes away the ones that have gone. What someone wrote is never lost: the words of a number
    /// that went stand on their own after the list.
    static func follow(_ draft: String, from old: [Mark.ID], to new: [Mark.ID]) -> String {
        guard old != new else { return draft }
        var lines = draft.isEmpty ? [] : RichText(markdown: draft).lines
        let list = find(in: lines, was: old.count, now: new.count)
        // Each item with what is indented under it.
        var items = list.map { items(lines[$0]) } ?? []
        // Items someone added by hand stay at the end.
        let more = Array(items.dropFirst(old.count)).filter { !old.isEmpty || $0.contains { !isBlank($0) } }
        if old.isEmpty { items = [] }
        var mine = Dictionary(uniqueKeysWithValues: zip(old, items)), next = new.map { mine.removeValue(forKey: $0) }
        // Written before the numbers were placed, so they are about the same things, in the same order.
        var later = more
        if old.isEmpty { for i in next.indices where !later.isEmpty { next[i] = later.removeFirst() } }
        let made = (next.map { $0 ?? [Line(block: .number(1, depth: 0))] } + later).enumerated().flatMap { i, item in
            [Line(block: .number(i + 1, depth: 0), runs: item[0].runs)] + item.dropFirst()
        }
        let orphans = old.compactMap { mine[$0] }.filter { $0.contains { !isBlank($0) } }.flatMap { [Line(runs: $0[0].runs)] + $0.dropFirst() }

        let at = list ?? {
            // The empty line someone left for more.
            let end = lines.last.map { $0.block == .text && isBlank($0) } == true ? lines.count - 1 : lines.count
            return end..<lines.count
        }()
        let rest = lines[at.upperBound...]
        // Straight after someone's own list it would become part of it.
        let apart = list == nil && at.lowerBound > 0 && lines[at.lowerBound - 1].isItem && !made.isEmpty
        lines.replaceSubrange(at, with: (apart ? [Line()] : []) + made + (orphans.isEmpty || made.isEmpty ? [] : [Line()]) + orphans)
        if made.isEmpty, orphans.isEmpty, rest.isEmpty { while let last = lines.last, last.block == .text, isBlank(last) { lines.removeLast() } }
        return lines.allSatisfy { $0.block == .text && isBlank($0) } ? "" : RichText(lines: lines).markdown
    }

    /// As it's sent. A list nobody wrote in says nothing, because the numbers are on the picture.
    static func sent(_ draft: String, numbers count: Int) -> String {
        guard count > 0 else { return draft }
        var lines = RichText(markdown: draft).lines
        guard let list = find(in: lines, was: count, now: count), lines[list].allSatisfy(isBlank) else { return draft }
        lines.removeSubrange(list)
        while let last = lines.last, last.block == .text, isBlank(last) { lines.removeLast() }
        return RichText(lines: lines).markdown
    }

    /// Where to go on writing: the first number with nothing beside it.
    static func blank(in lines: [Line]) -> Int? { lines.firstIndex { if case .number = $0.block { isBlank($0) } else { false } } }

    private static func isBlank(_ line: Line) -> Bool { line.text.allSatisfy(\.isWhitespace) }

    private static func items(_ lines: ArraySlice<Line>) -> [[Line]] {
        lines.reduce(into: []) { out, line in
            if case .number(_, depth: 0) = line.block { out.append([line]) } else { out[out.count - 1].append(line) }
        }
    }

    /// The last list that counts from 1. Before there were numbers on a picture, a longer one is about something else.
    private static func find(in lines: [Line], was: Int, now: Int) -> Range<Int>? {
        var found: [Range<Int>] = [], i = 0
        while i < lines.count {
            guard lines[i].block == .number(1, depth: 0) else { i += 1; continue }
            var end = i + 1
            while end < lines.count, lines[end].isItem, lines[end].block != .number(1, depth: 0), !isBullet(lines[end]) { end += 1 }
            found.append(i..<end); i = end
        }
        if was > 0 { return found.last { items(lines[$0]).count == was } ?? found.last }
        return found.last { items(lines[$0]).count <= now }
    }
    /// One that isn't indented starts a list of its own.
    private static func isBullet(_ line: Line) -> Bool { line.block == .bullet(depth: 0) }
}
