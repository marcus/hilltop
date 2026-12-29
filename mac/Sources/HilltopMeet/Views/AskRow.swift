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

/// The first letters of a name, for a group that isn't in the list yet and one in the collapsed sidebar.
struct LetterTile: View {
    @Environment(\.theme) private var theme
    let letters: String
    var size: CGFloat = 40, selected = false
    init(_ title: String, size: CGFloat = 40, selected: Bool = false) { letters = Self.letters(title); self.size = size; self.selected = selected }
    var body: some View {
        Text(letters).font(font).dynamicTypeSize(...DynamicTypeSize.xxxLarge).foregroundStyle(Color(theme.ink)).lineLimit(1).minimumScaleFactor(0.6)
            .frame(width: size, height: size).background(Color(selected ? theme.page : theme.control), in: RoundedRectangle(cornerRadius: size * 0.3, style: .continuous))
    }
    private var font: Font {
        #if os(macOS)
        theme.type.chatTitle
        #else
        .heading
        #endif
    }
    /// “Tiny Kart” is TK.
    static func letters(_ title: String) -> String { title.split(separator: " ").prefix(2).compactMap(\.first).map { String($0).uppercased() }.joined() }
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

/// Asks someone by username, beside the link. Only there once you have a username yourself.
struct InviteByUsername: View {
    @Environment(\.theme) private var theme
    let store: ChatStore, chat: Chat.ID, everything: Bool, onlyChat: Bool
    @State private var typed = ""
    @State private var asked: String?
    @State private var problem: String?
    @State private var working = false
    @FocusState private var focused: Bool
    #if os(macOS)
    private static let height: CGFloat = 32
    #else
    private static let height: CGFloat = 48
    #endif

    private var username: String { ChatStore.username(typed) }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 2) {
                Text("@").foregroundStyle(Color(theme.secondary)).accessibilityHidden(true)
                PlainField(label: "username", text: $typed).focused($focused).autocorrectionDisabled().onSubmit(send).accessibilityLabel("Invite by Username")
                    #if os(iOS)
                    .textInputAutocapitalization(.never).keyboardType(.asciiCapable).submitLabel(.send)
                    #endif
                if !username.isEmpty {
                    Button(action: send) { Text("Invite").font(theme.type.button).foregroundStyle(Color(theme.accent)).padding(.leading, 8).frame(minHeight: Self.height).contentShape(Rectangle()) }
                        .buttonStyle(.plain).disabled(working)
                }
            }
            .font(theme.type.control).padding(.horizontal, 14).frame(minHeight: Self.height)
            .modifier(FieldSurface(focused: focused)).onTapGesture { focused = true }
            if let words = problem ?? asked.map({ "Invitation sent to @\($0)." }) {
                Text(words).font(theme.type.secondaryText).foregroundStyle(Color(problem == nil ? theme.secondary : theme.alert)).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 14)
            }
        }
        .onChange(of: typed) { _, now in if !now.isEmpty { problem = nil; asked = nil } }
        .onChange(of: onlyChat) { problem = nil; asked = nil }
    }

    private func send() {
        let name = username
        guard !name.isEmpty, !working else { return }
        working = true
        Task {
            problem = await store.invite(username: name, to: chat, sharingEverything: everything, onlyChat: onlyChat)
            working = false
            if problem == nil { asked = name; typed = ""; focused = true }
            AccessibilityNotification.Announcement(problem ?? "Invitation sent to \(name)").post()
        }
    }
}

/// For whoever is let in next, by the link, by username or with the prompt. Chat Info has the same for someone who is here.
struct CanOnlyChat: View {
    static let title = "Can Only Chat"
    @Environment(\.theme) private var theme
    @Binding var on: Bool
    var body: some View {
        Toggle(isOn: $on) { Text(Self.title).foregroundStyle(Color(theme.ink)).frame(maxWidth: .infinity, alignment: .leading) }
            #if os(macOS)
            .toggleStyle(.switch).controlSize(.small).font(theme.type.control).padding(.horizontal, 4)
            #else
            .tint(Color(theme.button)).frame(minHeight: 44)
            #endif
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
