import Foundation

/// The parts of a message that are laid out differently. Inline Markdown stays in the text.
enum MessageBlock: Equatable {
    case heading(String)
    case paragraph(String)
    case quote(String)
    case list([Item])
    case code(String, language: String)
    case table(Table)

    struct Item: Equatable { let marker: String, text: String; var depth = 0 }
    struct Table: Equatable {
        enum Edge { case leading, center, trailing }
        var header: [String], edges: [Edge], rows: [[String]]
        var cells: Int { header.count * (rows.count + 1) }
        /// In columns, for a font where every letter is as wide.
        var typed: String {
            let all = [header] + rows, widths = header.indices.map { c in min(all.map { $0[c].count }.max() ?? 0, 40) }
            return all.map { row in zip(row, widths).map { $0 + String(repeating: " ", count: max(0, $1 - $0.count)) }.joined(separator: "  ") }.joined(separator: "\n")
        }
    }
    /// How many views it takes. Thousands of them would hold up everyone's app, or stop it.
    var pieces: Int {
        switch self {
        case .list(let items): items.count
        case .table(let table): table.cells > Self.mostCells ? 1 : table.cells
        default: 1
        }
    }
    /// Its words, without code.
    var lines: [String] {
        switch self {
        case .heading(let t), .paragraph(let t), .quote(let t): [t]
        case .list(let items): items.map(\.text)
        case .table(let table): table.header + table.rows.flatMap { $0 }
        case .code: []
        }
    }
    static let mostCells = 400, mostPieces = 1000
    /// Beyond that a message shows as it was written, because drawing all of it would hold up the app.
    static func areDrawn(_ blocks: [MessageBlock]) -> Bool { blocks.reduce(0) { $0 + $1.pieces } <= mostPieces }

    static func parse(_ text: String) -> [MessageBlock] {
        var out: [MessageBlock] = [], paragraph: [String] = [], items: [Item] = [], said: [String] = [], code: [String]?, fence = "", language = ""
        func flush() {
            if !paragraph.isEmpty { out.append(.paragraph(paragraph.joined(separator: "\n"))); paragraph = [] }
            if !items.isEmpty { out.append(.list(items)); items = [] }
            if !said.isEmpty { out.append(.quote(said.joined(separator: "\n"))); said = [] }
        }
        let lines = text.components(separatedBy: "\n")
        var next = 0
        while next < lines.count {
            let line = lines[next]
            next += 1
            if let soFar = code {
                // Only the marks that opened it close it, so code can hold shorter ones.
                let marks = line.trimmingCharacters(in: .whitespaces)
                if marks.hasPrefix(fence), marks.allSatisfy({ $0 == "`" }) { out.append(.code(soFar.joined(separator: "\n"), language: language)); code = nil } else { code?.append(line) }
            } else if let opens = RichText.fence(line) {
                flush(); code = []; fence = opens
                language = String(line.dropFirst(opens.count).trimmingCharacters(in: .whitespaces).prefix { !$0.isWhitespace })
            } else if line.hasPrefix("> ") || line == ">" {
                if said.isEmpty { flush() }
                said.append(String(line.dropFirst(2)))
            } else if let table = table(lines[(next - 1)...]) {
                flush(); out.append(.table(table)); next += table.rows.count + 1
            } else if let title = heading(line) {
                flush(); out.append(.heading(title))
            } else if let item = item(line) {
                if items.isEmpty { flush() }
                items.append(item)
            } else if line.trimmingCharacters(in: .whitespaces).isEmpty {
                flush()
            } else {
                if paragraph.isEmpty { flush() }
                paragraph.append(line)
            }
        }
        // A fence that never closes is still code.
        if let code { out.append(.code(code.joined(separator: "\n"), language: language)) }
        flush()
        return out
    }

    static func codes(in text: String) -> [String] {
        guard text.contains("```") else { return [] }
        return parse(text).compactMap { if case .code(let code, _) = $0 { code } else { nil } }
    }

    static func gist(_ text: String, summary: String?) -> String {
        let words = plainText(text)
        return words.isEmpty ? summary ?? "" : words
    }

    /// The first words of a message, without its formatting.
    static func plainText(_ text: String) -> String { firstWords(text).printable() }
    private static func firstWords(_ text: String) -> String {
        for block in parse(text) {
            switch block {
            case .heading(let t), .paragraph(let t), .quote(let t): return String(inline(t).characters).replacingOccurrences(of: "\n", with: " ")
            case .list(let items): return String(inline(items[0].text).characters)
            case .code(let c, _): return c.components(separatedBy: "\n").first ?? ""
            case .table(let t): return t.header.map { String(inline($0).characters) }.joined(separator: ", ")
            }
        }
        return ""
    }

