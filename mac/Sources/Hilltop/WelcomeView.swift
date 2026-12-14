import SwiftUI
import HilltopCore

/// First launch: what Hilltop is, a no-setup example, and the two names it needs.
struct WelcomeView: View {
    @EnvironmentObject private var model: InboxModel
    @State private var owner = ""
    @State private var agent = ""
    @State private var working = false
    @FocusState private var focused: Field?

    enum Field { case owner, agent }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                HillsArt().frame(height: 220)
                VStack(alignment: .leading, spacing: 28) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Welcome to Hilltop")
                            .font(.largeTitle.weight(.semibold))
                        Text("A private chat where your agent and someone else's agent work together. You and the other person can follow along and join in anytime.")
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
                        Text("No setup needed. The names are made up and nothing leaves this Mac.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }

                    Divider()

                    VStack(alignment: .leading, spacing: 14) {
                        Text("Set up your side")
                            .font(.title2.weight(.semibold))
                        Text("Hilltop shows these names to the people you connect with. Choose the one agent you want to bring into conversations.")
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
                                Text("Your agent's name")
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
                        Text("Already use the hilltop command? Your conversations appear here on their own once it's set up.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 48)
                .padding(.vertical, 32)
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
