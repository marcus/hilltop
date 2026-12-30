import SwiftUI

/// Someone who can be ticked.
struct Tick: Identifiable, Equatable {
    enum Face: Equatable { case member(Member, in: Chat), agent(MyAgent) }
    /// What it stands for is in its first letter: a member, a contact or an agent of yours.
    let id: String, name: String
    /// Beside the name.
    var about: String?
    /// Why they can’t be picked, in its place.
    var refused: String?
    let face: Face

    static func members(_ all: [Member], in room: Chat, refusal: (Member) -> String? = { _ in nil }) -> [Tick] { all.map { Tick(id: "m/" + $0.id, name: $0.name, about: $0.whose, refused: refusal($0), face: .member($0, in: room)) } }
    static func known(_ all: [Known], about: String? = nil) -> [Tick] { all.map { Tick(id: "c/" + $0.id, name: $0.member.name, about: about, face: .member($0.member, in: $0.room)) } }
    static func agents(_ all: [MyAgent]) -> [Tick] { all.map { Tick(id: "a/" + $0.id, name: $0.name, about: ["Your agent", $0.listening == false ? Member.notListening : nil].compactMap { $0 }.joined(separator: " · "), face: .agent($0)) } }
    /// The IDs of one kind among those picked.
    static func ids(_ kind: String, in picked: [String]) -> [String] { picked.filter { $0.hasPrefix(kind + "/") }.map { String($0.dropFirst(2)) } }
}

/// People and agents, each with a tick. With more than eight, a field finds them.
struct TickRows: View {
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var type
    let rows: [Tick], label: String
    @Binding var picked: [String]
    @State private var words = ""
    @State private var pointed: String?
    /// The one the arrow keys are on.
    @State private var choice: String?
    @FocusState private var focused: Bool
    #if os(macOS)
    private static let icon: CGFloat = 26, row: CGFloat = 38, gap: CGFloat = 10, shown = 6
    #else
    private static let icon: CGFloat = 36, row: CGFloat = 52, gap: CGFloat = 12
    #endif

    private var many: Bool { rows.count > 8 }
    private var found: [Tick] { many && !words.trimmed.isEmpty ? rows.filter { $0.name.localizedStandardContains(words.trimmed) } : rows }

    var body: some View {
        let found = found
        VStack(alignment: .leading, spacing: 6) {
            if many { find }
            #if os(macOS)
            Group {
                // Half a row more, so it shows that there are others.
                if rows.count > Self.shown { ScrollViewReader { proxy in ScrollView { list(found) }.frame(height: (CGFloat(Self.shown) + 0.5) * Self.row * max(1, theme.type.chrome)).onChange(of: choice) { _, id in if let id { proxy.scrollTo(id) } } } } else { list(found) }
            }
            .focusable(!found.isEmpty, interactions: .edit).focused($focused).focusEffectDisabled()
            .onKeyPress(.downArrow) { move(1) }.onKeyPress(.upArrow) { move(-1) }
            .onKeyPress(.space) { if let one = found.first(where: { $0.id == choice }) { toggle(one) }; return .handled }
            .onChange(of: focused) { _, now in choice = now ? choice ?? found.first { $0.refused == nil }?.id : nil }
            #else
            list(found)
            #endif
        }
        .accessibilityElement(children: .contain).accessibilityLabel(label)
    }
    private func move(_ by: Int) -> KeyPress.Result {
        let all = found.filter { $0.refused == nil }.map(\.id)
        guard !all.isEmpty else { return .ignored }
        choice = all[min(max((all.firstIndex { $0 == choice } ?? -by) + by, 0), all.count - 1)]
        return .handled
    }

