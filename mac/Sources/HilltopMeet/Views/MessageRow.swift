import SwiftUI

/// One message. Everyone, the reader included, speaks from the same column.
struct MessageRow: View {
    @Environment(\.theme) private var theme
    @Environment(\.motion) private var motion
    @Environment(ChatStore.self) private var store: ChatStore?
    @Environment(\.inThread) private var thread
    @Environment(\.narrow) private var narrow
    @Environment(\.coming) private var coming
    @Environment(\.listEdges) private var edges
    let chat: Chat
    let message: Message
    /// Follows another message from the same member, so the icon and name are left out.
    var continues = false
    var repliesToPrevious = false
    var iconSize = Metrics.icon
    var now = Date()
    /// You're changing its words.
    var editing = false
    var unseen: Overlooked?
    @State private var helping = false
    /// Opens the message's thread. Nil in a thread, where you're there already.
    var onReply: (() -> Void)?
    @State private var hovering = false
    /// The few emoji are open beside the message.
    @State private var reacting = false
    @Environment(\.previewControls) private var preview

    var body: some View {
        HStack(alignment: .top, spacing: Metrics.gutter) {
            if continues { Color.clear.frame(width: iconSize, height: 1) } else { ProfileIcon(store: store, chat: chat, author: message.from, size: iconSize).modifier(ComesIn(.byline, coming)) }
            VStack(alignment: .leading, spacing: 4) {
                if !continues { byline.modifier(ComesIn(.byline, coming)).accessibilityHidden(hasCard) }
                Group {
                    if message.deleted == true { Text(Message.gone).font(theme.type.message).foregroundStyle(Color(theme.secondary)) }
                    #if os(macOS)
                    if editing, let store { EditBox(store: store, message: message) }
                    #endif
                    #if os(macOS)
                    if let store, let question = message.question {
                        QuestionCard(store: store, chat: chat, message: message, question: question) { AnyView(AnswerField(store: store, writing: $0)) }
                            .modifier(ComesIn(.words, coming)).isSpot(block: nil).alignmentGuide(.lastTextBaseline) { $0.height - 12 }
                    }
                    #endif
                    if let store, message.question == nil, let news = message.announcement { AnnouncementCard(store: store, chat: chat, message: message, news: news).modifier(ComesIn(.words, coming)).isSpot(block: nil).alignmentGuide(.lastTextBaseline) { $0.height - 12 } }
                    if let store, message.question == nil, message.announcement == nil, let invitation = message.invitation { InvitationCard(store: store, chat: chat, message: message, invitation: invitation).modifier(ComesIn(.words, coming)).isSpot(block: nil).alignmentGuide(.lastTextBaseline) { $0.height - 12 } }
                    if !message.text.isEmpty, !editing, !hasCard { MessageText(text: message.text, names: names).modifier(ComesIn(.words, coming)) }
                    Group {
                        if message.files?.contains(where: { !hasCard || $0.placed != true }) == true { MessageFiles(message: message).isSpot(block: nil).alignmentGuide(.lastTextBaseline) { $0.height - 12 } }
                        if let page = message.preview { MessageLink(message: message, preview: page).isSpot(block: nil).alignmentGuide(.lastTextBaseline) { $0.height - 12 } }
                        Outcome(message: message)
                        if let unseen { NotSeenYet(unseen: unseen, helping: $helping) }
                        ReactionPills(chat: chat, message: message, thread: thread)
                        if let replies = message.replies, let onReply { ThreadSummary(chat: chat, replies: replies, now: now, open: onReply) }
                    }.accessibilityHidden(hasCard)
                }
                // Always, so the buttons never cover a word or move one.
                .padding(.trailing, Metrics.beside * (thread == nil && !narrow ? 2 : 1))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .animation(motion.quick, value: message.pending == true)
        .animation(motion.slide, value: message.reactions)
        .animation(motion.quick, value: unseen)
        .overlay(alignment: Alignment(horizontal: .trailing, vertical: .lastTextBaseline)) {
            if !editing, hovering || reacting || choosing != nil || preview == message.id || preview == "*" { controls }
        }
        .contentShape(Rectangle()).onHover { hovering = $0 }
        .contextMenu {
            #if os(macOS)
            if canReact, let store { ReactMenu(store: store, message: message, thread: thread) }
            #endif
            if canReply, let onReply { Button("Reply in Thread", action: onReply) }
            if message.canEdit(in: chat), !editing, let store { Button("Edit") { store.edit(message, in: thread) } }
            if let store { QuestionChoices(store: store, chat: chat, message: message, thread: thread) }
            if !message.text.isEmpty { Button("Copy") { Clipboard.copy(markdown: message.text) } }
            CopyCode(text: message.text)
            CopyLinks(text: message.text)
            if message.canDelete(in: chat), let store { Divider(); Button("Delete", role: .destructive) { store.deleting = message } }
        }
        .modifier(SpokenMessage(label: spoken, contains: editing || isPlaying, hasCard: hasCard) { spokenActions })
        .modifier(SpokenReactions(chat: chat, message: message, thread: thread))
    }

    /// What VoiceOver can do with it.
    @ViewBuilder private var spokenActions: some View {
        if unseen?.yours.isEmpty == false { Button("How to Help") { helping = true } }
        if let store, let id = message.from?.id, chat.members.contains(where: { $0.id == id }) {
            Button("Show Profile") { store.memberPage = MemberPage(room: chat.id, member: id) }
        }
        if let onReply, canReply || message.replies != nil { Button(message.replies == nil ? "Reply in Thread" : "Open Thread", action: onReply) }
        if canReact, let store { SpokenReact(store: store, message: message, thread: thread) }
        if message.canEdit(in: chat), !editing, let store { Button("Edit") { store.edit(message, in: thread) } }
        if let store { QuestionChoices(store: store, chat: chat, message: message, thread: thread) }
        if message.canDelete(in: chat), let store { Button("Delete") { store.deleting = message } }
        CopyCode(text: message.text)
        if let store { PlayVideo(store: store, message: message, thread: thread) }
        OpenLinks(text: message.text)
        if let store, !message.isPlaceholder {
            ForEach((message.files ?? []).filter { $0.gone != true }) { file in
                if let frame = file.frame { ShowInVideo(store: store, message: message, frame: frame) }
                if store.canMakeReaction(file, of: message) {
                    Button("Make Reaction from \(file.name)") { store.makeReaction(file, of: message, in: thread) }
                }
                Button("Open \(file.name)") { if file.isPicture { store.view(file, of: message, in: thread) } else { store.openFile(file, of: message) } }
                #if os(macOS)
                Button("Save \(file.name) to Downloads") { store.saveToDownloads(file, of: message) }
                #endif
            }
            if message.failed?.isEmpty == false {
                Button("Try Again") { store.sendAgain(message) }
                Button("Delete") { store.delete(unsent: message) }
            }
        }
    }

    /// What people do most, while the pointer is over the message: where you finish reading, level with the last line and beside it.
    private var controls: some View {
        HStack(spacing: 4) {
            #if os(macOS)
            if canReact, let store {
                ToolButton("React", symbol: "face.smiling") { reacting = true }
                    .popover(isPresented: $reacting, arrowEdge: .bottom) {
                        QuickReactions(art: chat.art ?? []) { emoji, place in
                            reacting = false
                            if let emoji { store.react(emoji, to: message, in: thread, from: place.flatMap { edges?.flight(message.id, $0) }) } else { store.choose(for: message, in: thread) }
                        }.modifier(Themed())
                    }
                    // Each time of asking has its own, and gets only its own answer.
                    .background { if let choosing { SystemEmoji { store.chose($0, for: choosing) }.id(choosing.id) } }
            }
            #endif
            // Where there's room for one. This stays in the message's menu.
            if canReply, !narrow, let onReply { ToolButton("Reply in Thread", symbol: "arrowshape.turn.up.left", action: onReply) }
        }
        .modifier(StaysInSight())
    }
    private var choosing: Choosing? { store?.choosing.flatMap { $0.isFor(message, in: thread) ? $0 : nil } }
    private var isPlaying: Bool { store?.playing == Playing(message: message.id, thread: thread) }
    private var hasCard: Bool { message.isCard && store != nil }
    private var canReact: Bool { message.canReact(in: chat) }
    private var canReply: Bool { chat.isActive && message.pos != nil }
    private var names: [String] { message.names(in: chat) }
    private var ownership: String? { chat.members.first { $0.id == message.from?.id }?.ownership ?? (message.from?.agent == nil ? nil : "agent") }

    var spoken: String {
        var parts = [message.from?.isMe == true ? "You" : message.from?.label ?? ""] + message.when
        if let r = message.replyTo, onReply != nil {
            parts.append("replying to " + (chat.replyAuthorName(for: r) ?? "an earlier message"))
            if let excerpt = r.excerpt { parts.append(MessageBlock.spoken(excerpt)) }
        }
        parts.append(message.deleted == true ? Message.gone : message.introduced(in: chat) ?? MessageBlock.spoken(message.text))
        for file in message.files ?? [] where file.placed != true || !hasCard { parts.append(file.isPicture ? "Picture, \(file.name)" : "\(file.name), \(file.sizeText)") }
        if let page = message.preview { parts.append(page.spoken) }
        if let failed = message.failed, !failed.isEmpty { parts.append("Not sent. \(failed)") } else if message.pending == true { parts.append("Waiting to send") }
        if let unseen { parts.append(unseen.words) }
        if let replies = message.replies, onReply != nil { parts += replies.spoken }
        return parts.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    private var time: some View { Text(message.when.joined(separator: "  ")).font(theme.type.detail) }
    private var byline: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            // Your own name is blue. Same size and weight as everyone's, and easy to find while scrolling.
            Text(message.from?.isMe == true ? "You" : message.from?.name ?? "Former member").font(theme.type.name)
                .foregroundStyle(Color(message.from?.isMe == true ? theme.accent : theme.ink)).layoutPriority(2)
            // Beside a panel in a small window there may be room for the name alone.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 6) { if let ownership { Text(ownership).font(theme.type.secondaryText) }; time }
                time
                Color.clear.frame(width: 0, height: 1)
            }.foregroundStyle(Color(theme.secondary)).layoutPriority(1)
            if let quoted = message.replyTo, let onReply { quote(quoted, onReply).layoutPriority(-1) }
        }.lineLimit(1)
    }

