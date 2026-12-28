import SwiftUI

/// Share, pick a chat, add a few words if you like, Send. The same on the Mac and the iPhone, in the system's own sheet on each.
public struct ShareView: View {
    let sharing: Sharing, cancel: () -> Void, send: () -> Void
    public init(sharing: Sharing, cancel: @escaping () -> Void, send: @escaping () -> Void) { self.sharing = sharing; self.cancel = cancel; self.send = send }
    public var body: some View { ShareSheet(sharing: sharing, cancel: cancel, send: send).modifier(Themed()) }

    /// A picture is being drawn on, which takes more room.
    @MainActor public static func isMarkingUp(_ sharing: Sharing) -> Bool { sharing.store.marking != nil }
}

private struct ShareSheet: View {
    @Environment(\.theme) private var theme
    @Environment(\.motion) private var motion
    @Bindable var sharing: Sharing
    let cancel: () -> Void, send: () -> Void
    private static let fade: CGFloat = 8
    private enum Focus { case words, chats }
    @FocusState private var focus: Focus?
    #if os(iOS)
    @ScaledMetric(relativeTo: .body) private var icon = 40.0
    private let side: CGFloat = 16
    #else
    private var icon: CGFloat { 32 * theme.type.chrome }
    private let side: CGFloat = 20
    #endif

    var body: some View {
        ZStack {
            Color(theme.sidebar).ignoresSafeArea()
            sheet.accessibilityHidden(sharing.store.marking != nil)
            if let marking = sharing.store.marking { MarkUpView(store: sharing.store, marking: marking).id(ObjectIdentifier(marking)).transition(.identity) }
        }
    }

