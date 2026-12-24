import Foundation
import Observation

/// What words can be made into while writing. The row of buttons, the Format menu and the right-click menu all read it from here.
public enum Format: String, CaseIterable, Identifiable, Sendable {
    case bold, italic, strikethrough, link, bullets, numbers, quote, code, codeBlock
    public var id: String { rawValue }

    var name: String {
        switch self {
        case .bold: "Bold"
        case .italic: "Italic"
        case .strikethrough: "Strikethrough"
        case .link: "Link"
        case .bullets: "Bulleted List"
        case .numbers: "Numbered List"
        case .quote: "Quote"
        case .code: "Code"
        case .codeBlock: "Code Block"
        }
    }
    var symbol: String {
        switch self {
        case .bold: "bold"
        case .italic: "italic"
        case .strikethrough: "strikethrough"
        case .link: "link"
        case .bullets: "list.bullet"
        case .numbers: "list.number"
        case .quote: "text.quote"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .codeBlock: "curlybraces"
        }
    }
    /// The key that goes with ⌘, and whether it takes ⇧ or ⌥ too.
    var key: (Character, shift: Bool, option: Bool) {
        switch self {
        case .bold: ("b", false, false)
        case .italic: ("i", false, false)
        case .strikethrough: ("x", true, false)
        case .link: ("k", false, false)
        case .numbers: ("7", true, false)
        case .bullets: ("8", true, false)
        case .quote: ("9", true, false)
        case .code: ("c", true, false)
        case .codeBlock: ("c", false, true)
        }
    }
    /// Choosing it asks for something more.
    var menuName: String { self == .link ? "Link…" : name }
    /// As the menu bar writes it.
    var shortcut: String { (key.option ? "⌥" : "") + (key.shift ? "⇧" : "") + "⌘" + key.0.uppercased() }
    /// It covers whole lines.
    var isBlock: Bool { [.bullets, .numbers, .quote, .codeBlock].contains(self) }
}

/// What the insertion point is in, and a way to change it. Each place to write has its own.
@MainActor @Observable public final class Writing {
    public internal(set) var on: Set<Format> = []
    /// Words are selected.
    var selects = false
    /// ⌘K is about a link here. Otherwise it goes to Search.
    var takesLink: Bool { selects || on.contains(.link) }
    @ObservationIgnored var apply: (Format) -> Void = { _ in }
    /// Takes away a list or a quote that was started and has nothing in it. There are no words to say that it's gone.
    @ObservationIgnored var clear: () -> Void = {}
    public init() {}
    /// A list, a quote or code has been started, even if nothing is in it yet.
    var inBlock: Bool { on.contains(where: \.isBlock) }
}