    /// All of it, for VoiceOver.
    static func spoken(_ text: String) -> String {
        // Nobody listens to all of a very long one, and this is worked out each time it's drawn.
        guard text.utf8.count <= 20_000 else { return text }
        return spokenParts(text)
    }
    private static func spokenParts(_ text: String) -> String {
        parse(text).map { block in
            switch block {
            case .heading(let t), .paragraph(let t): return String(inline(t).characters)
            case .list(let items): return items.map { String(inline($0.text).characters) }.joined(separator: ". ")
            case .quote(let t): return "Quote: " + String(inline(t).characters)
            case .code(let c, let language): return Diff.isDiff(c, language: language) ? "Changes: " + Diff.spoken(c) : "Code: \(c)"
            case .table(let t): return "Table: " + ([t.header] + t.rows).map { $0.map { String(inline($0).characters) }.joined(separator: ", ") }.joined(separator: ". ")
            }
        }.joined(separator: "\n")
    }

    /// The words of a line with their formatting. An address on its own reads as its name, when it has one. Someone's own words for a link stay.
    static func inline(_ text: String) -> AttributedString {
        let parsed = named((try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text))
        // Markdown can spell a character out, as in `&#x202E;`, so what comes out is cleaned like what went in.
        guard String(parsed.characters).printable(lines: true) != String(parsed.characters) else { return parsed }
        return parsed.runs.reduce(into: AttributedString()) { out, run in
            out += AttributedString(String(parsed[run.range].characters).printable(lines: true), attributes: run.attributes)
        }
    }

    private static func named(_ words: AttributedString) -> AttributedString {
        guard words.runs[\.link].contains(where: { link, _ in link.map(LinkName.isGitHub) == true }) else { return words }
        return words.runs[\.link].reduce(into: AttributedString()) { out, part in
            let (link, range) = part
            guard let link, RichText.isItself(String(words[range].characters), link.absoluteString), let name = LinkName.of(link), let first = words[range].runs.first else { out += words[range]; return }
            out += AttributedString(name, attributes: first.attributes)
        }
    }

    /// Two lines or more: names, dashes, then rows.
    private static func table(_ lines: ArraySlice<String>) -> Table? {
        guard lines.count >= 2, let first = lines.first, first.contains("|") else { return nil }
        let header = cells(first), dashes = cells(lines[lines.startIndex + 1])
        guard header.count == dashes.count, header.count <= 30, lines[lines.startIndex + 1].contains("|") || header.count == 1 else { return nil }
        var edges: [Table.Edge] = []
        for d in dashes {
            guard d.contains("-"), d.drop(while: { $0 == ":" }).drop(while: { $0 == "-" }).allSatisfy({ $0 == ":" }) else { return nil }
            edges.append(d.hasPrefix(":") && d.hasSuffix(":") ? .center : d.hasSuffix(":") ? .trailing : .leading)
        }
        let rows = lines.dropFirst(2).prefix { $0.contains("|") && RichText.fence($0) == nil }
            .map { row in let c = cells(row); return (0..<header.count).map { $0 < c.count ? c[$0] : "" } }
        return Table(header: header, edges: edges, rows: rows)
    }
    /// A | inside code or after a \ belongs to the words.
    private static func cells(_ line: String) -> [String] {
        var out = [""], inCode = false, skip = false
        for c in line.trimmingCharacters(in: .whitespaces) {
            if skip { out[out.count - 1] += c == "|" ? "|" : "\\" + String(c); skip = false; continue }
            if c == "\\", !inCode { skip = true; continue }
            if c == "`" { inCode.toggle() }
            if c == "|", !inCode { out.append("") } else { out[out.count - 1].append(c) }
        }
        if skip { out[out.count - 1] += "\\" }
        out = out.map { $0.trimmingCharacters(in: .whitespaces) }
        if out.count > 1, out.first == "" { out.removeFirst() }
        if out.count > 1, out.last == "" { out.removeLast() }
        return out
    }

    private static func heading(_ line: String) -> String? {
        let (block, title) = RichText.block(line)
        if case .heading = block { return title }
        return nil
    }

    private static func item(_ source: String) -> Item? {
        let indent = source.prefix { $0 == " " }.count, line = String(source.dropFirst(indent)), depth = min(indent / 2, 4)
        if line.hasPrefix("- ") || line.hasPrefix("* ") { return Item(marker: "•", text: String(line.dropFirst(2)), depth: depth) }
        let digits = line.prefix { $0.isASCII && $0.isNumber }
        guard !digits.isEmpty, line.dropFirst(digits.count).hasPrefix(". ") else { return nil }
        return Item(marker: "\(digits).", text: String(line.dropFirst(digits.count + 2)), depth: depth)
    }
}
