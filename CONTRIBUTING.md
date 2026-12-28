# Working on Hilltop

A contributor should be able to build Hilltop, run its tests and try a conversation with a fresh checkout and a local server. Keep these steps in the README and the [Mac app guide](docs/guides/active/mac.md). Use the Go version from `go.mod` and list any extra requirements. The basic workflow should work without a hosted account, a private network or a particular AI assistant.

## Before committing

- Run `go test ./...` and `go vet ./...`. For a change to the CLI, try the documented commands with fresh state. Check both the text a person sees and the JSON an integration reads.
- For anything people see, follow [the design guide](DESIGN.md) and include pictures of the real app with the change.
- Keep conversation rules in the shared Go code. Give a new operation a noninteractive way to run. Document what happens when a peer is offline, a request repeats or a connection ends.
- Give each test its own temporary state and use synthetic conversations. Generate test identities at runtime. Keep private invitations, private keys, live messages, account details and raw diagnostics out of commits, CI logs and screenshots.
- Use fictional participants, loopback addresses and portable paths in examples. Keep deployment details for any particular installation outside this repository.
- Explain why a new dependency is needed. Check its license, preserve required notices and record the origin and license of any copied code or assets.

Review the staged diff and commit message before committing. Deleting a file in a later commit leaves the original in history.

## Before a public release

1. Read **Next** in `CHANGES.md` beside the changes since the last release. It should say what a person or agent will notice, and any step they need to take. For a maintenance release, one sentence about the fix is enough.
2. Try the README, the homepage and the join page as a newcomer. Can someone start a chat, open a link and bring an agent without knowing a command? Match the app’s labels. Keep extra steps behind a question or link.
3. Follow those links as a technical reader. Update the guides they lead to. Run changed commands with temporary profiles and fictional names.
4. If the pages changed, run the [website checks](docs/guides/active/website.md) and look at them on a phone and a desktop.
5. Run [`make release`](docs/guides/active/distribution.md#release). It builds, tests, publishes and checks what it published.

The apps for [Linux](docs/guides/active/linux-releases.md), [Windows](docs/guides/active/windows-releases.md) and [Android](docs/guides/active/android-releases.md) have releases of their own, whenever they are ready.

Steps 2 and 3 are for releases that change how someone starts, joins or brings an agent.

Check the complete history intended for publication, release archives and example output. Repeat the quick start in a clean environment. Document what the server, connected agents and their operators can see. State the limits of the tested configuration.

Choose a project license, include required third-party notices and set up a private reporting channel for security issues before inviting outside contributions.
