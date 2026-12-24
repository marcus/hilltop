import Foundation

/// What is being written on an iPhone, with its formatting.
///
/// iOS changes the words in many ways: keys, swiping, dictation, autocorrect, an input method, a drop. Some of them drop the
/// formatting, and none say all of what they did. So after each change this compares the words with the ones it knew, and
/// gives what is new its formatting. It changes the words itself only for symbols that step aside, a new line and the
/// buttons. The text view then shows what this says. `Typing` has the rules, and the Mac follows the same ones.
struct Written {
    typealias Style = RichText.Style
    typealias Line = RichText.Line
    typealias Place = Typing.Place

    /// Only what the words are: `richStyle`, `richLink` and `richBlock`.
    private(set) var text = NSAttributedString()
    /// What the last line is while it's empty.
    private(set) var tail: Int?
    private(set) var selection = NSRange(location: 0, length: 0)
    /// What the next letter will be, when that isn't the same as the one before it.
    private(set) var chosen: Style?
    private(set) var rows = Typing.rows(NSAttributedString(), tail: nil)
    /// What has changed since the text view last showed it.
    private(set) var edited: NSRange?
    private var known: [Line: String] = [:]

    var lines: [Line] { rows.map { Typing.line($0, in: text) } }
    mutating func markdown() -> String { Typing.markdown(lines, reusing: &known) }
    private var row: Typing.Row { rows[Typing.place(selection.location, in: rows).line] }
    /// The insertion point is in a block of code.
    var isInCode: Bool { row.block == .code }
    /// A list, a quote, code or a heading says what a new line is.
    var isInBlock: Bool { row.block != .text }
    /// What the next letter will be.
    var next: (style: Style, link: String?) { let here = Typing.here(selection, row: row, in: text); return (chosen ?? here.style, here.link) }
    private var style: Style { selection.length > 0 ? Typing.style(selection, in: rows, of: text) : next.style }
    /// The formatting at the insertion point, or shared by everything selected.
    var formats: Set<Format> {
        let (a, b) = Typing.ends(selection, in: rows)
        return Typing.formats(style, isLink: linkHere != nil, blocks: rows[a.line...b.line].map(\.block))
    }
    /// The text view shows it now. Returns the range that changed.
    mutating func shown() -> NSRange? { defer { edited = nil }; return edited }

    /// Shows something else. There is nothing to undo into.
    /// Writing goes on at the end, or at the end of this line.
    mutating func show(_ markdown: String, at line: Int? = nil) {
        let lines = RichText(markdown: markdown).lines
        keep(Typing.attributed(lines, ends: false), tail: Typing.stored(lines.last!.block))
        selection = NSRange(location: line.flatMap { rows.indices.contains($0) ? rows[$0].end : nil } ?? text.length, length: 0); chosen = nil
        past = []; future = []; going = nil; edited = NSRange(location: 0, length: text.length)
    }

    // MARK: What iOS did

