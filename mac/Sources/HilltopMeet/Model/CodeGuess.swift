import Foundation

/// Tells pasted code from pasted sentences. It would rather miss some code than take someone's words for it.
enum CodeGuess {
    static func isCode(_ text: String) -> Bool {
        let lines = text.components(separatedBy: "\n").filter { !$0.allSatisfy(\.isWhitespace) }
        guard lines.count >= 2, lines.count <= 5000 else { return false }
        var strong = 0, some = 0
        for source in lines {
            let line = source.trimmingCharacters(in: .whitespaces)
            if isStrong(line) { strong += 1; some += 1 } else if source.first!.isWhitespace || line.hasSuffix(",") && line.contains(where: { "\"=():".contains($0) }) { some += 1 }
        }
        return strong > 0 && some * 2 >= lines.count
    }

    private static let starts = ["func ", "def ", "class ", "struct ", "enum ", "import ", "from ", "const ", "let ", "var ", "return ", "public ", "private ", "static ", "package ", "#include", "#!", "//", "/*", "}", "</", "<!", "SELECT ", "$ "]
    private static func isStrong(_ line: String) -> Bool {
        if let last = line.last, "{;}".contains(last) { return true }
        if line.hasSuffix("):") || line.hasSuffix("(") || line.hasSuffix("[") || line == "]" || line == ")" || line == "]," { return true }
        guard let start = starts.first(where: line.hasPrefix) else { return false }
        // "Let", "from" and "import" begin sentences too. Code has some sign of itself after them.
        return !start.hasSuffix(" ") || start == "$ " || line.contains { "=(){}<>:;*\"'".contains($0) } || line.split(separator: " ").count <= 3
    }
}
