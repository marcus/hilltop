import Foundation

/// Words with their formatting, as they look while being written. Markdown is how they're saved and sent.
struct RichText: Equatable, Sendable {
    struct Style: OptionSet, Hashable, Sendable {
        let rawValue: Int
        static let bold = Style(rawValue: 1), italic = Style(rawValue: 2), strike = Style(rawValue: 4), code = Style(rawValue: 8)
    }
    struct Run: Hashable, Sendable {
        var text: String
        var style: Style = []
        var link: String? = nil
    }
    enum Block: Hashable, Sendable {
        case text, quote, code, heading(Int), bullet(depth: Int), number(Int, depth: Int)
    }
    struct Line: Hashable, Sendable {
        var block = Block.text, runs: [Run] = []
        var text: String { runs.map(\.text).joined() }
        var isItem: Bool { switch block { case .bullet, .number: true; default: false } }
    }
    var lines: [Line] = []

    /// There is a symbol to take away, so showing it formatted would look different.
    var isFormatted: Bool { lines.contains { $0.block != .text || $0.runs.contains { !$0.style.isEmpty || $0.link != nil } } }

    /// Numbers that follow one another. A list keeps the number it starts with.
    private static func numbered(_ lines: [Line], keeping kept: (Int) -> Bool = { _ in false }) -> [Line] {
        var next: [Int: Int] = [:]
        return lines.enumerated().map { i, line in
            var line = line
            switch line.block {
            case .number(let n, let depth):
                let n = kept(i) ? n : next[depth] ?? n
                line.block = .number(n, depth: depth)
                next = next.filter { $0.key < depth }; next[depth] = n + 1
            case .bullet(let depth): next = next.filter { $0.key < depth }
            default: next = [:]
            }
            return line
        }
    }

    /// Numbers the list that changed. One that skips, as in answers to questions 2, 4 and 7, keeps the numbers it has.
    static func renumbered(_ new: [Line], was old: [Line]) -> [Line] {
        let most = min(old.count, new.count)
        var head = 0, foot = 0
        while head < most, old[head] == new[head] { head += 1 }
        while foot < most - head, old[old.count - 1 - foot] == new[new.count - 1 - foot] { foot += 1 }
        var from = head, to = new.count - foot
        while from > 0, new[from - 1].isItem { from -= 1 }
        while to < new.count, new[to].isItem { to += 1 }
        let list = Array(old[from..<(old.count - new.count + to)]), steady = numbered(list) == list
        return numbered(new) { i in i < from || i >= to || (!steady && i < old.count && old[i].block == new[i].block) || (!steady && i >= new.count - foot) }
    }

    /// Cuts a line in two, counting as `NSString` does.
    static func split(_ runs: [Run], at offset: Int) -> ([Run], [Run]) {
        var left = offset, before: [Run] = [], after: [Run] = []
        for run in runs {
            let text = run.text as NSString, cut = min(max(left, 0), text.length)
            if cut > 0 { before.append(Run(text: text.substring(to: cut), style: run.style, link: run.link)) }
            if cut < text.length { after.append(Run(text: text.substring(from: cut), style: run.style, link: run.link)) }
            left -= text.length
        }
        return (before, after)
    }

    // MARK: From Markdown

    init(lines: [Line]) { self.lines = lines }

    init(markdown: String) {
        var fence: (marks: String, line: String, from: Int)?
        func words(_ text: String) -> Line { Line(runs: [Run(text: text)]) }
        for line in markdown.components(separatedBy: "\n") {
            if let open = fence {
                if line.trimmingCharacters(in: .whitespaces) == open.marks {
                    // With nothing between them, the marks are only words.
                    if lines.count == open.from { lines += [words(open.line), words(line)] }
                    fence = nil
                } else { lines.append(Line(block: .code, runs: line.isEmpty ? [] : [Run(text: line)])) }
            } else if let opens = Self.fence(line) {
                // The name of a language has nowhere to show while writing.
                fence = (opens, line, lines.count)
            } else {
                let (block, rest) = Self.block(line)
                lines.append(Line(block: block, runs: Self.inline(rest)))
            }
        }
        if let fence, lines.count == fence.from { lines.append(words(fence.line)) }
    }

