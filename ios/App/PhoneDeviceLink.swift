import SwiftUI

/// One-time link and QR code to open this chat on another device without an account.
struct PhoneDeviceLinkSheet: View {
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Bindable var store: ChatStore
    let chat: Chat

    @State private var link: InviteLink?
    @State private var problem: String?
    @State private var copied = false
    @State private var attempt = 0

    private var explanation: String {
        let person = chat.me?.name ?? store.profile.name
        let target = chat.savedTitle.isEmpty ? "this chat" : "“\(chat.title)”"
        let who = person.isEmpty ? "" : " as \(person)"
        return "Scan with another device or copy the link to open \(target)\(who). Works once for 10 minutes."
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    if let link, let url = link.url, !url.isEmpty {
                        QRCodeView(text: url, size: 220, label: "QR code to open this chat on another device")
                            .padding(.top, 12)
                        VStack(spacing: 8) {
                            Text(explanation)
                                .font(.secondaryText)
                                .foregroundStyle(Color(theme.secondary))
                                .multilineTextAlignment(.center)
                            if link.pending == true {
                                Text("This link will work once you’re back online.")
                                    .font(.secondaryText)
                                    .foregroundStyle(Color(theme.secondary))
                                    .multilineTextAlignment(.center)
                            }
                        }
                        VStack(spacing: 12) {
                            Button {
                                Clipboard.copy(url)
                                copied = true
                                AccessibilityNotification.Announcement("Copied").post()
                            } label: {
                                Text(copied ? "Copied" : "Copy Link")
                                    .font(.button)
                                    .foregroundStyle(Color(theme.onButton))
                                    .multilineTextAlignment(.center)
                                    .padding(.horizontal, 20)
                                    .padding(.vertical, 12)
                                    .frame(maxWidth: .infinity, minHeight: 50)
                                    .background(Color(theme.button), in: Capsule())
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(PressFeedback())

                            if let shareURL = URL(string: url) {
                                ShareLink(item: shareURL) {
                                    Label("Share Link", systemImage: "square.and.arrow.up")
                                        .font(.button)
                                        .foregroundStyle(Color(theme.ink))
                                        .multilineTextAlignment(.center)
                                        .padding(.horizontal, 20)
                                        .padding(.vertical, 12)
                                        .frame(maxWidth: .infinity, minHeight: 50)
                                        .background(Color(theme.control), in: Capsule())
                                        .contentShape(Capsule())
                                }
                                .buttonStyle(PressFeedback())
                            }
                        }
                    } else if let problem {
                        Text(problem)
                            .font(.control)
                            .foregroundStyle(Color(theme.alert))
                            .multilineTextAlignment(.center)
                            .padding(.top, 32)
                        Button("Try Again") {
                            self.problem = nil
                            attempt += 1
                        }
                            .font(.button)
                            .frame(minHeight: 44)
                    } else {
                        ProgressView()
                            .padding(.top, 64)
                            .accessibilityLabel("Making a link for another device")
                    }
                }
                .padding(24)
            }
            .background(Color(theme.page))
            .modifier(SolidEdges(page: Color(theme.page)))
            .navigationTitle("Use on Another Device")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                        .tint(Color(theme.accent))
                }
            }
        }
        .task(id: attempt) {
            guard link == nil && problem == nil else { return }
            await generate()
        }
        .onChange(of: store.isSignedIn) { _, signedIn in
            if signedIn { dismiss() }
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
