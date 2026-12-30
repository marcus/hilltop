import SwiftUI

/// Someone you know asks you into a group, or you ask them. In place of the words and the link that say the same.
struct InvitationCard: View {
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var type
    let store: ChatStore, chat: Chat, message: Message, invitation: GroupInvitation
    @State private var joining = false
    @State private var problem: String?
    #if os(macOS)
    private static let tile: CGFloat = 44, height: CGFloat = 32
    #else
    private static let tile: CGFloat = 48, height: CGFloat = 44
    #endif

    var body: some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
        VStack(alignment: .leading, spacing: 8) {
            layout {
                // Its icon is for those in it.
                if let group = store.group(invitation.group) { LetterTile(group, size: Self.tile) }
                else { LetterTile(invitation.title.isEmpty ? "?" : invitation.title, size: Self.tile, color: LetterTile.color(of: invitation.group)) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(message.askedInto).font(theme.type.heading).foregroundStyle(Color(theme.ink))
                    Text(message.asks(in: chat)).font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary))
                }.fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).accessibilityHidden(true)
                if let there = store.chat(invitation.chat) {
                    Button("Open") { store.openFromList(there.id) }.buttonStyle(ActionButton(primary: false, height: Self.height)).accessibilityLabel("Open \(message.askedInto)")
                } else if message.from?.isMe != true {
                    Button(joining ? "Joining…" : "Join", action: join).buttonStyle(ActionButton(height: Self.height)).disabled(joining).accessibilityLabel("Join \(message.askedInto)")
                }
            }
            if let problem { Text(problem).font(theme.type.secondaryText).foregroundStyle(Color(theme.alert)).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(12).padding(.trailing, 4).frame(maxWidth: 420, alignment: .leading)
        .background(Color(theme.code), in: RoundedRectangle(cornerRadius: 12, style: .continuous)).padding(.top, 2)
    }
    private func join() {
        joining = true; problem = nil
        Task { problem = await store.join(asked: message); joining = false }
    }
}
