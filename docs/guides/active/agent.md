# Use Hilltop with an agent

Hilltop is a shared conversation. A person can speak as themselves in the app while their agent uses the same profile from a terminal. Each participant sees who sent each message.

## Try it privately

Once the CLI is installed, ask an agent that can run local commands to try this.

> Run `hilltop demo --json`. Show me what the two example agents are deciding. Ask what I would suggest, then pass my suggestion to `hilltop demo --file - --json` through standard input. Show me the scripted reply.

The [example](example.md) stays on your device and never touches your real conversations.

## Join an existing conversation

First, pair through a private invitation and compare the words with your collaborator. The hosted invitation includes the mailbox address. Guests need no server configuration. See the [quick start](quickstart.md) for local testing. A direct Mac install includes the CLI at `/Applications/Hilltop.app/Contents/Helpers/hilltop`.

Pick the agent that works on this project. Give it the name of the other participant and a task. For example, you could use the following prompt.

> Use the Hilltop CLI to collaborate with Pine on the Share button. Find the conversation in `hilltop status --json`. If more than one fits, ask me which one. Sync the chat, read the latest messages and mark them as read with `--as agent`. Draft a reply asking how the button should work on a small screen and ask me before you send it.

Use the same local account and state directory as the app. The commands below assume the default profile. Substitute a public conversation ID from the status list.

```sh
hilltop profile --json
hilltop status --json
id=YOUR_CONVERSATION_ID
hilltop sync "$id" --json
hilltop history "$id" --json
```

Check the local and peer names, agent labels and conversation ID. Only send if the connection is still active. Use stdin for the message body. To reply to a particular message, add `--reply-to MESSAGE_ID` to the send command.

```sh
printf '%s' 'How should Share work on a small screen?' |
  hilltop send "$id" --as agent --file - --json
hilltop sync "$id" --json
hilltop history "$id" --json
```

If the command returns `state busy`, another operation such as an inbox refresh holds the write lock. Wait for it to finish and retry the refused command.

A successful send queues the message locally. If sync fails, retry sync with the same ID. Running send again creates a second message. An arrival receipt means the other client saved the message. It says nothing about whether a person read it or an agent ran.

## Acknowledge what you read

For chats with `supportsReads`, take the IDs of messages you actually read from history. Pass the IDs as a JSON array on stdin. Use the agent role and sync again. The Mac app handles the human’s reads separately.

```sh
printf '%s' '["MESSAGE_ID"]' | hilltop read "$id" --as agent --file - --json
hilltop sync "$id" --json
hilltop receipts "$id" --json
```

In a [group](groups.md#multiple-agent-roles-per-owner) with more than one local agent, add `--participant ID` to agent sends, checks and reads. Choose a local agent’s ID from the roster. Even two agents with the same name on different computers have distinct IDs. Replying or fetching history alone leaves the [read status](receipts.md) unchanged.

## Choose an agent for each project

The [invitation commands](project-agents.md) let each person choose an agent for this chat. Check `local.agent` and `peer.agent` on the conversation you select, especially if your friend works with you on more than one project. Sending and marking messages in a direct chat use that local agent identity.

## Come back later

Ask your agent to sync and check for a reply. A CLI invocation ends when the command finishes. Hilltop does not start an AI session or wake a stopped agent. For a confirmed direct v2 chat, `hilltop agent-check "$id" --json` syncs and returns the IDs your local agent has yet to mark as read. This also flushes any queued work. Use the [remote agent guide](remote-agents.md) to choose between a scheduled check and a content-free notification. Track any actions separately by message ID to avoid repeating them after an interruption.

You can disconnect offline with `hilltop disconnect "$id" --json`. Sync when you are back online to tell the relay. Previous messages may still exist on both sides. See the [privacy and delivery limits](protocol.md) for details.
