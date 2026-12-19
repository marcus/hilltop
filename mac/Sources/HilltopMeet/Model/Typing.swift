import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

extension NSAttributedString.Key {
    /// What the words are, apart from how they look. Fonts and colors follow from these.
    static let richStyle = NSAttributedString.Key("HilltopStyle"), richLink = NSAttributedString.Key("HilltopLink"), richBlock = NSAttributedString.Key("HilltopBlock")
}

/// The rules for writing: which symbols step aside, how a list goes on and what a paste becomes. Both apps ask here, so a
/// message looks the same whichever of them it was written in. Each text view makes the changes itself.
///
/// A list's bullet or number is part of the text. Quotes, code and headings are an attribute of their lines. The last
/// line has no letters to say what it is while it's empty, so the text view keeps that beside the text, as its `tail`.
enum Typing {
    typealias Style = RichText.Style
    typealias Line = RichText.Line

    /// One line in a text view.
    struct Row {
        var range: NSRange, ends: Bool, stored: Int?, mark: Int, block: RichText.Block
        /// Where the words start, after any bullet or number.
        var start: Int { range.location + mark }
        var end: Int { NSMaxRange(range) }
        var whole: NSRange { NSRange(location: range.location, length: range.length + (ends ? 1 : 0)) }
    }
    /// A place in a line, counted from where its words start, so a bullet can come or go without moving it.
    struct Place: Equatable { var line: Int, offset: Int }

    // MARK: Between lines and text

    private static let marker = try! NSRegularExpression(pattern: "^(\t{0,4})(•|[0-9]{1,6}\\.)\t")

    static func stored(_ block: RichText.Block) -> Int? {
        switch block {
        case .quote: 1
        case .code: 2
        case .heading(let level): 10 + level
        default: nil
        }
    }
    private static func block(_ stored: Int) -> RichText.Block { stored == 1 ? .quote : stored == 2 ? .code : .heading(min(max(stored - 10, 1), 6)) }

    static func row(at location: Int, in text: NSAttributedString, tail: Int?) -> Row {
        let string = text.string, s = string as NSString, whole = s.paragraphRange(for: NSRange(location: min(location, s.length), length: 0))
        let ends = whole.length > 0 && [10, 13, 0x2029].contains(s.character(at: NSMaxRange(whole) - 1))
        let range = NSRange(location: whole.location, length: whole.length - (ends ? 1 : 0))
        let stored = whole.length > 0 ? text.attribute(.richBlock, at: whole.location, effectiveRange: nil) as? Int : tail
        if let stored { return Row(range: range, ends: ends, stored: stored, mark: 0, block: Self.block(stored)) }
        guard let m = marker.firstMatch(in: string, range: range) else { return Row(range: range, ends: ends, stored: nil, mark: 0, block: .text) }
        let depth = m.range(at: 1).length, mark = s.substring(with: m.range(at: 2))
        return Row(range: range, ends: ends, stored: nil, mark: m.range.length, block: mark == "•" ? .bullet(depth: depth) : .number(Int(mark.dropLast()) ?? 1, depth: depth))
    }
    static func rows(_ text: NSAttributedString, tail: Int?) -> [Row] {
        var out: [Row] = [], at = 0
        while true {
            let next = row(at: at, in: text, tail: tail)
            out.append(next)
            if !next.ends { break }
            at = NSMaxRange(next.whole)
        }
        return out
    }

    static func line(_ row: Row, in text: NSAttributedString) -> Line { Line(block: row.block, runs: runs(NSRange(location: row.start, length: row.end - row.start), in: row, of: text)) }
    static func runs(_ range: NSRange, in row: Row, of text: NSAttributedString) -> [RichText.Run] {
        guard range.length > 0 else { return [] }
        let string = text.string as NSString
        if row.block == .code { return [.init(text: string.substring(with: range))] }
        var out: [RichText.Run] = []
        text.enumerateAttributes(in: range) { a, r, _ in
            let text = string.substring(with: r), link = a[.richLink] as? String
            out.append(.init(text: text, style: Style(rawValue: a[.richStyle] as? Int ?? 0), link: link.flatMap { RichText.isItself(text, $0) ? nil : $0 }))
        }
        return RichText.merged(out)
    }