    private var find: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Color(theme.secondary)).accessibilityHidden(true)
            PlainField(label: "Find", text: $words).autocorrectionDisabled().accessibilityLabel("Find Someone")
        }
        .font(theme.type.control).padding(.horizontal, 12).frame(minHeight: Self.row - 4).background(Color(theme.control), in: Capsule())
    }

    private func list(_ found: [Tick]) -> some View {
        VStack(spacing: 0) {
            if found.isEmpty { Text("Nobody of that name").font(theme.type.control).foregroundStyle(Color(theme.secondary)).frame(maxWidth: .infinity, minHeight: Self.row, alignment: .leading).padding(.horizontal, 8) }
            ForEach(found) { one in
                let on = picked.contains(one.id), refused = one.refused != nil
                Button { toggle(one) } label: {
                    HStack(spacing: Self.gap) {
                        face(one).opacity(refused ? 0.45 : 1)
                        // Very large text has no room for both on one line.
                        (type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 6))) {
                            Text(one.name).foregroundStyle(Color(refused ? theme.secondary : theme.ink)).layoutPriority(1)
                            if let about = one.refused ?? one.about { Text(about).font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary)) }
                        }.lineLimit(type.isAccessibilitySize ? 2 : 1)
                        Spacer(minLength: 4)
                        if !refused { TickMark(on: on) }
                    }
                    .font(theme.type.control).padding(.horizontal, 8).padding(.vertical, 4).frame(minHeight: Self.row)
                    .background(!refused && (one.id == pointed || one.id == choice) ? Color(theme.selection) : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(refused).onHover { pointed = $0 ? one.id : pointed == one.id ? nil : pointed }.id(one.id)
                .accessibilityLabel([one.name, one.refused ?? one.about].compactMap { $0 }.joined(separator: ", "))
                .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
            }
        }.padding(.horizontal, -8)
    }
    @ViewBuilder private func face(_ one: Tick) -> some View {
        switch one.face {
        case .member(let m, let room): MemberIcon(m, in: room, size: Self.icon)
        case .agent(let a): MemberIcon(name: a.icon ?? IconCatalog.standIn(for: .agent, id: a.id, taken: []), kind: .agent, size: Self.icon, picture: a.picture)
        }
    }
    private func toggle(_ one: Tick) {
        guard one.refused == nil else { return }
        if picked.contains(one.id) { picked.removeAll { $0 == one.id } } else { picked.append(one.id) }
    }
}

/// The circle at the end of a row that can be chosen.
struct TickMark: View {
    @Environment(\.theme) private var theme
    let on: Bool
    #if os(macOS)
    private static let size: CGFloat = 20
    #else
    private static let size: CGFloat = 26
    #endif
    var body: some View {
        ZStack {
            if on {
                Circle().fill(Color(theme.button))
                Image(systemName: "checkmark").font(Theme.check(in: Self.size)).foregroundStyle(Color(theme.onButton))
            } else { Circle().strokeBorder(Color(theme.outline), lineWidth: 1.5) }
        }.frame(width: Self.size, height: Self.size).accessibilityHidden(true)
    }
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
                if !label.isEmpty { Text(label).foregroundStyle(Color(theme.secondary)).frame(minHeight: Self.line).accessibilityHidden(true) }
                content.frame(maxWidth: .infinity, minHeight: Self.line, alignment: .leading)
            }
            .font(theme.type.control).padding(.vertical, 8).frame(minHeight: Self.height)
            Color(theme.divider).frame(height: 1)
        }
    }
}

/// A sheet that asks for a few things and does one: its name, what it asks, and the button.
struct SmallSheet<Content: View, Beside: View>: View {
    @Environment(\.theme) private var theme
    let title: String, action: String?, ready: Bool
    let act: () -> Void, close: () -> Void
    /// To the page this one lies on.
    var back: (() -> Void)?
    var problem: String?
    /// Under the title on a phone, which has no room for more in it.
    var under: String?
    @ViewBuilder let content: Content
    /// What else there is to do, beside the button on a Mac.
    @ViewBuilder let beside: Beside

    var body: some View {
        #if os(macOS)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 4) {
                if let back { ToolButton("Back", symbol: "chevron.backward", action: back).padding(.leading, -8) }
                Text(title).font(theme.type.panelTitle).foregroundStyle(Color(theme.ink)).lineLimit(2).frame(minHeight: 28).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                ToolButton("Close", symbol: "xmark", action: close).keyboardShortcut(.cancelAction)
            }.padding(.bottom, 8)
            VStack(alignment: .leading, spacing: 14) { content; trouble }
            HStack(spacing: 12) {
                beside
                Spacer(minLength: 0)
                if let action { Button(action, action: act).buttonStyle(ActionButton()).keyboardShortcut(.defaultAction).disabled(!ready) }
            }.padding(.top, 20)
        }
        .padding(20).frame(width: theme.type.sheetWidth).background(Color(theme.page))
        #else
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) { content; trouble; beside }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively).background(Color(theme.page))
            .navigationTitle(title).navigationSubtitle(under ?? "").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if let back { Button("Back", systemImage: "chevron.backward", action: back).tint(Color(theme.ink)) } else { Button("Close", systemImage: "xmark", role: .close, action: close).tint(Color(theme.ink)) }
                }
                if let action { ToolbarItem(placement: .confirmationAction) { Button(action, action: act).fontWeight(.semibold).buttonStyle(.glassProminent).tint(Color(theme.button)).disabled(!ready) } }
            }
        }
        #endif
    }
    @ViewBuilder private var trouble: some View {
        if let problem { Text(problem).font(theme.type.secondaryText).foregroundStyle(Color(theme.alert)).fixedSize(horizontal: false, vertical: true) }
    }
}
/// Over a part of a sheet.
struct SheetHeading: View {
    @Environment(\.theme) private var theme
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(theme.type.secondaryText.weight(.semibold)).foregroundStyle(Color(theme.secondary)).accessibilityAddTraits(.isHeader) }
}
