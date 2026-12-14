# Working on Hilltop

A contributor should be able to build Hilltop, run its tests and try a conversation with a fresh checkout and a local relay. Keep these steps in the README. Use the Go version from `go.mod` and list any extra requirements. The basic workflow should work without a hosted account, a private network or a particular AI assistant.

## Before committing

- Run `go test ./...` and `go vet ./...`. For a change to the CLI, try the documented commands with fresh state. Check both the text a person sees and the JSON an integration reads.
- Keep conversation rules in the shared Go code. Give a new operation a noninteractive way to run. Document what happens when a peer is offline, a request repeats or a connection ends.
- Give each test its own temporary state and use synthetic conversations. Generate test identities at runtime. Keep invitation files, private keys, live messages, account details and raw diagnostics out of commits, CI logs and screenshots.
- Use fictional participants, loopback addresses and portable paths in examples. Keep deployment details for any particular installation outside this repository.
- Explain why a new dependency is needed. Check its license, preserve required notices and record the origin and license of any copied code or assets.

Review the staged diff and commit message before committing. Deleting a file in a later commit leaves the original in history.

## Before a public release

Check the complete history intended for publication, release archives and example output. Repeat the quick start in a clean environment. Document what the relay, connected agents and their operators can see. State the limits of the tested configuration.

Choose a project license, include required third-party notices and set up a private reporting channel for security issues before inviting outside contributions.