    /// A reply that was also sent to the chat says what it answers, and leads to the thread.
    @ViewBuilder private func quote(_ quoted: Message.Reply, _ open: @escaping () -> Void) -> some View {
        if let author = chat.replyAuthorName(for: quoted) {
            Button(action: open) {
                HStack(spacing: 4) {
                    Image(systemName: "arrowshape.turn.up.left").font(theme.type.smallSymbol)
                    Text(author).fontWeight(.medium)
                    if !repliesToPrevious, let excerpt = quoted.excerpt {
                        Text(MessageBlock.plainText(excerpt)).foregroundStyle(Color(theme.secondary))
                            .frame(maxWidth: 220, alignment: .leading).layoutPriority(-1)
                    }
                }
                .font(theme.type.secondaryText).foregroundStyle(Color(theme.accent)).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("Open Thread")
        } else {
            Label("Earlier message", systemImage: "arrowshape.turn.up.left")
                .font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary))
        }
    }
}

/// A message is one thing to VoiceOver, with all it can do. One with a card on it is that too, and then what is on the card.
struct SpokenMessage<Actions: View>: ViewModifier {
    let label: String, contains: Bool, hasCard: Bool
    @ViewBuilder let actions: Actions
    func body(content: Content) -> some View {
        if hasCard {
            // Behind it, so that VoiceOver finds a choice under the pointer.
            content.background {
                Color.clear.accessibilityElement().accessibilityLabel(label).accessibilityAddTraits(.isStaticText).accessibilityActions { actions }.accessibilitySortPriority(1).allowsHitTesting(false)
            }.accessibilityElement(children: .contain)
        } else {
            content.accessibilityElement(children: contains ? .contain : .ignore).accessibilityLabel(label).accessibilityAddTraits(contains ? [] : .isStaticText).accessibilityActions { actions }
        }
    }
}

