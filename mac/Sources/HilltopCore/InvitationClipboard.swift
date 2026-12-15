import AppKit

/// Use the system clipboard only on an explicit Copy or Paste. Supply privacy
/// hints with the text in one write. Clipboard managers may ignore them.
@MainActor
public enum InvitationClipboard {
    public static func copy(_ link: String, to board: NSPasteboard = .general) throws {
        let item = NSPasteboardItem()
        let failure = Refusal(message: "Couldn’t copy the link. Try again.")
        guard item.setString(link, forType: .string),
              item.setData(Data(), forType: .init("org.nspasteboard.ConcealedType")),
              item.setData(Data(), forType: .init("org.nspasteboard.TransientType")) else {
            throw failure
        }
        board.clearContents()
        guard board.writeObjects([item]) else { throw failure }
    }

    public static func paste(from board: NSPasteboard = .general) -> Data? {
        guard let link = board.string(forType: .string) else { return nil }
        return Data(link.utf8)
    }
}
