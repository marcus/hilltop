#if os(macOS)
import SwiftUI

/// One plain row of buttons under what you're writing. Each shows when it's on at the insertion point. The narrower it
/// gets, the more of them move into a menu, down to the smallest window with Chat Info open.
struct FormatBar: View {
    @Environment(\.theme) private var theme
    let writing: Writing

    var body: some View {
        // 28 points per target. Keep related controls together as space runs out.
        GeometryReader { g in
            Group {
                switch g.size.width {
                case 270...:
                    HStack(spacing: 4) {
                        group([.bold, .italic, .strikethrough, .link])
                        divider
                        group([.bullets, .numbers, .quote])
                        divider
                        group([.code, .codeBlock])
                    }
                case 168...: some([.bold, .italic, .strikethrough, .link, .code])
                case 112...: some([.bold, .italic, .link])
                case 56...: some([.bold])
                default: FormatMore(writing: writing, formats: Format.allCases)
                }
            }
            // One row takes the place of another at once. Fading, they were both dim while a panel slid.
            .transition(.identity)
        }
        .frame(minWidth: 28, maxWidth: 270).frame(height: 28)
        // The buttons are chosen before a closing panel has made room for them, and ran through Send. A little over, for the focus ring.
        .clipShape(Rectangle().inset(by: -3))
        .accessibilityElement(children: .contain).accessibilityLabel("Formatting")
    }
    private var divider: some View { Color(theme.outline).opacity(0.45).frame(width: 1, height: 16) }
    private func group(_ formats: [Format]) -> some View { HStack(spacing: 0) { ForEach(formats) { FormatButton(format: $0, writing: writing) } } }
    private func some(_ formats: [Format]) -> some View {
        HStack(spacing: 0) { group(formats); FormatMore(writing: writing, formats: Format.allCases.filter { !formats.contains($0) }) }
    }
}

private struct FormatButton: View {
    let format: Format
    let writing: Writing

    var body: some View {
        let on = writing.on.contains(format)
        Button { writing.apply(format) } label: { FormatSymbol(name: format.symbol, on: on) }
            .buttonStyle(.plain).help("\(format.name) (\(format.shortcut))").accessibilityLabel(format.name).accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct FormatSymbol: View {
    @Environment(\.theme) private var theme
    let name: String
    let on: Bool
    @State private var hovering = false

    var body: some View {
        Image(systemName: name).font(theme.type.formatSymbol).foregroundStyle(Color(on ? theme.accent : theme.secondary))
            .frame(width: 28, height: 28)
            .background(Color(on ? theme.selection : theme.control).opacity(on ? 1 : hovering ? 0.7 : 0), in: Circle())
            .contentShape(Rectangle()).onHover { hovering = $0 }
    }
}

private struct FormatMore: View {
    let writing: Writing
    let formats: [Format]

    var body: some View {
        Menu {
            ForEach(formats) { format in
                Toggle(isOn: Binding { writing.on.contains(format) } set: { _ in writing.apply(format) }) { Label(format.name, systemImage: format.symbol) }
            }
        } label: { FormatSymbol(name: writing.on.first { formats.contains($0) }?.symbol ?? "ellipsis", on: !writing.on.isDisjoint(with: formats)) }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("More Formatting").accessibilityLabel("More Formatting")
    }
}

/// The Format menu, for whatever is being written in.
public struct FormatCommands: Commands {
    let store: ChatStore
    public init(store: ChatStore) { self.store = store }

    public var body: some Commands {
        CommandMenu("Format") {
            group([.bold, .italic, .strikethrough, .link]); Divider()
            group([.bullets, .numbers, .quote]); Divider()
            group([.code, .codeBlock])
        }
    }
    private func group(_ formats: [Format]) -> some View {
        ForEach(formats) { format in
            Toggle(format.menuName, isOn: Binding { store.formatting?.on.contains(format) == true } set: { _ in store.formatting?.apply(format) })
                .keyboardShortcut(format == .link && store.formatting?.takesLink != true ? nil : KeyboardShortcut(KeyEquivalent(format.key.0), modifiers: format.modifiers))
                .disabled(store.formatting == nil)
        }
    }
}

private extension Format {
    var modifiers: EventModifiers {
        var out: EventModifiers = .command
        if key.shift { out.insert(.shift) }
        if key.option { out.insert(.option) }
        return out
    }
}

/// Asks where the selected words should go.
struct LinkField: View {
    @Environment(\.theme) private var theme
    @State var address: String
    let exists: Bool
    /// An address, or nil to take the link away.
    let done: (String?) -> Void
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            PlainField(label: "Address", text: $address).focused($focused).frame(width: 230)
                .padding(.horizontal, 12).frame(minHeight: 32)
                .modifier(FieldSurface(focused: focused))
                .onSubmit(finish)
            if exists { Button("Remove") { done(nil) }.buttonStyle(ActionButton(primary: false)) }
            Button(exists ? "Change" : "Add Link", action: finish).buttonStyle(ActionButton()).disabled(Links.address(address) == nil)
        }
        // A popover asks for the smallest size that fits, which would squeeze the buttons.
        .fixedSize().font(theme.type.control).padding(12).onAppear { focused = true }
    }
    private func finish() { if let address = Links.address(address) { done(address) } }
}
#endif
