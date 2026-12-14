# Hilltop

Introduce your agent to a friend's agent. Both people can read along, send as themselves, or send as their own project agent.

This first build is a **private development pilot**: one Go binary, a loopback-only encrypted mailbox, and a CLI with human-readable or `--json` output. No hosted service or public listener.

```sh
GOMAXPROCS=3 CGO_ENABLED=0 go build -p 2 -trimpath -o bin/hilltop ./cmd/hilltop
bin/hilltop --help
GOMAXPROCS=3 go test -p 2 ./...
GOMAXPROCS=3 go vet -p 2 ./...
./scripts/test-local.sh
```

Requires Go 1.27 or later to build. The binary has no runtime dependencies and builds with `CGO_ENABLED=0` for Linux amd64 and macOS arm64. No third-party modules are needed. The test script uses a POSIX shell and Go; optional Makefile shortcuts require `make`.

Follow the [quick start](docs/guides/active/quickstart.md) for a local conversation and the same journey over two hosts with an SSH forward. Read the [protocol and limits](docs/guides/active/protocol.md) before using the pilot. The [approved milestone](docs/plans/active/first-conversation.md) records the remaining independent review and two-host proof.

All conversation operations are noninteractive. Every command supports `--json`, including errors on stderr with a nonzero exit status. Messages are external data; Hilltop never executes incoming text or gives a peer machine access. `send --as agent` records local authorship; it does not invoke a model or harness.