    static func attributed(_ lines: [Line], ends: Bool) -> NSAttributedString {
        let out = NSMutableAttributedString()
        for (i, line) in lines.enumerated() {
            let start = out.length
            switch line.block {
            case .bullet(let d): out.append(.init(string: String(repeating: "\t", count: d) + "•\t"))
            case .number(let n, let d): out.append(.init(string: String(repeating: "\t", count: d) + "\(n).\t"))
            default: break
            }
            for run in line.runs {
                var a: [NSAttributedString.Key: Any] = [:]
                if !run.style.isEmpty, line.block != .code { a[.richStyle] = run.style.rawValue }
                if let link = run.link, line.block != .code { a[.richLink] = link }
                out.append(.init(string: run.text, attributes: a))
            }
            if i < lines.count - 1 || ends { out.append(.init(string: "\n")) }
            if let stored = stored(line.block) { out.addAttribute(.richBlock, value: stored, range: NSRange(location: start, length: out.length - start)) }
        }
        return out
    }

    static func place(_ location: Int, in rows: [Row]) -> Place {
        let i = rows.lastIndex { $0.range.location <= location } ?? 0
        return Place(line: i, offset: max(0, location - rows[i].start))
    }
    static func location(_ place: Place, in rows: [Row]) -> Int {
        let row = rows[min(max(place.line, 0), rows.count - 1)]
        return min(row.start + place.offset, row.end)
    }
    /// The first and last line of a selection.
    static func ends(_ s: NSRange, in rows: [Row]) -> (Place, Place) {
        var a = place(s.location, in: rows), b = place(NSMaxRange(s), in: rows)
        // Dragging down to the start of a line doesn't mean that line.
        if b.line > a.line, NSMaxRange(s) <= rows[b.line].start { b = Place(line: b.line - 1, offset: rows[b.line - 1].end - rows[b.line - 1].start) }
        if b.line < a.line { a = b }
        return (a, b)
    }

    /// The lines that differ, as one change to the text. Nil when nothing does.
    static func difference(_ lines: [Line], from old: [Row], of text: NSAttributedString, renumber: Bool) -> (range: NSRange, new: NSAttributedString, reachesEnd: Bool, last: RichText.Block)? {
        let was = old.map { line($0, in: text) }, new = renumber ? RichText.renumbered(lines, was: was) : lines
        guard was != new else { return nil }
        let most = min(was.count, new.count) - 1
        var head = 0, foot = 0
        while head < most, was[head] == new[head] { head += 1 }
        while foot < most - head, was[was.count - 1 - foot] == new[new.count - 1 - foot] { foot += 1 }
        let from = old[head].range.location, to = NSMaxRange(foot > 0 ? old[old.count - 1 - foot].whole : old[old.count - 1].range)
        return (NSRange(location: from, length: to - from), attributed(Array(new[head..<(new.count - foot)]), ends: foot > 0), foot == 0, new.last!.block)
    }

    /// The insertion point steps over a bullet or number as if it were one thing. `old` is where it was.
    static func landing(_ want: NSRange, from old: NSRange, row: Row) -> NSRange {
        guard row.mark > 0, want.location < row.start else { return want }
        if want.length == 0 {
            let back = old == NSRange(location: row.start, length: 0) && want.location == row.start - 1
            return NSRange(location: back && row.range.location > 0 ? row.range.location - 1 : row.start, length: 0)
        }
        guard want.location > row.range.location, NSMaxRange(want) > row.start else { return want }
        let at = old.location == row.start && NSMaxRange(old) == NSMaxRange(want) ? max(row.range.location - 1, 0) : row.start
        return NSRange(location: at, length: NSMaxRange(want) - at)
    }

