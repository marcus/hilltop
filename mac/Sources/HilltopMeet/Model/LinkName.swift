import Foundation

/// What an address is called, from the address alone. Nobody who reads a message visits its links by reading, because that would tell the site who is looking.
///
/// Only a page on GitHub whose address says exactly what it is. Anything else in the address, such as a question mark, and it is shown in full.
enum LinkName {
    static func of(_ url: URL) -> String? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false), parts.scheme?.lowercased() == "https", isGitHub(url),
              parts.user == nil, parts.password == nil, parts.port == nil, parts.query == nil else { return nil }
        let path = parts.percentEncodedPath.split(separator: "/", omittingEmptySubsequences: false).dropFirst().map(String.init), mark = parts.percentEncodedFragment
        guard path.count >= 4, path.allSatisfy(isPlain), !path[0].contains("."), !readsLikePlace(path[1]) else { return nil }
        let project = path[1], rest = path.dropFirst(3).map { $0 }
        switch path[2] {
        case "pull", "issues", "discussions":
            guard rest[0].allSatisfy(isDigit), rest[0].count <= 9 else { return nil }
            let name = "\(project) #\(rest[0])"
            if rest.count == 1 {
                guard let mark else { return name }
                return ["issuecomment-", "discussion_r", "discussioncomment-", "pullrequestreview-"].contains { mark.hasPrefix($0) && !mark.dropFirst($0.count).isEmpty && mark.dropFirst($0.count).allSatisfy(isDigit) } ? name + " (comment)" : nil
            }
            return path[2] == "pull" && rest.dropFirst() == ["files"] && mark == nil ? name + " (files)" : nil
        case "commit":
            guard rest.count == 1, mark == nil, (7...40).contains(rest[0].count), rest[0].allSatisfy({ isDigit($0) || ("a"..."f").contains($0) }) else { return nil }
            return "\(project) \(rest[0].prefix(7))"
        case "blob":
            guard rest.count >= 2, let file = rest.last, isFile(file) else { return nil }
            guard let mark else { return file }
            let ends = mark.split(separator: "-", omittingEmptySubsequences: false).map { $0.prefix { $0 != "C" } }
            guard ends.count <= 2, ends.allSatisfy({ $0.first == "L" && $0.count > 1 && $0.dropFirst().allSatisfy(isDigit) }) else { return nil }
            return file + ":" + ends.map { String($0.dropFirst()) }.joined(separator: "-")
        default: return nil
        }
    }

    static func isGitHub(_ url: URL) -> Bool { ["github.com", "www.github.com"].contains(url.host()?.lowercased() ?? "") }

    /// Someone's own words that look like a name from here, as in `hilltop #12`.
    static func resembles(_ words: String) -> Bool {
        words.range(of: #"^\s*[\w.-]+ (#\d+( \((comment|files)\))?|[0-9a-f]{7})\s*$|^\s*[\w.+@-]+:\d+(-\d+)?\s*$"#, options: .regularExpression) != nil
    }

    private static func isDigit(_ c: Character) -> Bool { ("0"..."9").contains(c) }
    /// Nothing that is spelled another way in an address, and no step up or down.
    private static func isPlain(_ part: String) -> Bool {
        !part.isEmpty && part != "." && part != ".." && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_.+@~".contains($0)) }
    }
    /// A project called `bank.example` would look like somewhere else.
    private static func readsLikePlace(_ name: String) -> Bool { !isFile(name) }
    /// It ends as files of a project do, or has no ending at all.
    private static func isFile(_ name: String) -> Bool {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return true }
        return endings.contains(name[name.index(after: dot)...].lowercased())
    }
    private static let endings: Set<String> = Set("""
        astro bat bash c cc cfg clj conf cpp cs css csv dart diff env erl ex exs fish go gradle graphql h hbs hpp hs html ini ipynb java jpg jpeg js json jsonl jsx kt kts less \
        lock log lua m md mdx mjs mk mm mod nix patch pdf php pl plist png proto ps1 py r rb rs rst sass scala scss sh sql sum svelte svg swift tex tf toml ts tsx txt vue webp \
        xcconfig xml yaml yml zig zsh
        """.split(whereSeparator: \.isWhitespace).map(String.init))
}

/// A link in a message: what it reads as there, and where it goes.
struct NamedLink: Equatable, Identifiable {
    let words: String, url: URL
    var id: URL { url }
    var address: String { Links.shown(url) }

    /// Each place once, in the order they come.
    static func all(in text: String) -> [NamedLink] {
        guard text.contains("://") || text.contains("www.") || text.contains("@") else { return [] }
        var out: [NamedLink] = []
        for words in MessageBlock.parse(text).flatMap(\.lines).map(MessageBlock.inline) {
            for (link, range) in words.runs[\.link] {
                guard let link, Links.opens(link), !out.contains(where: { $0.url == link }) else { continue }
                out.append(.init(words: String(words[range].characters), url: link))
            }
        }
        return out
    }
}
