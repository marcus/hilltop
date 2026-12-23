#if os(macOS)
import SwiftUI

/// One-time link and QR code to open this chat on another device without an account.
public struct DeviceLinkSheet: View {
    @Environment(\.theme) private var theme
    @Bindable var store: ChatStore
    let chat: Chat
    let close: () -> Void

    @State private var link: InviteLink?
    @State private var problem: String?
    @State private var copied = false
    @State private var attempt = 0

    public init(store: ChatStore, chat: Chat, initialLink: InviteLink? = nil, initialProblem: String? = nil, close: @escaping () -> Void) {
        self.store = store
        self.chat = chat
        self.close = close
        _link = State(initialValue: initialLink)
        _problem = State(initialValue: initialProblem)
    }

    private var explanation: String {
        let person = chat.me?.name ?? store.profile.name
        let target = chat.savedTitle.isEmpty ? "this chat" : "“\(chat.title)”"
        let who = person.isEmpty ? "" : " as \(person)"
        return "Scan with another device or copy the link to open \(target)\(who). Works once for 10 minutes."
    }

    public var body: some View {
        VStack(spacing: 20) {
            HStack {
                Text("Use on Another Device")
                    .font(theme.type.panelTitle)
                    .foregroundStyle(Color(theme.ink))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                ToolButton("Close", symbol: "xmark", action: close)
                    .keyboardShortcut(.cancelAction)
            }

            if let link, let url = link.url, !url.isEmpty {
                VStack(spacing: 16) {
                    QRCodeView(text: url, size: 188, label: "QR code to open this chat on another device")
                    Text(explanation)
                        .font(theme.type.secondaryText)
                        .foregroundStyle(Color(theme.secondary))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    if link.pending == true {
                        Text(AddPopover.later)
                            .font(theme.type.secondaryText)
                            .foregroundStyle(Color(theme.secondary))
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: 12) {
                        Button(copied ? "Copied" : "Copy Link") {
                            Clipboard.copy(url)
                            copied = true
                            AccessibilityNotification.Announcement("Copied").post()
                        }
                        .buttonStyle(ActionButton(primary: false))
                        Button("Done", action: close)
                            .buttonStyle(ActionButton(primary: true))
                            .keyboardShortcut(.defaultAction)
                    }
                }
            } else if let problem {
                VStack(spacing: 16) {
                    Text(problem)
                        .font(theme.type.control)
                        .foregroundStyle(Color(theme.alert))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 12) {
                        Button("Done", action: close)
                            .buttonStyle(ActionButton(primary: false))
                        Button("Try Again") {
                            self.problem = nil
                            attempt += 1
                        }
                            .buttonStyle(ActionButton(primary: true))
                            .keyboardShortcut(.defaultAction)
                    }
                }
                .padding(.vertical, 12)
            } else {
                ProgressView()
                    .controlSize(.regular)
                    .padding(.vertical, 48)
                    .accessibilityLabel("Making a link for another device")
            }
        }
        .padding(24)
        .frame(width: theme.type.sheetWidth)
        .background(Color(theme.page))
        .task(id: attempt) {
            guard link == nil && problem == nil else { return }
            await generate()
        }
        .onChange(of: store.isSignedIn) { _, signedIn in
            if signedIn { close() }
        }
    }

    private func generate() async {
        copied = false
        do {
            let made = try await store.createDeviceLink(for: chat.id)
            guard !Task.isCancelled else { return }
            guard let url = made.url, !url.isEmpty else {
                problem = "Could not make a link. Try again."
                return
            }
            link = made
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            problem = ChatProblem.of(error).message
        }
    }
}
#endif
