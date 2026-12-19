#if os(macOS)
import AppKit
import SwiftUI

/// Draws formatting as it's typed, and the symbols step aside. Everything else is the system's own text view: undo,
/// dictation, spelling, emoji, input methods, VoiceOver and the arrow keys.
/// What the symbols mean is in `Typing`, which the iPhone shares.
class RichTextView: NSTextView, NSTextStorageDelegate {
    typealias Style = RichText.Style
    typealias Line = RichText.Line
    private typealias Row = Typing.Row
    private typealias Place = Typing.Place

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

    private func row(at location: Int) -> Row { Typing.row(at: location, in: textStorage!, tail: tail) }
    /// Kept until the text changes.
    private var known: [Row]?
    private func rows() -> [Row] {
        if let known { return known }
        if textStorage!.delegate !== self { textStorage!.delegate = self }
        let out = Typing.rows(textStorage!, tail: tail)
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

    private func line(_ row: Row) -> Line { Typing.line(row, in: textStorage!) }

    var rich: RichText { RichText(lines: rows().map(line)) }
    /// As it's saved and sent. Nothing, when only a bullet or an empty block is there.
    var markdown: String {
        let rich = rich
        return rich.lines.allSatisfy(\.text.isEmpty) ? String(repeating: "\n", count: rich.isFormatted ? 0 : rich.lines.count - 1) : rich.markdown(reusing: &written)
    }

    /// Shows something else. There is nothing to undo into.
    func show(_ markdown: String) {
        let lines = RichText(markdown: markdown).lines
        tail = Typing.stored(lines.last!.block)
        changing = true
        textStorage!.setAttributedString(Typing.attributed(lines, ends: false))
        changing = false
        dress(all: true)
        setSelectedRange(NSRange(location: (string as NSString).length, length: 0))
        settle(again: true)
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
        let here = Typing.here(at, row: row, in: t), style = chosen ?? here.style, link = here.link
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

    private func location(_ place: Place) -> Int { Typing.location(place, in: rows()) }
    private var ends: (Place, Place) { Typing.ends(selectedRange(), in: rows()) }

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
        if let new = Typing.difference(lines, from: rows(), of: textStorage!, renumber: renumber) {
            change(new.range, to: new.new, tail: new.reachesEnd ? .some(Typing.stored(new.last)) : nil, alone: alone)
        }
        let from = location(a), to = b.map(location) ?? from
        finish(NSRange(location: from, length: max(0, to - from)))
        scrollRangeToVisible(selectedRange())
    }

    /// The formatting at the insertion point, or shared by everything selected.
    var formats: Set<Format> {
        let (a, b) = ends
        return Typing.formats(styleHere, isLink: linkHere != nil, blocks: rows()[a.line...b.line].map(\.block))
    }
    private var styleHere: Style {
        let range = selectedRange()
        return range.length > 0 ? Typing.style(range, in: rows(), of: textStorage!) : Style(rawValue: typingAttributes[.richStyle] as? Int ?? 0)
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
        let new = Typing.toggled(style, on: on, range, in: textStorage!)
        change(range, to: new); finish(range)
    }

    private func toggle(_ format: Format, _ ends: (Place, Place)) {
        let (a, b) = ends, selected = selectedRange().length > 0
        set(Typing.toggled(format, rich.lines, a, b), select: a, selected ? b : nil)
    }

    // MARK: Typing

    override func insertText(_ text: Any, replacementRange: NSRange) {
        let typed = (text as? NSAttributedString)?.string ?? text as? String ?? ""
        super.insertText(text, replacementRange: replacementRange)
        // An input method is still deciding what the letters are.
        guard !changing, !hasMarkedText(), typed.count == 1, selectedRange().length == 0 else { return }
        shape(after: typed)
    }

    private func shape(after typed: String) {
        switch Typing.shape(after: typed, at: selectedRange().location, in: rows(), of: textStorage!, style: styleHere) {
        case .lines(let lines, let place): set(lines, select: place, renumber: false)
        case .words(let range, let new, let next):
            change(range, to: new)
            finish(NSRange(location: range.location + new.length, length: 0), next: next)
        case nil: break
        }
    }

    /// A new line without sending. Lists, quotes and code go on, and an empty line ends them.
    func newLine() {
        if selectedRange().length > 0 { insertText("", replacementRange: selectedRange()) }
        let rows = rows()
        if let (lines, place) = Typing.newLine(rows.map(line), at: Typing.place(selectedRange().location, in: rows)) { set(lines, select: place) } else { insertText("\n", replacementRange: selectedRange()) }
    }
    /// The insertion point is in a block of code, where Return makes a new line.
    var isInCode: Bool { row(at: selectedRange().location).block == .code }

    /// Tab in a list moves the item in, and ⇧Tab out. Returns false anywhere else.
    func indent(_ by: Int) -> Bool {
        let (a, b) = ends, selected = selectedRange().length > 0, lines = rich.lines
        if let moved = Typing.indented(lines, a, b, by: by) { set(moved, select: a, selected ? b : nil); return true }
        guard by > 0, lines[a.line].block == .code, a.line == b.line else { return false }
        insertText("    ", replacementRange: selectedRange())
        return true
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
        guard !hasMarkedText(), let here = Typing.unformats(selectedRange(), in: rows()) else { return false }
        set(Typing.outdented(rich.lines, here.line), select: here)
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
        let range = selectedRange()
        return Typing.link(range, row: row(at: range.location), in: textStorage!)
    }
    /// What an address would be given to.
    var linkTarget: NSRange { linkHere?.range ?? selectedRange() }
    func setLink(_ address: String?) {
        let range = linkTarget, new = Typing.linked(address, range, in: textStorage!, style: typingAttributes)
        change(range, to: new)
        finish(NSRange(location: range.location + new.length, length: 0))
    }

    // MARK: Copying and pasting

    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }
    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }

    private var selectedMarkdown: String? {
        let range = selectedRange()
        guard range.length > 0 else { return nil }
        return Typing.copied(rows(), of: textStorage!) { row in
            let part = NSIntersectionRange(range, NSRange(location: row.start, length: row.end - row.start))
            if part.length > 0 { return part }
            return row.range.location >= range.location && row.range.location < NSMaxRange(range) ? NSRange(location: row.start, length: 0) : nil
        }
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
        put(Typing.plain(text))
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        guard [#selector(paste(_:)), #selector(pasteAsRichText(_:)), #selector(pasteAsPlainText(_:))].contains(item.action) else { return super.validateUserInterfaceItem(item) }
        return isEditable && Clipboard.board.availableType(from: [.string, .init(CopiedText.kind)]) != nil
    }

    private static func words(_ board: NSPasteboard) -> String? {
        board.string(forType: .string).map(Typing.words)
    }
    func paste(from board: NSPasteboard) -> Bool {
        let code = isInCode
        if !code, let kept = board.string(forType: .init(CopiedText.kind)) { put(RichText(markdown: kept).lines); return true }
        guard let text = Self.words(board) else { return false }
        let plain = Typing.plain(text)
        if code { put(plain); return true }
        if selectedRange().length > 0, ends.0.line == ends.1.line, Links.isAddress(text), let address = Links.address(text) { setLink(address); return true }
        let shaped = Typing.shaped(text, rtf: board.data(forType: .rtf).flatMap { NSAttributedString(rtf: $0, documentAttributes: nil) })
        // First as it came, then as it looks. ⌘Z gives back the first.
        let old = rich.lines, spot = ends
        put(plain)
        if let shaped { put(shaped, into: old, at: spot) }
        return true
    }
    /// Puts lines where the selection is. Words join the line they land in. A list, a quote or code keeps its own lines.
    private func put(_ new: [Line], into old: [Line]? = nil, at spot: (Place, Place)? = nil) {
        guard !new.isEmpty else { return }
        let (a, b) = spot ?? { () -> (Place, Place) in
            let rows = rows(), s = selectedRange()
            return (Typing.place(s.location, in: rows), Typing.place(NSMaxRange(s), in: rows))
        }()
        let (lines, end) = Typing.put(new, into: old ?? rich.lines, a, b)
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
