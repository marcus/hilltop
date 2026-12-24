import SwiftUI

/// Code, with its own sideways scroll and a button to copy it. A very long one shows its beginning until you ask for the rest.
struct CodeBlock: View {
    @Environment(\.theme) private var theme
    @Environment(ChatStore.self) private var store: ChatStore?
    @Environment(\.opensDown) private var opensDown
    let code: String
    let language: String
    @State private var hovering = false
    @Environment(\.previewControls) private var preview
    @State private var copied = false
    /// Folding has to save more than a few lines.
    static let most = 30, first = 20

    var body: some View {
        let count = code.utf8.count { $0 == UInt8(ascii: "\n") } + 1, folds = count > Self.most && store?.unfolded.contains(code) == false
        let shown = folds ? code.split(separator: "\n", maxSplits: Self.first, omittingEmptySubsequences: false).prefix(Self.first).joined(separator: "\n") : code
        VStack(alignment: .leading, spacing: 0) {
            words(shown, foot: folds ? 0 : 9).mask { if folds { Fade(height: 36) } else { Rectangle() } }
            if folds {
                Button {
                    if let opensDown { opensDown.make { store?.unfolded.insert(code) } } else { store?.unfolded.insert(code) }
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("Show All").font(theme.type.button).foregroundStyle(Color(theme.accent))
                        Text("\(count) lines").font(theme.type.detail).foregroundStyle(Color(theme.secondary))
                    }
                    .padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: Self.row, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .background(Color(theme.code), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(alignment: .topTrailing) { copy }
        // The button for reacting goes beside the last line.
        .alignmentGuide(.lastTextBaseline) { $0.height - 12 }
        .onHover { hovering = $0 }
        .task(id: copied) { if copied { try? await Task.sleep(for: .seconds(1.5)); copied = false } }
    }

    #if os(macOS)
    private static let row: CGFloat = 34, end: CGFloat = 14
    #else
    /// The end of a long line can be scrolled out from under the button.
    private static let row: CGFloat = 44, end: CGFloat = 44
    #endif

    @ViewBuilder private func words(_ code: String, foot: CGFloat) -> some View {
        let parts = Diff.isDiff(code, language: language) ? Diff.parts(code.components(separatedBy: "\n")) : []
        // Each part is a view. Beyond this many it's drawn as it was written.
        if parts.isEmpty || parts.count > MessageBlock.mostCells {
            sideways(Coloring(code: code, language: language), foot)
        } else {
            sideways(Changes(parts: parts), foot)
                // The color of a line runs from edge to edge, however far the words have been scrolled.
                .background(alignment: .topLeading) { Changes(parts: parts, bands: true).font(theme.type.code).lineSpacing(2).padding(.top, 9).accessibilityHidden(true) }
        }
    }
    private func sideways(_ words: some View, _ foot: CGFloat) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            words.font(theme.type.code).lineSpacing(2).fixedSize().padding(.leading, 14).padding(.trailing, Self.end).padding(.top, 9).padding(.bottom, foot)
                #if os(iOS)
                .frame(minHeight: Self.row)
                #endif
        }
    }

    #if os(macOS)
    @ViewBuilder private var copy: some View {
        if hovering || copied || preview == "*" {
            let label = copied ? "Copied" : "Copy Code"
            ToolButton(label, symbol: copied ? "checkmark" : "doc.on.doc", action: take)
                .overlay { Label(text: label).allowsHitTesting(false).accessibilityHidden(true) }
                .background(Color(theme.code), in: Circle()).padding(3)
        }
    }
    /// The code scrolls in a view of the system's own, which keeps the button's label from showing. This one is above it.
    private struct Label: NSViewRepresentable {
        let text: String
        func makeNSView(context: Context) -> NSView { NSView() }
        func updateNSView(_ view: NSView, context: Context) { view.toolTip = text }
    }
    #else
    /// Always there, because nothing points at a phone. The first line fades out before it.
    private var copy: some View {
        Button(action: take) {
            Image(systemName: copied ? "checkmark" : "doc.on.doc").font(theme.type.secondaryText.weight(.medium)).foregroundStyle(Color(theme.secondary))
                .modifier(Becomes(value: copied)).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .background(LinearGradient(stops: [.init(color: Color(theme.code).opacity(0), location: 0), .init(color: Color(theme.code), location: 0.3)], startPoint: .leading, endPoint: .trailing))
        .clipShape(UnevenRoundedRectangle(topTrailingRadius: 10, style: .continuous))
    }
    #endif
    /// All of it, also what is folded away.
    private func take() { Clipboard.copy(code); copied = true }

    /// On its own, so pointing at the code doesn't color it again.
    private struct Coloring: View {
        @Environment(\.theme) private var theme
        let code: String
        let language: String
        var body: some View {
            var text = AttributedString(), at = 0
            let letters = Array(code)
            for span in CodeColors.spans(code, language: language) {
                text += AttributedString(String(letters[at..<span.range.lowerBound]))
                var part = AttributedString(String(letters[span.range]))
                part.foregroundColor = Color(color(span.kind))
                text += part; at = span.range.upperBound
            }
            return Text(text + AttributedString(String(letters[at...])))
        }
        private func color(_ kind: CodeColors.Kind) -> UInt32 {
            switch kind {
            case .comment: theme.secondary
            case .string: theme.codeString
            case .number: theme.codeNumber
            case .word: theme.codeWord
            }
        }
    }

    /// Lines that came are in full ink, and lines that went are lighter. Their signs are heavy, so nobody has to see the colors.
    private struct Changes: View {
        @Environment(\.theme) private var theme
        let parts: [Diff.Part]
        /// Only the color behind the lines, as wide as there is room.
        var bands = false
        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                    if bands {
                        Text(part.text).lineLimit(part.lines.count).fixedSize(horizontal: false, vertical: true).hidden().padding(.vertical, 1)
                            .frame(maxWidth: .infinity, alignment: .leading).background { Rectangle().fill(band(part.kind)) }
                    } else { Text(words(part)).foregroundStyle(Color(part.kind == .added || part.kind == .same ? theme.ink : theme.secondary)).padding(.vertical, 1) }
                }
            }
        }
        private func band(_ kind: Diff.Kind) -> Color {
            switch kind {
            case .added: Color(theme.codeAdded)
            case .removed: Color(theme.codeRemoved)
            case .same, .about: .clear
            }
        }
        private func words(_ part: Diff.Part) -> AttributedString {
            guard part.kind == .added || part.kind == .removed else { return AttributedString(part.text) }
            return part.lines.enumerated().reduce(into: AttributedString()) { out, line in
                var sign = AttributedString(String(line.element.prefix(1)))
                sign.font = theme.type.code.weight(.bold); sign.foregroundColor = Color(part.kind == .added ? theme.codeString : theme.codeNumber)
                out += (line.offset > 0 ? AttributedString("\n") : AttributedString()) + sign + AttributedString(String(line.element.dropFirst()))
            }
        }
    }

    /// The last lines before the rest fade out.
    private struct Fade: View {
        let height: CGFloat
        var body: some View {
            VStack(spacing: 0) {
                Rectangle()
                LinearGradient(colors: [.black, .black.opacity(0.15)], startPoint: .top, endPoint: .bottom).frame(height: height)
            }
        }
    }
}

/// Makes a change that lets a row grow, and keeps the top of that row where it is. At the end of a chat it would grow upward otherwise.
struct OpensDown: Equatable {
    /// The row. Two for the same one do the same, so nothing is drawn again for a new one.
    let row: String
    let make: @MainActor (_ change: () -> Void) -> Void
    static func == (a: Self, b: Self) -> Bool { a.row == b.row }
}

extension EnvironmentValues {
    @Entry var opensDown: OpensDown? = nil
}