    /// As it's saved and sent. Nothing, when only a bullet or an empty block is there.
    static func markdown(_ lines: [Line], reusing written: inout [Line: String]) -> String {
        let rich = RichText(lines: lines)
        return lines.allSatisfy(\.text.isEmpty) ? String(repeating: "\n", count: rich.isFormatted ? 0 : lines.count - 1) : rich.markdown(reusing: &written)
    }

    // MARK: What is on

    /// What everything in the range has in common.
    static func style(_ range: NSRange, in rows: [Row], of text: NSAttributedString) -> Style {
        var all: Style = [.bold, .italic, .strike, .code], any = false
        for row in rows {
            let part = NSIntersectionRange(range, NSRange(location: row.start, length: row.end - row.start))
            guard part.length > 0 else { continue }
            any = true
            text.enumerateAttribute(.richStyle, in: part) { v, _, _ in all.formIntersection(Style(rawValue: v as? Int ?? 0)) }
        }
        return any ? all : []
    }
    static func formats(_ style: Style, isLink: Bool, blocks: some Collection<RichText.Block>) -> Set<Format> {
        var out: Set<Format> = []
        if style.contains(.bold) { out.insert(.bold) }
        if style.contains(.italic) { out.insert(.italic) }
        if style.contains(.strike) { out.insert(.strikethrough) }
        if style.contains(.code) { out.insert(.code) }
        if isLink { out.insert(.link) }
        for kind in Format.allCases where kind.isBlock && blocks.allSatisfy({ `is`($0, kind) }) { out.insert(kind) }
        return out
    }
    private static func `is`(_ block: RichText.Block, _ format: Format) -> Bool {
        switch (block, format) {
        case (.bullet, .bullets), (.number, .numbers), (.quote, .quote), (.code, .codeBlock): true
        default: false
        }
    }
    /// What the letters on either side make of the insertion point, or the first letter of what is selected.
    static func here(_ at: NSRange, row: Row, in text: NSAttributedString) -> (style: Style, link: String?) {
        let near = at.length > 0 && at.location < text.length ? at.location : at.location > row.start ? at.location - 1 : nil
        guard let near else { return ([], nil) }
        let a = text.attributes(at: near, effectiveRange: nil)
        var link: String?
        // Inside a link, not at its end.
        if at.location < row.end, let here = a[.richLink] as? String, text.attribute(.richLink, at: at.location, effectiveRange: nil) as? String == here { link = here }
        return (Style(rawValue: a[.richStyle] as? Int ?? 0), link)
    }
    /// The link at the insertion point, or the one thing selected.
    static func link(_ range: NSRange, row: Row, in text: NSAttributedString) -> (address: String, range: NSRange)? {
        guard text.length > 0 else { return nil }
        for at in [range.location, range.location - 1] where at >= row.start && at < row.end {
            var whole = NSRange()
            guard let link = text.attribute(.richLink, at: at, longestEffectiveRange: &whole, in: row.range) as? String, NSMaxRange(range) <= NSMaxRange(whole) else { continue }
            return (link, whole)
        }
        return nil
    }

    // MARK: Buttons

