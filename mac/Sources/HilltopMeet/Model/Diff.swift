import Foundation

/// Code that shows what changed: lines that came begin with +, and lines that went begin with -.
enum Diff {
    enum Kind { case added, removed, same, about }
    struct Part: Equatable { let kind: Kind; var lines: [String]; var text: String { lines.joined(separator: "\n") } }

    /// Marked as one, or it begins the way Git writes them.
    static func isDiff(_ code: String, language: String) -> Bool {
        if ["diff", "patch"].contains(language.lowercased()) { return true }
        return language.isEmpty && (code.hasPrefix("diff --git ") || code.hasPrefix("--- ") && code.drop { $0 != "\n" }.hasPrefix("\n+++ "))
    }

    /// Lines of the same kind in a row are one part.
    static func parts(_ lines: [String]) -> [Part] {
        var out: [Part] = [], old = 0, new = 0
        for (i, line) in lines.enumerated() {
            let kind: Kind
            // While a counted stretch goes on, `--- x` is a line `-- x` that went.
            if old > 0 || new > 0, line.isEmpty || " +-\\".contains(line.first!) {
                switch line.first {
                case "+": kind = .added; new -= 1
                case "-": kind = .removed; old -= 1
                case "\\": kind = .about
                default: kind = .same; old -= 1; new -= 1
                }
            } else if let counts = stretch(line) {
                kind = .about; (old, new) = counts
            } else if line.hasPrefix("--- "), i + 1 < lines.count, lines[i + 1].hasPrefix("+++ ") { kind = .about }
            else if line.hasPrefix("+++ "), i > 0, lines[i - 1].hasPrefix("--- ") { kind = .about }
            else if line.hasPrefix("@@") || line.hasPrefix("diff --git ") || line.hasPrefix("index ") || line.hasPrefix("\\ No newline") { kind = .about }
            else { kind = line.hasPrefix("+") ? .added : line.hasPrefix("-") ? .removed : .same }
            if out.last?.kind == kind { out[out.count - 1].lines.append(line) } else { out.append(.init(kind: kind, lines: [line])) }
        }
        return out
    }

    /// How many lines follow, from `@@ -12,7 +12,9 @@`.
    private static func stretch(_ line: String) -> (Int, Int)? {
        guard line.hasPrefix("@@ -") else { return nil }
        let words = line.split(separator: " ")
        guard words.count >= 4, words[2].hasPrefix("+"), words[3].hasPrefix("@@") else { return nil }
        func count(_ word: Substring) -> Int? { let n = word.dropFirst().split(separator: ","); return n.count == 2 ? Int(n[1]) : 1 }
        guard let old = count(words[1]), let new = count(words[2]), old >= 0, new >= 0 else { return nil }
        return (old, new)
    }

    /// For VoiceOver, which may leave the signs out.
    static func spoken(_ code: String) -> String {
        parts(code.components(separatedBy: "\n")).map { part in
            func bare() -> String { part.lines.map { String($0.dropFirst()) }.joined(separator: "\n") }
            return switch part.kind {
            case .added: "Added: " + bare()
            case .removed: "Removed: " + bare()
            case .same, .about: part.text
            }
        }.joined(separator: "\n")
    }
}