    #if os(iOS)
    private var sheet: some View {
        NavigationStack {
            page.frame(maxWidth: .infinity, maxHeight: .infinity).background { Color(theme.sidebar).ignoresSafeArea() }
                .navigationTitle("Hilltop").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark", role: .cancel, action: cancel).tint(Color(theme.ink)) }
                    if sharing.phase == .ready {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Send", systemImage: "arrow.up", action: send).buttonStyle(.glassProminent).tint(Color(theme.button)).disabled(!sharing.canSend)
                        }
                    }
                }
        }
    }
    #else
    private var sheet: some View {
        VStack(spacing: 0) {
            page
            HStack(spacing: 8) {
                Spacer()
                Button("Cancel", action: cancel).buttonStyle(ActionButton(primary: false)).keyboardShortcut(.cancelAction)
                if sharing.phase == .ready { Button("Send", action: send).buttonStyle(ActionButton()).keyboardShortcut(.defaultAction).disabled(!sharing.canSend) }
            }
            .padding(.horizontal, side).padding(.vertical, 16)
        }
    }
    #endif

    @ViewBuilder private var page: some View {
        switch sharing.phase {
        case .loading: Color.clear
        case .nowhere: note("Start a chat in Hilltop first.")
        case .failed(let why): note(why)
        case .ready:
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 8) {
                    message
                    if let problem = sharing.problem {
                        Text(problem).font(theme.type.secondaryText).foregroundStyle(Color(theme.alert)).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
                    }
                    if sharing.chats.count > Sharing.few { search.padding(.top, 4) }
                }
                .padding(.horizontal, side).padding(.top, side == 20 ? 20 : 8).padding(.bottom, 4)
                list
            }
            .disabled(sharing.isSending)
        }
    }
    private func note(_ words: String) -> some View {
        Text(words).font(theme.type.control).foregroundStyle(Color(theme.secondary)).multilineTextAlignment(.center).padding(32).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// What goes, with the words you add.
    private var message: some View {
        VStack(alignment: .leading, spacing: 0) {
            ComposerTray(store: sharing.store, place: Sharing.place)
            // One with a preview is in the tray.
            ForEach(sharing.links.filter { $0 != sharing.store.preview(in: Sharing.place)?.url }, id: \.self) { address in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "link").font(theme.type.secondaryText.weight(.semibold)).foregroundStyle(Color(theme.accent)).accessibilityHidden(true)
                    Text(address.printable()).font(theme.type.control).foregroundStyle(Color(theme.ink)).lineLimit(2).truncationMode(.middle)
                }
                .padding(.horizontal, 16).padding(.top, 12).accessibilityElement(children: .combine).accessibilityLabel("Link, \(address.printable())")
            }
            PlainField(label: "Message", text: $sharing.words, axis: .vertical).font(theme.type.message).lineLimit(1...5).focused($focus, equals: .words)
                #if os(macOS)
                .onSubmit { if sharing.canSend { send() } }
                #endif
                .padding(.horizontal, 16).padding(.vertical, 12)
        }
        .background(Color(theme.field), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .contentShape(Rectangle()).onTapGesture { focus = .words }
    }

    private var search: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(Color(theme.secondary)).accessibilityHidden(true)
            PlainField(label: "Search", text: $sharing.search).autocorrectionDisabled()
        }
        .font(theme.type.control).padding(.horizontal, 12).padding(.vertical, 6).frame(minHeight: side == 20 ? 32 : 44)
        .background(Color(theme.field), in: Capsule())
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) { ForEach(sharing.shown) { row($0).id($0.id) } }.padding(.horizontal, side - 8).padding(.vertical, Self.fade)
            }
            .scrollDismissesKeyboard(.immediately)
            #if os(macOS)
            // The arrow keys choose a chat, Tab goes to the words and Return sends.
            .focusable(interactions: .edit).focused($focus, equals: .chats).focusEffectDisabled()
            .onMoveCommand { way in
                let all = sharing.shown, at = all.firstIndex { $0.id == sharing.chat }
                guard !all.isEmpty, way == .up || way == .down else { return }
                let next = at.map { min(max($0 + (way == .up ? -1 : 1), 0), all.count - 1) } ?? 0
                sharing.chat = all[next].id; proxy.scrollTo(all[next].id)
            }
            // The window would start in the first field, and again after Mark Up.
            .task(id: sharing.store.marking == nil) {
                try? await Task.sleep(for: .milliseconds(100))
                if sharing.store.marking == nil { focus = .chats }
            }
            .onKeyPress(.tab) {
                focus = .words
                // AppKit selects everything in the field, and the next key would replace what was shared.
                Task {
                    let editor = NSApp.windows.lazy.compactMap { $0.firstResponder as? NSTextView }.first
                    editor?.setSelectedRange(NSRange(location: editor?.string.utf16.count ?? 0, length: 0))
                }
                return .handled
            }
            #endif
            .accessibilityElement(children: .contain).accessibilityLabel("Chats")
            // Chats fade out where they meet what stays put, instead of being cut.
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: Self.fade)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: Self.fade * 3)
                }
                .ignoresSafeArea()
            }
        }
    }

    private func row(_ chat: Chat) -> some View {
        let chosen = chat.id == sharing.chat, ground = Color(chosen ? theme.selection : theme.sidebar)
        return Button { sharing.chat = chat.id } label: {
            HStack(spacing: 12) {
                ChatIcon(chat: chat, behind: ground, size: icon)
                Text(chat.title).font(theme.type.control.weight(.medium)).foregroundStyle(Color(theme.ink)).lineLimit(2).multilineTextAlignment(.leading).layoutPriority(1)
                if let group = sharing.group(of: chat) { Text(group).font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary)).lineLimit(1) }
                Spacer(minLength: 0)
                if chosen { Image(systemName: "checkmark").font(theme.type.control.weight(.semibold)).foregroundStyle(Color(theme.accent)) }
            }
            .padding(.horizontal, 8).padding(.vertical, 6).frame(minHeight: side == 20 ? 44 : 56)
            .background(ground, in: RoundedRectangle(cornerRadius: 12, style: .continuous)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel([chat.title, sharing.group(of: chat)].compactMap { $0 }.joined(separator: ", ")).accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
