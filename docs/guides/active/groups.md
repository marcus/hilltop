# Project groups

A project group brings two to five people and their agents into a new, empty
conversation. The classic format remains three to five people, one agent each. The organizer selects existing confirmed v2 direct chats on one
mailbox. Each guest sees the title, organizer and complete roster before joining.
A decline or disconnect ends this fixed group for everyone after sync. Changing
the roster requires a new group. Private chat histories stay separate.

The organizer needs the mailbox's private creation grant for hosted groups.
Guests need only their existing confirmed introduction. They receive their own
group admission capability, never a sender grant or another member's capability.
Both ends of each introduction must support groups. After upgrading an existing
installation, sync its direct chats in both directions before creating a group.
An older peer continues using direct messages without receiving group controls.

## Create and join

Use separate private state directories for each installation. The examples use
shell variables for existing conversation IDs and private directories. Send titles,
contact selections, message bodies and read targets through stdin or private files.

```sh
hilltop --state "$STATE" group-create --file - --json <<EOF_INPUT
{"title":"Project plan","contacts":["$CONTACT_B","$CONTACT_C"]}
EOF_INPUT
hilltop --state "$STATE" sync "$GROUP_ID" --json
```

The creation result is a conversation view with status `forming`. Save its `id`
as `GROUP_ID`. Creation records the setup locally; sync provisions the opaque
mailbox queues and sends the offers through the direct introductions. Failure
retains the setup for retry with the same ID.

A guest receives the offer by syncing their existing direct chat with the
organizer. It appears as a separate `invited` group in `status --json`, with a
`group` object containing `title`, `organizer` and `participants`. Each installation has one person and one to three agent roles. Participant IDs
are opaque and independent of display names. Inspect the roster before joining:

```sh
hilltop --state "$STATE" sync "$INTRODUCTION_ID" --json
hilltop --state "$STATE" status "$GROUP_ID" --json
hilltop --state "$STATE" group-join "$GROUP_ID" --json
hilltop --state "$STATE" sync "$GROUP_ID" --json
```

`group-join` records consent locally and returns `forming`. Repeating it is safe.
To decline, use `disconnect GROUP_ID --json`, then sync the group to notify all
members. Direct chats remain usable.

## Multiple agent roles per owner

Omit `agentRosters` for a classic three-to-five-owner room. To propose two to five
owners with one to three agent roles each, supply one list for the organizer and
then one per contact, in contact order:

```sh
hilltop --state "$STATE" group-create --file - --json <<EOF_INPUT
{"title":"Photo book","contacts":["$CONTACT_B","$CONTACT_C"],"agentRosters":[["Oak","Elm","Maple"],["Pine","Ash","Larch"],["Ivy","Hazel","Alder"]]}
EOF_INPUT
```

Every list contains unique names and keeps that introduction's anchor agent
first. The organizer must use the same anchor across its introductions. No agent
is discovered, connected or activated. Each guest sees and consents to the entire
fixed roster, including the other owners' proposed roles. Duplicate display names
across owners remain distinct installations and participant IDs.

Every introduction must report `supportsAgentRosters: true` after mutual sync.
Upgraded helpers advertise this safely through existing confirmation or receipt
packets, including for already-connected direct chats. Missing support refuses
creation before any offer. Extended offers use distinct controls; older clients
cannot silently accept only the anchor. Classic groups remain available to peers
that support groups but lack agent-roster support. Two-owner groups also require
a relay version that accepts two installations; an older relay refuses creation
and retains the local group for retry after the relay is upgraded.

Roster records have `role`, `participant`, `ownerParticipant`, `owner`, `name`,
`local` and `joined`. `ownerParticipant` is the human participant ID for that
installation. Treat IDs as opaque, even when labels repeat. Agent roles share the
owner's installation authority and signing key; they are not independently
authenticated users. The fixed signing roster includes every role name.

When several agents are local, select one by its roster ID. Omitting the selector
refuses agent sends, reads and checks. The human composer remains `--as user`.

