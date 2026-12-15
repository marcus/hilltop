# Recognize and catch up on chats

Conversation status includes `localTitle`, `invitationFor`, `lastActivity` (Unix
seconds, zero before any message) and `unreadCount`. Labels are optional; older
helpers may omit all four fields. Status never includes message previews.

Use the existing conversation ID and supply labels through stdin or a private
0600 input file:

```sh
hilltop --state "$STATE" chat-label "$ID" --file - --json <<'EOF_LABEL'
{"localTitle":"Photo book","invitationFor":"Guest for the project"}
EOF_LABEL
```

Each label permits up to 64 UTF-8 bytes without control characters. An empty
string clears that field; an omitted field stays unchanged. The result is the
updated conversation view. Labels stay on this installation and never route
messages, grant permission, alter the shared group title or identify who accepted.
The invitation reminder and actual accepting identity must be checked separately.
After creating an invitation, set its reminder on that returned ID. Retry
`chat-label` after an error; do not create another invitation.

Unread counts are zero for closed or legacy chats that cannot record reads. In a connected v2 chat they reflect the local human's explicit reads, including messages from
their own agent roles. The human's own messages, canceled messages and messages
read by that human are excluded. Agent-only reads never clear the human's count.
Fetching status or history, syncing, sending and checking never mark unseen
content read. Use `read ID --as user --file -` with the exact IDs actually seen.

Human replies use the existing command and history field:

```sh
hilltop --state "$STATE" send "$ID" --as user --reply-to "$MESSAGE_ID" --file - --json <<'EOF_BODY'
Here is the updated plan.
EOF_BODY
```

The resulting history includes `reply_to`. The message body stays out of command
arguments. Native per-chat drafts, quote selection and reading position are local
presentation state; these do not send or acknowledge messages.

| Capability | CLI | Shared Go core |
| --- | --- | --- |
| Private labels | `chat-label ID --file - --json` | `ChatLabel` |
| Activity and human unread | `status [ID] --json` | `Status` and conversation views |
| Fixed role roster and consent | `group-create`, `group-join` | `GroupCreate`, `GroupJoin` |
| Agent role send / read / check | `send`, `read`, `agent-check` with `--participant` | `SendParticipant`, `ReadParticipant`, `CheckAgentParticipant` |
| Human reply | `send --as user --reply-to` | `Send` |

The CLI and native helper use this same application boundary. No new service,
provider integration or automatic model call is involved. Update all local
helpers sharing a state directory together: older binaries may reject the newer
strict local snapshot schema. Wire compatibility with ordinary older direct
clients is preserved through additive fields on existing packet types.

## Agent catch-up and conversation details

`catch-up --json` gives a local overview of outstanding conversations without syncing them or returning bodies. `catch-up ID --sync --json` checks only one connected v2 chat for a chosen local agent. Several local roles require `--participant ID`; an overview reports that choice without selecting one. Catch-up preserves human and agent read status. See the [agent journey](agent.md) for exact notice scopes, context fields and retrying the same reply after a failed sync.

`conversation-info ID --json` is read-only. It always returns `id` and `agents`, with stable agent and owner IDs, display labels, local flags and unambiguous mention tokens. Optional fields show observed agent checks, true reads, shared expectations and the latest explicit connection test. It includes no message bodies or private notification endpoints. `localAgentParticipant` on status and sync views pins the first local agent by ID for adapters; it does not choose among several agent roles for a check or reply.

| Capability | CLI | Shared Go core |
| --- | --- | --- |
| Selected context and agent reply | `catch-up`, `reply` | `CatchUp`, `Reply` |
| Agent identities and observed evidence | `conversation-info` | `ConversationInfo` |
| Shared proposal / explicit acceptance | `agreement` | `Agreement` |
| Visible human-requested test | `test-connection` | `TestConnection` |
| Guided private guest readiness | `guest-setup` | `GuestSetup` |
