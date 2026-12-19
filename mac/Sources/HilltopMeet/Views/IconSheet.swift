#if os(macOS)
import SwiftUI

/// Icons from the catalog, for judging artwork. Not part of the app.
public struct IconSheet: View {
    public init() {}
    public var body: some View { Sheet().modifier(Themed()) }

    private struct Sheet: View {
        @Environment(\.theme) private var theme
        var body: some View {
            VStack(alignment: .leading, spacing: 14) {
                ForEach([Member.Kind.person, .agent], id: \.self) { kind in
                    let entries = IconCatalog.all.filter { $0.kind == kind }
                    Text(kind == .person ? "People" : "Agents").font(.system(size: 18, weight: .bold)).foregroundStyle(Color(theme.ink))
                    HStack { ForEach(entries.prefix(11)) { MemberIcon(name: $0.name, kind: kind, size: 72).frame(maxWidth: .infinity) } }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 25), spacing: 8) { ForEach(entries) { MemberIcon(name: $0.name, kind: kind, size: 28) } }
                    Spacer(minLength: 0)
                }
                HStack(spacing: 12) {
                    Text("Unknown name").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color(theme.ink))
                    MemberIcon(name: "future-1", kind: .person, size: 40); MemberIcon(name: "future-1", kind: .agent, size: 40)
                }
            }
            .padding(32).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(theme.page))
        }
    }
}

/// What the invite button opens, on its own. Popovers don't appear in offscreen renders. Not part of the app.
public struct AddSheet: View {
    let store: ChatStore
    let showing: ChatStore.AddPopover
    public init(store: ChatStore, showing: ChatStore.AddPopover = .both) { self.store = store; self.showing = showing }
    public var body: some View {
        if let chat = store.selected {
            AddPopover(store: store, chat: chat, showing: showing).modifier(Themed())
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18)).compositingGroup()
                .shadow(color: .black.opacity(0.14), radius: 12, y: 4)
        }
    }
}
#endif