    /// The words are these now, and the insertion point is there.
    mutating func took(_ words: String, selection at: NSRange) {
        let old = text.string as NSString, new = words as NSString
        guard !old.isEqual(to: words) else { return moved(to: at) }
        let (gone, added) = Self.difference(old, new, at: at, selected: selection), next = next, line = rows[Typing.place(gone.location, in: rows).line]
        let typed = selection == gone ? new.substring(with: added) : ""
        // Correcting the word before leaves a button that was just tapped as it is.
        let corrects = selection.length == 0 && gone != selection && (added.length > 0 ? NSMaxRange(gone) <= selection.location : NSMaxRange(gone) < selection.location), kept = corrects ? chosen : nil

        // Return in a list or a heading, from a key that didn't ask first.
        if typed == "\n", Typing.newLine(lines, at: Typing.place(gone.location, in: rows)) != nil { return newLine() }
        var over = gone
        if added.length == 0 {
            // Deleting reached a bullet or a number, which is one thing.
            if gone.location > line.range.location, gone.location < line.start {
                if NSMaxRange(gone) <= line.start { selection = NSRange(location: line.start, length: 0); return unformat() }
                over = NSRange(location: line.start, length: NSMaxRange(gone) - line.start)
            }
            // The line after it joins this one without its own.
            if let joins = rows.first(where: { $0.mark > 0 && $0.range.location == NSMaxRange(over) }), over.location > line.range.location { over.length += joins.mark }
        }
        var came = new.substring(with: added)
        // Code means what it says. The keyboard's own quotes and dashes don't work in it.
        if line.block == .code || Typing.here(gone, row: line, in: text).style.contains(.code) { came = Self.straight(came, for: old.substring(with: gone)) }
        step(added.length == 0 ? .taking : .adding, gone, came)

        // New letters are what the next one was going to be. Others in place of old ones, as from autocorrect, are what those were.
        let here = gone == selection ? next : Typing.here(gone, row: line, in: text)
        let reaches = NSMaxRange(gone) >= rows.last!.range.location
        // Deleting all of it starts over. Deleting its last letter doesn't.
        let before = gone.length > 1 && gone.length == old.length ? nil : line.stored
        replace(over, with: Self.words(came, here.style, link: here.link, in: line), tail: reaches ? before : tail)
        let moved = over.location - gone.location + (came as NSString).length - added.length
        selection = NSRange(location: min(max(0, at.location + (at.location >= NSMaxRange(added) ? moved : 0)), text.length), length: at.length)
        if NSMaxRange(selection) > text.length { selection.length = 0 }
        land(selection)
        chosen = kept; going?.end = selection.location

        guard typed.count == 1, at.length == 0 else { return }
        switch Typing.shape(after: typed, at: selection.location, in: rows, of: text, style: self.next.style) {
        case .lines(let lines, let place): set(lines, select: place, renumber: false)
        case .words(let range, let new, let next):
            step(); replace(range, with: new, tail: tail)
            selection = NSRange(location: range.location + new.length, length: 0); chosen = next
        case nil: break
        }
    }

    /// The insertion point is somewhere else. It may have to go further, over a bullet.
    mutating func moved(to want: NSRange) {
        guard want != selection, NSMaxRange(want) <= text.length else { return }
        let lands = Typing.landing(want, from: selection, row: rows[Typing.place(want.location, in: rows).line])
        guard lands != selection else { return }
        selection = lands; chosen = nil; going = nil
    }

    /// With the line above gone, the insertion point would be in front of a bullet.
    private mutating func land(_ at: NSRange) { selection = Typing.landing(at, from: at, row: rows[Typing.place(at.location, in: rows).line]) }

    /// What was there and what came in its place. What was selected is what went, also when the same letter came back.
    /// Otherwise the insertion point tells where, when a letter was typed beside the same one.
    private static func difference(_ old: NSString, _ new: NSString, at: NSRange, selected: NSRange) -> (NSRange, NSRange) {
        let rest = old.length - NSMaxRange(selected), came = new.length - rest - selected.location
        if selected.length > 0, came >= 0, new.substring(to: selected.location) == old.substring(to: selected.location), new.substring(from: new.length - rest) == old.substring(from: NSMaxRange(selected)) {
            return (selected, NSRange(location: selected.location, length: came))
        }
        let most = min(old.length, new.length), after = min(most, max(0, new.length - NSMaxRange(at)))
        var head = 0, foot = 0
        func sameEnd() -> Bool { old.character(at: old.length - 1 - foot) == new.character(at: new.length - 1 - foot) }
        while foot < after, sameEnd() { foot += 1 }
        while head < most - foot, old.character(at: head) == new.character(at: head) { head += 1 }
        while head + foot < most, sameEnd() { foot += 1 }
        // Never through the middle of an emoji.
        if head > 0, UTF16.isLeadSurrogate(new.character(at: head - 1)) { head -= 1 }
        if foot > 0, UTF16.isTrailSurrogate(new.character(at: new.length - foot)) { foot -= 1 }
        return (NSRange(location: head, length: old.length - foot - head), NSRange(location: head, length: new.length - foot - head))
    }
    private static func straight(_ came: String, for gone: String) -> String {
        if gone == "-", came == "—" || came == "–" { return "--" }
        guard came.count == 1 else { return came }
        return switch came { case "“", "”", "„": "\""; case "‘", "’", "‚": "'"; default: came }
    }

    // MARK: Changing it