    /// The marks that open a block of code. A line with more of them further on is code among words.
    static func fence(_ line: String) -> String? {
        let marks = line.prefix { $0 == "`" }
        return marks.count >= 3 && !line.dropFirst(marks.count).contains("`") ? String(marks) : nil
    }

    static func block(_ line: String) -> (Block, String) {
        if line.hasPrefix("> ") { return (.quote, String(line.dropFirst(2))) }
        if line == ">" { return (.quote, "") }
        let marks = line.prefix { $0 == "#" }.count
        if (1...6).contains(marks), line.dropFirst(marks).hasPrefix(" "), line.count > marks + 1 { return (.heading(marks), String(line.dropFirst(marks + 1))) }
        let indent = line.prefix { $0 == " " }.count, rest = line.dropFirst(indent), depth = min(indent / 2, 4)
        if rest.hasPrefix("- ") || rest.hasPrefix("* ") { return (.bullet(depth: depth), String(rest.dropFirst(2))) }
        let digits = rest.prefix { $0.isASCII && $0.isNumber }
        // 007 isn't a number to count on from.
        if (1...6).contains(digits.count), digits.count == 1 || digits.first != "0", rest.dropFirst(digits.count).hasPrefix(". ") { return (.number(Int(digits)!, depth: depth), String(rest.dropFirst(digits.count + 2))) }
        return (.text, line)
    }

    static func inline(_ markdown: String) -> [Run] {
        guard !markdown.isEmpty else { return [] }
        guard let parsed = try? AttributedString(markdown: markdown, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) else { return [Run(text: markdown)] }
        return merged(parsed.runs.map { r in
            let intent = r.inlinePresentationIntent ?? [], text = String(parsed[r.range].characters)
            var style: Style = []
            if intent.contains(.stronglyEmphasized) { style.insert(.bold) }
            if intent.contains(.emphasized) { style.insert(.italic) }
            if intent.contains(.strikethrough) { style.insert(.strike) }
            if intent.contains(.code) { style.insert(.code) }
            // An address on its own is already its link.
            let link = r.link?.absoluteString
            return Run(text: text, style: style, link: link.flatMap { isItself(text, $0) ? nil : $0 })
        })
    }
    static func isItself(_ text: String, _ link: String) -> Bool { [text, "mailto:" + text].contains(link) || (text.hasPrefix("www.") && link == "http://" + text) }

    static func merged(_ runs: [Run]) -> [Run] {
        runs.reduce(into: []) { out, run in
            guard !run.text.isEmpty else { return }
            if let last = out.last, last.style == run.style, last.link == run.link { out[out.count - 1].text += run.text } else { out.append(run) }
        }
    }

    // MARK: To Markdown

    var markdown: String { var none: [Line: String] = [:]; return markdown(reusing: &none) }
    /// Keeps each line it writes, so typing in a long message only writes the line that changed.
    func markdown(reusing known: inout [Line: String]) -> String {
        var out: [String] = [], i = 0, fresh: [Line: String] = [:]
        defer { known = fresh }
        func words(_ line: Line) -> String { let text = known[line] ?? Self.markdown(line.runs); fresh[line] = text; return text }
        while i < lines.count {
            let line = lines[i]
            if line.block == .code {
                let block = lines[i...].prefix { $0.block == .code }.map(\.text)
                // The fence is longer than any inside it.
                let longest = block.map { $0.drop(while: \.isWhitespace).prefix { $0 == "`" }.count }.max() ?? 0, fence = String(repeating: "`", count: max(3, longest + 1))
                out += [fence] + block + [fence]
                i += block.count
                continue
            }
            switch line.block {
            case .text, .quote:
                // Lines with none empty between them are read together, as one paragraph or one quote.
                let group = lines[i...].prefix { $0.block == line.block && (line.block == .quote || !$0.text.allSatisfy(\.isWhitespace)) }
                guard !group.isEmpty else { out.append(words(line)); break }
                let alone = group.map { Self.kept(words($0), $0.block) }
                var together = alone
                if Self.couldPair(alone) {
                    let key = Line(block: line.block, runs: group.flatMap { $0.runs + [Run(text: "\n")] })
                    together = (known[key] ?? Self.apart(Array(group), alone).joined(separator: "\n")).components(separatedBy: "\n")
                    fresh[key] = together.joined(separator: "\n")
                }
                out += line.block == .quote ? together.map { "> " + $0 } : together
                i += group.count
                continue
            case .heading(let level) where !line.text.isEmpty: out.append(String(repeating: "#", count: level) + " " + words(line))
            case .bullet(let depth): out.append(String(repeating: "  ", count: depth) + "- " + words(line))
            case .number(let n, let depth): out.append(String(repeating: "  ", count: depth) + "\(n). " + words(line))
            default: out.append(Self.kept(words(line), .text))
            }
            i += 1
        }
        return out.joined(separator: "\n")
    }

