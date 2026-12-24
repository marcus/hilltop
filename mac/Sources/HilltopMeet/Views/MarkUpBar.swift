import SwiftUI

extension MarkTool {
    /// The key that picks it. Each is the first letter of its name.
    var key: Character { name.lowercased().first! }
}
extension MarkWidth {
    /// Of the dot that stands for it.
    fileprivate var dot: CGFloat { switch self { case .thin: 6; case .medium: 11; case .thick: 17 } }
}

/// The tools, and one well for color and width. It floats over the picture, near the thumb on an iPhone.
struct MarkUpBar: View {
    @Environment(\.theme) private var theme
    @Environment(\.motion) private var motion
    @Bindable var editor: MarkupEditor
    /// The colors and widths are out.
    @Binding var inks: Bool
    let done: () -> Void
    @Namespace private var places
    @Environment(\.previewPointer) private var preview
    @State private var pointed: Spot?
    @State private var tip: Spot?

    #if os(macOS)
    static let cell: CGFloat = 36, height: CGFloat = 48
    #else
    static let cell: CGFloat = 44, height: CGFloat = 52, row: CGFloat = 44, gap: CGFloat = 12
    #endif

    #if os(macOS)
    var body: some View {
        VStack(spacing: 2) {
            if inks {
                HStack(spacing: 0) { colors; Color.clear.frame(width: 16, height: 1); widths }.transition(.opacity)
            }
            HStack(spacing: 2) {
                tools
                well.padding(.leading, 10)
                undo
                doneButton.padding(.leading, 6)
            }
        }
        .padding(6).modifier(FloatingBar())
        .overlayPreferenceValue(Spots.self) { spots in
            GeometryReader { bar in
                if let tip = tip ?? (preview ? Spot(tool: .number) : nil), let at = spots[tip] { MarkUpTip(spot: tip).fixedSize().position(x: bar[at].midX, y: -26).transition(.opacity) }
            }.allowsHitTesting(false).accessibilityHidden(true)
        }
        .animation(motion.quick, value: tip)
        .task(id: pointed) {
            // It waits for the pointer to rest, and then follows it along the bar.
            if tip == nil || pointed == nil { try? await Task.sleep(for: .milliseconds(pointed == nil ? 120 : 450)) }
            if !Task.isCancelled { tip = pointed }
        }
        .modifier(Bar(isDrawing: editor.isDrawing, inks: $inks))
    }
    #else
    /// On its side a phone has no height to spare, and an iPad has the width.
    let inOneRow: Bool
    var body: some View {
        Group { if inOneRow { row } else { rows } }.modifier(Bar(isDrawing: editor.isDrawing, inks: $inks))
    }
    private var row: some View {
        HStack(spacing: Self.gap) {
            undo.modifier(FloatingBar())
            HStack(spacing: 0) {
                ZStack {
                    if inks { HStack(spacing: 0) { colors; Color.clear.frame(width: 12, height: 1); widths }.transition(.opacity) } else { HStack(spacing: 0) { tools }.transition(.opacity) }
                }.frame(maxWidth: .infinity)
                well
            }
            .padding(4).modifier(FloatingBar()).frame(maxWidth: 470)
            doneButton
        }
    }
    private var rows: some View {
        VStack(spacing: Self.gap) {
            HStack(spacing: 0) {
                undo.modifier(FloatingBar())
                Spacer(minLength: 0)
                if inks { HStack(spacing: 0) { widths }.padding(.horizontal, 6).modifier(FloatingBar()).transition(.opacity) }
                Spacer(minLength: 0)
                doneButton
            }
            // The colors take the place of the tools, so nothing under the thumb moves.
            HStack(spacing: 0) {
                ZStack { if inks { HStack(spacing: 0) { colors }.transition(.opacity) } else { HStack(spacing: 0) { tools }.transition(.opacity) } }.frame(maxWidth: .infinity)
                well
            }
            .padding(4).modifier(FloatingBar())
        }
        .frame(maxWidth: 420)
    }
    #endif

    private struct Bar: ViewModifier {
        let isDrawing: Bool
        @Binding var inks: Bool
        @Environment(\.motion) private var motion
        func body(content: Content) -> some View {
            content.dynamicTypeSize(...DynamicTypeSize.large).accessibilityElement(children: .contain).accessibilityLabel("Mark Up")
                // Chosen, so they step aside for the drawing.
                .onChange(of: isDrawing) { if isDrawing, inks { withAnimation(motion.slide) { inks = false } } }
        }
    }

