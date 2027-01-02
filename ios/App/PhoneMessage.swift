import SwiftUI

/// One message. Everyone, the reader included, speaks from the same column, and the words fill the width.
struct PhoneMessage: View {
    static let icon: CGFloat = 36, gutter: CGFloat = 12
    @Environment(\.theme) private var theme
    @Environment(\.motion) private var motion
    @Environment(\.dynamicTypeSize) private var type
    @Environment(ChatStore.self) private var store: ChatStore?
    @Environment(\.coming) private var coming
    @State private var selecting = false
    let chat: Chat, message: Message
    var now = Date()
    /// Follows another message from the same member, so the icon and name are left out.
    var continues = false
    var icon = Self.icon
    var repliesToPrevious = false
    var unseen: Overlooked?
    @State private var helping = false
    /// In its thread, so what it answers is right there.
    var inThread = false
    /// Opens the message's thread to read, and to reply. Nil where there is none to open.
    var onOpen: (() -> Void)?
    var onReply: (() -> Void)?
    /// The message VoiceOver goes to.
    var heard: AccessibilityFocusState<Message.ID?>.Binding

    var body: some View {
        Group {
            // Very large text needs the whole width, so the icon moves up beside the name.
            if type.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 6) {
                    if !continues { HStack(alignment: .top, spacing: Self.gutter) { face; VStack(alignment: .leading, spacing: 2) { name; ViewThatFits(in: .horizontal) { HStack(spacing: 8) { whose; time }.lineLimit(1); VStack(alignment: .leading, spacing: 2) { whose; time } } } }.modifier(ComesIn(.byline, coming)) }
                    words
                }
            } else {
                HStack(alignment: .top, spacing: Self.gutter) {
                    if continues { Color.clear.frame(width: icon, height: 1) } else { face.modifier(ComesIn(.byline, coming)) }
                    VStack(alignment: .leading, spacing: 2) {
                        if !continues { HStack(alignment: .firstTextBaseline, spacing: 6) { name; whose.layoutPriority(-1); time.fixedSize() }.lineLimit(1).modifier(ComesIn(.byline, coming)) }
                        words
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(motion.quick, value: message.pending == true)
        .animation(motion.slide, value: message.reactions)
        .animation(motion.quick, value: unseen)
        .contentShape(Rectangle()).contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 12, style: .continuous))
        .gesture(TapGesture().onEnded { onOpen?() }, isEnabled: onOpen != nil)
        .contextMenu {
            if canReact, let store { ReactRow(store: store, message: message, thread: thread) }
            if let onReply { Button("Reply in Thread", systemImage: "arrowshape.turn.up.left", action: onReply) }
            if message.canEdit(in: chat), let store { Button("Edit", systemImage: "pencil") { store.edit(message, in: thread) } }
            if let store { QuestionChoices(store: store, chat: chat, message: message, thread: thread) }
            if let store, isUnsent { Unsent(store: store, message: message) }
            if !message.text.isEmpty {
                Button("Copy", systemImage: "doc.on.doc") { Clipboard.copy(markdown: message.text) }
                CopyCode(text: message.text)
                Button("Select Text", systemImage: "selection.pin.in.out") { selecting = true }
                CopyLinks(text: message.text)
            }
            if message.canDelete(in: chat), let store { Button("Delete", systemImage: "trash", role: .destructive) { store.deleting = message } }
        }
        .sheet(isPresented: $selecting) { SelectText(text: message.text) }
        .modifier(SpokenRow(message: message, hasCard: hasCard, isPlaying: isPlaying, words: { spoken }, heard: heard, hint: opensItsFile ? "Opens it" : message.replies != nil && onOpen != nil ? "Opens the thread" : "",
                            press: { if opensItsFile, let file = message.files?.first { open(file) } else { onOpen?() } }) { spokenActions })
        .modifier(SpokenReactions(chat: chat, message: message, thread: thread))
    }