    static func toggled(_ style: Style, on: Bool, _ range: NSRange, in text: NSAttributedString) -> NSAttributedString {
        let new = NSMutableAttributedString(attributedString: text.attributedSubstring(from: range))
        new.enumerateAttribute(.richStyle, in: NSRange(location: 0, length: new.length)) { v, part, _ in
            let was = Style(rawValue: v as? Int ?? 0), now = on ? was.union(style) : was.subtracting(style)
            if now.isEmpty { new.removeAttribute(.richStyle, range: part) } else { new.addAttribute(.richStyle, value: now.rawValue, range: part) }
        }
        return new
    }
    static func toggled(_ format: Format, _ lines: [Line], _ a: Place, _ b: Place) -> [Line] {
        var lines = lines
        let off = lines[a.line...b.line].allSatisfy { `is`($0.block, format) }
        for i in a.line...b.line {
            var depth = 0
            if case .bullet(let d) = lines[i].block { depth = d } else if case .number(_, let d) = lines[i].block { depth = d }
            switch format {
            case _ where off: lines[i].block = .text
            case .bullets: lines[i].block = .bullet(depth: depth)
            case .numbers: lines[i].block = .number(1, depth: depth)
            case .quote: lines[i].block = .quote
            default: lines[i] = Line(block: .code, runs: lines[i].text.isEmpty ? [] : [.init(text: lines[i].text)])
            }
        }
        return lines
    }
    /// Nothing selected brings the address itself. Nil takes the link away.
    static func linked(_ address: String?, _ range: NSRange, in text: NSAttributedString, style: [NSAttributedString.Key: Any]) -> NSAttributedString {
        let new = NSMutableAttributedString(attributedString: text.attributedSubstring(from: range)), all = NSRange(location: 0, length: new.length)
        if let address {
            if range.length == 0 { new.append(.init(string: address.hasPrefix("mailto:") ? String(address.dropFirst(7)) : address, attributes: style)) }
            new.addAttribute(.richLink, value: address, range: NSRange(location: 0, length: new.length))
        } else { new.removeAttribute(.richLink, range: all) }
        return new
    }

    // MARK: Typing

    private static let pairs: [(String, Style)] = [("***", [.bold, .italic]), ("___", [.bold, .italic]), ("**", .bold), ("__", .bold), ("~~", .strike), ("`", .code), ("*", .italic), ("_", .italic), ("~", .strike)]
    private static let written = try! NSRegularExpression(pattern: "\\[([^\\[\\]]+)\\]\\(([^\\s()]+)\\)$")

    enum Shape {
        /// The line is something else now. A number someone typed is the one they mean, so these keep theirs.
        case lines([Line], Place)
        /// These words are formatted. `next` is what comes after them, when that isn't the same.
        case words(NSRange, NSAttributedString, next: Style?)
    }
    /// What the key just typed makes of the symbols before it. `style` is what was being typed in.
    static func shape(after typed: String, at: Int, in rows: [Row], of text: NSAttributedString, style: Style) -> Shape? {
        let here = place(at, in: rows), row = rows[here.line], s = text.string as NSString
        guard row.block != .code, at >= row.start else { return nil }
        let before = s.substring(with: NSRange(location: row.start, length: at - row.start)) as NSString
        if row.block == .text, typed == " " || typed == "`" {
            let (block, rest) = RichText.block(before as String)
            // Three marks make a block. A fourth would be part of the code.
            let new: RichText.Block? = typed == "`" ? (before == "```" ? .code : nil) : block != .text && rest.isEmpty ? block : typed == " " && before.length > 1 ? heading(before as String) : nil
            if let new {
                var lines = rows.map { line($0, in: text) }
                let after = RichText.split(lines[here.line].runs, at: here.offset).1
                lines[here.line] = Line(block: new, runs: new == .code ? (after.isEmpty ? [] : [.init(text: after.map(\.text).joined())]) : after)
                return .lines(lines, Place(line: here.line, offset: 0))
            }
        }
        if typed == ")", let m = written.firstMatch(in: before as String, range: NSRange(location: 0, length: before.length)), let address = Links.address(before.substring(with: m.range(at: 2))) {
            let new = NSMutableAttributedString(attributedString: text.attributedSubstring(from: NSRange(location: row.start + m.range(at: 1).location, length: m.range(at: 1).length)))
            new.addAttribute(.richLink, value: address, range: NSRange(location: 0, length: new.length))
            return .words(NSRange(location: row.start + m.range.location, length: m.range.length), new, next: nil)
        }
        guard typed == "*" || typed == "_" || typed == "~" || typed == "`" else { return nil }
        for (mark, shape) in pairs where before.hasSuffix(mark) && mark.hasSuffix(typed) {
            let m = (mark as NSString).length, end = before.length - m
            guard end > 0 else { continue }
            let open = before.range(of: mark, options: .backwards, range: NSRange(location: 0, length: end))
            guard open.location != NSNotFound, open.location + m < end else { continue }
            let inside = NSRange(location: open.location + m, length: end - open.location - m), words = before.substring(with: inside)
            // `2 * 3 *` and snake_case stay as they are. So does the first half of `**bold**`.
            if words.first!.isWhitespace || words.last!.isWhitespace || (m == 1 && mark != "`" && (words.first == Character(mark) || words.last == Character(mark))) { continue }
            if open.location > 0, let c = before.substring(to: open.location).last, c == mark.first || (mark != "`" && (c.isLetter || c.isNumber)) { continue }
            if Style(rawValue: text.attribute(.richStyle, at: row.start + open.location, effectiveRange: nil) as? Int ?? 0).contains(.code) { continue }
            let new = NSMutableAttributedString(attributedString: text.attributedSubstring(from: NSRange(location: row.start + inside.location, length: inside.length)))
            new.enumerateAttribute(.richStyle, in: NSRange(location: 0, length: new.length)) { v, r, _ in
                new.addAttribute(.richStyle, value: shape == .code ? shape.rawValue : Style(rawValue: v as? Int ?? 0).union(shape).rawValue, range: r)
            }
            return .words(NSRange(location: row.start + open.location, length: end + m - open.location), new, next: style.subtracting(shape))
        }
        return nil
    }
    private static func heading(_ before: String) -> RichText.Block? {
        let marks = before.dropLast()
        return marks.count <= 6 && marks.allSatisfy { $0 == "#" } ? .heading(marks.count) : nil
    }