    private mutating func keep(_ text: NSAttributedString, tail: Int?) { self.text = text; self.tail = tail; rows = Typing.rows(text, tail: tail) }
    private static func words(_ words: String, _ style: Style, link: String? = nil, in line: Typing.Row) -> NSAttributedString {
        var a: [NSAttributedString.Key: Any] = [:]
        if !style.isEmpty { a[.richStyle] = style.rawValue }
        if let link { a[.richLink] = link }
        if let stored = line.stored { a[.richBlock] = stored }
        return NSAttributedString(string: words, attributes: a)
    }
    /// What each line is follows from its first letter. A bullet has no formatting of its own, and code none at all.
    private mutating func replace(_ range: NSRange, with new: NSAttributedString, tail: Int?) {
        let all = NSMutableAttributedString(attributedString: text)
        all.replaceCharacters(in: range, with: new)
        let end = range.location + new.length, rows = Typing.rows(all, tail: tail)
        for row in rows where NSMaxRange(row.whole) >= range.location && row.range.location <= end && row.whole.length > 0 {
            if let stored = row.stored { all.addAttribute(.richBlock, value: stored, range: row.whole) } else { all.removeAttribute(.richBlock, range: row.whole) }
            let bare = row.block == .code ? row.whole : NSRange(location: row.range.location, length: row.mark)
            if bare.length > 0 { all.removeAttribute(.richStyle, range: bare); all.removeAttribute(.richLink, range: bare) }
        }
        edited = edited == nil ? NSRange(location: range.location, length: new.length) : NSRange(location: 0, length: all.length)
        keep(all, tail: rows.last!.range.length == 0 ? tail : nil)
    }
    /// Replaces the lines that differ.
    private mutating func set(_ lines: [Line], select a: Place, _ b: Place? = nil, renumber: Bool = true) {
        if let new = Typing.difference(lines, from: rows, of: text, renumber: renumber) {
            step()
            replace(new.range, with: new.new, tail: new.reachesEnd ? Typing.stored(new.last) : tail)
        }
        let from = Typing.location(a, in: rows), to = b.map { Typing.location($0, in: rows) } ?? from
        selection = NSRange(location: from, length: max(0, to - from)); chosen = nil
    }

    mutating func apply(_ format: Format) {
        let (a, b) = Typing.ends(selection, in: rows)
        switch format {
        case .bold: toggle(.bold)
        case .italic: toggle(.italic)
        case .strikethrough: toggle(.strike)
        case .code where a.line == b.line && !isInCode: toggle(.code)
        case .code, .codeBlock, .bullets, .numbers, .quote:
            let selected = selection.length > 0, was = chosen
            set(Typing.toggled(format == .code ? .codeBlock : format, lines, a, b), select: a, selected ? b : nil)
            // Bold that was just turned on stays on when a list is started.
            if !selected, !isInCode { chosen = was }
        // That one needs an address first.
        case .link: break
        }
    }
    private mutating func toggle(_ style: Style) {
        let was = self.style, on = !was.contains(style)
        // Code has no bold in it.
        if selection.length == 0, isInCode { return }
        guard selection.length > 0 else { chosen = on ? was.union(style) : was.subtracting(style); going = nil; return }
        let range = selection
        step(); replace(range, with: Typing.toggled(style, on: on, range, in: text), tail: tail); selection = range
    }

    /// A new line without sending.
    mutating func newLine() {
        if selection.length > 0 { insert("") }
        let here = Typing.place(selection.location, in: rows)
        if let (lines, place) = Typing.newLine(lines, at: here) { set(lines, select: place) } else { insert("\n") }
    }
    /// Deletes back over a bullet or the start of a quote, if that is where the insertion point is.
    mutating func unformats() -> Bool {
        guard Typing.unformats(selection, in: rows) != nil else { return false }
        unformat()
        return true
    }
    private mutating func unformat() { let here = Typing.place(selection.location, in: rows); set(Typing.outdented(lines, here.line), select: Place(line: here.line, offset: 0)) }
    mutating func indent(_ by: Int) -> Bool {
        let (a, b) = Typing.ends(selection, in: rows)
        if let moved = Typing.indented(lines, a, b, by: by) { set(moved, select: a, selection.length > 0 ? b : nil); return true }
        guard by > 0, rows[a.line].block == .code, a.line == b.line else { return false }
        insert("    ")
        return true
    }

