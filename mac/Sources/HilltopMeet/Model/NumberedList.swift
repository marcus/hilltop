import Foundation

/// The list in a message box that goes with the numbers on its pictures. Item 2 says what number 2 is about.
enum NumberedList {
    typealias Line = RichText.Line

    /// Makes room for new numbers and takes away the ones that have gone. What someone wrote is never lost: the words of a number
    /// that went stand on their own after the list. `at` is the line where our list begins. Without one, or when the list no longer
    /// fits its numbers, the message stays as it is, because a list in it may be someone's own.
    static func follow(_ draft: String, at: Int?, from old: [Mark.ID], to new: [Mark.ID]) -> (draft: String, at: Int?) {
        guard old != new else { return (draft, at) }
        var lines = draft.isEmpty ? [] : RichText(markdown: draft).lines
        let list: Range<Int>, made: [Line], orphans: [Line], more: [[Line]]
        if old.isEmpty {
            // One with as many items was probably written about the same things.
            guard !lines.indices.contains(where: { find(in: lines, at: $0).map { items(lines[$0]).count } == new.count }) else { return (draft, nil) }
            // After the words, on the empty line someone left for more.
            let end = lines.last.map { $0.block == .text && isBlank($0) } == true ? lines.count - 1 : lines.count
            list = end..<lines.count; orphans = []; more = []
            made = new.map { _ in Line(block: .number(1, depth: 0)) }
        } else {
            guard let at, let found = find(in: lines, at: at) else { return (draft, nil) }
            // Each item with what is indented under it. Items someone added by hand stay at the end.
            let items = Self.items(lines[found])
            guard items.count >= old.count || lines[found].allSatisfy(isBlank) else { return (draft, nil) }
            var mine = Dictionary(uniqueKeysWithValues: zip(old, items))
            list = found; more = Array(items.dropFirst(old.count))
            made = new.flatMap { mine.removeValue(forKey: $0) ?? [Line(block: .number(1, depth: 0))] }
            orphans = old.compactMap { mine[$0] }.filter { $0.contains { !isBlank($0) } }.flatMap { [Line(runs: $0[0].runs)] + $0.dropFirst() }
        }
        var count = 0
        let whole = (made + more.joined()).map { line in
            guard case .number(_, depth: 0) = line.block else { return line }
            count += 1
            return Line(block: .number(count, depth: 0), runs: line.runs)
        }
        // Straight after someone's own list it would become part of it.
        let apart = old.isEmpty && list.lowerBound > 0 && lines[list.lowerBound - 1].isItem, isLast = list.upperBound == lines.count
        lines.replaceSubrange(list, with: (apart ? [Line()] : []) + whole + (orphans.isEmpty || whole.isEmpty ? [] : [Line()]) + orphans)
        if whole.isEmpty, orphans.isEmpty, isLast { while let last = lines.last, last.block == .text, isBlank(last) { lines.removeLast() } }
        let next = lines.allSatisfy { $0.block == .text && isBlank($0) } ? "" : RichText(lines: lines).markdown
        return (next, whole.isEmpty ? nil : list.lowerBound + (apart ? 1 : 0))
    }

    /// As it's sent. A list nobody wrote in says nothing, because the numbers are on the picture.
    static func sent(_ draft: String, at: Int?) -> String {
        guard let at else { return draft }
        var lines = RichText(markdown: draft).lines
        guard let list = find(in: lines, at: at), lines[list].allSatisfy(isBlank) else { return draft }
        lines.removeSubrange(list)
        while let last = lines.last, last.block == .text, isBlank(last) { lines.removeLast() }
        return RichText(lines: lines).markdown
    }

    /// Where to go on writing: the first number with nothing beside it.
    static func blank(in draft: String, at: Int?) -> Int? {
        guard let at else { return nil }
        let lines = RichText(markdown: draft).lines
        return find(in: lines, at: at)?.first { if case .number = lines[$0].block { isBlank(lines[$0]) } else { false } }
    }

    /// Where the list begins after someone wrote in the message. Nil once its first line has gone, or when that isn't sure.
    static func moved(_ at: Int, from old: String?, to new: String?) -> Int? {
        guard let old, let new else { return nil }
        let a = RichText(markdown: old).lines, b = RichText(markdown: new).lines, most = min(a.count, b.count)
        let start = zip(a, b).prefix { $0 == $1 }.count, end = zip(a.reversed(), b.reversed()).prefix { $0 == $1 }.count
        let isBefore = at < start, isAfter = at >= a.count - end, next: Int
        if isBefore, isAfter, a.count != b.count { return nil }
        if isBefore { next = at } else if isAfter { next = at + b.count - a.count } else {
            // Written in its first item, and nowhere else.
            guard at == start, a.count - min(end, most - start) == start + 1, b.count - min(end, most - start) > start else { return nil }
            next = at
        }
        return find(in: b, at: next) == nil ? nil : next
    }

    private static func isBlank(_ line: Line) -> Bool { line.text.allSatisfy(\.isWhitespace) }

    private static func items(_ lines: ArraySlice<Line>) -> [[Line]] {
        lines.reduce(into: []) { out, line in
            if case .number(_, depth: 0) = line.block { out.append([line]) } else { out[out.count - 1].append(line) }
        }
    }

    /// The list that begins on this line.
    private static func find(in lines: [Line], at: Int) -> Range<Int>? {
        guard lines.indices.contains(at), lines[at].block == .number(1, depth: 0) else { return nil }
        var end = at + 1
        while end < lines.count, lines[end].isItem, lines[end].block != .number(1, depth: 0), !isBullet(lines[end]) { end += 1 }
        return at..<end
    }
    /// One that isn't indented starts a list of its own.
    private static func isBullet(_ line: Line) -> Bool { line.block == .bullet(depth: 0) }
}
