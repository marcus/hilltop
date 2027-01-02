import SwiftUI

/// A message that a search found: who, when, where, and the words around the match.
struct FoundRow: View {
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var size
    let found: FoundMessage
    /// The chat it is in, for the icon someone has there.
    let chat: Chat?
    var group: String?
    let now: Date

    #if os(macOS)
    private static let icon: CGFloat = 28, gap: CGFloat = 10
    private var stacks: Bool { theme.type.chrome > 1.3 }
    #else
    private static let icon: CGFloat = 36, gap: CGFloat = 12
    private var stacks: Bool { size.isAccessibilitySize }
    #endif

    var body: some View {
        HStack(alignment: .top, spacing: Self.gap) {
            MemberIcon(author: found.from, in: chat, size: Self.icon).padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                if stacks { name; time } else { HStack(alignment: .firstTextBaseline, spacing: 6) { name; Spacer(minLength: 0); time.layoutPriority(1) } }
                Text(place).font(theme.type.detail).foregroundStyle(Color(theme.secondary)).lineLimit(stacks ? 3 : 1)
                if !found.words.isEmpty { Text(words).font(theme.type.secondaryText).lineLimit(stacks ? 5 : 3).fixedSize(horizontal: false, vertical: true) }
                ForEach(found.files ?? [], id: \.self) { file in
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Image(systemName: "paperclip").font(theme.type.smallSymbol).foregroundStyle(Color(theme.secondary))
                        Text(file).font(theme.type.secondaryText.weight(.semibold)).foregroundStyle(Color(theme.ink)).lineLimit(stacks ? 3 : 1).truncationMode(.middle)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(([found.from.isMe ? "You" : found.from.label, place, ChatTime.brief(found.date, now: now), found.line] + (found.files ?? [])).filter { !$0.isEmpty }.joined(separator: ", "))
    }

    private var name: some View {
        Text(found.from.isMe ? "You" : found.from.name).font(theme.type.control.weight(.semibold)).foregroundStyle(Color(theme.ink)).lineLimit(1)
    }
    private var time: some View {
        Text(ChatTime.brief(found.date, now: now)).font(theme.type.detail).foregroundStyle(Color(theme.secondary)).lineLimit(1).fixedSize()
    }
    private var place: String { [chat?.title ?? found.title, group].compactMap { $0 }.joined(separator: ", ") + (found.inChat ? "" : ", in a thread") }
    /// What was found stands out by weight and ink.
    private var words: AttributedString {
        found.words.reduce(into: AttributedString()) { out, part in
            var s = AttributedString(part.text)
            s.foregroundColor = Color(part.match == true ? theme.ink : theme.secondary)
            if part.match == true { s.font = theme.type.secondaryText.weight(.semibold) }
            out += s
        }
    }
}

/// What to say below the chats, when there is something to say about messages.
struct FoundNote: View {
    @Environment(\.theme) private var theme
    let store: ChatStore
    var body: some View {
        if let text { Text(text).font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary)).multilineTextAlignment(.center).frame(maxWidth: .infinity) }
    }
    private var text: String? {
        if let problem = store.searchProblem { return problem }
        guard let found = store.found else { return nil }
        if found.messages.isEmpty { return store.visibleChats.isEmpty ? "Nothing found for “\(store.query)”." : nil }
        return found.more ? "These are the newest. Add a word to find older ones." : nil
    }
}

/// Nothing from these rows goes to the search command. Only the thread's author may need a local lookup.
struct DraftRows: View {
    @Environment(\.theme) private var theme
    let store: ChatStore
    let close: () -> Void

    var body: some View {
        Text("On this device").font(theme.type.detail).foregroundStyle(Color(theme.secondary))
            .frame(maxWidth: .infinity, alignment: .leading).id("drafts")
            #if os(macOS)
            .padding(.horizontal, 12)
            #endif
        ForEach(store.draftPlaces, id: \.self) { place in
            let (id, thread) = ChatStore.parts(place)
            if let chat = store.draftChat(id) {
                Button {
                    close()
                    store.resumeDraft(place)
                } label: {
                    DraftRow(store: store, chat: chat, place: place, thread: thread)
                        #if os(macOS)
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        #endif
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

private struct DraftRow: View {
    @Environment(\.theme) private var theme
    let store: ChatStore, chat: Chat, place: String, thread: String?
    @State private var author: Author?
    @State private var thumbnail: CGImage?

    var body: some View {
        let files = store.waiting(in: place)
        let line = store.keep.drafts[place]?.trimmingCharacters(in: .whitespacesAndNewlines).split(whereSeparator: \.isNewline).first
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text([chat.title, store.groupTitle(beside: chat)].compactMap { $0 }.joined(separator: " · "))
                    .font(theme.type.control.weight(.semibold)).foregroundStyle(Color(theme.ink)).lineLimit(2)
                if thread != nil {
                    Text(author.map { $0.isMe ? "Your thread" : "Thread with " + $0.name } ?? "Thread")
                        .font(theme.type.detail).foregroundStyle(Color(theme.secondary)).lineLimit(2)
                }
                if let line {
                    Text(String(line).printable()).font(theme.type.secondaryText).foregroundStyle(Color(theme.ink)).lineLimit(2)
                }
                if let first = files.first {
                    Label(files.count == 1 ? first.name.printable() : "\(files.count) files", systemImage: "paperclip")
                        .font(theme.type.detail).foregroundStyle(Color(theme.secondary)).lineLimit(1).truncationMode(.middle)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let file = files.first(where: { $0.width != nil }) {
                Color(theme.code).frame(width: 52, height: 52)
                    .overlay {
                        if let picture = store.files.images[file.id] ?? thumbnail {
                            Image(decorative: picture, scale: 1).resizable().scaledToFit()
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .task(id: file.id) {
                        thumbnail = nil
                        let image = await FileShelf.read(store.place(file).path, atMost: 156)
                        if !Task.isCancelled { thumbnail = image }
                    }
            }
        }
        .accessibilityElement(children: .combine)
        .task(id: place) {
            guard let thread else { return }
            author = store.messages[place]?.first?.from ?? store.messages[chat.id]?.first { $0.id == thread }?.from
            if author == nil, chat.isActive {
                let root = try? await store.source.messages(chat.id, thread: thread, before: nil, limit: 1).first
                if !Task.isCancelled { author = root?.from }
            }
        }
    }
}
