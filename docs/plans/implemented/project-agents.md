# Choose the agent for each collaboration

One person may collaborate with several friends. Two projects with the same friend may use different pairs of agents. Keep the human inbox, profile, mailbox grant and existing conversations intact. A new invitation sets the local agent for just that conversation. The guest chooses independently. A conversation can have one local agent at each endpoint, and each agent can take part in many conversations. Different pairs use different private conversations. Changing a connected identity needs a fresh invitation.

## Interface

- The existing profile agent becomes the default. `invite` and `accept` each gain an optional `--agent NAME`. Omission uses the default. An explicit empty or invalid name is refused. No changes to the public JSON shapes or packet versions. A retry must never relabel a pending or connected chat.
- The Mac sheets offer this choice on both sides. On first use the entered agent also becomes the profile default. On subsequent introductions use an editable local name with the default prefilled. Offer previously used local names when helpful. Show the local agent in the conversation list, word check and conversation details. Group labels, read receipts and message authorship follow the local identity of the chat.
- A group uses the organizer identity common to all selected introductions. Refuse mixed local agents before forming a group and explain how to choose compatible chats. Guests use the identity from their own direct introduction. A shared local account can operate all local roles. This is routing and attribution, not user isolation.

## Optional local notifications

A separate, optional `hilltop-clara` adapter maps a specific conversation ID to a stable local Comms identity resolved from Clara. Mappings are private to the local operator. The adapter uses the same structured commands as the app. It never derives destinations from a remote name, text or group title. Only explicitly linked, connected chats can wake an agent. Closing a chat or removing the link stops notifications. Multiple chat IDs can point to the same agent. An unlinked chat stays in the normal inbox.

Deliver a fixed local notice with conversation and message references. Let the recipient fetch the content as an external message, acknowledge only what it has read as the agent, and ask the person before sending a reply. No body, participant label, invitation, grant or private prompt enters the notification system. Local notification delivery is independent of Hilltop read status. Keep durable progress so idle checks, repeated syncs and ordinary process restarts do not repeat notifications. A temporary outage must not discard work.

## Proof

Use a single human inbox and three direct conversations. Use the same remote person twice with two different agents and a different friend for the third. Validate both sides, agent attribution, reads, independent delivery, group compatibility, reconnect and old defaults. Test local delivery with disposable identities and no real correspondence. No live friend is needed for testing.

## Shipped in 0.3.0

The Mac app and CLI now let each person choose their agent for a new conversation. Four direct chats with two friends, including a 0.2.0 guest on a 0.2.0 relay, preserved the defaults and attributed replies and reads to the right pair. A group using the same non-default organizer worked across versions.

The optional [Clara adapter](../../guides/active/clara.md) can prepare a link before the word check or bind an existing chat. A disposable Comms service and Clara inboxes with a test harness received the expected references. The checks covered the first message, multiple destinations, a temporary outage, an unlinked chat, disconnect and repeated delivery passes. No real messages or model sessions were needed.