    /// A ` on one line and a ` on the next would make code of everything between them.
    private static func couldPair(_ lines: [String]) -> Bool {
        guard lines.count > 1 else { return false }
        var seen: [Character: Int] = [:], joins = false
        for (n, line) in lines.enumerated() where line.utf8.contains(where: { marks.contains($0) }) {
            for mark in ["`", "*", "_", "~", "["] as [Character] where line.contains(mark) { seen[mark, default: 0] += 1 }
            // A link's address, or a \ that would take the line break with it.
            joins = joins || line.contains("](") || line.contains("]:") || line.contains("<") || (line.hasSuffix("\\") && n < lines.count - 1)
        }
        return seen.contains { $0.key != "[" && $0.value > 1 } || joins
    }
    private static let marks = Set("`*_~[]<\\".utf8)
    /// The same lines, escaped if reading them together would show something else.
    private static func apart(_ lines: [Line], _ alone: [String]) -> [String] {
        let whole = alone.joined(separator: "\n")
        // Reading a long one again for every key would be slow, and escaping is always safe.
        if whole.utf8.count <= 4000 {
            let want = merged(Array(alone.map { inline($0) }.joined(separator: [Run(text: "\n")])))
            if inline(whole) == want { return alone }
        }
        return zip(lines, alone).map { line, text in
            // Bold that ends in a space is written without it, as it is on its own. A link keeps its address.
            let shown = inline(text), careful = [line.runs, line.runs.flatMap(tightened)].lazy.map { written(merged($0), escaping: true) }.first { inline($0) == shown }
            return kept(careful ?? escaped(line.text), line.block)
        }
    }
    /// Words that only look like a list, a quote or a fence stay words.
    private static func kept(_ text: String, _ as: Block) -> String { `as` == .text && (block(text).0 != .text || fence(text) != nil) ? guarded(text) : text }
    private static func guarded(_ text: String) -> String {
        let at = text.firstIndex { $0 != " " }!
        if text[at].isNumber, let dot = text.firstIndex(of: ".") { return text[..<dot] + "\\" + text[dot...] }
        return text[..<at] + "\\" + text[at...]
    }

    /// Words that are only words, within others that are Markdown.
    static func literal(_ words: String) -> String { markdown([Run(text: words)]) }
    /// Plain words go as they are. Escapes are added only where reading it back would show something else.
    static func markdown(_ runs: [Run]) -> String {
        let runs = merged(runs)
        guard runs.contains(where: { !$0.style.isEmpty || $0.link != nil || $0.text.contains(where: special.contains) }) else { return runs.map(\.text).joined() }
        let want = merged(runs)
        for escaping in [false, true] {
            let text = written(runs, escaping: escaping)
            if inline(text) == want { return text }
        }
        // Spaces and punctuation at the edge of bold can't always be bold in Markdown. Try without.
        let trimmed = merged(runs.flatMap(tightened)), text = written(trimmed, escaping: false)
        if inline(text) == trimmed { return text }
        let careful = written(trimmed, escaping: true)
        if inline(careful).map(\.text).joined() == want.map(\.text).joined() { return careful }
        // Some overlaps can't be written at all. The words matter more than how they look.
        return escaped(runs.map(\.text).joined())
    }
    private static let special: Set<Character> = ["*", "_", "~", "`", "[", "]", "<", ">", "&", "\\", "!"]

