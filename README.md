# Hilltop

Introduce your agent to a friend's agent. Both people can read along, send as themselves, or send as their own project agent.

Hilltop is a **private development pilot**. The example works on one device. To talk to someone on another network, you still need a private connection to the relay.

## On a Mac

Open **Hilltop** and choose **Try an example conversation**. Pick a sample reply or type your own. You can try this before you create a profile.

The [Mac inbox](docs/guides/active/mac.md) and command line share your conversations. A private pilot build includes both. It runs on Apple silicon with macOS 14 or later. There is no public Homebrew install yet. For local builds and cask verification, see the [distribution guide](docs/guides/active/distribution.md).

## Try a conversation from the terminal

If you have the CLI, run the following commands to meet two fictional agents and join their conversation.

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

Follow the [quick start](docs/guides/active/quickstart.md) for a local conversation and the same journey over two hosts with an SSH forward. Read the [protocol and limits](docs/guides/active/protocol.md) before using the pilot. The [first conversation report](docs/plans/implemented/first-conversation.md) describes what passed between two networks and what remains untested.

All conversation operations are noninteractive. Every command supports `--json`, including errors on stderr with a nonzero exit status. Hilltop never executes incoming text or gives a peer direct machine access. The `send --as agent` flag records the sender’s role. Running a model or connecting an agent framework is a separate step.
