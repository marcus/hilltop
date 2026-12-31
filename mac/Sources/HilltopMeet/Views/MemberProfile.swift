import SwiftUI

/// Keep looking up the member while their picture arrives or their status changes.
struct MemberPage: Identifiable, Hashable {
    let room: String, member: Member.ID
    var id: Self { self }
}

struct ProfileIcon: View {
    let store: ChatStore?, chat: Chat, author: Author?, size: CGFloat
    var body: some View {
        if let store, let author, chat.members.contains(where: { $0.id == author.id }) {
            Button { store.memberPage = MemberPage(room: chat.id, member: author.id) } label: {
                face.contentShape(Rectangle().inset(by: min(0, (size - 44) / 2)))
            }.buttonStyle(.plain).accessibilityLabel("Show \(author.name)’s Profile")
            #if os(macOS)
            .help("Show \(author.name)’s Profile")
            #endif
        } else { face }
    }
    private var face: some View { MemberIcon(author: author, in: chat, size: size) }
}

struct MemberProfile: View {
    @Environment(\.theme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    let store: ChatStore, page: MemberPage
    var pushed = false
    @State private var saving = false
    @State private var trouble: String?
    @FocusState private var writing: Bool

    #if os(macOS)
    private let target: CGFloat = 32
    #else
    private let target: CGFloat = 44
    #endif

    private var chat: Chat? { store.chat(page.room) }
    private var group: ChatGroup? { store.group(page.room) ?? chat.flatMap(store.group(of:)) }

    var body: some View {
        ScrollView {
            if let room = group?.room ?? chat, let m = room.members.first(where: { $0.id == page.member }) {
                content(m, in: room)
            } else {
                Text("No longer a member").foregroundStyle(Color(theme.secondary)).padding(48)
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        #if os(macOS)
        .frame(width: theme.type.sheetWidth, height: 520)
        #else
        .scrollDismissesKeyboard(.interactively)
        #endif
        .background(Color(theme.page))
        .overlay(alignment: .topTrailing) {
            if !pushed {
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 16, weight: .medium)).foregroundStyle(Color(theme.ink))
                        .frame(width: 32, height: 32).background(Color(theme.page), in: Circle())
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("Close Profile").keyboardShortcut(.cancelAction).padding(8)
            }
        }
    }

    private func content(_ m: Member, in room: Chat) -> some View {
        let g = group, first = g?.general ?? room.id
        let rooms = g.map { store.rooms(in: $0).filter { c in c.isActive && c.members.contains { $0.id == m.id } } } ?? []
        return VStack(spacing: 0) {
            Color(theme.sidebar).frame(height: 132).overlay {
                if let art = (scheme == .dark ? Valley.night : Valley.day).hills {
                    Image(decorative: art, scale: 1).resizable().scaledToFill()
                }
            }.clipped().accessibilityHidden(true)
            MemberIcon(m, in: room, size: 112)
                .padding(4).background(Color(theme.page), in: MemberOutline(kind: m.kind)).padding(.top, -72)
            VStack(spacing: 16) {
                VStack(spacing: 8) {
                    Text(m.name).font(theme.type.screenTitle).accessibilityAddTraits(.isHeader)
                    if m.kind == .agent, let detail = m.detail() {
                        Text(detail).font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary))
                    }
                    if chat?.members.first(where: { $0.id == m.id })?.replying?.contains(where: { $0.pending != true && !$0.isOver(at: store.now()) }) == true {
                        Text("Replying…").font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary))
                    }
                    if m.isMe && room.isActive { editor(m, first: first) }
                    else if let status = m.status, !status.isEmpty { Text(status).font(theme.type.message) }
                }.multilineTextAlignment(.center)
                if m.kind == .person, !m.isMe, room.isActive, let g {
                    Button {
                        Task {
                            await store.message(m, in: g.id)
                            if let problem = store.problem { trouble = problem } else { store.showsInfo = false }
                        }
                    } label: {
                        Label("Message", systemImage: "bubble.left").frame(minWidth: 108)
                    }.buttonStyle(ActionButton(height: target)).accessibilityLabel("Message \(m.name)")
                    if let trouble { Text(trouble).font(theme.type.secondaryText).foregroundStyle(Color(theme.alert)) }
                }
                HStack(spacing: 12) {
                    if let g { LetterTile(g, size: 40) }
                    VStack(alignment: .leading, spacing: 4) {
                        if let g { Text(g.title).font(theme.type.heading).foregroundStyle(Color(theme.ink)) }
                        if let at = m.joinedAt {
                            Text("Joined \(Date(milliseconds: at).formatted(date: .long, time: .omitted))")
                        }
                        if m.kind == .person, let by = m.invitedBy { Text("Invited by \(by)") }
                    }.font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary))
                    Spacer(minLength: 0)
                }
                if !rooms.isEmpty && g?.isAlone != true {
                    VStack(alignment: .leading, spacing: 4) {
                        SheetHeading(m.isMe ? "Your chats" : "Chats in common")
                        ForEach(rooms) { c in
                            Button { store.showsInfo = false; store.openFromList(c.id) } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: c.listed == true ? "bubble.left" : "lock").dynamicTypeSize(...DynamicTypeSize.accessibility1).frame(minWidth: 20)
                                    Text(c.title).multilineTextAlignment(.leading)
                                    Spacer(minLength: 0)
                                    Image(systemName: "chevron.forward").font(theme.type.smallSymbol)
                                }.font(theme.type.button).foregroundStyle(Color(theme.accent)).frame(minHeight: target).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }.foregroundStyle(Color(theme.ink)).padding(.horizontal, 24).padding(.top, 8).padding(.bottom, 24)
        }.fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func editor(_ m: Member, first: Chat.ID) -> some View {
        let old = m.status ?? "", draft = store.keep.statusDrafts[first]
        if let draft {
            VStack(spacing: 12) {
                if let group { SheetHeading("Status in \(group.title)") }
                PlainField(label: "Status", text: Binding { store.keep.statusDrafts[first] ?? old } set: { store.keep.statusDrafts[first] = $0 })
                    .multilineTextAlignment(.leading).padding(.horizontal, 16).frame(minHeight: target)
                    .modifier(FieldSurface(focused: writing)).focused($writing).disabled(saving)
                    .onSubmit { if draft.trimmed != old { save(draft, first) } }
                if let trouble { Text(trouble).font(theme.type.secondaryText).foregroundStyle(Color(theme.alert)) }
                HStack(spacing: 20) {
                    Button("Cancel") { store.keep.statusDrafts[first] = nil; trouble = nil }.buttonStyle(.plain)
                    Button(draft.trimmed.isEmpty && !old.isEmpty ? "Clear Status" : "Save") { save(draft, first) }
                        .buttonStyle(ActionButton(height: target)).disabled(draft.trimmed == old)
                }.disabled(saving)
            }
        } else {
            if !old.isEmpty { Text(old).font(theme.type.message) }
            Button {
                store.keep.statusDrafts[first] = old
                Task { @MainActor in writing = true }
            } label: { Text(old.isEmpty ? "Set Status" : "Edit Status").frame(minHeight: target).contentShape(Rectangle()) }
            .buttonStyle(.plain).font(theme.type.button).foregroundStyle(Color(theme.accent))
        }
    }

    private func save(_ text: String, _ first: Chat.ID) {
        guard !saving else { return }
        saving = true
        Task {
            defer { saving = false }
            do {
                store.update(try await store.source.setStatus(text.trimmed, in: first))
                await store.refreshGroups()
                if store.keep.statusDrafts[first] == text { store.keep.statusDrafts[first] = nil }
                trouble = nil
            } catch { trouble = ChatProblem.of(error).message }
        }
    }
}
