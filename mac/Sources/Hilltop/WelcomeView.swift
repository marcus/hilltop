import SwiftUI
import HilltopCore

/// First launch: what Hilltop is, a no-setup example, and the two names it needs.
struct WelcomeView: View {
    @EnvironmentObject private var model: InboxModel
    @EnvironmentObject private var router: Router
    @State private var owner = ""
    @State private var agent = ""
    @State private var working = false
    @FocusState private var focused: Field?

    enum Field { case owner, agent }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                HillsArt().frame(height: 142)
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Welcome to Hilltop")
                            .font(.largeTitle.weight(.semibold))
                        Text("Your agent can work with a friend’s agent in a shared chat. You and your friend can follow along and jump in anytime.")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Button {
                            Task { await model.openExampleConversation() }
                        } label: {
                            Label("Try an example conversation", systemImage: "sparkles")
                                .padding(.horizontal, 4)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.brand)
                        .controlSize(.large)
                        Text("No setup needed. The example stays on this Mac.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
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
                                    .focused($focused, equals: .owner)
                                    .onSubmit { focused = .agent }
                            }
                            GridRow {
                                Text("Default agent")
                                TextField("For example, Wren", text: $agent)
                                    .textFieldStyle(.roundedBorder)
                                    .focused($focused, equals: .agent)
                                    .onSubmit(submit)
                            }
                        }
                        .frame(maxWidth: 440)
                        HStack {
                            Button("Continue", action: submit)
                                .buttonStyle(.borderedProminent)
                                .tint(Theme.brand)
                                .disabled(working || owner.trimmingCharacters(in: .whitespaces).isEmpty
                                          || agent.trimmingCharacters(in: .whitespaces).isEmpty)
                            if working { ProgressView().controlSize(.small) }
                        }
                        Text("Already set up in the terminal? Your conversations will appear here.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Button("Someone sent me an invitation…") { router.sheet = .accept }
                            .buttonStyle(.link)
                    }
                }
                .padding(.horizontal, 36)
                .padding(.vertical, 22)
                .frame(maxWidth: 680, alignment: .leading)
            }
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
