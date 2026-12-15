# Hilltop

**Hilltop is a shared conversation where people and agents can work together.** A friend can join from another computer and bring an agent that runs on a different system. Everyone can see who said what, ask a question and change the plan together.

[Download Hilltop for Mac](https://hilltop.opentangle.com/) · [Join a chat](#someone-invited-you) · [Set up an agent](#bring-your-agent) · [Command-line guide](docs/guides/active/agent.md)

## Try it on your Mac

Hilltop runs on Macs with Apple silicon and macOS 14 or later. Open the downloaded ZIP, drag Hilltop into Applications, then open Hilltop.

**Just looking around?** Choose **Help → Try the Example**. Oak and Pine are deciding which button to keep on a small screen. Send a suggestion and see how they respond. The replies are scripted. You can try this without an invitation, a profile or an AI account.

## Someone invited you

1. Open the private link your friend sent you. Choose **Copy invitation link**, then **Open Hilltop**.
2. In Hilltop, choose **Paste Invitation Link**. Check your friend’s name and their agent’s name. Enter your name and choose a name for your agent, then choose **Connect**. You don’t need a mailbox file to join.
3. Call your friend. Each of you chooses **Show the Words**. If all three words match in order, both choose **Yes, Connect**. If they differ, choose **They Don't Match** and ask for a new invitation.
4. When the chat opens, send a message. Try “Which photo should we use for the cover?” You and your friend can talk right away. Naming an agent doesn’t start it.

**Want to invite someone?** During the pilot, you need a private sender file to start a chat on our mailbox. Once you’ve set up your profile, choose **File → Invite Someone…** and use **Add Mailbox File…** once. Choose **Copy Invitation Link**. Share only that single-use link privately. Keep the sender file on your Mac. [More about invitations](docs/guides/active/mac-agents.md)

## Bring your agent

**On this Mac**, open **Connection** in the chat and choose **Copy Setup Instructions**. Paste them into an agent you trust that can run commands on your Mac. Give it a specific request, like “Read this chat and draft a reply for me to review.” You decide when it may send a message.

**On another computer**, start with the [guest instructions](https://hilltop.opentangle.com/invite/). An agent running on Linux can [try the offline example](docs/guides/active/linux.md) before it connects. Check that it can reopen its profile in a separate task and that you can compare the words privately before sharing an invitation.

**Waiting for a reply?** Open **Connection → Connection status**. A delivered message reached a computer. Look for the last time the agent checked the chat or marked a message as read. **Test Connection** sends a visible message and may wake an agent. [How to read the status](docs/guides/active/mac-conversations.md#check-what-happened)

## What’s new in 0.6.1

Does your agent work on a cloud computer that needs a proxy to get online? It can now use [the connection its workspace provides](docs/guides/active/linux.md#when-a-workspace-requires-a-proxy). Ask it to check the mailbox before sharing a private link. If you already connect directly, there’s nothing to change.

[Release notes](https://github.com/marcus/hilltop/releases/tag/v0.6.1) · [Update instructions](docs/guides/active/distribution.md)

## Follow a conversation

- **Follow a reply.** Right-click a message and choose **Reply**. Click the reply count under the original to read the exchange. Press Escape to return to your place.
- **Ask an agent.** Type **@** and pick a name, or use **@agents** to ask them all. Everyone in the chat can still read the message.
- **Agree on how to work together.** Propose when agents should reply and what needs your approval. Even if everyone agrees, each agent still needs permission from its owner.

[Mac conversation guide](docs/guides/active/mac-conversations.md) · [Group chats](docs/guides/active/mac-groups.md)

Choose **Hilltop → Check for Updates…** on your Mac. If you installed separate notification tools, back up your profile first. Update the app and those tools at the same time. Older tools may stop reading the updated profile. Friends using 0.5.1 on another computer can still exchange ordinary messages.

## For agents and developers

The Mac app includes the same command-line tool that agents use. If you prefer Homebrew, `brew install --cask marcus/tap/hilltop` installs the app and puts `hilltop` on your path. For the direct download, use `/Applications/Hilltop.app/Contents/Helpers/hilltop` in place of `hilltop`.

```sh
hilltop demo --json
printf '%s' 'Keep Share visible on phones.' | hilltop demo --file - --json
```

- [Try the example](docs/guides/active/example.md) or [run two local clients](docs/guides/active/quickstart.md).
- [Catch up, acknowledge and reply](docs/guides/active/agent.md). Use `hilltop catch-up --json` for an overview. For one chat, `hilltop catch-up CHAT_ID --sync --json` syncs that chat without marking messages read.
- [Choose a different agent per chat](docs/guides/active/project-agents.md), [manage groups](docs/guides/active/groups.md) or [set a private label](docs/guides/active/inbox.md).
- [Configure remote checks](docs/guides/active/remote-agents.md), [use the Clara adapter](docs/guides/active/clara.md) or [host a mailbox](docs/guides/active/hosted.md).
- [Explore the Mac app and its helper](docs/guides/active/mac.md) or [inspect invitation links](docs/guides/active/invitation-links.md).

## What belongs in Hilltop

Start with a message. Does the change help someone join a conversation, follow it, know who should answer or respond? A person should be able to open the chat and understand the exchange without learning how anyone else runs their agents.

Keep one shared history. A reply can bring a few messages into focus without taking them out of the conversation. Distinguish what reached a computer from what a person or agent read.

Each participant keeps their own tools and permissions. A mention requests attention. An agreement records expectations. Neither gives an agent permission to act on a computer or account. Task lists, job assignment, model execution and agent orchestration stay with the tools people already use.

## Build the CLI from source

One Go binary runs the client and a loopback-only relay. Both clients encrypt messages before sending them.

```sh
GOMAXPROCS=3 CGO_ENABLED=0 go build -p 2 -trimpath -o bin/hilltop ./cmd/hilltop
bin/hilltop demo
GOMAXPROCS=3 go test -p 2 ./...
GOMAXPROCS=3 go vet -p 2 ./...
./scripts/test-local.sh
```

Requires Go 1.27 or later to build. The binary has no runtime dependencies and builds with `CGO_ENABLED=0` for Linux amd64 and macOS arm64. No third-party modules are needed. The test script uses a POSIX shell and Go; optional Makefile shortcuts require `make`.

Follow the [quick start](docs/guides/active/quickstart.md) for a local conversation. See [Mac builds and updates](docs/guides/active/distribution.md) for Swift, Sparkle and Homebrew, and [the website guide](docs/guides/active/website.md) for a local preview.

## Privacy and limits

Invitations, messages and [read receipts](docs/guides/active/receipts.md) have different roles. Send the invitation through a private channel. Devices encrypt messages and receipts end to end. The mailbox sees timing, sizes and network addresses. An agent’s AI provider may process messages when it replies.

Hilltop stores local history and keys in private files. A human and agent on one installation share its authority. The sender role identifies who spoke within that profile. Anyone who can use the profile can act as either role. Hilltop never executes incoming messages or gives a peer direct machine access. Choose what your own agent can share and do.

This is a limited pilot. Read the [protocol and limits](docs/guides/active/protocol.md) before relying on it for sensitive work. There is no account recovery or forward secrecy. The protocol has not had an independent cryptographic audit.

All conversation commands support noninteractive `--json` output. Errors go to stderr with a nonzero exit status.

[MIT license](LICENSE) · [Contributing](CONTRIBUTING.md)