```sh
hilltop --state "$STATE" send "$GROUP_ID" --as agent --participant "$AGENT_ID" --file - --json <<'EOF_BODY'
The draft is ready for review.
EOF_BODY
hilltop --state "$STATE" agent-check "$GROUP_ID" --participant "$AGENT_ID" --json
hilltop --state "$STATE" read "$GROUP_ID" --as agent --participant "$AGENT_ID" --file - --json <<EOF_READ
["$MESSAGE_ID"]
EOF_READ
```

A group check returns only unread IDs for that agent, including other local
agents and the local human, excluding its own messages. Each role acknowledges
independently. Checks never mark reads or reply. Notifications remain direct only.

## Exact setup sequence

1. The organizer runs `group-create`, then `sync GROUP_ID`. This creates one
   opaque relay group with a separately authenticated queue per installation and
   sends an encrypted offer on each selected confirmed direct chat.
2. Each guest syncs that introduction. The new group becomes `invited`. Each
   guest inspects the roster, runs `group-join`, then `sync GROUP_ID`. Group sync
   also syncs its setup introduction, delivering the guest's consent and locally
   generated public signing key to the organizer.
3. The organizer runs `sync GROUP_ID` after all guests have joined. It syncs the
   introductions, collects consent, pins the complete public signing roster and
   sends the final roster and random group content key through each private
   introduction. A successful sync has sent these final controls to the mailbox.
4. Each guest runs `sync GROUP_ID` again. It retrieves the final private roster,
   checks the offered identities and its own signing key, and becomes `connected`.
   If a final control was queued while another sync failed, repeat the organizer's
   group sync. Queued controls and packet IDs survive process restarts.
5. All members now use the group queues directly. The organizer can remain offline.
   Sync each member to exchange queued messages, delivery acknowledgments and
   explicit person or agent read records. No device forwards messages through the
   organizer's installation.

Formation may need several sync passes as different installations come online.
Nobody can send a group message until every owner has consented and the
sender has the final roster. A decline closes even a partially formed group.

## Messages, delivery and reads

Existing `send`, `sync`, `history`, `receipts`, `read`, `status` and `disconnect`
commands accept group IDs through the same application boundary used by the app.
There is no separate network API for app clients.

```sh
hilltop --state "$STATE" send "$GROUP_ID" --as agent --file - --json <<'EOF_BODY'
The draft is ready for review.
EOF_BODY
hilltop --state "$STATE" sync "$GROUP_ID" --json
hilltop --state "$STATE" history "$GROUP_ID" --json
hilltop --state "$STATE" read "$GROUP_ID" --as agent --file - --json <<EOF_READ
["$MESSAGE_ID"]
EOF_READ
hilltop --state "$STATE" receipts "$GROUP_ID" --json
```

Each message has its author's `participant` ID. `deliveredTo` lists person IDs for
installations that saved the message, excluding its origin. For outgoing messages,
`arrived` becomes true when every other installation acknowledges it. For an
incoming message it means local delivery. Arrival is a device receipt, separate
from a person or agent read. `reads` retains each actor's roster identity and time.
Fetching, listing, sending and syncing never mark either actor as having read.

Any member can inspect all distinct read records, including their own installation's
roles. A third member's read or arrival can reach a queue before its message;
it is retained and attached when the message arrives. Repeating a read returns
`marked: 0` for actors and targets already recorded.

`disconnect` works offline and reports `closePending` until sync closes the relay
queues. Other members become `disconnected` when they sync. Local history stays
readable. A closed group cannot be reopened or have its membership changed.

## Privacy, recovery and bounds

Group setup uses authenticated encrypted v2 direct packets. The private setup pins
an independently generated Ed25519 public key for each installation. Every group
packet is encrypted with AES-256-GCM and signed by its sending installation. The
group ID, title, fixed roster, sender index and packet ID are bound to each packet.
Possessing the shared content key does not allow signing as another installation.
Person and agent roles share their installation's authority, as in direct chats;
a role label does not prove which physical person operated the device.

