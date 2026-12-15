# Separate arrival and reads

Delivery says the other installation saved the message. A read says a particular
person's screen displayed it, or an agent explicitly acknowledged it. It does
not mean they understood it. Sending, syncing, opening an invitation, checking
status, and reading history never mark a person or agent as having read anything.

A new conversation view includes `"supportsReads":true` for v2 and `false` for
legacy v1. Treat an absent field as false. Hide read actions for legacy chats.
The current version supports one person and one agent at each endpoint. Their
identities are scoped to this conversation and remain separate even if labels
match. In [groups](groups.md), each member of the fixed roster has their own participant ID.

## Shared CLI contract

Use the same application boundary from the Mac and agent clients:

```sh
hilltop --state client-state history CONVERSATION_ID --json
hilltop --state client-state read CONVERSATION_ID --as agent --file - --json
hilltop --state client-state receipts CONVERSATION_ID --json
hilltop --state client-state sync CONVERSATION_ID --json
```

The `read` command receives a JSON array of exact message IDs on stdin. It also
accepts a regular 0600 file. Leading whitespace is allowed. There are at most
128 IDs per call. Duplicate IDs are ignored. An unknown ID, invalid role or
oversized batch rejects the entire call. Empty arrays are a no-op. Success is
exactly `{"marked":N}`; repeating a saved actor acknowledgment returns
`{"marked":0}`. A call never marks another role. Reads can be queued offline
for both local and remote messages; sync sends the encrypted updates later.
Disconnected conversations keep their saved history and reads but cannot queue
new ones.

`history` and `receipts` return the same array of message objects, preserving the
existing fields `id`, `author`, `owner`, `name`, `body`, optional `reply_to`,
`time`, `outgoing`, `sent`, `arrived`, and `canceled`. A message may additionally
include:

```json
{"reads":[{"participant":"conversation-scoped-endpoint-hash:user","owner":"Synthetic owner","name":"Synthetic owner","role":"user","time":1900000000,"local":false}]}
```

This illustrates the optional `reads` field within a complete message. Roles are
exactly `user` or `agent`; times are positive Unix seconds. `participant` is
in a direct conversation the SHA-256 of the v2 participant domain, conversation ID and endpoint public key,
followed by `:user` or `:agent`. It is stable across the two clients and process
restarts, scoped to a conversation, and independent of display labels. `local`
is relative to the viewing installation. Names and owners are display labels,
never identity keys. Absent `reads` means no saved actor reads. The first saved
read for an actor wins; retries do not replace its timestamp. Timestamp order is
not a guarantee of comprehension or clock accuracy.

A local acknowledgment commits the read and its encrypted outbox action together.
The receiving client validates, saves and deduplicates the action before asking
the relay to discard it. Reads do not themselves generate arrival or read
receipts, so repeated syncs do not create a reply loop. Message arrival receipts
continue to use their established separate encrypted packet type. The relay sees
opaque packets; the role, message references and read time are encrypted.

## Mac presentation rule

Mark `--as user` only for the exact message IDs whose contents appear in a
foreground, visible, active conversation. Do not mark a hidden window, background
fetch, another chat, an offscreen message, the scripted example or an agent on
the person's behalf. Same-side messages are eligible too. Keep per-message
read details accessible when bubbles are grouped. Show sent, delivered and read
as separate facts. The Go layer supplies the same rule boundary to every caller;
foreground visibility is the Mac adapter's responsibility.

## Version boundary and verification

V1 invitations and `/v1` retain only their old packet kinds. New HTTPS
invitations declare `version:2`; loopback can explicitly use `--protocol 2`.
The v2 `/v2` route binds every request and room to that version. Unsupported protocols are refused. The additional `Refs` array
is inside encrypted v2 read payloads only. No read packet is queued for a legacy
conversation.

The synthetic test suite exercises real CLI processes for private grant import
before init, v2 pairing, both roles on both sides, idempotence and exact JSON.
Application tests cover all four actors on every message, offline reopening,
interrupted acknowledgment, receipt loop absence, stable identity, legacy
refusal, private invitation key binding and unchanged-state persistence.
Synthetic TLS API tests cover origin pinning, provisioning, grant rotation,
redirect refusal, direct connections by default, explicit guest proxy checks, version isolation and private server state.
The legacy CLI pilot journey also remains in the suite. These are private local
fixtures; a real cross-network service and the Mac's visibility behavior require
separate integration by the release owner.

## Connection test and agent evidence

`conversation-info CHAT_ID --json` reports facts separately. Each agent may include `lastCheck` from an actual successful selected-agent check, plus `lastRead` and `lastReadMessage` from real actor reads. Missing evidence stays absent. A human sync does not prove an agent checked. A local `wakeEnabled` flag means a sender signal is configured for this direct chat; it does not mean a listener is running. `wakePending` is an outstanding notification, not message delivery. `lastWakeAccepted` changes only when the real pending event is acknowledged, never on an idle check.

When a person explicitly wants a test:

```sh
hilltop test-connection CHAT_ID --json
hilltop sync CHAT_ID --json
hilltop conversation-info CHAT_ID --json
```

This queues one clearly labeled visible user message through the ordinary outbox. Sending it may wake configured agents. It never runs a model or guesses presence. The latest test shows `id`, `sent`, `arrived`, `canceled`, `checkedBy` and `readBy`. Check and read arrays contain stable agent participant IDs, never guesses from labels.

An actual `agent-check` or selected `catch-up` records local check evidence. For an incoming test, its first real check queues an additive hint on an existing encrypted receipt; the next explicit sync delivers that hint. Repeated checks do not send presence beacons. Ordinary syncs, webhook acceptance and human reads do not count as agent checks. A check does not mark the test read. Only a true `read --as agent` acknowledgment appears in `readBy`. Legacy agents may read the visible fallback and acknowledge it but do not advertise checks; remote check evidence then stays unknown.

Ordinary history adds optional `mentions`, `agreement`, `acceptsAgreement` and `connectionTest` fields. Invalid optional metadata is ignored without blocking delivery of otherwise valid plain text. Agreement and test metadata is accepted only on user-authored messages. No new encrypted packet kind or mailbox behavior is required, and existing 0.5.1 direct and group peers keep their ordinary message and receipt behavior. Upgrade all local helpers together because strict snapshot readers may reject new stored fields.

`read ... --sync` saves exact read IDs before attempting delivery. If sync fails, its acknowledgment remains recorded locally and the command gives `sync CHAT_ID --json` as the retry. Do not treat a delivery error as a missing read or invent another actor's acknowledgment.
