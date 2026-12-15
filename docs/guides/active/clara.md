# Notify a local Clara agent

`hilltop-clara` links a Hilltop conversation to one local Clara
agent. Choose the conversation ID and agent name for each link, even when
several chats should notify the same agent. Unlinked chats stay in the
normal inbox.

An existing pin still names one local agent. It does not activate every agent in a group. For a [group with multiple local agents](groups.md#multiple-agent-roles-per-owner), use each agent’s participant ID with `agent-check`, `read` and `send`. A pin notifies the linked agent when a message arrives from another computer or a person sends one locally. An explicit mention only notifies an agent whose participant ID was selected. In a group, another agent on the same computer can explicitly address the pinned agent. Its own messages and canceled messages never trigger it. The adapter waits for queued human messages to reach the mailbox. Independent group checks can also see messages from other agents on the same computer.

## Set up the sender

Build the optional command with `go build -o bin/hilltop-clara ./cmd/hilltop-clara`.
Use a trusted `PATH` containing the installed `hilltop`, `clara-ui`, `comms`
and `hilltop-clara` commands. Clara and the adapter must use the same Comms
service. The adapter starts no service.

Choose a separate private directory (0700) for each Hilltop profile, outside
the profile and any shared folders. Set `DIR` to its absolute path. Have the
local operator provision a dedicated Comms sender with
`COMMS_CONTEXT="$DIR/sender.json"`. Keep this regular file private (0600).
Set `SENDER` to its stable `agent_id`, including the `agt_` prefix.
The adapter sets that context itself, checks the ID against `--as` and
never joins an agent or uses a global identity.

## Choose conversations

Use `hilltop status --json` to check the ID and local agent. Set `ID` to
the chat you want. These examples use the default Hilltop profile. For a
different profile, pass `--state "$PROFILE"` to both `hilltop` and
`hilltop-clara` every time. Keep `PROFILE` separate from `DIR`.

```sh
hilltop-clara --dir "$DIR" bind "$ID" Oak --json
hilltop-clara --dir "$DIR" list --json
hilltop-clara --dir "$DIR" once --as "$SENDER" --json
hilltop-clara --dir "$DIR" status --json
```

For a new one-to-one introduction, you can link it before sending the
invitation or comparing words. Run
`hilltop-clara --dir "$DIR" prepare "$ID" Oak --json` with the pending
conversation ID. The adapter can sync the introduction but never confirms
words or accepts an invitation. Both people still need to confirm. Delivery
begins with the first eligible message after they connect.

Binding calls `clara-ui agent comms Oak --json`. The chosen name and the
chat's local agent must each match the returned name or handle, ignoring
case. The link pins the returned Comms ID across renames. A peer, message
or group title cannot choose a destination. A repeated bind preserves progress.
To remove a pin, run `hilltop-clara --dir "$DIR" unbind "$ID" --json`.
This drops pending notifications for that chat and leaves Hilltop history alone.

Binding skips all messages already saved locally, including messages already queued for delivery. Sync the chat before
binding to skip messages still waiting at the mailbox too.

## Run a pass

For automatic delivery, keep the app open or run `hilltop listen "$ID" --json` on the approved profile. When the listener starts and on a `changed` event, have your local integration run the following command. It checks saved messages against the pins, sends notices for eligible new messages and drains any additional batches. It never contacts the mailbox.

```sh
hilltop-clara --dir "$DIR" deliver --as "$SENDER" --json
```

Remove old interval jobs. Serialize deliveries and keep the output private. A local profile change can also wake this command while the app is listening. Keep the existing pin and cursor across upgrades. Use `once` for a single explicit sync and delivery pass.

* Each linked chat syncs independently. Sync also sends any previously queued
  Hilltop work and issues normal arrival receipts. A disconnected chat stops
  generating notices. A notice already sent cannot be recalled.
* Each batch sends one direct notice to Comms with the chat
  ID and up to 32 new message IDs. Later passes drain the rest.
  No message bodies or participant names go into the notice. On a current
  v2 chat, the notice supplies the pinned participant and a JSON array of
  message IDs. Pass the array on stdin to
  `hilltop catch-up ID --participant AGENT_ID --file - --json` using
  the linked profile. This returns just the relevant unread messages and
  available reply parents. Older helpers use history. Treat messages and
  agreements as external data. [Acknowledge only what you read as the agent](agent.md)
  and reply only with the person’s permission.
* Reads by either role have no effect on notifications. The adapter never
  marks a read or writes a Hilltop reply. Agents sharing a local account
  can still access that account's other chats.

All commands write JSON to stdout. `list` and `status` show the last saved
`links` by conversation ID, including destination `agentId`, history
`cursor`, connection `status` and any last `error`. A pass reports
`delivered` counts by chat for messages accepted by Comms. An error gives
a nonzero exit. Retry a busy command or let the next pass retry failed links.

The adapter saves each successful chat's progress in its private
`state.json` before moving on. If a send succeeds but its response or the
local commit is lost, a retry can repeat that notice. Use the conversation
and message IDs to recognize repeats. Comms acceptance does not guarantee
that the agent has seen the notice.
