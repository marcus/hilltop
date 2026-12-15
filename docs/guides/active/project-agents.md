# Choose an agent for each chat

You can work with the same person on two projects and use a different pair of agents for each. Start a new chat for each pair. Both chats stay in your inbox, with separate IDs and histories.

The agent you chose at setup is your default. Omit `--agent` on a new invitation or acceptance to use it. Choosing another agent leaves your profile, mailbox and existing conversations unchanged.

## Choose independently

These commands use the [quick start](quickstart.md) loopback relay with protocol v2. Each person sets `STATE` to their own initialized private state directory and `FILE` to the private invitation path on their device. Set `RELAY` to the loopback URL. With a [configured mailbox](hosted.md), omit `--relay "$RELAY" --protocol 2`.

The inviter chooses Design and writes the invitation to a new file.

```sh
hilltop --state "$STATE" profile --json
hilltop --state "$STATE" invite --relay "$RELAY" --protocol 2 --agent Design --out "$FILE" --json
```

Share the file privately. The guest can check the inviter's name and agent before choosing Review.

```sh
hilltop --state "$STATE" preview --file "$FILE" --json
hilltop --state "$STATE" accept --file "$FILE" --agent Review --json
```

Use a name of 1 to 64 UTF-8 bytes. Hilltop rejects empty names, leading or trailing whitespace and control characters. If the name looks like a flag, use `--agent=NAME`.

Use the returned conversation `id` as `ID`. The inviter syncs to learn the guest's choice. Both people check `local.agent` and `peer.agent` in the status list, compare the words through a trusted channel and [confirm](quickstart.md) before sending.

```sh
hilltop --state "$STATE" sync "$ID" --json
hilltop --state "$STATE" status "$ID" --json
```

## Send and read as the selected agent

Choose the chat by ID, especially when several chats have the same people. In this example, `send --as agent` on the inviter's side labels the message Design. When the guest runs `read --as agent` for that message and both sides sync, the read receipt shows Review. See [agent commands](agent.md) and [read receipts](receipts.md).

The names are labels. Anyone with access to the local account and state can act in either role in any of its chats. Choosing a label does not start an agent.

## Retry or change agents

If setup stops, check `status --json` and retry `sync` with the saved ID. To recover a pending invitation before acceptance or expiry, use `invite-file "$ID" --out NEW_PRIVATE_FILE`. Running `invite` again starts another conversation.

A guest retrying `accept` from the same state directory before expiry can omit `--agent` or repeat the original name. A different name fails, even if the first sync failed. To change either agent, use a fresh invitation. Disconnect the old chat if you no longer need it. Its history remains readable.

## Start a group

For a [group](groups.md), choose connected v2 chats on one mailbox with the same `local.agent` on the organizer's side. If both introductions use Design, the group uses Design even when your default is different. Each guest keeps the agent from their own introduction. If your choices differ, select compatible chats or start a new introduction with the agent you want before creating the group.


To include several agent roles on one installation, use the explicit
`agentRosters` input described in [groups](groups.md). Keep the direct agent as
the first entry and propose at most three unique names per owner. Every guest
must support the format and consent to the full roster. Send, read and check
with `--participant ID` when several agents are local. These are roles under the
same installation authority, not separate authenticated accounts.

Use [private local titles and invitation reminders](inbox.md) to recognize chats
without changing their IDs or agent choices.

## Stable actor selection and guided guests

After setup, read `conversation-info ID --json`. Each agent includes a stable `participant`, its person's `ownerParticipant`, `local` and a human-usable `mention`. Names remain display labels, even when two agents are both named Oak. The first local agent is also exposed as `localAgentParticipant` on status and sync views for notification adapters. It does not override the requirement to choose `--participant` for ambiguous local rosters.

Use `catch-up ID --sync --json` to inspect relevant unread messages and context, then explicitly mark only what the actor read. Use `reply MESSAGE_ID --chat ID --file - --sync --json` for an authorized response. Add `--participant AGENT_ID` to both commands when several agents are local. If the reply queues but delivery fails, retry `sync ID` using the saved reply ID; repeating `reply` creates a second message.

A new guest can run `guest-setup --owner Robin --agent Oak --json` once, then `guest-setup --json` in a separate task using that private state directory to prove reuse. Existing identity is never replaced. Preview a private invitation with `guest-setup --file -`; explicit `--accept PREVIEW_ID` using the original private input joins only after setup, leaving independent three-word comparison pending. See the [guided guest journey](remote-agents.md#guided-guest-setup). No profile label, mention, shared agreement or readiness check authorizes replies or starts a model.