    private static func tightened(_ run: Run) -> [Run] {
        guard !run.style.isEmpty, !run.style.contains(.code) else { return [run] }
        func loose(_ c: Character) -> Bool { c.isWhitespace || c.isPunctuation || c.isSymbol }
        let head = run.text.prefix(while: loose), rest = run.text.dropFirst(head.count)
        let tail = String(rest.reversed().prefix(while: loose).reversed()), body = rest.dropLast(tail.count)
        guard !body.isEmpty else { return [Run(text: run.text, link: run.link)] }
        return [Run(text: String(head), link: run.link), Run(text: String(body), style: run.style, link: run.link), Run(text: tail, link: run.link)]
    }

    private static func written(_ runs: [Run], escaping: Bool) -> String {
        var out = "", open: [(Style, String)] = [], link: String?
        let marks: [(Style, String)] = [(.bold, "**"), (.italic, "*"), (.strike, "~~")]
        func close(to keep: (Style) -> Bool) {
            while let i = open.firstIndex(where: { !keep($0.0) }) { for m in open[i...].reversed() { out += m.1 }
                let again = open[(i + 1)...].filter { keep($0.0) }
                open.removeSubrange(i...)
                for m in again { out += m.1; open.append(m) }
            }
        }
        for (n, run) in runs.enumerated() {
            if let was = link { out += "](\(target(was)))"; link = nil }
            close { run.style.contains($0) }
            // What lasts longest opens first, so marks nest.
            let fresh = marks.filter { m in run.style.contains(m.0) && !open.contains { $0.0 == m.0 } }
                .map { m in (m, runs[n...].prefix { $0.style.contains(m.0) && $0.link == run.link }.count) }.sorted { $0.1 > $1.1 }.map(\.0)
            for m in fresh { out += m.1; open.append(m) }
            if run.link != nil { out += "["; link = run.link }
            if run.style.contains(.code) { out += code(run.text) } else { out += escaping ? escaped(run.text) : run.text }
        }
        if let link { out += "](\(target(link)))" }
        close { _ in false }
        return out
    }
    private static func target(_ link: String) -> String { link.contains(where: { " ()<>".contains($0) }) ? "<" + link.replacingOccurrences(of: ">", with: "%3E").replacingOccurrences(of: "<", with: "%3C") + ">" : link }
    private static func escaped(_ text: String) -> String {
        var out = "", rest = text[...]
        while let c = rest.first {
            // An address is read as it stands, so a \ inside one would show. It goes in < > instead.
            if c == "h", let scheme = ["https://", "http://"].first(where: rest.hasPrefix) {
                var address = rest.prefix { !$0.isWhitespace && $0 != "<" && $0 != ">" }
                while let last = address.last, !last.isLetter, !last.isNumber, last != "/" { address.removeLast() }
                if address.count > scheme.count, address.range(of: "&#?[A-Za-z0-9]+;", options: .regularExpression) == nil { out += "<\(address)>"; rest = rest[address.endIndex...]; continue }
                out += scheme.replacingOccurrences(of: ":", with: "\\:"); rest = rest.dropFirst(scheme.count); continue
            }
            if c == "w", rest.hasPrefix("www.") { out += "www\\."; rest = rest.dropFirst(4); continue }
            let within = c == "_" && out.last.map { $0.isLetter || $0.isNumber } == true && rest.dropFirst().first.map { $0.isLetter || $0.isNumber } == true
            out += special.contains(c) && !within ? "\\\(c)" : String(c)
            rest = rest.dropFirst()
        }
        return out
    }
    private static func code(_ text: String) -> String {
        var longest = 0, run = 0
        for c in text { run = c == "`" ? run + 1 : 0; longest = max(longest, run) }
        let fence = String(repeating: "`", count: longest + 1), pad = text.hasPrefix("`") || text.hasSuffix("`") || (text.hasPrefix(" ") && text.hasSuffix(" ") && !text.allSatisfy { $0 == " " }) ? " " : ""
        return fence + pad + text + pad + fence
    }
}