    /// Puts words where the selection is, or in place of others, as a step of their own.
    mutating func insert(_ words: String, over range: NSRange? = nil) {
        let range = range ?? selection, line = rows[Typing.place(range.location, in: rows).line], style = range == selection ? next.style : Typing.here(range, row: line, in: text).style
        step(); replace(range, with: Self.words(words, style, in: line), tail: NSMaxRange(range) >= rows.last!.range.location ? line.stored : tail)
        land(NSRange(location: range.location + (words as NSString).length, length: 0)); chosen = nil
    }

    // MARK: Links

    var linkHere: (address: String, range: NSRange)? { Typing.link(selection, row: row, in: text) }
    /// What an address would be given to.
    var linkTarget: NSRange { linkHere?.range ?? selection }
    mutating func setLink(_ address: String?) {
        let range = linkTarget, style = next.style
        let new = Typing.linked(address, range, in: text, style: style.isEmpty ? [:] : [.richStyle: style.rawValue])
        step(); replace(range, with: new, tail: tail)
        land(NSRange(location: range.location + new.length, length: 0)); chosen = nil
    }

    // MARK: Copying and pasting

    var selectedMarkdown: String {
        Typing.copied(rows, of: text) { row in
            let part = NSIntersectionRange(selection, NSRange(location: row.start, length: row.end - row.start))
            if part.length > 0 { return part }
            return row.range.location >= selection.location && row.range.location < NSMaxRange(selection) ? NSRange(location: row.start, length: 0) : nil
        }
    }
    /// The words as they are, symbols and all.
    mutating func paste(plain words: String) { put(Typing.plain(Typing.words(words))) }
    /// `kept` is a message copied in Hilltop, and `rtf` the same words from an app that has formatting.
    mutating func paste(_ words: String, kept: String? = nil, rtf: NSAttributedString? = nil) {
        if !isInCode, let kept { return put(RichText(markdown: kept).lines) }
        let words = Typing.words(words), (a, b) = Typing.ends(selection, in: rows)
        if isInCode { return put(Typing.plain(words)) }
        if selection.length > 0, a.line == b.line, Links.isAddress(words), let address = Links.address(words) { return setLink(address) }
        // First as it came, then as it looks. Undo gives back the first.
        let old = lines, spot = spot
        put(Typing.plain(words))
        if let shaped = Typing.shaped(words, rtf: rtf) { put(shaped, into: old, at: spot) }
    }
    private var spot: (Place, Place) { (Typing.place(selection.location, in: rows), Typing.place(NSMaxRange(selection), in: rows)) }
    private mutating func put(_ new: [Line], into old: [Line]? = nil, at: (Place, Place)? = nil) {
        guard !new.isEmpty else { return }
        let (a, b) = at ?? spot, (lines, end) = Typing.put(new, into: old ?? lines, a, b)
        set(lines, select: end, renumber: false)
    }

    // MARK: Undoing

    private struct Moment { let text: NSAttributedString, tail: Int?, selection: NSRange, chosen: Style? }
    private enum Kind { case adding, taking }
    private var past: [Moment] = [], future: [Moment] = []
    /// What is being typed or deleted without a pause for anything else, which is one step.
    private var going: (kind: Kind, end: Int)?
    private var now: Moment { Moment(text: text, tail: tail, selection: selection, chosen: chosen) }
    var canUndo: Bool { !past.isEmpty }
    var canRedo: Bool { !future.isEmpty }

    private mutating func step() { past.append(now); if past.count > 200 { past.removeFirst() }; future = []; going = nil }
    private mutating func step(_ kind: Kind, _ gone: NSRange, _ came: String) {
        // Typing goes on from where it was. So does autocorrect, which changes the word just written.
        let goesOn = going.map { $0.kind == kind && selection == NSRange(location: $0.end, length: 0) && NSMaxRange(gone) <= $0.end } ?? false
        if !goesOn || came.contains("\n") { step() }
        going = (kind, gone.location)
    }
    mutating func undo() { if let last = past.popLast() { future.append(now); restore(last) } }
    mutating func redo() { if let next = future.popLast() { past.append(now); restore(next) } }
    private mutating func restore(_ moment: Moment) {
        keep(moment.text, tail: moment.tail); selection = moment.selection; chosen = moment.chosen
        going = nil; edited = NSRange(location: 0, length: text.length)
    }
}