    /// What VoiceOver can do with it.
    @ViewBuilder private var spokenActions: some View {
        if unseen?.yours.isEmpty == false { Button("How to Help") { helping = true } }
        if let store, let id = message.from?.id, chat.members.contains(where: { $0.id == id }) {
            Button("Show Profile") { store.memberPage = MemberPage(room: chat.id, member: id) }
        }
        if message.replies != nil, let onOpen { Button("Open Thread", action: onOpen) }
        if let onReply { Button("Reply in Thread", action: onReply) }
        if canReact, let store { SpokenReact(store: store, message: message, thread: thread) }
        if message.canEdit(in: chat), let store { Button("Edit") { store.edit(message, in: thread) } }
        if let store { QuestionChoices(store: store, chat: chat, message: message, thread: thread) }
        if message.canDelete(in: chat), let store { Button("Delete") { store.deleting = message } }
        if let store, isUnsent {
            Button("Try Again") { store.sendAgain(message) }
            Button("Delete") { store.delete(unsent: message) }
        }
        if !message.text.isEmpty { Button("Copy") { Clipboard.copy(markdown: message.text) } }
        CopyCode(text: message.text)
        if let store { PlayVideo(store: store, message: message, thread: thread) }
        OpenLinks(text: message.text)
        if let store, !message.isPlaceholder {
            ForEach((message.files ?? []).filter { $0.gone != true }) { file in
                if let frame = file.frame { ShowInVideo(store: store, message: message, frame: frame) }
                if store.canMakeReaction(file, of: message) {
                    Button("Make Reaction from \(file.name)") { store.makeReaction(file, of: message, in: thread) }
                }
                Button("Open \(file.name)") { open(file) }
                Button("Share \(file.name)") { store.share(file, of: message) }
            }
        }
    }

    private var hasCard: Bool { message.isCard && store != nil }
    private var isMe: Bool { message.from?.isMe == true }
    private var canReact: Bool { message.canReact(in: chat) }
    /// The open thread it shows in. Nil in the chat.
    private var thread: Message.ID? { inThread ? message.threadID : nil }
    private var isPlaying: Bool { store?.playing == Playing(message: message.id, thread: thread) }
    private var isUnsent: Bool { message.failed?.isEmpty == false }
    /// One picture or file without words, which is then what a tap is for.
    private var opensItsFile: Bool { message.text.isEmpty && message.files?.count == 1 && message.files?.first?.gone != true && !message.isPlaceholder && message.replies == nil }
    private func open(_ file: Attachment) {
        if file.isPicture { store?.view(file, of: message, in: thread) } else { store?.openFile(file, of: message) }
    }
    private var face: some View {
        // The icon someone has now, or the one they left with.
        ProfileIcon(store: store, chat: chat, author: message.from, size: icon)
    }
    private var name: some View {
        Text(isMe ? "You" : message.from?.name ?? "Former member").font(.name).foregroundStyle(Color(isMe ? theme.accent : theme.ink))
    }
    @ViewBuilder private var whose: some View {
        if let ownership = chat.members.first(where: { $0.id == message.from?.id })?.ownership ?? (message.from?.agent == nil ? nil : "agent") {
            Text(ownership).font(.secondaryText).foregroundStyle(Color(theme.secondary))
        }
    }
    private var time: some View { Text(message.when.joined(separator: "  ")).font(.detail).foregroundStyle(Color(theme.secondary)) }

