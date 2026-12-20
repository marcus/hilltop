import Foundation

extension String {
    /// Text someone else wrote, safe to show or copy. Control characters and the marks that reverse or hide the
    /// direction of text can make it read as something it isn't, so each becomes a visible \u{FFFD}. Arabic and Hebrew
    /// need none of them. The command does the same to its text output, with the same list. See `Printable` in
    /// internal/meet/client.
    ///
    /// With `lines`, newlines and tabs stay, as a message needs. Without, the result is one line.
    func printable(lines: Bool = false) -> String {
        guard unicodeScalars.contains(where: { $0.isUnsafe }) else { return self }
        var out = String.UnicodeScalarView()
        // Windows line endings are ordinary in a message.
        for c in (lines ? replacingOccurrences(of: "\r\n", with: "\n") : self).unicodeScalars {
            if c == "\n" || c == "\t" { out.append(lines ? c : " ") } else { out.append(c.isUnsafe ? "\u{FFFD}" : c) }
        }
        return String(out)
    }
}

private extension Unicode.Scalar {
    var isUnsafe: Bool {
        switch value {
        case 0..<0x20, 0x7F...0x9F, 0x061C, 0x200E, 0x200F, 0x2028...0x202E, 0x2066...0x2069, 0xFEFF: true
        default: false
        }
    }
}