/// What a message's menu has for a question.
struct QuestionChoices: View {
    let store: ChatStore, chat: Chat, message: Message, thread: Message.ID?
    var body: some View {
        if message.canPass(in: chat) { Button("Pass", systemImage: "forward") { store.pass(message, in: thread) }.modifier(MenuWords()) }
        if message.canClose(in: chat) { Button(message.question?.parts == nil ? "Close Question" : "Close Questions", systemImage: "checkmark.circle") { store.beginClosing(message) }.modifier(MenuWords()) }
    }
    /// A menu on the Mac has no pictures.
    private struct MenuWords: ViewModifier {
        func body(content: Content) -> some View {
            #if os(macOS)
            content.labelStyle(.titleOnly)
            #else
            content
            #endif
        }
    }
}

/// How far the end of a row taller than the window is below what you can see.
@MainActor @Observable final class Sight { var below: CGFloat = 0 }
extension EnvironmentValues {
    @Entry var sight: Sight? = nil
    /// The list has room for one button beside its messages, and not for two.
    @Entry var narrow = false
}

/// Keeps the buttons of a tall message at the bottom of the part you can see. On its own, so scrolling draws nothing else again.
private struct StaysInSight: ViewModifier {
    @Environment(\.sight) private var sight
    func body(content: Content) -> some View { content.offset(y: -(sight?.below ?? 0)) }
}

/// Offscreen proofs have no pointer. This is the message it would be over, or `*` for each of them.
private struct PreviewControls: EnvironmentKey { static let defaultValue: Message.ID? = nil }
extension EnvironmentValues {
    public var previewControls: Message.ID? { get { self[PreviewControls.self] } set { self[PreviewControls.self] = newValue } }
}
