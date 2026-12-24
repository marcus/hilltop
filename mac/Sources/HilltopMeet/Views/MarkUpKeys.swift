import SwiftUI
#if os(macOS)
import AppKit

/// Has the keyboard while a picture is being marked up, except while words are written on it.
struct MarkUpKeys: NSViewRepresentable {
    let editor: MarkupEditor, isTyping: Bool, close: () -> Void
    func makeNSView(context: Context) -> Catcher { Catcher() }
    func updateNSView(_ view: Catcher, context: Context) {
        view.editor = editor; view.close = close
        if !isTyping { view.take() }
    }

    final class Catcher: NSView, NSMenuItemValidation {
        var editor: MarkupEditor?, close: () -> Void = {}
        override var acceptsFirstResponder: Bool { true }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); take() }
        func take() {
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window, self.editor?.isTyping != true, window.firstResponder !== self else { return }
                window.makeFirstResponder(self)
            }
        }

        override func keyDown(with event: NSEvent) {
            guard let editor else { return super.keyDown(with: event) }
            let held = event.modifierFlags.intersection([.command, .option, .control, .shift]), step: CGFloat = held.contains(.shift) ? 10 : 1
            guard held.isDisjoint(with: [.command, .option, .control]) else { return super.keyDown(with: event) }
            switch event.specialKey {
            case .carriageReturn?, .enter?: return close()
            case .delete?, .deleteForward?, .backspace?: return editor.deleteChosen()
            case .leftArrow?: return editor.nudge(-step, 0)
            case .rightArrow?: return editor.nudge(step, 0)
            case .upArrow?: return editor.nudge(0, -step)
            case .downArrow?: return editor.nudge(0, step)
            case .tab?: return editor.chooseNext(1)
            case .backTab?: return editor.chooseNext(-1)
            default: break
            }
            if event.charactersIgnoringModifiers == "\u{1b}" { return cancelOperation(nil) }
            if !MarkUpKey.press(event.charactersIgnoringModifiers ?? "", on: editor) { super.keyDown(with: event) }
        }
        override func cancelOperation(_ sender: Any?) { if editor?.escape() != true { close() } }

        // The Edit menu finds these here.
        @objc func undo(_ sender: Any?) { editor?.undo() }
        @objc func redo(_ sender: Any?) { editor?.redo() }
        @objc func delete(_ sender: Any?) { editor?.deleteChosen() }
        /// The picture as it looks now.
        @objc func copy(_ sender: Any?) {
            guard let image = editor?.still(maxPixels: 8000) else { return }
            Clipboard.board.clearContents(); Clipboard.board.writeObjects([NSImage(cgImage: image, size: .zero)])
        }
        func validateMenuItem(_ item: NSMenuItem) -> Bool {
            switch item.action {
            case #selector(undo(_:)): editor?.canUndo == true
            case #selector(redo(_:)): editor?.canRedo == true
            case #selector(delete(_:)): editor?.chosen != nil
            default: true
            }
        }
    }
}
#else
import UIKit

/// The same keys on a keyboard that is attached, and Undo with a shake or three fingers.
struct MarkUpKeys: UIViewRepresentable {
    let editor: MarkupEditor, isTyping: Bool, close: () -> Void
    func makeUIView(context: Context) -> Catcher { let view = Catcher(); view.isUserInteractionEnabled = false; return view }
    func updateUIView(_ view: Catcher, context: Context) {
        view.editor = editor; view.close = close
        if !isTyping { view.take() }
    }

    final class Catcher: UIView {
        var editor: MarkupEditor?, close: () -> Void = {}
        override var canBecomeFirstResponder: Bool { true }
        override func didMoveToWindow() { super.didMoveToWindow(); take() }
        /// This also puts away the keyboard the message box had.
        func take() { DispatchQueue.main.async { [weak self] in if let self, self.window != nil, self.editor?.isTyping != true, !self.isFirstResponder { self.becomeFirstResponder() } } }

        override var keyCommands: [UIKeyCommand]? {
            let plain = MarkTool.allCases.map { String($0.key) } + (1...MarkColor.allCases.count).map(String.init) + ["[", "]", " ", "\r", "\t", "\u{8}", UIKeyCommand.inputEscape]
            let arrows = [UIKeyCommand.inputLeftArrow, UIKeyCommand.inputRightArrow, UIKeyCommand.inputUpArrow, UIKeyCommand.inputDownArrow]
            let keys = (plain + arrows).map { UIKeyCommand(input: $0, modifierFlags: [], action: #selector(key(_:))) } + (arrows + ["\t"]).map { UIKeyCommand(input: $0, modifierFlags: .shift, action: #selector(key(_:))) }
            for key in keys { key.wantsPriorityOverSystemBehavior = true }
            return keys
        }
        @objc private func key(_ key: UIKeyCommand) {
            guard let editor, let input = key.input else { return }
            let shift = key.modifierFlags.contains(.shift), step: CGFloat = shift ? 10 : 1
            switch input {
            case "\r": close()
            case UIKeyCommand.inputEscape: if !editor.escape() { close() }
            case "\u{8}": editor.deleteChosen()
            case "\t": editor.chooseNext(shift ? -1 : 1)
            case UIKeyCommand.inputLeftArrow: editor.nudge(-step, 0)
            case UIKeyCommand.inputRightArrow: editor.nudge(step, 0)
            case UIKeyCommand.inputUpArrow: editor.nudge(0, -step)
            case UIKeyCommand.inputDownArrow: editor.nudge(0, step)
            default: _ = MarkUpKey.press(input, on: editor)
            }
        }

        private final class Undoing: UndoManager {
            weak var view: Catcher?
            override var canUndo: Bool { view?.editor?.canUndo == true }
            override var canRedo: Bool { view?.editor?.canRedo == true }
            override func undo() { view?.editor?.undo() }
            override func redo() { view?.editor?.redo() }
        }
        private lazy var undoing: Undoing = { let undoing = Undoing(); undoing.view = self; undoing.disableUndoRegistration(); return undoing }()
        override var undoManager: UndoManager? { undoing }
    }
}
#endif

@MainActor enum MarkUpKey {
    /// A letter for each tool, a digit for each color, [ and ] for the width, and the space bar to put a mark in the middle.
    static func press(_ key: String, on editor: MarkupEditor) -> Bool {
        guard key.count == 1, let key = key.lowercased().first else { return false }
        if let tool = MarkTool.allCases.first(where: { $0.key == key }) { editor.pick(tool); return true }
        if let digit = key.wholeNumberValue, MarkColor.allCases.indices.contains(digit - 1) { editor.color = MarkColor.allCases[digit - 1]; return true }
        switch key {
        case "[", "]":
            let i = editor.width.rawValue + (key == "]" ? 1 : -1)
            if let width = MarkWidth(rawValue: i) { editor.width = width }
        case " ": editor.place(editor.tool)
        default: return false
        }
        return true
    }
}
