import SwiftUI

/// One plain row of formatting buttons between your words and the keyboard. Each shows when it's on where you're writing.
/// What doesn't fit goes into a menu at the end, as in a narrow window on the Mac. Each takes its share of the width, up to the next.
struct FormatRow: View {
    @Environment(\.theme) private var theme
    let writing: Writing
    private static let target: CGFloat = 44

    var body: some View {
        GeometryReader { g in
            let room = Int(g.size.width / Self.target), all = Format.allCases, shown = room >= all.count ? all : Array(all.prefix(max(room - 1, 0)))
            HStack(spacing: 0) {
                ForEach(shown) { format in
                    Button { writing.apply(format) } label: { FormatSymbol(name: format.symbol, on: writing.on.contains(format)).frame(maxWidth: .infinity).contentShape(Rectangle()) }
                        .buttonStyle(.plain).accessibilityLabel(format.name).accessibilityAddTraits(writing.on.contains(format) ? .isSelected : [])
                        .accessibilityShowsLargeContentViewer { Label(format.name, systemImage: format.symbol) }
                        .overlay(alignment: .leading) {
                            if format == .bullets || format == .code {
                                Color(theme.outline).opacity(0.45).frame(width: 1, height: 20).allowsHitTesting(false)
                            }
                        }
                }
                if shown.count < all.count { FormatMenu(writing: writing, formats: Array(all.dropFirst(shown.count))) }
            }
        }
        .frame(height: Self.target).padding(.horizontal, 4)
        .overlay(alignment: .top) { Color(theme.divider).frame(height: 1).padding(.horizontal, 16) }
        .accessibilityElement(children: .contain).accessibilityLabel("Formatting")
    }
}

/// Shows the row of buttons and puts it away again, on a phone on its side.
struct FormatButton: View {
    @Binding var shows: Bool

    var body: some View {
        Button { shows.toggle() } label: { FormatSymbol(name: "textformat", on: shows).frame(minWidth: 44).contentShape(Rectangle()) }
            .buttonStyle(.plain).accessibilityLabel("Formatting").accessibilityAddTraits(shows ? .isSelected : [])
            .accessibilityShowsLargeContentViewer { Label("Formatting", systemImage: "textformat") }
    }
}

/// The formats there is no room for. On a phone on its side with very large text, that is all of them.
struct FormatMenu: View {
    let writing: Writing
    var formats = Format.allCases

    var body: some View {
        let on = writing.on.intersection(formats), all = formats.count == Format.allCases.count, name = all ? "Formatting" : "More Formatting", usual = all ? "textformat" : "ellipsis"
        Menu {
            ForEach(formats) { format in
                Toggle(isOn: Binding { writing.on.contains(format) } set: { _ in writing.apply(format) }) { Label(format.name, systemImage: format.symbol) }
            }
        } label: { FormatSymbol(name: formats.first { on.contains($0) }?.symbol ?? usual, on: !on.isEmpty).frame(minWidth: 44, maxWidth: all ? nil : .infinity).contentShape(Rectangle()) }
            .menuOrder(.fixed).buttonStyle(.plain).accessibilityLabel(name)
            .accessibilityShowsLargeContentViewer { Label(name, systemImage: usual) }
    }
}

private struct FormatSymbol: View {
    @Environment(\.theme) private var theme
    let name: String, on: Bool

    var body: some View {
        // Lighter than the words, and the same size as the other symbols in the box at any size of text.
        Image(systemName: name).font(.secondaryText.weight(.medium)).dynamicTypeSize(...DynamicTypeSize.large).foregroundStyle(Color(on ? theme.accent : theme.secondary))
            .frame(width: 34, height: 34).background(Color(theme.selection).opacity(on ? 1 : 0), in: Circle())
            .frame(height: 44)
    }
}

/// Asks where the words should go, in the place of the buttons, so the keyboard stays where it is.
struct LinkRow: View {
    @Environment(\.theme) private var theme
    struct Ask: Equatable { var address: String, exists: Bool }
    @State var address: String
    let exists: Bool
    /// An address, or nil to take the link away.
    let done: (String?) -> Void
    let cancel: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 0) {
            Button("Cancel", systemImage: "xmark", action: cancel).labelStyle(.iconOnly).font(.secondaryText.weight(.medium)).dynamicTypeSize(...DynamicTypeSize.large)
                .foregroundStyle(Color(theme.secondary)).frame(width: 46, height: 44).contentShape(Rectangle())
            TextField("Address", text: $address, prompt: Text("Address").foregroundStyle(Color(theme.secondary)))
                .focused($focused).keyboardType(.URL).textContentType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.done)
                .foregroundStyle(Color(theme.ink)).onSubmit(finish)
            if exists { choice("Remove") { done(nil) } }
            choice(exists ? "Change" : "Add Link", act: finish).disabled(Links.address(address) == nil)
        }
        .lineLimit(1).frame(minHeight: 44).buttonStyle(PressFeedback())
        // Two buttons leave less for the address.
        .dynamicTypeSize(...(exists ? DynamicTypeSize.xLarge : .accessibility1))
        .onAppear { focused = true }
    }
    private func choice(_ name: String, act: @escaping () -> Void) -> some View {
        Button(action: act) { Text(name).fontWeight(.medium).padding(.horizontal, 12).frame(minHeight: 44).contentShape(Rectangle()) }
            .foregroundStyle(Color(name != "Remove" && Links.address(address) == nil ? theme.secondary : theme.accent)).fixedSize()
    }
    private func finish() { if let address = Links.address(address) { done(address) } }
}
