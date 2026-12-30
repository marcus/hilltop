import SwiftUI

/// Something in the list of chats that waits for an answer: a line or two and two buttons. It has the weight of a chat, and no more.
struct AskRow<Tile: View>: View {
    @Environment(\.theme) private var theme
    let title: String, text: String
    var problem: String?
    let yes: String, no: String
    var busy = false
    let accept: () -> Void, decline: () -> Void
    @ViewBuilder let tile: Tile
    #if os(macOS)
    private static var gap: CGFloat { 10 }
    private static var button: CGFloat { 28 }
    #else
    private static var gap: CGFloat { 12 }
    private static var button: CGFloat { 36 }
    #endif

    var body: some View {
        HStack(alignment: .top, spacing: Self.gap) {
            tile.accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(theme.type.control.weight(.semibold)).lineLimit(2)
                Text(text).font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary)).fixedSize(horizontal: false, vertical: true)
                if let problem { Text(problem).font(theme.type.secondaryText).foregroundStyle(Color(theme.alert)).fixedSize(horizontal: false, vertical: true) }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 4) { buttons(inset: 10) }
                    VStack(alignment: .leading, spacing: 4) { buttons(inset: 0) }
                }.padding(.top, 6)
            }
            .foregroundStyle(Color(theme.ink)).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .contain)
    }
    /// Under each other, the words line up with the text above.
    @ViewBuilder private func buttons(inset: CGFloat) -> some View {
        Button(yes, action: accept).buttonStyle(ActionButton(primary: false, height: Self.button)).disabled(busy)
            .accessibilityLabel("\(yes), \(title)")
        Button(action: decline) { Text(no).font(theme.type.button).foregroundStyle(Color(theme.secondary)).padding(.horizontal, inset).frame(minHeight: Self.button).contentShape(Rectangle()) }
            .buttonStyle(.plain).disabled(busy).accessibilityLabel("\(no), \(title)")
    }
}

/// The first letters of a name, or the picture a group has in their place. A group has a color of its own, the same for everyone in it.
struct LetterTile: View {
    @Environment(\.theme) private var theme
    let letters: String, size: CGFloat, color: UInt32?, picture: String?
    init(_ title: String, size: CGFloat = 40, color: UInt32? = nil, picture: String? = nil) { letters = Self.letters(title); self.size = size; self.color = color; self.picture = picture }
    /// `title` is the name it is about to get.
    init(_ group: ChatGroup, title: String? = nil, size: CGFloat = 40) { self.init(title ?? group.title, size: size, color: Self.color(of: group), picture: group.icon?.picture) }
    var body: some View {
        if let picture, let image = Portraits.at(picture, size: size) {
            Image(decorative: image, scale: 1).resizable().interpolation(.high).scaledToFill().frame(width: size, height: size).modifier(PictureEdge(shape: IconShape.group, size: size)).accessibilityHidden(true)
        } else { drawn }
    }
    private var drawn: some View {
        // Its size is that of the tile, so it doesn't grow with the text.
        Text(letters).font(Theme.letters(on: size)).foregroundStyle(Color(color == nil ? theme.ink : theme.onButton)).lineLimit(1).minimumScaleFactor(0.6).padding(.horizontal, 2)
            .frame(width: size, height: size).background(Color(color ?? theme.control), in: IconShape.group)
            // The name is beside it.
            .accessibilityHidden(true)
    }
    /// “Tiny Kart” is TK.
    static func letters(_ title: String) -> String { title.split(separator: " ").prefix(2).compactMap(\.first).map { String($0).uppercased() }.joined() }
    /// The color someone chose, or its usual one.
    static func color(of group: ChatGroup) -> UInt32 { group.icon?.color.flatMap { Theme.tileNames.firstIndex(of: $0) }.map { Theme.tiles[$0] } ?? color(of: group.id) }
    /// By its ID, so a new name doesn't change it.
    static func color(of id: ChatGroup.ID) -> UInt32 { Theme.tiles[id.utf16.reduce(0) { $0 + Int($1) } % Theme.tiles.count] }
}

/// Someone who asks you in: which group, and who.
struct InvitationRow: View {
    let store: ChatStore, invitation: PersonalInvitation
    #if os(macOS)
    static let tile: CGFloat = Metrics.icon
    #else
    static let tile: CGFloat = 52
    #endif
    var body: some View {
        AskRow(title: invitation.title, text: invitation.line, problem: store.invitationProblem?.id == invitation.id ? store.invitationProblem?.why : nil,
               yes: store.accepting == invitation.id ? "Joining…" : "Join", no: "Ignore", busy: store.accepting != nil,
               accept: { Task { await store.accept(invitation.id) } }, decline: { Task { await store.ignore(invitation.id) } }) { LetterTile(invitation.title, size: Self.tile) }
    }
}

/// Asked once, of someone whose username was only for signing in until now.
struct AskAboutInvitations: View {
    let store: ChatStore
    var body: some View {
        AskRow(title: "Open to Invitations?", text: "People who know @\(store.account.username ?? "") could invite you to a group.", problem: store.accountProblem, yes: "Turn On", no: "No Thanks",
               accept: { Task { await store.setOpenToInvitations(true) } }, decline: { Task { await store.setOpenToInvitations(false) } }) { LetterTile("@", size: InvitationRow.tile) }
    }
}

/// In Settings, under the username.
struct OpenToInvitations: View {
    @Environment(\.theme) private var theme
    let store: ChatStore
    var body: some View {
        // A server from before this says nothing of it.
        if let isOn = store.account.openToInvitations { toggle(isOn) }
    }
    private func toggle(_ isOn: Bool) -> some View {
        Toggle(isOn: Binding { isOn } set: { on in Task { await store.setOpenToInvitations(on) } }) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Open to Invitations")
                Text("From people who know your username").font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary)).fixedSize(horizontal: false, vertical: true)
            }
            #if os(macOS)
            .frame(maxWidth: .infinity, alignment: .leading)
            #endif
        }
        #if os(macOS)
        .toggleStyle(.switch).controlSize(.small)
        #else
        .tint(Color(theme.button))
        #endif
    }
}
