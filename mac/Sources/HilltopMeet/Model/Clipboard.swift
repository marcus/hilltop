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
