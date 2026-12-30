import SwiftUI

/// The open chats of a group. Pressing one looks inside, and joins nothing.
public struct BrowseChats: View {
    @Environment(\.theme) private var theme
    let store: ChatStore, id: ChatGroup.ID
    @State private var pointed: Chat.ID?
    public init(store: ChatStore, group: ChatGroup.ID) { self.store = store; id = group }
    #if os(macOS)
    private static let column: CGFloat = 20, gap: CGFloat = 8, row: CGFloat = 48, inset: CGFloat = 12, button: CGFloat = 32
    #else
    private static let column: CGFloat = 28, gap: CGFloat = 12, row: CGFloat = 64, inset: CGFloat = 20, button: CGFloat = 44
    #endif

    public var body: some View {
        let title = store.group(id).map { "Chats in \($0.title)" } ?? ""
        #if os(macOS)
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(title).font(theme.type.panelTitle).foregroundStyle(Color(theme.ink)).lineLimit(1).accessibilityAddTraits(.isHeader)
                Spacer()
                ToolButton("Close", symbol: "xmark") { store.browsingIn = nil }.keyboardShortcut(.cancelAction)
            }.padding(.horizontal, 20).padding(.top, 20)
            content
        }
        .frame(width: theme.type.sheetWidth, height: 420).background(Color(theme.page))
        #else
        NavigationStack {
            content.background(Color(theme.page)).navigationTitle(title).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close", systemImage: "xmark", role: .close) { store.browsingIn = nil }.tint(Color(theme.ink)) } }
        }
        #endif
    }

    @ViewBuilder private var content: some View {
        if let chats = store.openChats[id], !chats.isEmpty {
            ScrollView {
                VStack(spacing: 0) { ForEach(chats.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }) { row($0) } }.padding(.horizontal, Self.inset - (Self.inset == 12 ? 0 : 8)).padding(.vertical, 12)
            }
            #if os(macOS)
            .overlay(alignment: .top) { SoftEdge(.top, color: theme.page) }
            #endif
        } else {
            VStack(spacing: 16) {
                if store.openChats[id] != nil {
                    Text("General is the only open chat.").foregroundStyle(Color(theme.ink)).multilineTextAlignment(.center)
                    Button("New Chat") { store.beginStarting(in: id) }.buttonStyle(ActionButton(height: Self.button))
                } else if let problem = store.problem {
                    Text(problem).foregroundStyle(Color(theme.ink)).multilineTextAlignment(.center)
                    Button("Try Again") { store.browse(id) }.buttonStyle(ActionButton(height: Self.button))
                } else { ProgressView().controlSize(.small).accessibilityLabel("Looking for chats") }
            }.font(theme.type.control).padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func row(_ chat: OpenChat) -> some View {
        Button { if let group = store.group(id) { store.visit(chat, in: group) } } label: {
            HStack(spacing: Self.gap) {
                Image(systemName: "number").foregroundStyle(Color(theme.secondary)).frame(width: Self.column)
                VStack(alignment: .leading, spacing: 2) {
                    Text(chat.title).font(theme.type.button).foregroundStyle(Color(theme.ink))
                    Text(who(chat)).font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary))
                }
                Spacer(minLength: 8)
                if chat.joined == true { Text("Joined").font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary)).fixedSize() }
            }
            .font(theme.type.control).lineLimit(1).padding(.horizontal, 8).frame(minHeight: Self.row)
            .background(pointed == chat.id ? Color(theme.selection) : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { pointed = $0 ? chat.id : pointed == chat.id ? nil : pointed }
        .accessibilityElement(children: .ignore).accessibilityLabel("\(chat.title). \(who(chat))").accessibilityValue(chat.joined == true ? "Joined" : "").accessibilityAddTraits(.isButton)
    }
    private func who(_ chat: OpenChat) -> String {
        let all = chat.members ?? [], group = store.group(id)
        if let group, !all.isEmpty, group.members.allSatisfy({ m in all.contains { $0.id == m.id } }) { return "Everyone" }
        return all.map { $0.isMe ? "You" : $0.name }.formatted(.list(type: .and))
    }
}