    /// A new line. Lists, quotes and code go on, and an empty line ends them. Nil when it's an ordinary line break.
    static func newLine(_ lines: [Line], at here: Place) -> ([Line], Place)? {
        var lines = lines
        let empty = lines[here.line].text.isEmpty
        switch lines[here.line].block {
        case .bullet(let depth), .number(_, let depth):
            if empty { return (outdented(lines, here.line), here) }
            let (head, rest) = RichText.split(lines[here.line].runs, at: here.offset)
            let next: RichText.Block = if case .number(let n, _) = lines[here.line].block { .number(n + 1, depth: depth) } else { lines[here.line].block }
            lines[here.line].runs = head; lines.insert(Line(block: next, runs: rest), at: here.line + 1)
            return (lines, Place(line: here.line + 1, offset: 0))
        case .quote where empty:
            lines[here.line].block = .text
            return (lines, here)
        case .code:
            let alone = here.line == 0 || lines[here.line - 1].block != .code, last = here.line == lines.count - 1 || lines[here.line + 1].block != .code
            if alone, last, CodeColors.languages.contains(lines[here.line].text.lowercased()) {
                // Someone who writes ```swift means the language, not a line of code.
                lines[here.line].runs = []
                return (lines, Place(line: here.line, offset: 0))
            }
            guard empty, last, !alone, lines[here.line - 1].text.isEmpty else { return nil }
            lines[here.line].block = .text; lines.remove(at: here.line - 1)
            return (lines, Place(line: here.line - 1, offset: 0))
        case .heading:
            // The line after a heading is ordinary.
            let (head, rest) = RichText.split(lines[here.line].runs, at: here.offset)
            lines[here.line].runs = head; lines.insert(Line(runs: rest), at: here.line + 1)
            return (lines, Place(line: here.line + 1, offset: 0))
        default: return nil
        }
    }

