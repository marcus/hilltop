import SwiftUI
import XCTest
@testable import HilltopMeet

@MainActor final class ComposerTests: XCTestCase {
    /// Sending empties the box. Undo must not reach for words that are no longer there.
    func testUndoAfterSending() throws {
        var text = ""
        func view() -> ComposerText {
            ComposerText(text: Binding { text } set: { text = $0 }, height: .constant(34), label: "Message", ink: .black, mention: .constant(nil),
                         completion: .constant(nil), focusToken: nil, onSend: {}, onMenuKey: { _ in false }, onCancel: {})
        }
        let host = NSHostingView(rootView: view())
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        func find(_ v: NSView) -> NSTextView? { v as? NSTextView ?? v.subviews.lazy.compactMap(find).first }
        let box = try XCTUnwrap(find(host))
        box.insertText("The kart drifts now!", replacementRange: NSRange(location: 0, length: 0))
        XCTAssertEqual(text, "The kart drifts now!")
        XCTAssertEqual(box.undoManager?.canUndo, true)
        text = ""
        host.rootView = view()
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(box.string, "")
        XCTAssertEqual(box.undoManager?.canUndo, false)
        box.undoManager?.undo()
        XCTAssertEqual(box.string, "")
    }
}
