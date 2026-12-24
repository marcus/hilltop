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
            // As it was written, when drawing all of it would hold up the app.
            if blocks.reduce(0, { $0 + $1.pieces }) > MessageBlock.mostPieces { Text(text).fixedSize(horizontal: false, vertical: true) } else { drawn(blocks) }
        }
        .font(theme.type.message).foregroundStyle(Color(theme.ink)).textSelection(.enabled)
        .environment(\.openURL, OpenURLAction { Links.opens($0) ? .systemAction : .discarded })
    }

    private func drawn(_ blocks: [MessageBlock]) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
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
                        ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(item.marker).monospacedDigit().foregroundStyle(Color(theme.secondary)).frame(width: CGFloat(widest) * 9 * scale, alignment: .trailing)
                                Words(text: item.text, names: names)
                            }.padding(.leading, CGFloat(item.depth) * 16 * scale)
                        }
                    }
                case .code(let code, let language): CodeBlock(code: code, language: language)
                case .table(let table) where table.cells > MessageBlock.mostCells: CodeBlock(code: table.typed, language: "text")
                case .table(let table): MessageTable(table: table, names: names)
                }
            }
        }
    }
}

/// A line or a paragraph, with its formatting, mentions and links.
struct Words: View {
    @Environment(\.theme) private var theme
    let text: String
    let names: [String]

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
        Text(words).lineSpacing(spacing).fixedSize(horizontal: false, vertical: true).modifier(Tip(text: places))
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
                if opens { part.foregroundColor = Color(theme.accent) } else { part.link = nil }
                s += part
            }
            // Words that name one place and go to another say where they really go.
            if opens, let link, let real = Links.differs(words: String(source[range].characters), url: link) { s += AttributedString(" (\(real))") }
        }
        for name in names where !name.isEmpty {
            var from = s.startIndex
            while let r = s[from...].range(of: "@\(name)", options: .caseInsensitive) {
                s[r].foregroundColor = Color(theme.accent); s[r].font = theme.type.name
                from = r.upperBound
            }
        }
        return s
    }
}

private struct Tip: ViewModifier {
    let text: String
    @ViewBuilder func body(content: Content) -> some View { if text.isEmpty { content } else { content.help(text) } }
}

/// Code, with its own sideways scroll and a button to copy it.
struct CodeBlock: View {
    @Environment(\.theme) private var theme
    let code: String
    let language: String
    @State private var hovering = false
    @State private var copied = false

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Coloring(code: code, language: language).font(theme.type.code).lineSpacing(2).fixedSize().padding(.horizontal, 14).padding(.vertical, 9)
        }
        .background(Color(theme.code), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(alignment: .topTrailing) {
            if hovering || copied {
                let label = copied ? "Copied" : "Copy Code"
                ToolButton(label, symbol: copied ? "checkmark" : "doc.on.doc") { Clipboard.copy(code); copied = true }
                    #if os(macOS)
                    .overlay { Label(text: label).allowsHitTesting(false).accessibilityHidden(true) }
                    #endif
                    .background(Color(theme.code), in: Circle()).padding(3)
            }
        }
        // The button for reacting goes beside the last line.
        .alignmentGuide(.lastTextBaseline) { $0.height - 12 }
        .onHover { hovering = $0 }
        .task(id: copied) { if copied { try? await Task.sleep(for: .seconds(1.5)); copied = false } }
    }

    #if os(macOS)
    /// The code scrolls in a view of the system's own, which keeps the button's label from showing. This one is above it.
    private struct Label: NSViewRepresentable {
        let text: String
        func makeNSView(context: Context) -> NSView { NSView() }
        func updateNSView(_ view: NSView, context: Context) { view.toolTip = text }
    }
    #endif

    /// On its own, so pointing at the code doesn't color it again.
    private struct Coloring: View {
        @Environment(\.theme) private var theme
        let code: String
        let language: String
        var body: some View {
            var text = AttributedString(), at = 0
            let letters = Array(code)
            for span in CodeColors.spans(code, language: language) {
                text += AttributedString(String(letters[at..<span.range.lowerBound]))
                var part = AttributedString(String(letters[span.range]))
                part.foregroundColor = Color(color(span.kind))
                text += part; at = span.range.upperBound
            }
            return Text(text + AttributedString(String(letters[at...])))
        }
        private func color(_ kind: CodeColors.Kind) -> UInt32 {
            switch kind {
            case .comment: theme.secondary
            case .string: theme.codeString
            case .number: theme.codeNumber
            case .word: theme.codeWord
            }
        }
    }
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