    static func outdented(_ lines: [Line], _ i: Int) -> [Line] {
        var lines = lines
        switch lines[i].block {
        case .bullet(let d) where d > 0: lines[i].block = .bullet(depth: d - 1)
        case .number(let n, let d) where d > 0: lines[i].block = .number(n, depth: d - 1)
        default: lines[i].block = .text
        }
        return lines
    }
    /// Moves items in or out. Nil when there are none.
    static func indented(_ lines: [Line], _ a: Place, _ b: Place, by: Int) -> [Line]? {
        var lines = lines, inList = false
        for i in a.line...b.line {
            switch lines[i].block {
            case .bullet(let d): inList = true; lines[i].block = .bullet(depth: min(max(d + by, 0), 4))
            case .number(_, let d): inList = true; lines[i].block = .number(1, depth: min(max(d + by, 0), 4))
            default: break
            }
        }
        return inList ? lines : nil
    }
    /// Deleting at the start of a line first takes away what the line is.
    static func unformats(_ range: NSRange, in rows: [Row]) -> Place? {
        let here = place(range.location, in: rows), row = rows[here.line]
        guard range.length == 0, here.offset == 0, row.block != .text else { return nil }
        // A line of code or a quote joins the one above it.
        if row.stored != nil, here.line > 0, rows[here.line - 1].block == row.block { return nil }
        return here
    }

    // MARK: Copying and pasting

    /// `part` is what is selected of each line, or nil for a line that isn't.
    static func copied(_ rows: [Row], of text: NSAttributedString, part: (Row) -> NSRange?) -> String {
        let picked = rows.compactMap { row in part(row).map { (row, $0) } }
        // Some words out of a list or a quote are only words.
        let lines = picked.map { row, part in Line(block: part.location > row.start && row.block != .code ? .text : row.block, runs: runs(part, in: row, of: text)) }
        // A few words out of a line of code aren't a block.
        if let (row, part) = picked.first, picked.count == 1, row.block == .code, part.location > row.start || NSMaxRange(part) < row.end { return RichText(lines: [Line(runs: lines[0].runs)]).markdown }
        return RichText(lines: lines).markdown
    }

