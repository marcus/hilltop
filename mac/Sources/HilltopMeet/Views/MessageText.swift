import SwiftUI

/// What someone wrote, laid out as paragraphs, quotes, lists, tables and code.
struct MessageText: View {
    @Environment(\.theme) private var theme
    let text: String
    let names: [String]
    /// Something tall comes under the words, so the buttons can be beside any line of them.
    var short = false

    @Environment(\.inThread) private var thread
    #if os(macOS)
    private var scale: CGFloat { theme.type.scale }
    #else
    @ScaledMetric private var scale: CGFloat = 1
    #endif
    private var beside: CGFloat { Metrics.beside(inThread: thread != nil) }

    var body: some View {
        let blocks = MessageBlock.parse(text)
        Group {
            // As it was written, when drawing all of it would hold up the app.
            if blocks.reduce(0, { $0 + $1.pieces }) > MessageBlock.mostPieces { Text(text).fixedSize(horizontal: false, vertical: true).padding(.trailing, beside) } else { drawn(blocks) }
        }
        .font(theme.type.message).foregroundStyle(Color(theme.ink)).textSelection(.enabled)
        .environment(\.openURL, OpenURLAction { Links.opens($0) ? .systemAction : .discarded })
    }

    private func drawn(_ blocks: [MessageBlock]) -> some View {
        MessageParts(beside: beside, short: short) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .heading(let t): Words(text: t, names: names).font(theme.type.heading)
                case .paragraph(let t): Words(text: t, names: names)
                case .quote(let t): quote(Words(text: t, names: names))
                case .list(let items):
                    ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                        self.item(item, of: items, Words(text: item.text, names: names)).layoutValue(key: MessageParts.Above.self, value: i == 0 ? 7 : 4)
                    }
                case .code(let code, let language): CodeBlock(code: code, language: language).layoutValue(key: MessageParts.Short.self, value: true)
                case .table(let table) where table.cells > MessageBlock.mostCells: CodeBlock(code: table.typed, language: "text").layoutValue(key: MessageParts.Short.self, value: true)
                case .table(let table): MessageTable(table: table, names: names).layoutValue(key: MessageParts.Short.self, value: true)
                }
            }
            if beside > 0, let last = blocks.last { ending(last).hidden().layoutValue(key: MessageParts.Ending.self, value: true) }
        }
    }

    private func quote(_ words: some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text("“").font(theme.type.panelTitle).frame(minWidth: 16 * scale, alignment: .leading).accessibilityHidden(true)
            words
        }.foregroundStyle(Color(theme.secondary))
    }
    private func item(_ item: MessageBlock.Item, of all: [MessageBlock.Item], _ words: some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(item.marker).monospacedDigit().foregroundStyle(Color(theme.secondary)).frame(width: CGFloat(all.map(\.marker.count).max() ?? 1) * 9 * scale, alignment: .trailing)
            words
        }.padding(.leading, CGFloat(item.depth) * 16 * scale)
    }
    /// The last words again, with the buttons as if they were typed after them. It takes another line when the two don't fit on one.
    @ViewBuilder private func ending(_ block: MessageBlock) -> some View {
        switch block {
        case .heading(let t): Words(text: t, names: names, room: beside).font(theme.type.heading)
        case .paragraph(let t): Words(text: t, names: names, room: beside)
        case .quote(let t): quote(Words(text: t, names: names, room: beside))
        case .list(let items): if let last = items.last { item(last, of: items, Words(text: last.text, names: names, room: beside)) }
        case .code, .table: EmptyView()
        }
    }
}

/// The parts of a message, one under the other. The buttons that show with a pointer never cover a word or move one,
/// so the last line stops short of them, or they get a line of their own if that takes less room. In a tall message they
/// stay beside what you can see, and every line stops short.
private struct MessageParts: Layout {
    struct Above: LayoutValueKey { static let defaultValue: CGFloat = 7 }
    struct Short: LayoutValueKey { static let defaultValue = false }
    struct Ending: LayoutValueKey { static let defaultValue = false }
    struct Places { var parts: [(y: CGFloat, width: CGFloat?)] = [], size = CGSize.zero, extra = CGFloat.zero }
    let beside: CGFloat, short: Bool
    /// About as much of a chat as the smallest window shows.
    private static let tall: CGFloat = 300

    func makeCache(subviews: Subviews) -> [CGFloat: Places] { [:] }

    private func places(_ width: CGFloat?, _ subviews: Subviews, _ cache: inout [CGFloat: Places]) -> Places {
        if let known = cache[width ?? -1] { return known }
        let parts = subviews.filter { !$0[Ending.self] }, less = width.map { max(0, $0 - beside) }
        func fit(_ narrow: (Int) -> Bool) -> (Places, last: CGFloat) {
            var out = Places(), last = CGFloat.zero
            for (i, part) in parts.enumerated() {
                let within = narrow(i) || part[Short.self] ? less : width, size = part.sizeThatFits(ProposedViewSize(width: within, height: nil))
                let y = i == 0 ? 0 : out.size.height + part[Above.self]
                out.parts.append((y, within)); last = size.height
                out.size = CGSize(width: max(out.size.width, size.width), height: y + size.height)
            }
            return (out, last)
        }
        var (out, last) = fit { _ in short }
        if beside > 0, !short {
            if out.size.height > Self.tall, (width ?? .infinity) >= Metrics.roomy { out = fit { _ in true }.0 }
            else if let ending = subviews.first(where: { $0[Ending.self] }) {
                let more = ending.sizeThatFits(ProposedViewSize(width: width, height: nil)).height - last
                if more > 0.5 {
                    let shorter = fit { $0 == parts.count - 1 }
                    if shorter.last <= last + more + 0.5 { out = shorter.0 } else { out.size.height += more; out.extra = more }
                }
            }
        }
        cache[width ?? -1] = out
        return out
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout [CGFloat: Places]) -> CGSize { places(proposal.width, subviews, &cache).size }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout [CGFloat: Places]) {
        for (part, place) in zip(subviews.filter { !$0[Ending.self] }, places(proposal.width, subviews, &cache).parts) {
            part.place(at: CGPoint(x: bounds.minX, y: bounds.minY + place.y), proposal: ProposedViewSize(width: place.width, height: nil))
        }
    }
    /// Where the last line is, for what goes beside it.
    func explicitAlignment(of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout [CGFloat: Places]) -> CGFloat? {
        guard guide == .lastTextBaseline, let part = subviews.last(where: { !$0[Ending.self] }), case let all = places(proposal.width, subviews, &cache), let place = all.parts.last else { return nil }
        return place.y + all.extra + part.dimensions(in: ProposedViewSize(width: place.width, height: nil))[guide]
    }
}

/// A line or a paragraph, with its formatting, mentions and links.
struct Words: View {
    @Environment(\.theme) private var theme
    let text: String
    let names: [String]
    /// Kept free after the last word.
    var room: CGFloat = 0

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
        // The room is joined to the last word, as one that can't be broken.
        let all = room > 0 ? Text("\(Text(words))\u{2060}\(Image(size: CGSize(width: room, height: 1)) { _ in })") : Text(words)
        all.lineSpacing(spacing).fixedSize(horizontal: false, vertical: true).modifier(Tip(text: places))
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
