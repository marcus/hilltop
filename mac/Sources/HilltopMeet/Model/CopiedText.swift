import Foundation

/// What a copied message becomes somewhere else: its words for a plain place, and its formatting for one that has any.
enum CopiedText {
    /// Keeps everything when it's pasted back into Hilltop.
    static let kind = "com.opentangle.hilltop.message"

    static func plain(_ markdown: String) -> String {
        RichText(markdown: markdown).lines.map { line in
            let words = line.runs.map { run in
                let text = run.text.printable(lines: true)
                guard let link = run.link, let url = URL(string: link), Links.opens(url) else { return text }
                return text + " (" + Links.shown(url) + ")"
            }.joined()
            return switch line.block {
            case .bullet(let depth): String(repeating: "  ", count: depth) + "- " + words
            case .number(let n, let depth): String(repeating: "  ", count: depth) + "\(n). " + words
            case .quote: "> " + words
            default: words
            }
        }.joined(separator: "\n")
    }

    static func html(_ markdown: String) -> String {
        "<meta charset=\"utf-8\">" + MessageBlock.parse(markdown).map { block in
            switch block {
            case .heading(let t): "<h3>" + inline(t) + "</h3>"
            case .paragraph(let t): "<p>" + inline(t) + "</p>"
            case .quote(let t): "<blockquote>" + inline(t) + "</blockquote>"
            case .code(let code, _): "<pre><code>" + escaped(code) + "</code></pre>"
            case .list(let items): list(items)
            case .table(let table):
                "<table><tr>" + table.header.map { "<th>" + inline($0) + "</th>" }.joined() + "</tr>"
                    + table.rows.map { "<tr>" + $0.map { "<td>" + inline($0) + "</td>" }.joined() + "</tr>" }.joined() + "</table>"
            }
        }.joined()
    }

    private static func list(_ items: [MessageBlock.Item]) -> String {
        var out = "", open: [String] = []
        for item in items {
            let tag = item.marker == "•" ? "ul" : "ol"
            while open.count > item.depth + 1 || (open.count == item.depth + 1 && open.last != tag) { out += "</\(open.removeLast())>" }
            while open.count < item.depth + 1 { out += tag == "ol" ? "<ol start=\"\(item.marker.dropLast())\">" : "<ul>"; open.append(tag) }
            out += "<li>" + inline(item.text) + "</li>"
        }
        return out + open.reversed().map { "</\($0)>" }.joined()
    }

    private static func inline(_ text: String) -> String {
        RichText.inline(text).map { run in
            var out = escaped(run.text.printable(lines: true)).replacingOccurrences(of: "\n", with: "<br>")
            if run.style.contains(.code) { out = "<code>" + out + "</code>" }
            if run.style.contains(.strike) { out = "<s>" + out + "</s>" }
            if run.style.contains(.italic) { out = "<em>" + out + "</em>" }
            if run.style.contains(.bold) { out = "<strong>" + out + "</strong>" }
            if let link = run.link, let url = URL(string: link), Links.opens(url) { out = "<a href=\"" + escaped(link) + "\">" + out + "</a>" }
            return out
        }.joined()
    }
    private static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
}
