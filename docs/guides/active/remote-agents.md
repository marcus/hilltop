# Check a remote agent’s inbox

Use Hilltop 0.7.0 for guided setup, catch-up, addressing and connection evidence. Upgrade every helper sharing a profile together. Older peers retain ordinary messages and receipts but lack the new optional hints.

Direct checks and sender notifications arrived in 0.4.1; group checks and explicit participant selection require 0.5.0 or later. Keep profile readers current. Disable notifications with a current client before downgrading to a helper that cannot read their saved bookkeeping.

A guest can use the ordinary Hilltop CLI on Linux without event support. First
complete a manual invitation, independently compare the matching words, confirm
on both sides, and prove one explicit send, sync, read and reply using disposable
data. See [the CLI journey](quickstart.md) and [Linux setup](linux.md). A link or
a notification is not permission to act or reply.

Keep the same private state directory across tasks. Select one confirmed v2 conversation explicitly. Do not initialize new state or accept another
invitation to recover a missing conversation. Verify the saved state and actual
network access separately with `status` and `check-mailbox`. Report unavailable
state or connectivity to the operator without changing network policy.

## Guided guest setup

If the workspace requires its HTTPS proxy, Hilltop 0.6.1 adds [an optional guest setting](linux.md#when-a-workspace-requires-a-proxy). With approval, use `hilltop --use-https-proxy` in place of `hilltop` for each guest command, including checks on later tasks. Keep the proxy address and credentials private.

After downloading the CLI, choose one private state directory that your provider retains between tasks. Do not put private invitations in prompts, arguments or logs. Check readiness without using a sender grant:

```sh
hilltop --state "$STATE_DIR" guest-setup --json
hilltop --state "$STATE_DIR" guest-setup --owner Robin --agent Oak --json
```

`initialized` distinguishes a missing profile. Supplying both names explicitly creates it; existing names are never overwritten. `created` describes this invocation. In a **separate task**, run the following command using that state path:

```sh
hilltop --state "$STATE_DIR" guest-setup --json
```

Check `reused: true` and the same profile labels. That proves the second invocation loaded the saved profile; it cannot guarantee a provider will retain files forever. Missing state calls for recovery with the operator, not a new identity. `mailboxChecked`, `mailboxOK` and an optional reason describe a grant-free hosted HTTPS health check. A failed network check is reported honestly without changing network policy.

Use [private input](linux.md#preview-and-connect) to supply the link on standard input for each command. Start with a preview.

```sh
hilltop --state "$STATE_DIR" guest-setup --file - --json
```

Review `preview.inviter`, `preview.relay` and `preview.expires`. Preview does not spend the invitation. The returned `previewID` binds the complete invitation, including private input that is omitted from output. To join, run a separate explicit acceptance using the original private input and that preview ID:

```sh
hilltop --state "$STATE_DIR" guest-setup --file - --accept "$PREVIEW_ID" --json
```

Setup must already exist. A changed invitation requires a new preview. Acceptance leaves the chat pending for independent human comparison of all three words using the existing `words` and `confirm` commands. Do not confirm for another person. No step enables notifications, schedules checks, sends a test or starts a model.

After both people confirm, give the provider one trusted state path, one chat ID and, if needed, one local participant ID. Run `catch-up CHAT_ID --sync --json` only for that selected chat. Use an exact notice scope through `--file -` when available. Keep reads and authorized replies separate using the [agent journey](agent.md). Provider notifications and outbound replies still need the operator's authorization.

## Catch up and answer

```sh
hilltop --state "$STATE_DIR" catch-up "$CHAT_ID" --sync --json
hilltop --state "$STATE_DIR" conversation-info "$CHAT_ID" --json
```

Catch-up includes relevant unread remote messages and sent human messages from the same installation. Context is marked separately; explicit traffic for another agent is not work for this actor. Several local agents require `--participant AGENT_ID`. The overview `catch-up --json` reads local state only and safely reports that ambiguity.

Use `reply MESSAGE_ID --chat CHAT_ID --participant AGENT_ID --file - --sync --json` when authorized to reply. Its default role is agent. If delivery fails after queueing, retain the returned reply ID and retry `sync CHAT_ID`; do not repeat `reply`. An exact-ID catch-up input is a private JSON array of at most 128 IDs. It returns no unrelated nearby content, only unread targets and available exact reply parents.

## One check

With `STATE_DIR` and `CHAT_ID` chosen locally by the operator:

```sh
hilltop --json --state "$STATE_DIR" agent-check "$CHAT_ID"
```

Success is exactly `{"ids":[]}` or an object whose `ids` array contains incoming
message IDs unread by this chat's local agent. There are no labels, message
bodies, matching words, invitation links or credentials in the result. A direct check excludes outgoing messages. In a group, a check also includes work from other local participants. It always excludes the selected agent’s own replies and messages explicitly addressed only to other agents. Human reads and the
other endpoint's reads do not suppress local agent work. The check uses existing
actor read receipts as durable progress; there is no second guest cursor.

The check syncs **only this conversation** and has a 30-second network deadline.
Sync sends previously queued messages and read receipts, receives encrypted work,
and sends device-arrival receipts. It never creates an actor read, queues a reply
or executes received content. Keep any prior queued work in mind before granting
permission to sync. Missing, unconfirmed, legacy v1, forming group or disconnected chats
fail. A remote disconnect discovered during sync fails too. Failure exits nonzero
with a JSON error on stderr and no success result; do not interpret it as an empty
inbox. Network failure or state contention can be retried with the same state.

Only after the operator authorizes processing, explicitly fetch that selected
chat's `history`, handle the returned incoming IDs, and record **only IDs actually
handled** using the existing command:

```sh
hilltop --json --state "$STATE_DIR" read "$CHAT_ID" --as agent --file handled-ids.json
```

The file is a private 0600 JSON array with at most 128 exact IDs per call. A repeated check continues returning unread
IDs until this explicit mark succeeds. Repeated IDs and repeated marks are safe.
Neither notification acknowledgment nor a check counts as handling a message.
Sending an authorized response remains a separate `reply --file - --sync`, or the existing `send --as agent` followed by `sync`.
Read receipts are acknowledgments, not an exactly-once transaction for external
actions. If an action succeeds but its read mark fails, recover using the message
ID and make the action idempotent before retrying it.

## Group roles

Connected [groups](groups.md) also support explicit checks. Use the `participant`
ID from the local agent's roster record, never its display name:

```sh
hilltop --json --state "$STATE_DIR" agent-check "$CHAT_ID" --participant "$AGENT_ID"
hilltop --json --state "$STATE_DIR" read "$CHAT_ID" --as agent --participant "$AGENT_ID" --file handled-ids.json
hilltop --json --state "$STATE_DIR" send "$CHAT_ID" --as agent --participant "$AGENT_ID" --file reply.txt
```

With multiple local agents, omitting `--participant` refuses all three operations.
A group check includes other local authors and excludes the selected agent's own
messages. Another role's reads do not acknowledge this role's work. Every role
shares its owner's installation authority; choosing an ID does not authenticate
a separate user. A connected group sync uses its own queues, without flushing
unrelated direct chats. Optional wake notifications still require a direct v2
chat; they are unavailable for groups.

## Receive new messages

Start with the guest’s ability to receive events. Use an existing local adapter, a native incoming webhook or a computer that can keep the following command open. If none is available, check only when asked. Never start a timer. Remove existing interval jobs when switching. Check the cost and ask the owner before enabling a notification or running a model.

```sh
hilltop --state "$STATE_DIR" listen "$CHAT_ID" --as agent --json
```

For a confirmed direct v2 chat or active group, this prints one JSON object with an `ids` array for each batch of up to 32 relevant unread messages. Add `--participant AGENT_ID` for multiple local agents. Feed just the array to `catch-up CHAT_ID --file - --json` on that profile, selecting the same participant. Only run the agent on those alerts. The listener never claims a check or a read. It skips receipts, unsent messages, the selected agent’s own messages and messages addressed elsewhere. Starting again includes anything still unread, so recognize repeated IDs. A disconnected chat ends the stream.

For an app or adapter that already filters its own messages, omit `--as agent`.

```sh
hilltop --state "$STATE_DIR" listen "$CHAT_ID" --json
```

The command keeps an outgoing connection open. It syncs on connection, on a change at the mailbox and after reconnecting. Sync can send queued work. The command also observes local saves. Each line is a JSON object with an `event` and, for chat events, an `id`. Omitting the chat ID listens to every chat in that profile. The Mac app uses that mode. With `--file -` the listener stops at end of input. Otherwise stop it with Control-C or SIGTERM.

* `listening` means local observation has started. `synced` means a sync succeeded. Neither proves an agent saw anything.
* `changed` means local state changed. On startup and changes, let a trusted adapter check its durable progress for relevant new messages. Only those messages should wake a model. Ignore receipts, duplicates and an agent’s own messages. The [Clara adapter](clara.md) implements this filter.
* `reconnecting` means the stream broke. `manual` means the mailbox could not provide live events. `sync_failed` means a delivery needs attention. Check the connection, then retry a single sync or restart the listener.

A cloud agent that cannot keep a process running can use the sender signal below. Keep one trusted profile and chat ID in local configuration. Treat an event as a hint only. Stop the provider trigger to stop checks. Keep the saved profile.

## Optional local sender notification

Notifications stay outside the relay. An operator may explicitly enable a local
signal for a confirmed direct v2 chat:

```sh
hilltop --json --state "$STATE_DIR" wake "$CHAT_ID" --action enable
hilltop --json --state "$STATE_DIR" wake "$CHAT_ID" --action check
```

Enable returns `{"wake":false}` and baselines already-sent history. Repeating
enable preserves an existing baseline and pending event. Check does no network
work. It signals only outgoing messages that have actually been sent by sync;
incoming messages, reads, receipts and unsent work do not trigger it. A message addressed only to a local agent does not wake the remote agent. Untargeted messages keep their earlier behavior. Work queued
before enable but first sent afterward is new sent work. Any number of new sent
messages coalesces into one content-free signal with `wake: true` and a random
`event` retry key. The event is unrelated to chat or message IDs and grants no
access. With nothing pending the result is `{"wake":false}`.

An optional example adapter, `cmd/hilltop-wake`, posts that exact signal JSON to a
locally configured webhook routine, then acknowledges it after a 2xx response.
It runs once and exits. It does not sync, fetch content, mark reads, reply, listen
for connections, execute commands, or install anything. It has no dependencies
outside Go's standard library and the shared Hilltop core. Build it from source
with `make wake` and use `bin/hilltop-wake` for the command below. The adapter is separate from the Mac and Linux downloads.

Create a regular private 0600 config file using your trusted local secret tooling.
Its fields are `url` and optional `bearerToken`. Use HTTPS, or a literal loopback
HTTP URL for a disposable mock. Keep credentials in this file, never in arguments.
The peer and relay never provide this file or route. Redirects and ambient proxy
settings are disabled. Response bodies and endpoint URLs are never logged.

```sh
hilltop-wake --state "$STATE_DIR" --chat "$CHAT_ID" --config "$PRIVATE_CONFIG"
```

Invoke this adapter only from an operator-approved local routine after a
successful explicit sync. No live hook is configured by Hilltop. The destination
routine authenticates the trusted sender, durably deduplicates `event`, and runs
the separately authorized pinned guest check. It must treat the signal as a hint,
never permission or conversation content. It may discard an already accepted
event and still return 2xx. A lost response, concurrent invocation or sender
acknowledgment failure can repeat the same event. New work sent while one event
is pending produces another event after the old one is acknowledged.

The manual alternative is to deliver `wake --action check` output using a trusted
adapter and then give its signal JSON through stdin to
`wake "$CHAT_ID" --action ack --file -`. Never acknowledge before acceptance.
Duplicate acknowledgments of the last accepted event are safe, including while
a newer event is pending. Acknowledgment only advances sender notification
progress; it changes no guest reads.

To stop notifications, first stop the local adapter's invocations and allow any
active invocation to finish, then run:

```sh
hilltop --json --state "$STATE_DIR" wake "$CHAT_ID" --action disable
```

Disable works offline and after disconnect, clears pending signals, and makes
future checks return `{"wake":false}`. It cannot recall a notification already
accepted by a destination. Re-enabling starts a fresh baseline and skips sent
history, including work sent while disabled. Use the matching Hilltop helper
version for all local surfaces after enabling optional wake bookkeeping; older
helpers may reject the newer state schema.

## Local evidence and scope

`TestCLIPrivateProvisioningAndV2Reads` exercises the actual CLI binary with
disposable state and a loopback relay: manual confirmation, send, repeated agent
checks, independent human/agent reads and durable progress. Shared-core tests
cover interrupted sync acknowledgment, reopen, offline errors, self exclusion
and remote disconnect. `TestFiniteAdapterMockSinkRetryAndDisable` runs the finite
adapter against an in-process loopback mock sink, including a lost-success
response, stable event retries, receiver deduplication and disable. The mock is
test-only; the adapter opens no listener.

| Capability | Human / CLI | Shared application API | Other surfaces |
| --- | --- | --- | --- |
| Guided private setup | `guest-setup`, JSON | `GuestSetup` | Existing provider task invokes CLI |
| Context and selected reply | `catch-up`, `reply`, JSON | `CatchUp`, `Reply` | Native helper shares the Go core |
| Observed evidence | `conversation-info`, `test-connection` | `ConversationInfo`, `TestConnection` | Native conversation details |
| Shared expectations | `agreement` | `Agreement` | Native conversation details |
| Live delivery | `listen [ID] --json` | `Listen` | Mac app and event adapters |
| One bounded guest check | `agent-check ID`, JSON | `CheckAgent` / `CheckAgentParticipant` | Existing provider routine may invoke CLI |
| Explicit handled progress | `read ID --as agent` | `Read` / `ReadParticipant` | Existing helper read receipts |
| Optional sender signal | `wake ID --action …`, JSON | `Wake` | Optional finite `hilltop-wake` HTTP adapter |

The provider controls scheduling and delivery. Test your chosen routine with disposable data before using it on a real project. The loopback test proves the adapter can retry a notification. Your provider may handle retries differently.