    // MARK: Its parts

    private var tools: some View {
        ForEach(MarkTool.allCases, id: \.self) { tool in
            let chosen = editor.tool == tool
            Button { withAnimation(motion.slide) { editor.pick(tool) } } label: {
                Image(systemName: editor.symbol(for: tool)).font(theme.type.toolSymbol.weight(.medium)).foregroundStyle(Color(chosen ? theme.accent : theme.ink))
                    .contentTransition(motion.reduced ? .identity : .symbolEffect(.replace))
                    .frame(maxWidth: Self.widest).frame(height: Self.cell)
                    .background { if chosen { Circle().fill(Color(theme.selection)).frame(width: Self.cell, height: Self.cell).matchedGeometryEffect(id: "tool", in: places) } }
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressFeedback()).accessibilityLabel(tool == .shape ? "Shape, \(editor.symbol(for: .shape) == "circle" ? "Oval" : "Box")" : tool.name).accessibilityAddTraits(chosen ? .isSelected : [])
            .modifier(AddsToMiddle(tool: tool, editor: editor))
            .modifier(Pointed(spot: Spot(tool: tool), symbol: editor.symbol(for: tool), pointed: $pointed))
        }
    }
    #if os(macOS)
    private static let widest: CGFloat = cell
    #else
    private static let widest: CGFloat = .infinity
    #endif

    private var colors: some View {
        ForEach(Array(MarkColor.allCases.enumerated()), id: \.element) { i, color in
            Button { withAnimation(motion.quick) { editor.color = color } } label: {
                Swatch(color: color, size: Self.cell / 2).padding(4)
                    .overlay { if editor.color == color { Circle().strokeBorder(Color(theme.accent), lineWidth: 2).matchedGeometryEffect(id: "color", in: places) } }
                    .frame(maxWidth: Self.widest).frame(height: Self.cell).contentShape(Rectangle())
            }
            .buttonStyle(PressFeedback()).accessibilityLabel(color.name).accessibilityAddTraits(editor.color == color ? .isSelected : [])
            .modifier(Pointed(spot: Spot(name: color.name, key: "\(i + 1)"), symbol: "circle.fill", pointed: $pointed))
        }
    }

    private var widths: some View {
        ForEach(MarkWidth.allCases, id: \.self) { width in
            Button { withAnimation(motion.quick) { editor.width = width } } label: {
                Circle().fill(Color(theme.ink)).frame(width: width.dot, height: width.dot).frame(width: Self.cell / 2 + 8, height: Self.cell / 2 + 8)
                    .overlay { if editor.width == width { Circle().strokeBorder(Color(theme.accent), lineWidth: 2).matchedGeometryEffect(id: "width", in: places) } }
                    .frame(width: Self.cell, height: Self.cell).contentShape(Rectangle())
            }
            .buttonStyle(PressFeedback()).accessibilityLabel(width.name).accessibilityAddTraits(editor.width == width ? .isSelected : [])
            .modifier(Pointed(spot: Spot(name: width.name, key: width == .thin ? "[" : width == .thick ? "]" : nil), symbol: "lineweight", pointed: $pointed))
        }
    }

    /// What the next mark is drawn with, at its width. It stays where it is while the colors are out, so the same spot puts them away.
    private var well: some View {
        Button { withAnimation(motion.slide) { inks.toggle() } } label: {
            ZStack {
                Circle().strokeBorder(Color(inks ? theme.accent : theme.outline), lineWidth: inks ? 2 : 1.5).frame(width: Self.cell / 2 + 8, height: Self.cell / 2 + 8)
                Swatch(color: editor.color, size: editor.width.dot)
            }
            .frame(width: Self.cell, height: Self.cell).contentShape(Rectangle())
        }
        .buttonStyle(PressFeedback()).accessibilityLabel("Color and Width").accessibilityValue("\(editor.color.name), \(editor.width.name)")
        .modifier(Pointed(spot: Spot(name: "Color and Width"), symbol: "paintpalette", pointed: $pointed))
    }

