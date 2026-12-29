import SwiftUI

/// An announcement in place of a message's words.
struct AnnouncementCard: View {
    @Environment(\.theme) private var theme
    @Environment(\.openURL) private var openURL
    let store: ChatStore, chat: Chat, message: Message, news: Announcement

    #if os(macOS)
    private static let inset: CGFloat = 16, height: CGFloat = 32
    #else
    private static let inset: CGFloat = 16, height: CGFloat = 44
    #endif

    var body: some View {
        let names = message.names(in: chat), picture = message.files?.first { $0.id == news.picture && $0.isPicture }
        VStack(alignment: .leading, spacing: 0) {
            // In its own shape, unless that is very tall or very flat.
            if let picture { PictureTile(store: store, file: picture, message: message, corner: 0).aspectRatio(min(max(picture.shape.width / max(picture.shape.height, 1), 4 / 3), 3), contentMode: .fit) }
            VStack(alignment: .leading, spacing: 10) {
                Group {
                    Text(news.title).font(theme.type.cardTitle).foregroundStyle(Color(theme.ink)).fixedSize(horizontal: false, vertical: true)
                    if let body = news.body, !body.isEmpty { MessageText(text: body, names: names).environment(\.theme, theme.onCard) }
                }.accessibilityHidden(true)
                if let button = news.button, let page = button.page { link(button, page).padding(.top, 4) }
            }.padding(Self.inset)
        }
        .frame(maxWidth: Metrics.measure, alignment: .leading)
        .background(Color(theme.code)).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .environment(\.landing, nil).padding(.top, 2)
    }

    private func link(_ button: Announcement.Link, _ page: URL) -> some View {
        let open = Button { openURL(page) } label: { Text(button.text).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true) }.buttonStyle(ActionButton(height: Self.height)).help(button.url).accessibilityLabel("\(button.text), opens \(button.host)").accessibilityAddTraits(.isLink)
        let site = Text(button.host).font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary)).lineLimit(1).truncationMode(.head).accessibilityHidden(true)
        #if os(macOS)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { open.lineLimit(1).fixedSize(); site.fixedSize() }
            VStack(alignment: .leading, spacing: 6) { open; site }
        }
        #else
        return VStack(alignment: .leading, spacing: 8) { open; site }
        #endif
    }
}
