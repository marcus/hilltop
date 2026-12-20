import SwiftUI
#if os(macOS)
import AppKit
typealias WritingFont = NSFont
typealias WritingColor = NSColor
#else
import UIKit
typealias WritingFont = UIFont
typealias WritingColor = UIColor
#endif

/// How words look while they're being written: as in the message they become. What they are comes from `Typing`.
@MainActor struct WritingLook {
    struct Fonts {
        var message, name, heading, code, codeBold, quoteMark: WritingFont
        /// How much larger than usual the text is, for the room beside it.
        var scale: CGFloat = 1
        /// What a number with two digits or more needs for each of the others, where the usual room has none to spare.
        var digit: CGFloat = 0
    }
    var theme: Theme
    var fonts: Fonts

    private static let ours: [NSAttributedString.Key] = [.richStyle, .richLink, .richBlock, .font, .foregroundColor, .backgroundColor, .strikethroughStyle, .paragraphStyle]
    private static let swapped = NSAttributedString.Key("NSOriginalFont")

    func attributes(_ style: RichText.Style, link: String?, row: Typing.Row, paragraph: NSParagraphStyle, isMark: Bool = false) -> [NSAttributedString.Key: Any] {
        let code = row.block == .code, style = code || isMark ? [] : style, link = code || isMark ? nil : link
        var font = fonts.message, color = theme.ink, out: [NSAttributedString.Key: Any] = [.paragraphStyle: paragraph]
        if case .heading = row.block { font = fonts.heading }
        if code || style.contains(.code) { font = style.contains(.bold) ? fonts.codeBold : fonts.code } else if style.contains(.bold), row.stored ?? 0 < 10 { font = fonts.name }
        if style.contains(.italic) { font = Self.italic(font) }
        if isMark || row.block == .quote { color = theme.secondary }
        if link != nil { color = theme.accent }
        out[.font] = font; out[.foregroundColor] = WritingColor(Color(color))
        if style.contains(.code) { out[.backgroundColor] = WritingColor(Color(theme.code)) }
        if style.contains(.strike) { out[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        if !style.isEmpty { out[.richStyle] = style.rawValue }
        if let link { out[.richLink] = link }
        if let stored = row.stored { out[.richBlock] = stored }
        return out
    }
    private static func italic(_ font: WritingFont) -> WritingFont {
        #if os(macOS)
        NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
        #else
        font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(.traitItalic)).map { UIFont(descriptor: $0, size: 0) } ?? font
        #endif
    }

    private static var paragraphs: [String: NSParagraphStyle] = [:]
    /// `i` is the row's place in `rows`. The first and last line of a block of code leave room for its background.
    func paragraph(_ i: Int, in rows: [Typing.Row]) -> NSParagraphStyle {
        let row = rows[i], first = i == 0 || rows[i - 1].block != row.block, last = i == rows.count - 1 || rows[i + 1].block != row.block, scale = fonts.scale
        let digits = if case .number(let n, _) = row.block { String(n).count } else { 1 }
        let block = if case .number(_, let depth) = row.block { RichText.Block.number(digits, depth: depth) } else { row.block }, key = "\(block)\(first)\(last)\(scale)"
        if let made = Self.paragraphs[key] { return made }
        let p = NSMutableParagraphStyle()
        defer { Self.paragraphs[key] = p }
        #if os(macOS)
        p.lineSpacing = theme.type.lineSpacing
        #else
        p.lineSpacing = 3
        #endif
        switch row.block {
        case .bullet(let depth), .number(_, let depth):
            // As wide as in the message, so nothing moves when it's sent.
            let step = 16 * scale, indent = CGFloat(depth) * step, mark: CGFloat = if case .bullet = row.block { step } else { (24 + CGFloat(digits - 1) * fonts.digit) * scale }
            p.tabStops = (0..<depth).map { NSTextTab(textAlignment: .left, location: CGFloat($0 + 1) * step) } + [NSTextTab(textAlignment: .left, location: indent + mark)]
            p.headIndent = indent + mark
        case .quote: p.firstLineHeadIndent = 16 * scale; p.headIndent = 16 * scale
        case .code:
            p.firstLineHeadIndent = 14; p.headIndent = 14; p.tailIndent = -14; p.lineSpacing = 2
            // Room for the background to stand clear of the words on either side.
            p.paragraphSpacingBefore = first ? 12 : 0; p.paragraphSpacing = last ? 10 : 0
            p.defaultTabInterval = 28 * scale
        default: break
        }
        return p
    }

    /// Makes every line in the range look like what `text` says it is, and the ones beside it, which may now begin or end a block.
    func dress(_ t: NSTextStorage, as text: NSAttributedString, _ rows: [Typing.Row], in changed: NSRange) {
        let first = max(0, (rows.firstIndex { NSMaxRange($0.whole) >= changed.location } ?? 0) - 1), last = min(rows.count - 1, (rows.lastIndex { $0.range.location <= NSMaxRange(changed) } ?? 0) + 1)
        t.beginEditing()
        for i in first...max(first, last) where rows[i].whole.length > 0 {
            let row = rows[i], style = paragraph(i, in: rows)
            text.enumerateAttributes(in: row.whole) { a, run, _ in
                for isMark in [true, false] {
                    let part = NSIntersectionRange(run, isMark ? NSRange(location: row.range.location, length: row.mark) : NSRange(location: row.start, length: NSMaxRange(row.whole) - row.start))
                    guard part.length > 0 else { continue }
                    let want = attributes(.init(rawValue: a[.richStyle] as? Int ?? 0), link: a[.richLink] as? String, row: row, paragraph: style, isMark: isMark)
                    t.enumerateAttributes(in: part) { now, part, _ in
                        // A letter the font lacks is drawn with another, and the system keeps note of the one it was meant to have.
                        var has = now.filter { Self.ours.contains($0.key) }
                        if let meant = now[Self.swapped] { has[.font] = meant }
                        guard !(has as NSDictionary).isEqual(want as NSDictionary) else { return }
                        t.setAttributes(now.filter { !Self.ours.contains($0.key) && $0.key != Self.swapped }.merging(want) { $1 }, range: part)
                    }
                }
            }
        }
        t.endEditing()
    }
}
