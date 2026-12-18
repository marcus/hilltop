import Foundation

/// The parts of a message that are laid out differently. Inline Markdown stays in the text.
enum MessageBlock: Equatable {
    case heading(String)
    case paragraph(String)
    case list([Item])
    case code(String)

    struct Item: Equatable { let marker: String, text: String; var depth = 0 }

    static func parse(_ text: String) -> [MessageBlock] {
        var out: [MessageBlock] = [], paragraph: [String] = [], items: [Item] = [], code: [String]?
        func flush() {
            if !paragraph.isEmpty { out.append(.paragraph(paragraph.joined(separator: "\n"))); paragraph = [] }
            if !items.isEmpty { out.append(.list(items)); items = [] }
        }
        for line in text.components(separatedBy: "\n") {
            if line.hasPrefix("```") {
                if let done = code { out.append(.code(done.joined(separator: "\n"))); code = nil } else { flush(); code = [] }
            } else if code != nil {
                code?.append(line)
            } else if let title = heading(line) {
                flush(); out.append(.heading(title))
            } else if let item = item(line) {
                if !paragraph.isEmpty { flush() }
                items.append(item)
            } else if line.trimmingCharacters(in: .whitespaces).isEmpty {
                flush()
            } else {
                if !items.isEmpty { flush() }
                paragraph.append(line)
            }
        }
        // A fence that never closes is still code.
        if let code { out.append(.code(code.joined(separator: "\n"))) }
        flush()
        return out
    }

    /// The first words of a message, without its formatting.
    static func plainText(_ text: String) -> String { firstWords(text).printable() }
    private static func firstWords(_ text: String) -> String {
        for block in parse(text) {
            switch block {
            case .heading(let t), .paragraph(let t): return String(inline(t).characters).replacingOccurrences(of: "\n", with: " ")
            case .list(let items): return String(inline(items[0].text).characters)
            case .code(let c): return c.components(separatedBy: "\n").first ?? ""
            }
        }
        return ""
    }

    /// All of it, for VoiceOver.
    static func spoken(_ text: String) -> String {
        parse(text).map { block in
            switch block {
            case .heading(let t), .paragraph(let t): return String(inline(t).characters)
            case .list(let items): return items.map { String(inline($0.text).characters) }.joined(separator: ". ")
            case .code(let c): return "Code: \(c)"
            }
        }.joined(separator: "\n")
    }

    static func inline(_ text: String) -> AttributedString {
        let parsed = (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
        // Markdown can spell a character out, as in `&#x202E;`, so what comes out is cleaned like what went in.
        guard String(parsed.characters).printable(lines: true) != String(parsed.characters) else { return parsed }
        return parsed.runs.reduce(into: AttributedString()) { out, run in
            out += AttributedString(String(parsed[run.range].characters).printable(lines: true), attributes: run.attributes)
        }
    }

    private static func heading(_ line: String) -> String? {
        let marks = line.prefix { $0 == "#" }
        guard (1...6).contains(marks.count), line.dropFirst(marks.count).hasPrefix(" ") else { return nil }
        return String(line.dropFirst(marks.count + 1))
    }

    private static func item(_ source: String) -> Item? {
        let indent = source.prefix { $0 == " " }.count, line = String(source.dropFirst(indent)), depth = min(indent / 2, 4)
        if line.hasPrefix("- ") || line.hasPrefix("* ") { return Item(marker: "•", text: String(line.dropFirst(2)), depth: depth) }
        let digits = line.prefix { $0.isASCII && $0.isNumber }
        guard !digits.isEmpty, line.dropFirst(digits.count).hasPrefix(". ") else { return nil }
        return Item(marker: "\(digits).", text: String(line.dropFirst(digits.count + 2)), depth: depth)
    }
}