    private var words: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !inThread, let quoted = message.replyTo { quote(quoted) }
            if message.deleted == true { Text(Message.gone).foregroundStyle(Color(theme.secondary)) }
            if let store, let question = message.question {
                QuestionCard(store: store, chat: chat, message: message, question: question) { AnyView(PhoneAnswerField(writing: $0)) }.modifier(ComesIn(.words, coming)).isSpot(block: nil)
            } else if let store, let news = message.announcement {
                AnnouncementCard(store: store, chat: chat, message: message, news: news).modifier(ComesIn(.words, coming)).isSpot(block: nil)
            } else if let store, let invitation = message.invitation {
                InvitationCard(store: store, chat: chat, message: message, invitation: invitation).modifier(ComesIn(.words, coming)).isSpot(block: nil)
            } else if !message.text.isEmpty { PhoneText(text: message.text, names: message.names(in: chat)).modifier(ComesIn(.words, coming)) }
            Group {
                if message.files?.contains(where: { !hasCard || $0.placed != true }) == true { MessageFiles(message: message).isSpot(block: nil) }
                if let page = message.preview { MessageLink(message: message, preview: page).isSpot(block: nil) }
                Outcome(message: message)
                if let unseen { NotSeenYet(unseen: unseen, helping: $helping) }
                ReactionPills(chat: chat, message: message, thread: thread)
                if !inThread, let replies = message.replies { ThreadSummary(chat: chat, replies: replies, now: now) { onOpen?() } }
            }.accessibilityHidden(hasCard)
        }
    }

    /// A reply that was also sent to the chat says what it answers.
    @ViewBuilder private func quote(_ quoted: Message.Reply) -> some View {
        let author = chat.replyAuthorName(for: quoted)
        HStack(spacing: 4) {
            Image(systemName: "arrowshape.turn.up.left").font(.smallSymbol)
            if let author {
                Text(author).fontWeight(.medium).layoutPriority(1)
                if !repliesToPrevious, let excerpt = quoted.excerpt { Text(MessageBlock.plainText(excerpt)).foregroundStyle(Color(theme.secondary)) }
            } else { Text("Earlier message") }
        }
        .font(.secondaryText).foregroundStyle(Color(author == nil ? theme.secondary : theme.accent)).lineLimit(1)
    }

    /// With what shows in place of a file that isn't there.
    private func spoken(_ file: Attachment) -> String {
        let why: String? = switch store?.files.states[file.id] {
        case .gone(let why), .failed(let why): why
        default: file.gone == true ? "Ask \(message.from?.name ?? "them") to send it again" : nil
        }
        return [file.isPicture ? "Picture" : nil, file.name, why].compactMap { $0 }.joined(separator: ", ")
    }
    private var spoken: String {
        var parts = [isMe ? "You" : message.from?.label ?? ""] + message.when
        if !inThread, let quoted = message.replyTo { parts += ["replying to " + (chat.replyAuthorName(for: quoted) ?? "an earlier message"), quoted.excerpt.map(MessageBlock.spoken) ?? ""] }
        parts += [message.deleted == true ? Message.gone : message.introduced(in: chat) ?? MessageBlock.spoken(message.text)] + (message.files ?? []).filter { !hasCard || $0.placed != true }.map(spoken) + [message.preview?.spoken ?? ""]
        if message.pending == true { parts.append("Waiting to send") }
        if let failed = message.failed, !failed.isEmpty { parts.append("Not sent. \(failed)") }
        if let unseen { parts.append(unseen.words) }
        if !inThread, let replies = message.replies { parts += replies.spoken }
        return parts.filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

/// What VoiceOver says changes while a file arrives. Only this is worked out again then, not the whole message.
private struct Says: ViewModifier {
    let words: () -> String
    func body(content: Content) -> some View { content.accessibilityLabel(words()) }
}

/// A message is one thing to VoiceOver, with all it can do. One with a card on it is that too, and then what is on the card.
private struct SpokenRow<Actions: View>: ViewModifier {
    let message: Message, hasCard: Bool, isPlaying: Bool, words: () -> String, heard: AccessibilityFocusState<Message.ID?>.Binding, hint: String, press: () -> Void
    @ViewBuilder let actions: Actions
    func body(content: Content) -> some View {
        if hasCard {
            // Behind it, so that a finger on a choice finds the choice.
            content.background { said(Color.clear.accessibilityElement()).accessibilityAddTraits(.isStaticText).accessibilitySortPriority(1).allowsHitTesting(false) }.accessibilityElement(children: .contain)
        } else {
            said(content.accessibilityElement(children: isPlaying ? .contain : .ignore)).accessibilityAddTraits(isPlaying ? [] : .isStaticText)
        }
    }
    private func said(_ view: some View) -> some View {
        view.modifier(Says(words: words)).accessibilityFocused(heard, equals: message.id).accessibilityAction { press() }.accessibilityHint(hint).accessibilityActions { actions }
    }
}

/// The field on a question's card. It is the message box's, without its buttons.
private struct PhoneAnswerField: View {
    @Environment(\.theme) private var theme
    let writing: AnswerWriting
    @State private var mention: String?
    @State private var completion: String?
    @State private var formats = Writing()
    @State private var box = GrowingText.Box()

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        GrowingText(text: writing.text, now: { writing.text.wrappedValue }, mention: $mention, completion: $completion, label: writing.spoken, takesKeyboard: writing.asks > 0, theme: theme, writing: formats, box: box,
                    onSend: writing.send, onPaste: { _, _ in false }, onFocus: { _ in }, onLink: { _ in }, onCancel: writing.cancel)
            .overlay(alignment: .topLeading) {
                if writing.text.wrappedValue.isEmpty, !formats.inBlock { Text(writing.label).font(.message).foregroundStyle(Color(theme.secondary)).padding(.top, GrowingText.inset).allowsHitTesting(false).accessibilityHidden(true) }
            }
            .padding(.horizontal, 12)
            .background(Color(theme.page), in: shape).overlay { shape.strokeBorder(Color(theme.outline)).allowsHitTesting(false) }
            .onChange(of: writing.asks) { box.view?.becomeFirstResponder() }
            // Once the conversation has made room for it.
            .task(id: writing.comes) { guard writing.comes > 0 else { return }; try? await Task.sleep(for: .milliseconds(80)); box.view?.reveal(foot: AnswerWriting.foot, anyway: true) }
            // The keyboard covers half the chat, and the field can be under it.
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in box.view?.reveal(foot: AnswerWriting.foot) }
            .onChange(of: writing.text.wrappedValue) { box.view?.reveal(foot: AnswerWriting.foot) }
    }
}

