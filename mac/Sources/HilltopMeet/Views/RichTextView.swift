#if os(macOS)
import AppKit
import SwiftUI

extension NSAttributedString.Key {
    /// What the words are, apart from how they look. Fonts and colors follow from these.
    static let richStyle = NSAttributedString.Key("HilltopStyle"), richLink = NSAttributedString.Key("HilltopLink"), richBlock = NSAttributedString.Key("HilltopBlock")
}

/// Draws formatting as it's typed, and the symbols step aside. Everything else is the system's own text view: undo,
/// dictation, spelling, emoji, input methods, VoiceOver and the arrow keys.
///
/// A list's bullet or number is part of the text. Quotes, code and headings are an attribute of their lines.
class RichTextView: NSTextView, NSTextStorageDelegate {
    typealias Style = RichText.Style
    typealias Line = RichText.Line

    var theme = Theme.light { didSet { if theme.page != oldValue.page { insertionPointColor = NSColor(Color(theme.ink)); dress(all: true); settle(again: true); needsDisplay = true } } }
    /// Called when the formatting at the insertion point may have changed.
    var onFormats: () -> Void = {}
    /// Asks for an address, starting from the one already there.
    var onLink: () -> Void = {}

    /// What the last line is while it's empty. It has no letters to say so.
    private var tail: Int? { didSet { known = nil } }
    /// The text is being changed from here, not by typing.
    private var changing = false
    /// The line being typed in, before the change, and whether the change reaches the last line.
    private var before: Int?, reaches = false
    private var settled: NSRange?

    // MARK: Lines

    private struct Row {
        var range: NSRange, ends: Bool, stored: Int?, mark: Int, block: RichText.Block
        /// Where the words start, after any bullet or number.
        var start: Int { range.location + mark }
        var end: Int { NSMaxRange(range) }
        var whole: NSRange { NSRange(location: range.location, length: range.length + (ends ? 1 : 0)) }
    }
    private static let marker = try! NSRegularExpression(pattern: "^(\t{0,4})(•|[0-9]{1,6}\\.)\t")

    private static func stored(_ block: RichText.Block) -> Int? {
        switch block {
        case .quote: 1
        case .code: 2
        case .heading(let level): 10 + level
        default: nil
        }
    }
    private static func block(_ stored: Int) -> RichText.Block { stored == 1 ? .quote : stored == 2 ? .code : .heading(min(max(stored - 10, 1), 6)) }

    private func row(at location: Int) -> Row {
        let s = string as NSString, whole = s.paragraphRange(for: NSRange(location: min(location, s.length), length: 0))
        let ends = whole.length > 0 && [10, 13, 0x2029].contains(s.character(at: NSMaxRange(whole) - 1))
        let range = NSRange(location: whole.location, length: whole.length - (ends ? 1 : 0))
        let stored = whole.length > 0 ? textStorage!.attribute(.richBlock, at: whole.location, effectiveRange: nil) as? Int : tail
        if let stored { return Row(range: range, ends: ends, stored: stored, mark: 0, block: Self.block(stored)) }
        guard let m = Self.marker.firstMatch(in: string, range: range) else { return Row(range: range, ends: ends, stored: nil, mark: 0, block: .text) }
        let depth = m.range(at: 1).length, mark = s.substring(with: m.range(at: 2))
        return Row(range: range, ends: ends, stored: nil, mark: m.range.length, block: mark == "•" ? .bullet(depth: depth) : .number(Int(mark.dropLast()) ?? 1, depth: depth))
    }
    /// Kept until the text changes.
    private var known: [Row]?
    private func rows() -> [Row] {
        if let known { return known }
        if textStorage!.delegate !== self { textStorage!.delegate = self }
        var out: [Row] = [], at = 0
        while true {
            let next = row(at: at)
            out.append(next)
            if !next.ends { break }
            at = NSMaxRange(next.whole)
        }
        known = out
        return out
    }
    func textStorage(_ storage: NSTextStorage, didProcessEditing mask: NSTextStorageEditActions, range: NSRange, changeInLength: Int) {
        known = nil
        guard mask.contains(.editedCharacters) else { return }
        edited = edited == nil ? range : NSRange(location: 0, length: storage.length)
    }
    /// What has changed since the last time it was dressed.
    private var edited: NSRange?
    private var written: [Line: String] = [:]

    private func line(_ row: Row) -> Line { Line(block: row.block, runs: runs(NSRange(location: row.start, length: row.end - row.start), in: row)) }
    private func runs(_ range: NSRange, in row: Row) -> [RichText.Run] {
        guard range.length > 0 else { return [] }
        if row.block == .code { return [.init(text: (string as NSString).substring(with: range))] }
        var out: [RichText.Run] = []
        textStorage!.enumerateAttributes(in: range) { a, r, _ in
            let text = (string as NSString).substring(with: r), link = a[.richLink] as? String
            out.append(.init(text: text, style: Style(rawValue: a[.richStyle] as? Int ?? 0), link: link.flatMap { RichText.isItself(text, $0) ? nil : $0 }))
        }
        return RichText.merged(out)
    }

    var rich: RichText { RichText(lines: rows().map(line)) }
    /// As it's saved and sent. Nothing, when only a bullet or an empty block is there.
    var markdown: String {
        let rich = rich
        return rich.lines.allSatisfy(\.text.isEmpty) ? String(repeating: "\n", count: rich.isFormatted ? 0 : rich.lines.count - 1) : rich.markdown(reusing: &written)
    }