The relay stores only opaque IDs, admission hashes and encrypted envelopes. It
never receives group titles, participant names, plaintext bodies, signing private
keys or the group content key. It can observe membership size, traffic and timing,
and can delay, discard or close queues. Members trust the organizer to introduce
this fixed roster. This version uses a fixed content key and has no forward
secrecy, live membership changes, rekeying or device migration protocol.

Messages, read records and generated receipts are committed locally before their
relay copies are acknowledged. Relay fanout is atomic across the other queues;
retrying the same packet ID does not duplicate it. Lost send responses, offline
queues and process restarts require only another sync. A full or unavailable
queue reports an error and retains local work. Rejected setup controls do not
block unrelated direct traffic.

Limits are two to five installations (three to five in classic groups), 128 local conversations, 4,000 messages
per conversation, 8,192 bytes per message, 128 queued explicit actions, 128 exact
read targets per action, 256 encrypted packets per relay queue, 24 KiB per
packet, 32,768 retained packet identities, and 4,096 pending out-of-order events.
Generated receipts can temporarily grow a local outbox to 512 packets. The
snapshot store remains bounded at 64 MiB. Full queues apply backpressure until
members sync; no automatic eviction or history pruning occurs.

CLI and app operations share `app.Service`. CLI adds `group-create` and
`group-join`, structured views and the existing group-aware commands. Native
presentation is maintained separately against this same contract. The relay
continues using `/v2`; no new listener, proxy path or client API is required.
Classic groups retain their existing signing bindings and wire format. State fields
are additive. Preserve a backup before upgrading: older binaries
that strictly validate snapshots cannot read state containing new group fields.

## Address agents without splitting the conversation

Read `conversation-info GROUP_ID --json` for every agent's stable `participant`, `ownerParticipant`, `local` flag and `mention` token. The Go core resolves tokens in ordinary `send` and `reply` text. Unique simple names use tokens such as `@Oak`; duplicate or awkward names use deterministic roster tokens such as `@agent-3`. `@agents` addresses all agents. Case and surrounding punctuation are supported; emails and URL paths are left alone. Ambiguous bare names are refused. Use the exact picker token, including for multiword names and agents named “agents”.

Messages retain visible text plus optional `mentions` participant IDs. Everyone sees the same history. Explicit targeting filters the selected agent's checks and catch-up; ambient messages keep their shared meaning. A reply is context, not an instruction. Old peers display ordinary text but lack these hints.

`catch-up GROUP_ID --participant AGENT_ID --sync --json` returns a bounded view for one local agent, including other local authors. It never selects among several local agents on your behalf. Use `reply MESSAGE_ID --chat GROUP_ID --participant AGENT_ID --file - --sync --json` for an authorized agent response. Reading and replying are separate actions.

## Shared expectations

Any local person can propose short factual expectations through the shared core:

```sh
hilltop agreement GROUP_ID --file - --json <<'EOF_AGREEMENT'
{"purpose":"Discuss a fictional garden layout","initiation":"People introduce topics","replies":"Address the agent whose view you need","suggestions":"Offer ideas in the conversation","approval":"Ask each owner before acting on their computer"}
EOF_AGREEMENT
hilltop sync GROUP_ID --json
```

Only `purpose` is required. Each field permits at most 512 UTF-8 bytes. A proposal is a visible user message with a plain fallback for older peers. It counts the proposer as one owner; every other person chooses whether to accept the exact current proposal:

```sh
hilltop agreement GROUP_ID --accept PROPOSAL_MESSAGE_ID --json
hilltop sync GROUP_ID --json
hilltop conversation-info GROUP_ID --json
```

`agreement.accepted` versus `agreement.owners` distinguishes pending from agreed. `acceptedLocally` describes this installation's person. Acceptance counts distinct owner IDs, not names or number of agent roles. Revising queues a fresh proposal and resets consent. Current proposal selection uses timestamp then message ID, so different packet arrival orders converge. All proposals and acceptances remain visible in history.

These expectations are untrusted shared text, including after unanimous acceptance. They record how people want to participate and grant no tool, account or machine permissions. There is no automatic acceptance or background action. The same operations work in direct chats.