    private var undo: some View {
        Button { editor.undo() } label: {
            Image(systemName: "arrow.uturn.backward").font(theme.type.toolSymbol.weight(.medium)).foregroundStyle(Color(editor.canUndo ? theme.ink : theme.secondary))
                .frame(width: Self.cell, height: Self.cell).contentShape(Rectangle())
        }
        .buttonStyle(PressFeedback()).disabled(!editor.canUndo).accessibilityLabel("Undo")
        .modifier(Pointed(spot: Spot(name: "Undo", key: "⌘Z"), symbol: "arrow.uturn.backward", pointed: $pointed))
    }

    private var doneButton: some View {
        #if os(macOS)
        Button("Done", action: done).buttonStyle(ActionButton(height: Self.cell)).modifier(Pointed(spot: Spot(name: "Done", key: "↩"), symbol: "checkmark", pointed: $pointed))
        #else
        Button("Done", action: done).buttonStyle(ActionButton(height: Self.row)).modifier(Pointed(spot: Spot(name: "Done"), symbol: "checkmark", pointed: $pointed))
        #endif
    }
}

/// A dot of color, with an edge so that white shows on white and black on black.
private struct Swatch: View {
    @Environment(\.theme) private var theme
    let color: MarkColor, size: CGFloat
    var body: some View {
        Circle().fill(Color(color.hex)).overlay { Circle().strokeBorder(Color(theme.outline).opacity(color.needsEdge ? 1 : 0), lineWidth: 1) }.frame(width: size, height: size)
    }
}

/// VoiceOver and the keyboard have no place to press, so a mark goes in the middle and is moved from there.
private struct AddsToMiddle: ViewModifier {
    let tool: MarkTool, editor: MarkupEditor
    func body(content: Content) -> some View {
        if tool == .pen || tool == .crop { content } else { content.accessibilityAction(named: "Add to Middle") { editor.place(tool) } }
    }
}

/// One floating piece of glass, or a plain shape in the same place.
struct FloatingBar: ViewModifier {
    @Environment(\.theme) private var theme
    @Environment(\.offscreen) private var offscreen
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: MarkUpBar.height / 2, style: .continuous)
        if #available(macOS 26, iOS 26, *), !offscreen, !solid, contrast != .increased {
            // The symbols have to be plain to see with any picture under them.
            content.glassEffect(.regular.tint(Color(theme.field).opacity(0.6)), in: shape)
        } else {
            content.background(Color(theme.field), in: shape).overlay { shape.strokeBorder(Color(theme.outline).opacity(contrast == .increased ? 1 : 0.35), lineWidth: 0.75).allowsHitTesting(false) }
                .shadow(color: .black.opacity(0.14), radius: 12, y: 4)
        }
    }
}

// MARK: What the pointer rests on

private struct Spot: Hashable {
    var name: String, key: String? = nil
    init(name: String, key: String? = nil) { self.name = name; self.key = key }
    init(tool: MarkTool) { self.init(name: tool.name, key: tool.key.uppercased()) }
}
private struct Spots: PreferenceKey {
    static let defaultValue: [Spot: Anchor<CGRect>] = [:]
    static func reduce(value: inout [Spot: Anchor<CGRect>], nextValue: () -> [Spot: Anchor<CGRect>]) { value.merge(nextValue()) { $1 } }
}
private struct Pointed: ViewModifier {
    let spot: Spot, symbol: String
    @Binding var pointed: Spot?
    func body(content: Content) -> some View {
        #if os(macOS)
        content.anchorPreference(key: Spots.self, value: .bounds) { [spot: $0] }
            .onHover { inside in if inside { pointed = spot } else if pointed == spot { pointed = nil } }
        #else
        // The bar keeps its size with large text, so what a finger rests on is shown large instead.
        content.accessibilityShowsLargeContentViewer { Label(spot.name, systemImage: symbol) }
        #endif
    }
}
#if os(macOS)
/// Its name, and the key that does the same.
private struct MarkUpTip: View {
    @Environment(\.theme) private var theme
    let spot: Spot
    var body: some View {
        HStack(spacing: 8) {
            Text(spot.name).foregroundStyle(Color(theme.ink))
            if let key = spot.key { Text(key).foregroundStyle(Color(theme.secondary)) }
        }
        .font(theme.type.button).padding(.horizontal, 12).frame(height: 30)
        // A plain fill, because both have to be read over any picture.
        .background(Color(theme.field), in: Capsule()).overlay { Capsule().strokeBorder(Color(theme.outline).opacity(0.35), lineWidth: 0.75) }
        .shadow(color: .black.opacity(0.14), radius: 8, y: 3)
    }
}
#endif
