import SwiftUI

/// Whom something is for, as in Messages: a line with the people you picked and room to type a name, and those you can still pick under it.
struct PeoplePicker: View {
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var type
    /// Everyone there is to pick from, and the chat or group their icons come from.
    let people: [Member], room: Chat
    @Binding var picked: [Member.ID]
    var label = "To"
    let placeholder: String
    /// Why someone can’t be picked, in a few words beside their name. Nil when they can.
    var refusal: (Member) -> String? = { _ in nil }
    /// How many rows show before the rest scrolls. Nil where the page scrolls as a whole.
    var rows: Int?
    /// Return, with nothing typed.
    var submit: () -> Void = {}
    @State private var text = ""
    /// The one Return picks.
    @State private var choice = 0
    @State private var pointed: Member.ID?
    @FocusState private var typing: Bool
    #if os(macOS)
    private static let icon: CGFloat = 24, row: CGFloat = 36, token: CGFloat = 26, gap: CGFloat = 10
    #else
    private static let icon: CGFloat = 36, row: CGFloat = 52, token: CGFloat = 36, gap: CGFloat = 12
    #endif

    private var query: String { text.trimmingCharacters(in: .whitespaces) }
    private var chosen: [Member] { picked.compactMap { id in people.first { $0.id == id } } }
    /// Those you can pick, and then the others.
    private var found: [Member] {
        let all = people.filter { m in !picked.contains(m.id) && (query.isEmpty || m.name.localizedStandardContains(query)) }
        return all.filter { refusal($0) == nil } + all.filter { refusal($0) != nil }
    }

    var body: some View {
        let found = found
        VStack(alignment: .leading, spacing: 0) {
            FormLine(label) {
                Wrapping(gap: 6, between: 6, lastFills: 96) {
                    ForEach(chosen) { token($0) }
                    field.frame(minHeight: Self.token)
                }
            }
            if !found.isEmpty {
                if let rows, found.count > rows {
                    // Half a row more, so it shows that there are others.
                    ScrollView { list(found) }.frame(height: (CGFloat(rows) + 0.5) * Self.row * max(1, scale))
                } else { list(found) }
            }
        }
        .onChange(of: text) { choice = 0 }
    }
    private var scale: CGFloat {
        #if os(macOS)
        theme.type.chrome
        #else
        1
        #endif
    }

    private var field: some View {
        PlainField(label: placeholder, text: $text).focused($typing).autocorrectionDisabled().accessibilityLabel("Name of someone")
            .onSubmit {
                if query.isEmpty { submit() } else if let one = found.dropFirst(choice).first, refusal(one) == nil { pick(one) }
                typing = true
            }
            #if os(macOS)
            .onKeyPress(.downArrow) { choice = min(choice + 1, max(found.count { refusal($0) == nil } - 1, 0)); return .handled }
            .onKeyPress(.upArrow) { choice = max(choice - 1, 0); return .handled }
            #endif
            .onKeyPress(.delete) {
                guard text.isEmpty, !picked.isEmpty else { return .ignored }
                picked.removeLast(); return .handled
            }
    }

    private func token(_ m: Member) -> some View {
        Button { picked.removeAll { $0 == m.id } } label: {
            HStack(spacing: 6) {
                MemberIcon(m, in: room, size: Self.token - 8)
                Text(m.name).font(theme.type.button).foregroundStyle(Color(theme.ink)).lineLimit(1)
                Image(systemName: "xmark").font(theme.type.smallSymbol.weight(.semibold)).foregroundStyle(Color(theme.secondary))
            }
            .padding(.leading, 4).padding(.trailing, 10).frame(minHeight: Self.token)
            .background(Color(theme.control), in: Capsule()).contentShape(Capsule())
        }
        .buttonStyle(.plain).help("Remove \(m.name)").accessibilityLabel(m.label).accessibilityHint("Takes the name out")
    }

    private func list(_ found: [Member]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(found.enumerated()), id: \.element.id) { i, m in
                let why = refusal(m)
                Button { pick(m) } label: {
                    HStack(spacing: Self.gap) {
                        MemberIcon(m, in: room, size: Self.icon).opacity(why == nil ? 1 : 0.45)
                        // Very large text has no room for both on one line.
                        (type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: Self.gap))) {
                            Text(m.name).font(theme.type.control).foregroundStyle(Color(theme.ink)).opacity(why == nil ? 1 : 0.45)
                            if let about = why ?? m.whose { Text(about).font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary)) }
                        }
                        Spacer(minLength: 0)
                    }.lineLimit(1)
                    .padding(.horizontal, 8).frame(minHeight: Self.row)
                    .background(why == nil && (m.id == pointed || i == choice && !query.isEmpty) ? Color(theme.selection) : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(why != nil).onHover { pointed = $0 ? m.id : pointed == m.id ? nil : pointed }
                .accessibilityLabel([m.name, why ?? m.whose].compactMap { $0 }.joined(separator: ", ")).accessibilityHint(why == nil ? "Adds the name" : "")
            }
        }
        .padding(.horizontal, -8).padding(.vertical, 6)
    }

    private func pick(_ m: Member) { picked.append(m.id); text = ""; pointed = nil }
}

/// One line of a small sheet: what it is, then the thing itself, as at the top of a message in Mail.
struct FormLine<Content: View>: View {
    @Environment(\.theme) private var theme
    let label: String, content: Content
    init(_ label: String, @ViewBuilder content: () -> Content) { self.label = label; self.content = content() }
    #if os(macOS)
    private static var height: CGFloat { 42 }
    private static var line: CGFloat { 26 }
    #else
    private static var height: CGFloat { 52 }
    private static var line: CGFloat { 36 }
    #endif
    var body: some View {
        VStack(spacing: 0) {
            // Level with the first line of what it names.
            HStack(alignment: .top, spacing: 8) {
                Text(label).foregroundStyle(Color(theme.secondary)).frame(minHeight: Self.line).accessibilityHidden(true)
                content.frame(maxWidth: .infinity, minHeight: Self.line, alignment: .leading)
            }
            .font(theme.type.control).padding(.vertical, 8).frame(minHeight: Self.height)
            Color(theme.divider).frame(height: 1)
        }
    }
}
