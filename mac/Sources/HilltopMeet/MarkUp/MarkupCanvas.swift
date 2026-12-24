import SwiftUI
#if os(macOS)
import AppKit
typealias PlatformView = NSView
#else
import UIKit
typealias PlatformView = UIView
#endif

/// A picture to draw on. One finger or the pointer draws, two fingers move and zoom.
/// It fills its space and rests in what `insets` leave, and it shows nothing around the picture.
public struct MarkupCanvas {
    let editor: MarkupEditor, insets: EdgeInsets
    @Environment(\.theme) private var theme
    @Environment(\.motion) private var motion
    public init(editor: MarkupEditor, insets: EdgeInsets = .init()) { self.editor = editor; self.insets = insets }

    /// Where a picture of this size rests. A small one grows a little, so there is something to draw on.
    public static func restingFrame(for size: CGSize, in space: CGSize, insets: EdgeInsets) -> CGRect {
        let room = CGRect(x: insets.leading, y: insets.top, width: max(space.width - insets.leading - insets.trailing, 1), height: max(space.height - insets.top - insets.bottom, 1))
        let scale = min(room.width / max(size.width, 1), room.height / max(size.height, 1), max(1, min(2, 240 / max(size.width, size.height, 1))))
        let w = size.width * scale, h = size.height * scale
        return CGRect(x: room.midX - w / 2, y: room.midY - h / 2, width: w, height: h)
    }

    @MainActor private func update(_ view: MarkupScroll) {
        // Reading these here is what brings changes from the bar.
        _ = (editor.markup, editor.tool, editor.chosen, editor.typing)
        view.stage.accent = theme.accent; view.moves = motion.slide != nil
        view.insets = insets
        view.refresh()
    }
}

#if os(macOS)
extension MarkupCanvas: NSViewRepresentable {
    public func makeNSView(context: Context) -> NSView { MarkupScroll(editor) }
    public func updateNSView(_ view: NSView, context: Context) { update(view as! MarkupScroll) }
}
#else
extension MarkupCanvas: UIViewRepresentable {
    public func makeUIView(context: Context) -> UIView { MarkupScroll(editor) }
    public func updateUIView(_ view: UIView, context: Context) { update(view as! MarkupScroll) }
}
#endif

extension MarkupEditor {
    /// What a press at the end of the words does, and what VoiceOver says for each mark.
    func name(of m: Mark) -> String {
        let what = switch m.kind {
        case .pen: "\(m.color.name) drawing"
        case .line: "\(m.color.name) line"
        case .arrow: "\(m.color.name) arrow pointing \(Self.way(m))"
        case .box: "\(m.color.name) box"
        case .oval: "\(m.color.name) oval"
        case .text: "Text, \(m.text ?? "")"
        case .number: "Number \(firstNumber + (numbers.firstIndex(of: m.id) ?? 0))"
        case .hide: "Hidden area"
        }
        return what + ", " + place(of: m)
    }
    private static func way(_ m: Mark) -> String {
        let a = m.points[0], b = m.points[1], turn = Int((atan2(b.y - a.y, b.x - a.x) / (.pi / 4)).rounded())
        return ["right", "down and right", "down", "down and left", "left", "up and left", "up", "up and right"][(turn + 8) % 8]
    }
    private func place(of m: Mark) -> String {
        let at = MarkShape.bounds(m).middle, x = (at.x - area.minX) / area.width, y = (at.y - area.minY) / area.height
        let row = y < 0.34 ? "top" : y > 0.66 ? "bottom" : "", column = x < 0.34 ? "left" : x > 0.66 ? "right" : ""
        return row.isEmpty && column.isEmpty ? "in the middle" : [row, column].filter { !$0.isEmpty }.joined(separator: " ")
    }
}