    /// Shows something else. There is nothing to undo into.
    func show(_ markdown: String) {
        let lines = RichText(markdown: markdown).lines
        tail = Self.stored(lines.last!.block)
        changing = true
        textStorage!.setAttributedString(Self.attributed(lines, ends: false))
        changing = false
        dress(all: true)
        setSelectedRange(NSRange(location: (string as NSString).length, length: 0))
        settle(again: true)
    }

    private static func attributed(_ lines: [Line], ends: Bool) -> NSAttributedString {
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

    // MARK: How it looks

    private static let ours: [NSAttributedString.Key] = [.richStyle, .richLink, .richBlock, .font, .foregroundColor, .backgroundColor, .strikethroughStyle, .paragraphStyle]
    private static let swapped = NSAttributedString.Key("NSOriginalFont")

    private func look(_ style: Style, link: String?, row: Row, paragraph: NSParagraphStyle, isMark: Bool = false) -> [NSAttributedString.Key: Any] {
        let code = row.block == .code, style = code || isMark ? [] : style, link = code || isMark ? nil : link
        var font = NSFont.message, color = theme.ink, out: [NSAttributedString.Key: Any] = [.paragraphStyle: paragraph]
        if case .heading = row.block { font = .heading }
        if code || style.contains(.code) { font = style.contains(.bold) ? .codeBold : .code } else if style.contains(.bold), row.stored ?? 0 < 10 { font = .name }
        if style.contains(.italic) { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
        if isMark || row.block == .quote { color = theme.secondary }
        if link != nil { color = theme.accent }
        out[.font] = font; out[.foregroundColor] = NSColor(Color(color))
        if style.contains(.code) { out[.backgroundColor] = NSColor(Color(theme.code)) }
        if style.contains(.strike) { out[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        if !style.isEmpty { out[.richStyle] = style.rawValue }
        if let link { out[.richLink] = link }
        if let stored = row.stored { out[.richBlock] = stored }
        return out
    }

    private static var paragraphs: [String: NSParagraphStyle] = [:]
    private func paragraph(_ row: Row, first: Bool, last: Bool) -> NSParagraphStyle {
        let block = if case .number(_, let depth) = row.block { RichText.Block.number(1, depth: depth) } else { row.block }, key = "\(block)\(first)\(last)"
        if let made = Self.paragraphs[key] { return made }
        let p = NSMutableParagraphStyle()
        defer { Self.paragraphs[key] = p }
        p.lineSpacing = 3
        switch row.block {
        case .bullet(let depth), .number(_, let depth):
            // As wide as in the message, so nothing moves when it's sent.
            let indent = CGFloat(depth) * 16, mark: CGFloat = if case .bullet = row.block { 16 } else { 24 }
            p.tabStops = (0..<depth).map { NSTextTab(textAlignment: .left, location: CGFloat($0 + 1) * 16) } + [NSTextTab(textAlignment: .left, location: indent + mark)]
            p.headIndent = indent + mark
        case .quote: p.firstLineHeadIndent = 16; p.headIndent = 16
        case .code:
            p.firstLineHeadIndent = 14; p.headIndent = 14; p.tailIndent = -14; p.lineSpacing = 2
            // Room for the background to stand clear of the words on either side.
            p.paragraphSpacingBefore = first ? 12 : 0; p.paragraphSpacing = last ? 10 : 0
            p.defaultTabInterval = 28
        default: break
        }
        return p
    }

    /// Makes every line that changed look like what it is, and the ones beside it, which may now begin or end a block.
    private func dress(all: Bool = false) {
        guard let t = textStorage else { return }
        let rows = rows(), changed = all ? NSRange(location: 0, length: t.length) : edited ?? NSRange(location: 0, length: 0)
        let first = max(0, (rows.firstIndex { NSMaxRange($0.whole) >= changed.location } ?? 0) - 1), last = min(rows.count - 1, (rows.lastIndex { $0.range.location <= NSMaxRange(changed) } ?? 0) + 1)
        defer { edited = nil }
        t.beginEditing()
        for i in first...max(first, last) where rows[i].whole.length > 0 {
            let row = rows[i]
            let style = paragraph(row, first: i == 0 || rows[i - 1].block != row.block, last: i == rows.count - 1 || rows[i + 1].block != row.block)
            t.enumerateAttributes(in: row.whole) { a, run, _ in
                for isMark in [true, false] {
                    let part = NSIntersectionRange(run, isMark ? NSRange(location: row.range.location, length: row.mark) : NSRange(location: row.start, length: NSMaxRange(row.whole) - row.start))
                    guard part.length > 0 else { continue }
                    let want = look(Style(rawValue: a[.richStyle] as? Int ?? 0), link: a[.richLink] as? String, row: row, paragraph: style, isMark: isMark)
                    // A letter the font lacks is drawn with another, and the system keeps note of the one it was meant to have.
                    var has = a.filter { Self.ours.contains($0.key) }
                    if let meant = a[Self.swapped] { has[.font] = meant }
                    guard !(has as NSDictionary).isEqual(want as NSDictionary) else { continue }
                    t.setAttributes(a.filter { !Self.ours.contains($0.key) && $0.key != Self.swapped }.merging(want) { $1 }, range: part)
                }
            }
        }
        t.endEditing()
    }

    /// What the next letter will be.
    private func settle(_ chosen: Style? = nil, again: Bool = false) {
        let at = selectedRange()
        guard again || chosen != nil || settled != at else { return }
        settled = at
        let row = row(at: at.location), t = textStorage!
        var style = chosen ?? [], link: String?
        let near = at.length > 0 && at.location < t.length ? at.location : at.location > row.start ? at.location - 1 : nil
        if let near {
            let a = t.attributes(at: near, effectiveRange: nil)
            if chosen == nil { style = Style(rawValue: a[.richStyle] as? Int ?? 0) }
            // Inside a link, not at its end.
            if at.location < row.end, let here = a[.richLink] as? String, t.attribute(.richLink, at: at.location, effectiveRange: nil) as? String == here { link = here }
        }
        let rows = rows(), i = rows.firstIndex { $0.range.location == row.range.location } ?? 0
        typingAttributes = look(style, link: link, row: row, paragraph: paragraph(row, first: i == 0 || rows[i - 1].block != row.block, last: i == rows.count - 1 || rows[i + 1].block != row.block))
        if let chosen, at.length == 0 { breakUndoCoalescing(); watchUndo(); turned = (at.location, chosen) }
        onFormats()
    }

    override func draw(_ dirty: NSRect) {
        drawBlocks()
        super.draw(dirty)
    }
    /// One background for a whole block of code, and an opening mark beside a quote.
    private func drawBlocks() {
        guard let manager = layoutManager, let container = textContainer else { return }
        let rows = rows(), top = textContainerOrigin.y
        func box(_ row: Row) -> NSRect {
            guard row.whole.length > 0 else { return manager.extraLineFragmentRect }
            let glyphs = manager.glyphRange(forCharacterRange: row.whole, actualCharacterRange: nil)
            var out = NSRect.null
            manager.enumerateLineFragments(forGlyphRange: glyphs) { _, used, _, _, _ in out = out.union(used) }
            return out
        }
        var i = 0
        while i < rows.count {
            guard rows[i].block == .code || rows[i].block == .quote else { i += 1; continue }
            let first = i, kind = rows[i].block
            while i + 1 < rows.count, rows[i + 1].block == kind { i += 1 }
            let start = box(rows[first]), end = box(rows[i])
            if kind == .code {
                NSColor(Color(theme.code)).setFill()
                let rect = NSRect(x: 0, y: start.minY + top - 6, width: container.size.width, height: end.maxY - start.minY + 10)
                NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10).fill()
            } else {
                NSAttributedString(string: "“", attributes: [.font: NSFont.quoteMark, .foregroundColor: NSColor(Color(theme.secondary))]).draw(at: NSPoint(x: 2, y: start.minY + top - 1))
            }
            i += 1
        }
    }

    // MARK: Where the insertion point is

    /// A place in a line, counted from where its words start, so a bullet can come or go without moving it.
    private struct Place { var line: Int, offset: Int }
    private func place(_ location: Int, in rows: [Row]) -> Place {
        let i = rows.lastIndex { $0.range.location <= location } ?? 0
        return Place(line: i, offset: max(0, location - rows[i].start))
    }
    private func location(_ place: Place) -> Int {
        let rows = rows(), row = rows[min(max(place.line, 0), rows.count - 1)]
        return min(row.start + place.offset, row.end)
    }
    private var ends: (Place, Place) {
        let rows = rows(), s = selectedRange()
        var a = place(s.location, in: rows), b = place(NSMaxRange(s), in: rows)
        // Dragging down to the start of a line doesn't mean that line.
        if b.line > a.line, NSMaxRange(s) <= rows[b.line].start { b = Place(line: b.line - 1, offset: rows[b.line - 1].end - rows[b.line - 1].start) }
        if b.line < a.line { a = b }
        return (a, b)
    }

    /// The insertion point steps over a bullet or number as if it were one thing.
    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        var ranges = ranges
        if !changing, ranges.count == 1, let want = ranges.first?.rangeValue, !hasMarkedText(), NSMaxRange(want) <= (string as NSString).length {
            let row = row(at: want.location)
            if row.mark > 0, want.location < row.start {
                if want.length == 0 {
                    let back = selectedRange() == NSRange(location: row.start, length: 0) && want.location == row.start - 1
                    ranges = [NSValue(range: NSRange(location: back && row.range.location > 0 ? row.range.location - 1 : row.start, length: 0))]
                } else if want.location > row.range.location, NSMaxRange(want) > row.start {
                    let old = selectedRange(), at = old.location == row.start && NSMaxRange(old) == NSMaxRange(want) ? max(row.range.location - 1, 0) : row.start
                    ranges = [NSValue(range: NSRange(location: at, length: NSMaxRange(want) - at))]
                }
            }
        }
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        if !changing, !hasMarkedText() { settle() }
    }

    // MARK: Changing it

    override func shouldChangeText(inRanges ranges: [NSValue], replacementStrings strings: [String]?) -> Bool {
        guard super.shouldChangeText(inRanges: ranges, replacementStrings: strings) else { return false }
        if !changing, let range = ranges.first?.rangeValue {
            // Deleting all of it starts over. Deleting its last letter doesn't.
            reaches = NSMaxRange(range) >= rows().last!.range.location
            before = range.length > 1 && range.length == (string as NSString).length ? nil : row(at: range.location).stored
        }
        return true
    }
    override func didChangeText() {
        if !hasMarkedText() {
            if !changing, reaches, undoManager?.isUndoing != true, undoManager?.isRedoing != true, row(at: (string as NSString).length).range.length == 0 { setTail(before) }
            dress()
        }
        super.didChangeText()
        if !changing, !hasMarkedText() { settle(again: true) }
        needsDisplay = true
    }
    private func setTail(_ new: Int?) {
        guard new != tail else { return }
        let old = tail
        undoManager?.registerUndo(withTarget: self) { v in v.setTail(old); v.settle(again: true); v.needsDisplay = true }
        tail = new
    }

    /// Where the insertion point was on either side of a change. The system would select what undoing brings back, and
    /// the next key would replace it.
    private final class Step { let before: NSRange; var after: NSRange?, next: Style?; init(_ before: NSRange) { self.before = before } }
    private var step: Step?, back: (NSRange, Style?)?
    /// Where the formatting last changed between two letters. Undoing what was typed there comes back to it.
    private var turned: (at: Int, style: Style)?
    private func remember(_ step: Step, undoing: Bool) {
        undoManager?.registerUndo(withTarget: self) { v in
            v.back = undoing ? (step.before, nil) : step.after.map { ($0, step.next) }
            v.remember(step, undoing: !undoing)
        }
    }
    /// `next` is what the next letter will be, when that isn't the same as the one before it.
    private func finish(_ range: NSRange, next: Style? = nil) {
        setSelectedRange(range)
        step?.after = selectedRange(); step?.next = next; step = nil
        settle(next, again: true)
    }
    private func watchUndo() {
        guard watched !== undoManager else { return }
        watched = undoManager
        for name in [NSNotification.Name.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
            NotificationCenter.default.addObserver(self, selector: #selector(undone), name: name, object: undoManager)
        }
    }
    private weak var watched: UndoManager?
    @objc private func undone() {
        guard let (range, next) = back else {
            if let turned, selectedRange() == NSRange(location: turned.at, length: 0) { settle(turned.style, again: true) }
            return
        }
        back = nil
        if NSMaxRange(range) <= (string as NSString).length { setSelectedRange(range) }
        settle(next, again: true)
    }

    /// Every change made here goes through this, so one ⌘Z takes back one change. `alone` sets it apart from the key
    /// just typed, so taking it back leaves what was typed.
    private func change(_ range: NSRange, to new: NSAttributedString, tail: Int?? = nil, alone: Bool = true) {
        breakUndoCoalescing()
        if alone, let undo = undoManager, undo.groupsByEvent, undo.groupingLevel == 1, !undo.isUndoing, !undo.isRedoing { undo.endUndoGrouping(); undo.beginUndoGrouping() }
        watchUndo()
        let step = Step(selectedRange())
        self.step = step; remember(step, undoing: true)
        if let tail { setTail(tail) }
        changing = true; defer { changing = false }
        guard shouldChangeText(in: range, replacementString: new.string) else { return }
        textStorage!.replaceCharacters(in: range, with: new)
        didChangeText()
        breakUndoCoalescing()
    }

    /// Replaces the lines that differ.
    private func set(_ lines: [Line], select a: Place, _ b: Place? = nil, alone: Bool = true, renumber: Bool = true) {
        let old = rows(), was = old.map(line), new = renumber ? RichText.renumbered(lines, was: was) : lines
        if was != new {
            let most = min(was.count, new.count) - 1
            var head = 0, foot = 0
            while head < most, was[head] == new[head] { head += 1 }
            while foot < most - head, was[was.count - 1 - foot] == new[new.count - 1 - foot] { foot += 1 }
            let from = old[head].range.location, to = NSMaxRange(foot > 0 ? old[old.count - 1 - foot].whole : old[old.count - 1].range)
            change(NSRange(location: from, length: to - from), to: Self.attributed(Array(new[head..<(new.count - foot)]), ends: foot > 0),
                   tail: foot == 0 ? .some(Self.stored(new.last!.block)) : nil, alone: alone)
        }
        let from = location(a), to = b.map(location) ?? from
        finish(NSRange(location: from, length: max(0, to - from)))
        scrollRangeToVisible(selectedRange())
    }

    /// The formatting at the insertion point, or shared by everything selected.
    var formats: Set<Format> {
        var out: Set<Format> = []
        let style = styleHere
        if style.contains(.bold) { out.insert(.bold) }
        if style.contains(.italic) { out.insert(.italic) }
        if style.contains(.strike) { out.insert(.strikethrough) }
        if style.contains(.code) { out.insert(.code) }
        if linkHere != nil { out.insert(.link) }
        let (a, b) = ends, rows = rows()
        for kind in Format.allCases where kind.isBlock && rows[a.line...b.line].allSatisfy({ Self.is($0.block, kind) }) { out.insert(kind) }
        return out
    }
    private static func `is`(_ block: RichText.Block, _ format: Format) -> Bool {
        switch (block, format) {
        case (.bullet, .bullets), (.number, .numbers), (.quote, .quote), (.code, .codeBlock): true
        default: false
        }
    }
    private var styleHere: Style {
        let range = selectedRange()
        guard range.length > 0 else { return Style(rawValue: typingAttributes[.richStyle] as? Int ?? 0) }
        var all: Style = [.bold, .italic, .strike, .code], any = false
        for row in rows() {
            let part = NSIntersectionRange(range, NSRange(location: row.start, length: row.end - row.start))
            guard part.length > 0 else { continue }
            any = true
            textStorage!.enumerateAttribute(.richStyle, in: part) { v, _, _ in all.formIntersection(Style(rawValue: v as? Int ?? 0)) }
        }
        return any ? all : []
    }

    func apply(_ format: Format) {
        guard !hasMarkedText() else { return }
        let lines = ends
        switch format {
        case .bold: toggle(.bold)
        case .italic: toggle(.italic)
        case .strikethrough: toggle(.strike)
        case .code where lines.0.line == lines.1.line && row(at: selectedRange().location).block != .code: toggle(.code)
        case .code, .codeBlock: toggle(.codeBlock, lines)
        case .bullets, .numbers, .quote: toggle(format, lines)
        case .link: onLink()
        }
        onFormats()
    }

    private func toggle(_ style: Style) {
        let range = selectedRange(), on = !styleHere.contains(style)
        guard range.length > 0 else { return settle(on ? styleHere.union(style) : styleHere.subtracting(style)) }
        let new = NSMutableAttributedString(attributedString: textStorage!.attributedSubstring(from: range))
        new.enumerateAttribute(.richStyle, in: NSRange(location: 0, length: new.length)) { v, part, _ in
            let was = Style(rawValue: v as? Int ?? 0), now = on ? was.union(style) : was.subtracting(style)
            if now.isEmpty { new.removeAttribute(.richStyle, range: part) } else { new.addAttribute(.richStyle, value: now.rawValue, range: part) }
        }
        change(range, to: new); finish(range)
    }

    private func toggle(_ format: Format, _ ends: (Place, Place)) {
        var lines = rich.lines
        let (a, b) = ends, off = lines[a.line...b.line].allSatisfy { Self.is($0.block, format) }, selected = selectedRange().length > 0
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
        set(lines, select: a, selected ? b : nil)
    }

    // MARK: Typing

    private static let pairs: [(String, Style)] = [("***", [.bold, .italic]), ("___", [.bold, .italic]), ("**", .bold), ("__", .bold), ("~~", .strike), ("`", .code), ("*", .italic), ("_", .italic), ("~", .strike)]
    private static let written = try! NSRegularExpression(pattern: "\\[([^\\[\\]]+)\\]\\(([^\\s()]+)\\)$")

    override func insertText(_ text: Any, replacementRange: NSRange) {
        let typed = (text as? NSAttributedString)?.string ?? text as? String ?? ""
        super.insertText(text, replacementRange: replacementRange)
        // An input method is still deciding what the letters are.
        guard !changing, !hasMarkedText(), typed.count == 1, selectedRange().length == 0 else { return }
        shape(after: typed)
    }

    private func shape(after typed: String) {
        let at = selectedRange().location, row = row(at: at), s = string as NSString
        guard row.block != .code, at >= row.start else { return }
        let before = s.substring(with: NSRange(location: row.start, length: at - row.start)) as NSString
        if row.block == .text, typed == " " || typed == "`" {
            let (block, rest) = RichText.block(before as String)
            // Three marks make a block. A fourth would be part of the code.
            let new: RichText.Block? = typed == "`" ? (before == "```" ? .code : nil) : block != .text && rest.isEmpty ? block : typed == " " && before.length > 1 ? Self.heading(before as String) : nil
            if let new {
                var lines = rich.lines
                let here = place(at, in: rows())
                let after = RichText.split(lines[here.line].runs, at: here.offset).1
                lines[here.line] = Line(block: new, runs: new == .code ? (after.isEmpty ? [] : [.init(text: after.map(\.text).joined())]) : after)
                // A number someone typed is the one they mean.
                return set(lines, select: Place(line: here.line, offset: 0), renumber: false)
            }
        }
        if typed == ")", let m = Self.written.firstMatch(in: before as String, range: NSRange(location: 0, length: before.length)), let address = Links.address(before.substring(with: m.range(at: 2))) {
            let new = NSMutableAttributedString(attributedString: textStorage!.attributedSubstring(from: NSRange(location: row.start + m.range(at: 1).location, length: m.range(at: 1).length)))
            new.addAttribute(.richLink, value: address, range: NSRange(location: 0, length: new.length))
            change(NSRange(location: row.start + m.range.location, length: m.range.length), to: new)
            return finish(NSRange(location: row.start + m.range.location + new.length, length: 0))
        }
        guard typed == "*" || typed == "_" || typed == "~" || typed == "`" else { return }
        for (mark, style) in Self.pairs where before.hasSuffix(mark) && mark.hasSuffix(typed) {
            let m = (mark as NSString).length, end = before.length - m
            guard end > 0 else { continue }
            let open = before.range(of: mark, options: .backwards, range: NSRange(location: 0, length: end))
            guard open.location != NSNotFound, open.location + m < end else { continue }
            let inside = NSRange(location: open.location + m, length: end - open.location - m), words = before.substring(with: inside)
            // `2 * 3 *` and snake_case stay as they are. So does the first half of `**bold**`.
            if words.first!.isWhitespace || words.last!.isWhitespace || (m == 1 && mark != "`" && (words.first == Character(mark) || words.last == Character(mark))) { continue }
            if open.location > 0, let c = before.substring(to: open.location).last, c == mark.first || (mark != "`" && (c.isLetter || c.isNumber)) { continue }
            if Style(rawValue: textStorage!.attribute(.richStyle, at: row.start + open.location, effectiveRange: nil) as? Int ?? 0).contains(.code) { continue }
            let new = NSMutableAttributedString(attributedString: textStorage!.attributedSubstring(from: NSRange(location: row.start + inside.location, length: inside.length)))
            new.enumerateAttribute(.richStyle, in: NSRange(location: 0, length: new.length)) { v, r, _ in
                new.addAttribute(.richStyle, value: style == .code ? style.rawValue : Style(rawValue: v as? Int ?? 0).union(style).rawValue, range: r)
            }
            let was = styleHere
            change(NSRange(location: row.start + open.location, length: end + m - open.location), to: new)
            return finish(NSRange(location: row.start + open.location + new.length, length: 0), next: was.subtracting(style))
        }
    }
    private static func heading(_ before: String) -> RichText.Block? {
        let marks = before.dropLast()
        return marks.count <= 6 && marks.allSatisfy { $0 == "#" } ? .heading(marks.count) : nil
    }

    /// A new line without sending. Lists, quotes and code go on, and an empty line ends them.
    func newLine() {
        if selectedRange().length > 0 { insertText("", replacementRange: selectedRange()) }
        let rows = rows(), here = place(selectedRange().location, in: rows), row = rows[here.line]
        var lines = rows.map(line)
        let empty = lines[here.line].text.isEmpty
        switch row.block {
        case .bullet(let depth), .number(_, let depth):
            if empty { return outdent(here) }
            let (head, rest) = RichText.split(lines[here.line].runs, at: here.offset)
            lines[here.line].runs = head
            if case .number(let n, _) = row.block { lines.insert(Line(block: .number(n + 1, depth: depth), runs: rest), at: here.line + 1) } else { lines.insert(Line(block: row.block, runs: rest), at: here.line + 1) }
            set(lines, select: Place(line: here.line + 1, offset: 0))
        case .quote where empty:
            lines[here.line].block = .text
            set(lines, select: here)
        case .code:
            let alone = here.line == 0 || lines[here.line - 1].block != .code, last = here.line == lines.count - 1 || lines[here.line + 1].block != .code
            if alone, last, CodeColors.languages.contains(lines[here.line].text.lowercased()) {
                // Someone who writes ```swift means the language, not a line of code.
                lines[here.line].runs = []
                set(lines, select: Place(line: here.line, offset: 0))
            } else if empty, last, !alone, lines[here.line - 1].text.isEmpty {
                lines[here.line].block = .text; lines.remove(at: here.line - 1)
                set(lines, select: Place(line: here.line - 1, offset: 0))
            } else { insertText("\n", replacementRange: selectedRange()) }
        case .heading:
            // The line after a heading is ordinary.
            let (head, rest) = RichText.split(lines[here.line].runs, at: here.offset)
            lines[here.line].runs = head; lines.insert(Line(runs: rest), at: here.line + 1)
            set(lines, select: Place(line: here.line + 1, offset: 0))
        default: insertText("\n", replacementRange: selectedRange())
        }
    }
    /// The insertion point is in a block of code, where Return makes a new line.
    var isInCode: Bool { row(at: selectedRange().location).block == .code }

    private func outdent(_ here: Place) {
        var lines = rich.lines
        switch lines[here.line].block {
        case .bullet(let d) where d > 0: lines[here.line].block = .bullet(depth: d - 1)
        case .number(let n, let d) where d > 0: lines[here.line].block = .number(n, depth: d - 1)
        default: lines[here.line].block = .text
        }
        set(lines, select: here)
    }
    /// Tab in a list moves the item in, and ⇧Tab out. Returns false anywhere else.
    func indent(_ by: Int) -> Bool {
        let (a, b) = ends, selected = selectedRange().length > 0
        var lines = rich.lines, inList = false
        for i in a.line...b.line {
            switch lines[i].block {
            case .bullet(let d): inList = true; lines[i].block = .bullet(depth: min(max(d + by, 0), 4))
            case .number(_, let d): inList = true; lines[i].block = .number(1, depth: min(max(d + by, 0), 4))
            default: break
            }
        }
        if inList { set(lines, select: a, selected ? b : nil) } else if by > 0, lines[a.line].block == .code, a.line == b.line { insertText("    ", replacementRange: selectedRange()); return true }
        return inList
    }
    /// An arrow past the top or bottom of everything leaves a block of code that has nothing beside it.
    func leaveCode(down: Bool) -> Bool {
        let range = selectedRange(), rows = rows(), row = down ? rows[rows.count - 1] : rows[0]
        guard range.length == 0, row.block == .code, range.location == (down ? row.end : row.start) else { return false }
        var lines = rows.map(line)
        lines.insert(Line(), at: down ? lines.count : 0)
        set(lines, select: Place(line: down ? lines.count - 1 : 0, offset: 0))
        return true
    }

    /// At the start of a line, deleting first takes away what the line is.
    private func unformat() -> Bool {
        let range = selectedRange(), rows = rows(), here = place(range.location, in: rows), row = rows[here.line]
        guard range.length == 0, !hasMarkedText(), here.offset == 0, row.block != .text else { return false }
        // A line of code or a quote joins the one above it.
        if row.stored != nil, here.line > 0, rows[here.line - 1].block == row.block { return false }
        outdent(here)
        return true
    }
    override func deleteBackward(_ sender: Any?) { if !unformat() { super.deleteBackward(sender) } }
    override func deleteWordBackward(_ sender: Any?) { if !unformat() { super.deleteWordBackward(sender) } }
    override func deleteToBeginningOfLine(_ sender: Any?) {
        let range = selectedRange(), row = row(at: range.location)
        if unformat() { return }
        guard row.mark > 0, range.length == 0, isOnFirstLine(range.location, of: row) else { return super.deleteToBeginningOfLine(sender) }
        insertText("", replacementRange: NSRange(location: row.start, length: range.location - row.start))
    }
    /// A long item wraps. Only its first line has the bullet.
    private func isOnFirstLine(_ location: Int, of row: Row) -> Bool {
        guard let manager = layoutManager, location > row.range.location else { return true }
        var line = NSRange()
        manager.lineFragmentRect(forGlyphAt: manager.glyphIndexForCharacter(at: location - 1), effectiveRange: &line)
        return manager.characterRange(forGlyphRange: line, actualGlyphRange: nil).location <= row.range.location
    }
    /// At the end of a line, deleting forward joins the next one without its bullet or number.
    private func join() -> Bool {
        let range = selectedRange(), row = row(at: range.location)
        guard range.length == 0, row.ends, range.location == row.end, case let next = self.row(at: NSMaxRange(row.whole)), next.mark > 0 else { return false }
        insertText("", replacementRange: NSRange(location: row.end, length: next.start - row.end))
        return true
    }
    override func deleteForward(_ sender: Any?) { if !join() { super.deleteForward(sender) } }
    override func deleteToEndOfParagraph(_ sender: Any?) { if !join() { super.deleteToEndOfParagraph(sender) } }
    override func moveWordLeft(_ sender: Any?) {
        let range = selectedRange(), row = row(at: range.location)
        if range.length == 0, row.mark > 0, range.location == row.start { moveLeft(sender) } else { super.moveWordLeft(sender) }
    }

    // MARK: Links

    /// The link at the insertion point, or the one thing selected.
    var linkHere: (address: String, range: NSRange)? {
        guard let t = textStorage, t.length > 0 else { return nil }
        let range = selectedRange(), row = row(at: range.location)
        for at in [range.location, range.location - 1] where at >= row.start && at < row.end {
            var whole = NSRange()
            guard let link = t.attribute(.richLink, at: at, longestEffectiveRange: &whole, in: row.range) as? String, NSMaxRange(range) <= NSMaxRange(whole) else { continue }
            return (link, whole)
        }
        return nil
    }
    /// What an address would be given to.
    var linkTarget: NSRange { linkHere?.range ?? selectedRange() }
    func setLink(_ address: String?) {
        let range = linkTarget
        let new = NSMutableAttributedString(attributedString: textStorage!.attributedSubstring(from: range)), all = NSRange(location: 0, length: new.length)
        if let address {
            if range.length == 0 { new.append(.init(string: address.hasPrefix("mailto:") ? String(address.dropFirst(7)) : address, attributes: typingAttributes)) }
            new.addAttribute(.richLink, value: address, range: NSRange(location: 0, length: new.length))
        } else { new.removeAttribute(.richLink, range: all) }
        change(range, to: new)
        finish(NSRange(location: range.location + new.length, length: 0))
    }

    // MARK: Copying and pasting

    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }
    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }

    private var selectedMarkdown: String? {
        let range = selectedRange()
        guard range.length > 0 else { return nil }
        let picked: [Line] = rows().compactMap { row in
            let part = NSIntersectionRange(range, NSRange(location: row.start, length: row.end - row.start))
            guard part.length > 0 || (row.range.location >= range.location && row.range.location < NSMaxRange(range)) else { return nil }
            // Some words out of a list or a quote are only words.
            return Line(block: range.location > row.start && row.block != .code ? .text : row.block, runs: runs(part, in: row))
        }
        // A few words out of a line of code aren't a block.
        if picked.count == 1, picked[0].block == .code, range.location > row(at: range.location).start || NSMaxRange(range) < row(at: range.location).end { return RichText(lines: [Line(runs: picked[0].runs)]).markdown }
        return RichText(lines: picked).markdown
    }
    /// A line break on its own leaves the clipboard as it was.
    override func copy(_ sender: Any?) { if let selectedMarkdown, !selectedMarkdown.isEmpty { Clipboard.copy(markdown: selectedMarkdown) } }
    override func cut(_ sender: Any?) {
        guard selectedRange().length > 0 else { return }
        copy(sender)
        insertText("", replacementRange: selectedRange())
    }
    override func paste(_ sender: Any?) { if !paste(from: Clipboard.board) { super.paste(sender) } }
    override func pasteAsRichText(_ sender: Any?) { paste(sender) }
    /// Paste and Match Style. The words as they are, symbols and all.
    override func pasteAsPlainText(_ sender: Any?) {
        guard let text = Self.words(Clipboard.board) else { return super.pasteAsPlainText(sender) }
        put(text.components(separatedBy: "\n").map { Line(runs: $0.isEmpty ? [] : [.init(text: $0)]) })
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        guard [#selector(paste(_:)), #selector(pasteAsRichText(_:)), #selector(pasteAsPlainText(_:))].contains(item.action) else { return super.validateUserInterfaceItem(item) }
        return isEditable && Clipboard.board.availableType(from: [.string, .init(CopiedText.kind)]) != nil
    }

    private static func words(_ board: NSPasteboard) -> String? {
        board.string(forType: .string)?.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").replacingOccurrences(of: "\u{2028}", with: "\n").replacingOccurrences(of: "\u{2029}", with: "\n")
    }
    func paste(from board: NSPasteboard) -> Bool {
        let code = isInCode
        if !code, let kept = board.string(forType: .init(CopiedText.kind)) { put(RichText(markdown: kept).lines); return true }
        guard let text = Self.words(board) else { return false }
        let plain = text.components(separatedBy: "\n").map { Line(runs: $0.isEmpty ? [] : [.init(text: $0)]) }
        if code { put(plain); return true }
        if selectedRange().length > 0, ends.0.line == ends.1.line, Links.isAddress(text), let address = Links.address(text) { setLink(address); return true }
        var shaped: [Line]?
        let marked = RichText(markdown: text)
        if let rich = board.data(forType: .rtf).flatMap({ NSAttributedString(rtf: $0, documentAttributes: nil) }), let lines = Self.lines(rich) {
            shaped = lines
        } else if marked.lines.contains(where: { $0.block == .code }) {
            shaped = marked.lines
        } else if CodeGuess.isCode(text) {
            shaped = Self.code(text)
        } else if marked.isFormatted { shaped = marked.lines }
        // First as it came, then as it looks. ⌘Z gives back the first.
        let old = rich.lines, spot = ends
        put(plain)
        if let shaped { put(shaped, into: old, at: spot) }
        return true
    }
    private static func code(_ text: String) -> [Line] {
        var lines = text.components(separatedBy: "\n")
        while lines.count > 1, lines.last!.allSatisfy(\.isWhitespace) { lines.removeLast() }
        while lines.count > 1, lines.first!.allSatisfy(\.isWhitespace) { lines.removeFirst() }
        return lines.map { Line(block: .code, runs: $0.isEmpty ? [] : [.init(text: $0)]) }
    }
    /// From another app. Nil when it has nothing to add to the words.
    private static func lines(_ rich: NSAttributedString) -> [Line]? {
        let s = rich.string as NSString
        guard s.length > 0, s.length <= 100_000, !s.contains("\u{FFFC}") else { return nil }
        var fixed = true
        rich.enumerateAttribute(.font, in: NSRange(location: 0, length: s.length)) { v, r, stop in
            if (v as? NSFont)?.isFixedPitch != true, s.substring(with: r).contains(where: { !$0.isWhitespace }) { fixed = false; stop.pointee = true }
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
                let font = a[.font] as? NSFont, traits = font?.fontDescriptor.symbolicTraits ?? []
                var style: Style = []
                if traits.contains(.bold) { style.insert(.bold) }
                if traits.contains(.italic) { style.insert(.italic) }
                if a[.strikethroughStyle] as? Int ?? 0 != 0 { style.insert(.strike) }
                if font?.isFixedPitch == true { style.insert(.code) }
                let link = (a[.link] as? URL)?.absoluteString ?? a[.link] as? String, text = s.substring(with: r)
                runs.append(.init(text: text, style: style, link: link.flatMap(Links.address).flatMap { RichText.isItself(text, $0) ? nil : $0 }))
            }
            out.append(Line(block: block, runs: RichText.merged(runs)))
        }
        return RichText(lines: out).isFormatted ? out : nil
    }
    private static let bullet = try! NSRegularExpression(pattern: "^\\t(•|◦|▪|‣|⁃|-|[0-9]{1,6}\\.)\\t")

    /// Puts lines where the selection is. Words join the line they land in. A list, a quote or code keeps its own lines.
    private func put(_ new: [Line], into old: [Line]? = nil, at spot: (Place, Place)? = nil) {
        guard !new.isEmpty else { return }
        var lines = old ?? rich.lines
        let (a, b) = spot ?? { () -> (Place, Place) in
            let rows = rows(), s = selectedRange()
            return (place(s.location, in: rows), place(NSMaxRange(s), in: rows))
        }()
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
        set(lines, select: end, renumber: false)
    }

    // MARK: Right-clicking

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let menu = super.menu(for: event) else { return nil }
        // The system offers fonts and page layout, which a message doesn't have.
        let unwanted: Set<String> = ["orderFrontFontPanel:", "addFontTrait:", "changeLayoutOrientation:"]
        for item in menu.items where item.submenu?.items.contains(where: { $0.action.map { unwanted.contains(NSStringFromSelector($0)) } ?? false }) == true { menu.removeItem(item) }
        let format = NSMenuItem(title: "Format", action: nil, keyEquivalent: ""), list = NSMenu(title: "Format"), on = formats
        for one in Format.allCases {
            let item = NSMenuItem(title: one.menuName, action: #selector(format(_:)), keyEquivalent: String(one.key.0))
            var keys: NSEvent.ModifierFlags = .command
            if one.key.shift { keys.insert(.shift) }
            if one.key.option { keys.insert(.option) }
            item.keyEquivalentModifierMask = keys
            item.target = self; item.representedObject = one.rawValue; item.state = on.contains(one) ? .on : .off
            if one == .bullets || one == .code { list.addItem(.separator()) }
            list.addItem(item)
        }
        format.submenu = list
        let paste = menu.items.firstIndex { $0.action == #selector(NSText.paste(_:)) }
        menu.insertItem(format, at: paste.map { $0 + 1 } ?? 0)
        return menu
    }
    @objc private func format(_ sender: NSMenuItem) { if let one = (sender.representedObject as? String).flatMap(Format.init) { apply(one) } }
}
#endif
