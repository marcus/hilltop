#if os(macOS)
import AppKit
#else
import UIKit
#endif

@MainActor public enum Clipboard {
    #if os(macOS)
    /// Yours, unless a test or a second copy of the app should leave yours alone.
    public static var board = NSPasteboard.general
    #else
    static var board = UIPasteboard.general
    #endif

    #if os(macOS)
    /// A part of a message that was selected is copied by the system, as it reads. This puts back the address where Hilltop had written its name.
    public static func watchCopies() {
        NotificationCenter.default.addObserver(forName: NSMenu.didSendActionNotification, object: nil, queue: .main) { note in
            let copied = (note.userInfo?["MenuItem"] as? NSMenuItem)?.action == #selector(NSText.copy(_:))
            MainActor.assumeIsolated { if copied { spellOutLinks(on: .general) } }
        }
    }
    static func spellOutLinks(on board: NSPasteboard) {
        // What Hilltop copied itself has its addresses already.
        guard board.types?.contains(.init(CopiedText.kind)) != true, let data = board.data(forType: .rtf), let words = NSMutableAttributedString(rtf: data, documentAttributes: nil) else { return }
        var found = false
        words.enumerateAttribute(.link, in: NSRange(location: 0, length: words.length), options: .reverse) { link, range, _ in
            guard let url = link as? URL ?? (link as? String).flatMap(URL.init(string:)), let name = LinkName.of(url), words.attributedSubstring(from: range).string == name else { return }
            words.replaceCharacters(in: range, with: url.absoluteString); found = true
        }
        guard found, let whole = words.rtf(from: NSRange(location: 0, length: words.length)) else { return }
        board.clearContents()
        board.setString(words.string, forType: .string); board.setData(whole, forType: .rtf)
    }
    #endif

    static func copy(_ text: String) {
        #if os(macOS)
        board.clearContents(); board.setString(text, forType: .string)
        #else
        board.string = text
        #endif
    }
    /// A message or part of one. Words where only words fit, and formatted everywhere else.
    static func copy(markdown: String) {
        let plain = CopiedText.plain(markdown), html = CopiedText.html(markdown)
        #if os(macOS)
        board.clearContents()
        board.setString(plain, forType: .string); board.setString(html, forType: .html); board.setString(markdown, forType: .init(CopiedText.kind))
        #else
        board.items = [["public.utf8-plain-text": plain, "public.html": html, CopiedText.kind: Data(markdown.utf8)]]
        #endif
    }
}
