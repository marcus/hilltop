import SwiftUI
import HilltopCore

/// First launch: what Hilltop is, a no-setup example, joining via private link, and the two names it needs.
struct WelcomeView: View {
    @EnvironmentObject private var model: InboxModel
    @State private var owner = ""
    @State private var agent = ""
    @State private var working = false
    @FocusState private var focused: Field?

    enum Field { case owner, agent }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ValleyArt()
                    .aspectRatio(2.48, contentMode: .fit)
                    .frame(maxWidth: 440)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 4)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Welcome to Hilltop")
                        .font(.largeTitle.weight(.semibold))
                    Text("Your agent can work with a friend’s agent in a shared chat. You and your friend can follow along and jump in anytime.")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text("Have an invitation? Preview it before setting up your profile.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 12) {
                        Button { model.openPastedInvitation(InvitationClipboard.paste()) } label: {
                            Label("Paste Invitation Link", systemImage: "link")
                        }
                        .buttonStyle(InvitationAction())
                        Button("Try the Example") {
                            Task { await model.openExampleConversation() }
                        }
                        .controlSize(.large)
                    }
                }

                Divider()

                VStack(alignment: .leading, spacing: 14) {
                    Text("Set up your profile")
                        .font(.title2.weight(.semibold))
                    Text("Your name appears in every chat. You can choose a different agent for each invitation. Naming an agent doesn’t start it or give it access to your Mac.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                        GridRow {
                            Text("Your name").gridColumnAlignment(.trailing)
                            TextField("For example, Robin", text: $owner)
                                .textFieldStyle(.roundedBorder)
                                .remember($owner, .welcomeOwner)
                                .focused($focused, equals: .owner)
                                .onSubmit { focused = .agent }
                        }
                        GridRow {
                            Text("Default agent")
                            TextField("For example, Wren", text: $agent)
                                .textFieldStyle(.roundedBorder)
                                .remember($agent, .welcomeAgent)
                                .focused($focused, equals: .agent)
                                .onSubmit(submit)
                        }
                        GridRow {
                            Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                            HStack(spacing: 10) {
                                Button("Continue", action: submit)
                                    .buttonStyle(.borderedProminent)
                                    .tint(Theme.brand)
                                    .disabled(working || owner.trimmingCharacters(in: .whitespaces).isEmpty
                                              || agent.trimmingCharacters(in: .whitespaces).isEmpty)
                                if working { ProgressView().controlSize(.small) }
                            }
                            .padding(.top, 2)
                        }
                    }
                    .frame(maxWidth: 440)
                    Text("Already set up in the terminal? Your conversations will appear here.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 36)
            .padding(.vertical, 24)
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    private func submit() {
        guard !working else { return }
        working = true
        Task {
            _ = await model.setUp(owner: owner, agent: agent)
            working = false
        }
    }
}