    /// The words as they are, symbols and all.
    static func plain(_ text: String) -> [Line] { text.components(separatedBy: "\n").map { Line(runs: $0.isEmpty ? [] : [.init(text: $0)]) } }
    static func words(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").replacingOccurrences(of: "\u{2028}", with: "\n").replacingOccurrences(of: "\u{2029}", with: "\n")
    }
    /// What pasted words look like, when that isn't plain. `rtf` is the same from an app that has formatting.
    static func shaped(_ text: String, rtf: NSAttributedString?) -> [Line]? {
        let marked = RichText(markdown: text)
        if let lines = rtf.flatMap(lines) { return lines }
        if marked.lines.contains(where: { $0.block == .code }) { return marked.lines }
        if CodeGuess.isCode(text) { return code(text) }
        return marked.isFormatted ? marked.lines : nil
    }
    private static func code(_ text: String) -> [Line] {
        var lines = text.components(separatedBy: "\n")
        while lines.count > 1, lines.last!.allSatisfy(\.isWhitespace) { lines.removeLast() }
        while lines.count > 1, lines.first!.allSatisfy(\.isWhitespace) { lines.removeFirst() }
        return lines.map { Line(block: .code, runs: $0.isEmpty ? [] : [.init(text: $0)]) }
    }
    #if os(macOS)
    private static func traits(_ font: Any?) -> (bold: Bool, italic: Bool, fixed: Bool) {
        guard let font = font as? NSFont else { return (false, false, false) }
        let has = font.fontDescriptor.symbolicTraits
        return (has.contains(.bold), has.contains(.italic), font.isFixedPitch)
    }
    #else
    private static func traits(_ font: Any?) -> (bold: Bool, italic: Bool, fixed: Bool) {
        guard let font = font as? UIFont else { return (false, false, false) }
        let has = font.fontDescriptor.symbolicTraits
        return (has.contains(.traitBold), has.contains(.traitItalic), has.contains(.traitMonoSpace))
    }
    #endif
    /// From another app. Nil when it has nothing to add to the words.
    private static func lines(_ rich: NSAttributedString) -> [Line]? {
        let s = rich.string as NSString
        guard s.length > 0, s.length <= 100_000, !s.contains("\u{FFFC}") else { return nil }
        var fixed = true
        rich.enumerateAttribute(.font, in: NSRange(location: 0, length: s.length)) { v, r, stop in
            if !traits(v).fixed, s.substring(with: r).contains(where: { !$0.isWhitespace }) { fixed = false; stop.pointee = true }
        }
        let text = (s as String).trimmingCharacters(in: .newlines)
        // Everything in a code font came from an editor or a terminal.
        if fixed { return text.contains("\n") ? code(s as String) : nil }
        var out: [Line] = [], at = 0
        while at < s.length {
            let whole = s.paragraphRange(for: NSRange(location: at, length: 0)); at = NSMaxRange(whole)
            var range = whole, block = RichText.Block.text
            while range.length > 0, let c = UnicodeScalar(s.character(at: NSMaxRange(range) - 1)), CharacterSet.newlines.contains(c) { range.length -= 1 }
            let words = s.substring(with: range) as NSString
            if let m = bullet.firstMatch(in: words as String, range: NSRange(location: 0, length: words.length)) {
                let lists = (rich.attribute(.paragraphStyle, at: whole.location, effectiveRange: nil) as? NSParagraphStyle)?.textLists.count ?? 1, mark = words.substring(with: m.range(at: 1))
                block = Int(mark.dropLast()).map { .number($0, depth: min(max(lists - 1, 0), 4)) } ?? .bullet(depth: min(max(lists - 1, 0), 4))
                range = NSRange(location: range.location + m.range.length, length: range.length - m.range.length)
            }
            var runs: [RichText.Run] = []
            rich.enumerateAttributes(in: range) { a, r, _ in
                let font = traits(a[.font])
                var style: Style = []
                if font.bold { style.insert(.bold) }
                if font.italic { style.insert(.italic) }
                if a[.strikethroughStyle] as? Int ?? 0 != 0 { style.insert(.strike) }
                if font.fixed { style.insert(.code) }
                let link = (a[.link] as? URL)?.absoluteString ?? a[.link] as? String, text = s.substring(with: r)
                runs.append(.init(text: text, style: style, link: link.flatMap(Links.address).flatMap { RichText.isItself(text, $0) ? nil : $0 }))
            }
            out.append(Line(block: block, runs: RichText.merged(runs)))
        }
        return RichText(lines: out).isFormatted ? out : nil
    }
    private static let bullet = try! NSRegularExpression(pattern: "^\\t(•|◦|▪|‣|⁃|-|[0-9]{1,6}\\.)\\t")

    /// Puts lines between two places. Words join the line they land in. A list, a quote or code keeps its own lines.
    static func put(_ new: [Line], into lines: [Line], _ a: Place, _ b: Place) -> ([Line], Place) {
        var lines = lines
        let into = lines[a.line].block
        let head = RichText.split(lines[a.line].runs, at: a.offset).0, rest = RichText.split(lines[b.line].runs, at: b.offset).1
        var mid = new
        if into == .code { mid = mid.map { Line(block: .code, runs: $0.text.isEmpty ? [] : [.init(text: $0.text)]) } }
        if mid[0].block == .text || into == .code || (head.isEmpty && into == mid[0].block) {
            mid[0] = Line(block: into, runs: head + mid[0].runs)
            // More lines of plain words in a quote are the same quote.
            if into == .quote { for i in mid.indices where mid[i].block == .text { mid[i].block = .quote } }
        } else if !head.isEmpty || into != .text { mid.insert(Line(block: into, runs: head), at: 0) }
        var end = Place(line: a.line + mid.count - 1, offset: (mid[mid.count - 1].text as NSString).length)
        if into != .code, mid[mid.count - 1].block == .code {
            // Somewhere to go on writing, after the code.
            mid.append(Line(runs: rest)); end = Place(line: end.line + 1, offset: 0)
        } else { mid[mid.count - 1].runs += rest }
        for i in mid.indices { mid[i].runs = RichText.merged(mid[i].runs) }
        lines.replaceSubrange(a.line...b.line, with: mid)
        return (lines, end)
    }
}
