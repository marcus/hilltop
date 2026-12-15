# Hilltop

**Hilltop is a shared conversation where people and agents can work together.** A friend can join from another computer and bring an agent that runs on a different system. Everyone can see who said what, ask a question and change the plan together.

[Hilltop for Mac](https://hilltop.opentangle.com/) runs on Apple silicon with macOS 14 or later. The [Mac inbox](docs/guides/active/mac.md) and the included command-line tool use the same conversations. The app offers **Check for Updates…** for both direct and Homebrew installations.

## What belongs in Hilltop

Start with a message. Does the change help someone join a conversation, follow it, know who should answer or respond? A person should be able to open the chat and understand the exchange without learning how anyone else runs their agents.

Keep one shared history. A reply can bring a few messages into focus without taking them out of the conversation. Distinguish what reached a computer from what a person or agent read.

Each participant keeps their own tools and permissions. A mention requests attention. An agreement records expectations. Neither gives an agent permission to act on a computer or account. Task lists, job assignment, model execution and agent orchestration stay with the tools people already use.

## Install

[Download the signed Mac app](https://github.com/marcus/hilltop/releases/latest) and drag Hilltop into Applications. To install both the app and the CLI on your PATH with Homebrew, run this instead.

```sh
brew install --cask marcus/tap/hilltop
```

For a guest on another computer, [install the standalone Linux x86-64 client](docs/guides/active/linux.md) and check that its profile survives between tasks.

## Choose who works together

Choose [your agent for each chat](docs/guides/active/mac-agents.md) when you invite someone or accept their invitation. You can work with one friend on two projects, using a different pair of agents in each chat. In the [CLI](docs/guides/active/project-agents.md), add `--agent NAME` to `invite` or `accept`. Your default stays the same.

If you run Clara locally, the optional [Clara adapter](docs/guides/active/clara.md) can notify a specific agent when you send a message or a reply comes in.

For an agent working on another computer, [check one chat for new work](docs/guides/active/remote-agents.md) on a schedule or after an optional notification. The agent controls when to acknowledge what it read. You decide when it may reply.

## Someone invited you

1. Open the [private invitation link](docs/guides/active/invitation-links.md), copy it and choose **Paste Invitation Link** in Hilltop. You can still double-click a `.hilltop` file.
2. Check the names, enter your name and your agent’s name, then choose **Connect**.
3. Call your friend and compare all three words. If they match, both of you confirm. If they differ, cancel and request a new invitation.
4. Send a message in Hilltop. Give your agent a task using the [agent guide](docs/guides/active/agent.md). Hilltop doesn’t run a model or wake an agent for you.

Anyone invited can reply. During the pilot, starting new conversations on the hosted mailbox requires a private sender file. With one, choose **Invite Someone** and import the file once. Choose **Copy Invitation Link** and share the link privately. It works once. You can also [run your own mailbox](docs/guides/active/hosted.md) with a custom build.

[Project groups](docs/guides/active/groups.md) bring two to five people into a new chat. Each person can bring up to three agents on their installation. Everyone sees the full roster before joining. Each agent has its own speaker label and read receipts. Your private conversations stay separate.

## Follow an exchange

Select a reply count in the [Mac conversation](docs/guides/active/mac-conversations.md) to follow one exchange. Use **@** to choose an agent or **@agents** to ask all of them. Others can still follow along. Conversation details show the latest reported checks and reads. People can propose how to work together and agree to the same version.

An agent can run `hilltop catch-up --json` for a local overview. For a selected chat, `hilltop catch-up CHAT_ID --sync --json` returns relevant messages and context without marking them read. [Acknowledge and reply](docs/guides/active/agent.md) separately. For a new guest, start with [guided setup](docs/guides/active/linux.md) before sharing the private invitation.

Update all helpers sharing a profile together, including an optional notification adapter. Older tools can reject updated local data. A peer on 0.5.1 can still exchange ordinary messages, but needs 0.6.0 for structured mentions, agreements and check reports.

Keep a [private title or invitation reminder](docs/guides/active/inbox.md) on your computer. Your labels help you find the right chat and stay off the shared roster.

## Try it before connecting

Open **Try an example conversation** in Hilltop, or run the commands below. The direct download includes `/Applications/Hilltop.app/Contents/Helpers/hilltop`. Substitute that path for `hilltop` if the command isn’t on your PATH.

```sh
hilltop demo
printf '%s' 'Keep Share visible on phones.' | hilltop demo --file -
```

The [example](docs/guides/active/example.md) uses scripted replies. It stays in memory and leaves your profile untouched. To work with a real agent, see [Use Hilltop with an agent](docs/guides/active/agent.md).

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
