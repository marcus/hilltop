import Foundation

/// Finds the few parts of code worth telling apart: comments, text in quotes, numbers and the language's own words.
/// One pass from start to end, for any language. What it doesn't know stays plain.
enum CodeColors {
    enum Kind { case comment, string, number, word }
    struct Span: Equatable { let range: Range<Int>, kind: Kind }
    /// Longer code is drawn plain, so a huge paste costs nothing.
    static let limit = 20_000

    /// Ranges count characters.
    static func spans(_ code: String, language: String = "") -> [Span] {
        let c = Array(code)
        guard c.count <= limit, !plain.contains(language.lowercased()) else { return [] }
        let hash = !slashOnly.contains(language.lowercased()), dashes = ["sql", "lua", "haskell", "hs"].contains(language.lowercased())
        var out: [Span] = [], i = 0
        func at(_ n: Int, _ s: String) -> Bool { n + s.count <= c.count && zip(s, c[n...]).allSatisfy(==) }
        func endOfLine(_ n: Int) -> Int { c[n...].firstIndex(of: "\n") ?? c.count }
        while i < c.count {
            let ch = c[i], fresh = i == 0 || c[i - 1].isWhitespace
            if at(i, "/*") {
                var end = i + 2
                while end < c.count, !at(end, "*/") { end += 1 }
                end = min(end + 2, c.count); out.append(.init(range: i..<end, kind: .comment)); i = end
            } else if (at(i, "//") && (i == 0 || c[i - 1] != ":")) || (hash && ch == "#" && fresh && (i + 1 == c.count || " !\n#".contains(c[i + 1]))) || (dashes && at(i, "--")) {
                let end = endOfLine(i); out.append(.init(range: i..<end, kind: .comment)); i = end
            } else if ch == "\"" || ch == "`" || (ch == "'" && (i == 0 || !(c[i - 1].isLetter || c[i - 1].isNumber))) {
                let long = at(i, String(repeating: ch, count: 3)), mark = long ? 3 : 1
                var end = i + mark, closed = false
                while end < c.count {
                    if c[end] == "\\" { end += 2; continue }
                    if !long, ch != "`", c[end] == "\n" { break }
                    if at(end, String(repeating: ch, count: mark)) { end += mark; closed = true; break }
                    end += 1
                }
                end = min(end, c.count)
                // An apostrophe in words isn't a quotation.
                if closed || long { out.append(.init(range: i..<end, kind: .string)); i = end } else { i += 1 }
            } else if ch.isLetter || ch == "_" || ch == "@" || ch == "$" {
                var end = i + 1
                while end < c.count, c[end].isLetter || c[end].isNumber || c[end] == "_" { end += 1 }
                if words.contains(String(c[i..<end])), i == 0 || c[i - 1] != "." { out.append(.init(range: i..<end, kind: .word)) }
                i = end
            } else if ch.isASCII, ch.isNumber {
                var end = i + 1
                while end < c.count, c[end].isASCII, c[end].isLetter || c[end].isNumber || c[end] == "_" || (c[end] == "." && end + 1 < c.count && c[end + 1].isNumber) { end += 1 }
                out.append(.init(range: i..<end, kind: .number)); i = end
            } else { i += 1 }
        }
        return out
    }

    /// Names people write after the marks that open a block.
    static let languages: Set<String> = plain.union(slashOnly).union(["python", "py", "ruby", "rb", "bash", "sh", "shell", "zsh", "console", "json", "yaml", "yml", "toml", "xml", "html", "sql", "lua", "php",
                                                                     "perl", "r", "scala", "dart", "elixir", "haskell", "hs", "zig", "jsx", "tsx", "scss", "graphql", "dockerfile", "makefile", "golang", "rs", "objc"])
    private static let plain: Set<String> = ["text", "txt", "plain", "log", "output", "markdown", "md", "diff"]
    private static let slashOnly: Set<String> = ["c", "cpp", "c++", "h", "css", "swift", "js", "javascript", "ts", "typescript", "go", "java", "rust", "kotlin"]
    private static let words: Set<String> = Set("""
        func def fn function class struct enum protocol interface trait impl extension type typealias typedef module namespace package import from export include use using \
        let var val const static final public private protected internal fileprivate open override async await throws throw try catch finally except raise defer go chan select \
        if else elif unless guard switch case default match when for while loop do repeat until break continue return yield in of is as not and or new delete this self super \
        true false True False nil null None undefined void where with lambda pass global nonlocal mut pub extern unsafe some any then fi done esac echo \
        SELECT FROM WHERE INSERT INTO UPDATE DELETE CREATE TABLE JOIN LEFT INNER ON GROUP ORDER BY LIMIT AND OR NOT NULL VALUES SET AS
        """.split(whereSeparator: \.isWhitespace).map(String.init))
}
