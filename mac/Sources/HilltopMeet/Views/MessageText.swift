import SwiftUI

/// What someone wrote, laid out as paragraphs, quotes, lists, tables and code.
struct MessageText: View {
    @Environment(\.theme) private var theme
    let text: String
    let names: [String]

    #if os(macOS)
    private var scale: CGFloat { theme.type.scale }
    #else
    @ScaledMetric private var scale: CGFloat = 1
    #endif

    var body: some View {
        let blocks = MessageBlock.parse(text)
        Group {
            if MessageBlock.areDrawn(blocks) { drawn(blocks) } else { Text(text).fixedSize(horizontal: false, vertical: true).isSpot(block: 0) }
        }
        .font(theme.type.message).foregroundStyle(Color(theme.ink)).textSelection(.enabled)
        .environment(\.openURL, OpenURLAction { Links.opens($0) ? .systemAction : .discarded })
    }

    private func drawn(_ blocks: [MessageBlock]) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { i, block in
                Group { switch block {
                case .heading(let t): Words(text: t, names: names).font(theme.type.heading)
                case .paragraph(let t): Words(text: t, names: names)
                case .quote(let t):
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        Text("“").font(theme.type.panelTitle).frame(minWidth: 16 * scale, alignment: .leading).accessibilityHidden(true)
                        Words(text: t, names: names)
                    }.foregroundStyle(Color(theme.secondary))
                case .list(let items):
                    let widest = items.map(\.marker.count).max() ?? 1
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(items.enumerated()), id: \.offset) { n, item in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(item.marker).monospacedDigit().foregroundStyle(Color(theme.secondary)).frame(width: CGFloat(widest) * 9 * scale, alignment: .trailing)
                                Words(text: item.text, names: names)
                            }.padding(.leading, CGFloat(item.depth) * 16 * scale).isSpot(block: i, item: n)
                        }
                    }
                case .code(let code, let language): CodeBlock(code: code, language: language)
                case .table(let table) where table.cells > MessageBlock.mostCells: CodeBlock(code: table.typed, language: "text")
                case .table(let table): MessageTable(table: table, names: names)
                } }.isSpot(block: i)
            }
        }
    }
}

/// A line or a paragraph, with its formatting, mentions and links.
struct Words: View {
    @Environment(\.theme) private var theme
    let text: String
    let names: [String]
    /// What is bold has this color.
    var strong: Color?
    /// Something that follows the last word.
    var ends: Text?

    var body: some View {
        let words = shown
        let links = words.runs[\.link].compactMap { link, range in link.map { (String(words[range].characters), Links.shown($0)) } }
        // Where each link goes, unless the words already say so.
        let places = links.filter { $0.0 != $0.1 }.map { links.count == 1 ? $0.1 : "\($0.0): \($0.1)" }.joined(separator: "\n")
        #if os(macOS)
        let spacing = theme.type.lineSpacing
        #else
        let spacing: CGFloat = 3
        #endif
        (ends.map { Text("\(Text(words))\($0)") } ?? Text(words)).lineSpacing(spacing).fixedSize(horizontal: false, vertical: true).modifier(Tip(text: places))
    }

    private var shown: AttributedString {
        let source = MessageBlock.inline(text)
        var s = AttributedString()
        // A link is one thing, however many styles its words have.
        for (link, range) in source.runs[\.link] {
            let opens = link.map(Links.opens) ?? false
            for run in source[range].runs {
                var part = AttributedString(source[run.range])
                if run.inlinePresentationIntent?.contains(.code) == true { part.font = theme.type.code; part.backgroundColor = Color(theme.code) }
                if let strong, run.inlinePresentationIntent?.contains(.stronglyEmphasized) == true { part.foregroundColor = strong }
                if opens { part.foregroundColor = Color(theme.accent) } else { part.link = nil }
                s += part
            }
            // Words that name one place and go to another say where they really go.
            if opens, let link, let real = Links.differs(words: String(source[range].characters), url: link) { s += AttributedString(" (\(real))") }
        }
        for r in s.mentions(of: names) { s[r].foregroundColor = Color(theme.accent); s[r].font = theme.type.name }
        return s
    }
}

extension AttributedString {
    /// Where these words name someone, by the command's rules: nothing in code, and nothing in a longer word such as an address.
    func mentions(of names: [String]) -> [Range<Index>] {
        func isWord(_ c: Character) -> Bool { c.isLetter || c.isNumber }
        var out: [Range<Index>] = []
        for run in runs where run.inlinePresentationIntent?.contains(.code) != true {
            var before: Character?
            for i in characters[run.range].indices {
                defer { before = characters[i] }
                guard characters[i] == "@", before.map(isWord) != true else { continue }
                let rest = self[i..<run.range.upperBound]
                // The longest name wins.
                let found = names.compactMap { $0.isEmpty ? nil : rest.range(of: "@\($0)", options: [.caseInsensitive, .anchored]) }
                    .filter { $0.upperBound == rest.endIndex || !isWord(characters[$0.upperBound]) }
                if let r = found.max(by: { $0.upperBound < $1.upperBound }) { out.append(r) }
            }
        }
        return out
    }
}

private struct Tip: ViewModifier {
    let text: String
    @ViewBuilder func body(content: Content) -> some View { if text.isEmpty { content } else { content.help(text) } }
}

/// Rows and columns, with a line under each row. One that's too wide scrolls sideways.
struct MessageTable: View {
    @Environment(\.theme) private var theme
    let table: MessageBlock.Table
    let names: [String]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            grid(nil).fixedSize()
            if table.header.count <= 4 { grid(nil) } else { ScrollView(.horizontal, showsIndicators: false) { grid(200) } }
        }
        .padding(.vertical, 5)
    }

    private func grid(_ widest: CGFloat?) -> some View {
        Grid(alignment: .topLeading, horizontalSpacing: 20, verticalSpacing: 6) {
            row(table.header, widest).font(theme.type.name)
            ForEach(atOnce: table.rows) { cells in
                Rectangle().fill(Color(theme.divider)).frame(height: 1).gridCellUnsizedAxes(.horizontal)
                row(cells, widest)
            }
        }
    }
    private func row(_ cells: [String], _ widest: CGFloat?) -> some View {
        GridRow {
            ForEach(atOnce: cells.enumerated()) { i, cell in
                Words(text: cell, names: names)
                    .multilineTextAlignment(table.edges[i] == .trailing ? .trailing : table.edges[i] == .center ? .center : .leading)
                    .frame(maxWidth: widest, alignment: .leading)
                    .gridColumnAlignment(table.edges[i] == .trailing ? .trailing : table.edges[i] == .center ? .center : .leading)
            }
        }
    }
}