/// One message on its own, to take a part of it.
private struct SelectText: View {
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    let text: String
    var body: some View {
        NavigationStack {
            Words(text: text, ink: UIColor(Color(theme.ink)), tint: UIColor(Color(theme.accent)))
                .background(Color(theme.page)).modifier(SolidEdges(page: Color(theme.page))).navigationTitle("Select Text").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close", systemImage: "xmark", role: .close) { dismiss() }.tint(Color(theme.ink)) } }
        }.presentationDetents([.medium, .large])
    }
    private struct Words: UIViewRepresentable {
        let text: String, ink: UIColor, tint: UIColor
        func makeUIView(context: Context) -> UITextView {
            let view = UITextView()
            view.isEditable = false; view.backgroundColor = .clear; view.font = .preferredFont(forTextStyle: .body); view.adjustsFontForContentSizeCategory = true
            view.textContainerInset = UIEdgeInsets(top: 12, left: 16, bottom: 24, right: 16)
            return view
        }
        func updateUIView(_ view: UITextView, context: Context) { view.text = text; view.textColor = ink; view.tintColor = tint }
    }
}

/// A message's paragraphs, lists, quotes, tables and code, in the sizes someone has chosen for their phone.
struct PhoneText: View {
    @Environment(\.theme) private var theme
    @ScaledMetric(relativeTo: .body) private var digit = 10.0
    @ScaledMetric(relativeTo: .body) private var mark = 18.0
    let text: String, names: [String]

    var body: some View {
        let blocks = MessageBlock.parse(text)
        Group {
            if MessageBlock.areDrawn(blocks) { drawn(blocks) } else { Text(text).fixedSize(horizontal: false, vertical: true).isSpot(block: 0) }
        }
        .font(.message).foregroundStyle(Color(theme.ink))
    }

    private func drawn(_ blocks: [MessageBlock]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { i, block in
                Group { switch block {
                case .heading(let t): line(t).font(.heading)
                case .paragraph(let t): line(t)
                case .quote(let t):
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        Text("“").font(.panelTitle).frame(width: mark, height: mark, alignment: .leading).accessibilityHidden(true)
                        line(t)
                    }.foregroundStyle(Color(theme.secondary))
                case .list(let items):
                    let widest = CGFloat(items.map(\.marker.count).max() ?? 1)
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(items.enumerated()), id: \.offset) { n, item in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(item.marker).monospacedDigit().foregroundStyle(Color(theme.secondary)).frame(width: widest * digit, alignment: .trailing)
                                line(item.text)
                            }.padding(.leading, CGFloat(item.depth) * 16).isSpot(block: i, item: n)
                        }
                    }
                case .code(let code, let language): CodeBlock(code: code, language: language)
                case .table(let table) where table.cells > MessageBlock.mostCells: CodeBlock(code: table.typed, language: "text")
                case .table(let table): MessageTable(table: table, names: names)
                } }.isSpot(block: i)
            }
        }
    }

    private func line(_ t: String) -> some View { Words(text: t, names: names) }
}
