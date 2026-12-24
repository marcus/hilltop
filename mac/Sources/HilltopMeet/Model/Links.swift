import Foundation

/// Which links open, and where they say they go.
enum Links {
    /// Only an ordinary web or mail address. Anything else could start something on this computer.
    static func opens(_ url: URL) -> Bool {
        switch url.scheme?.lowercased() {
        case "http", "https": url.host()?.isEmpty == false
        case "mailto": true
        default: false
        }
    }
    /// What someone typed or pasted, as an address. Nil when it isn't one.
    static func address(_ typed: String) -> String? {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 4000, !text.contains(where: \.isWhitespace) else { return nil }
        if let url = URL(string: text), url.scheme != nil, opens(url) { return url.absoluteString }
        // `localhost:3000` and `example.org/a` have no scheme. A word with a dot in it has to look like a place.
        if text.contains("@"), !text.contains("/"), !text.contains(":"), text.split(separator: "@").count == 2 { return "mailto:" + text }
        guard !text.contains("://"), let url = URL(string: "https://" + text), let host = url.host(), host == "localhost" || host.split(separator: ".").count > 1, host.last?.isLetter == true || host.split(separator: ".").count == 4 else { return nil }
        return url.absoluteString
    }
    /// It's nothing but an address, as when a copied link is pasted.
    static func isAddress(_ text: String) -> Bool {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)), url.scheme != nil else { return false }
        return opens(url) && address(text) != nil
    }
    /// Words that name one place while the link goes to another, as in `[log in at bank.example](https://elsewhere.example)`. Returns where it really goes.
    /// The same for words that look like the name Hilltop gives a page on GitHub, and lead elsewhere.
    static func differs(words: String, url: URL) -> String? {
        func bare(_ s: String) -> String { s.hasPrefix("www.") ? String(s.dropFirst(4)) : s }
        guard let real = place(url) else { return nil }
        if !LinkName.isGitHub(url), LinkName.resembles(words) { return real }
        return words.split(whereSeparator: \.isWhitespace).compactMap({ named(String($0)) }).contains(where: { bare($0) != bare(real) }) ? real : nil
    }
    private static func place(_ url: URL) -> String? { (url.scheme?.lowercased() == "mailto" ? String(shown(url).prefix { $0 != "?" }) : url.host())?.lowercased() }
    /// The place a word names, if it names one. `main.go` and `e.g.` don't.
    private static func named(_ word: String) -> String? {
        let word = word.trimmingCharacters(in: .alphanumerics.inverted)
        guard let found = address(word).flatMap(URL.init(string:)).flatMap(place), let last = found.split(separator: ".").last else { return nil }
        if word.contains("/") || word.contains("@") { return found }
        return last.allSatisfy(\.isNumber) || (last.count > 1 && !files.contains(String(last))) ? found : nil
    }
    private static let files: Set<String> = ["c", "cpp", "css", "csv", "go", "h", "html", "java", "jpg", "js", "json", "jsx", "log", "md", "pdf", "png", "rb", "sql", "swift", "toml", "ts", "tsx", "txt", "xml", "yaml", "yml"]
    /// For a tooltip.
    static func shown(_ url: URL) -> String { url.scheme == "mailto" ? String(url.absoluteString.dropFirst(7)) : url.absoluteString }
}
