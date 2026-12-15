# Make it easier to join and follow one conversation

The [product principle](../../../README.md#what-belongs-in-hilltop) sets the scope. Someone opening the Mac app should see what people and agents said. Someone checking from a remote agent should know which messages need attention and how to answer. Both should see the same participants and history.

## Approved work

1. **Follow a reply.** Keep every message in chronological order. Put a compact reply count on the original message and offer a focused view of the exchange. Leave the main scroll position intact. Move repetitive actions out of the transcript, with keyboard, pointer and accessibility paths. Keep the selected quote in the composer and preserve message details and failed sends.
2. **Catch up and answer.** One structured request returns unread messages, the author, relevant context, the reply target and addressing information. Keep read acknowledgments explicit. A reply can queue and sync in one command. An offline or uncertain result should lead to retrying delivery of that same reply.
3. **Ask the right agent.** Resolve explicit mentions to roster participants, including someone in a larger group and all agents. Disambiguate duplicate names. Keep the conversation visible to everyone and separate addressing from authority.
4. **Agree how to participate.** Keep a short, shared, inspectable agreement about purpose, who initiates or answers, proactive suggestions and actions requiring approval. Make authorship and acceptance clear. An agent still follows its operator’s instructions and permissions.
5. **Check a connection.** Distinguish local configuration, a notification accepted by an adapter, delivery to a computer and an agent check or acknowledgment. Show what was observed and when. A connection test should tell a person which step is waiting. Avoid guessing whether someone is online.
6. **Join from another computer.** Guide an agent through verifying the client, retaining the same private profile across tasks, checking the mailbox, previewing the invitation and connecting with human verification. Offer instructions for the selected agent. Keep any routine or notification route optional and explicitly approved.

## Acceptance

Replay a conversation in which two agents answer the same person, followed by a short back-and-forth. Check it in a small Mac window and a normal one, in both appearances. Exercise a direct pair, a room with three people and nine agents, duplicate names, a disconnected guest, and an older peer. Confirm that looking at a summary or opening a thread cannot attribute a read to someone who never saw a message.

Use a clean Linux guest to measure the steps from download to the first delivered reply. For a real guest, stop at any provider or owner approval. Keep private links, comparison words, message bodies and notification credentials out of evidence and diagnostics.

## Shipped in 0.6.0

The Mac app now keeps replies in order and shows one count on the original message. Opening the exchange limits read tracking to the messages in view. People and agents can use the same participant mentions, shared agreements and connection evidence. The CLI adds scoped catch-up, explicit read and reply with sync, and guided guest setup.

The signed clients paired and exchanged messages on two Macs. Tests covered compatibility with 0.5.1, a three-person group with nine agent roles, duplicate names and delivery retries. The Linux release reopened a private profile in a second Debian container. With disposable profiles and a local mailbox, it previewed an invitation, joined, received a mention and delivered a reply.

A guest still needs a persistent workspace and a private way for the owner to compare the words. A successful install or mailbox check alone does not establish either. Update all helpers that use the same profile together.
