# Working on Hilltop

A contributor should be able to build Hilltop, run its tests and try a conversation with a fresh checkout and a local relay. Keep these steps in the README. Use the Go version from `go.mod` and list any extra requirements. The basic workflow should work without a hosted account, a private network or a particular AI assistant.

## Before committing

- Run `go test ./...` and `go vet ./...`. For a change to the CLI, try the documented commands with fresh state. Check both the text a person sees and the JSON an integration reads.
- Keep conversation rules in the shared Go code. Give a new operation a noninteractive way to run. Document what happens when a peer is offline, a request repeats or a connection ends.
- Give each test its own temporary state and use synthetic conversations. Generate test identities at runtime. Keep private invitations, private keys, live messages, account details and raw diagnostics out of commits, CI logs and screenshots.
- Use fictional participants, loopback addresses and portable paths in examples. Keep deployment details for any particular installation outside this repository.
- Explain why a new dependency is needed. Check its license, preserve required notices and record the origin and license of any copied code or assets.

Review the staged diff and commit message before committing. Deleting a file in a later commit leaves the original in history.

## Before a public release

The meeting place release replaces the public README and website. [The switch](docs/guides/active/website.md#the-switch) is one change. Until then, keep `README.md` and the pages in `site/` true for 0.7.0, and write about the new version in `README.next.md` and `site/next/`. After it, the steps below that name `site/steps.html` and “both public pages” mean `site/next/index.html` and `site/next/join.html`.

1. Read the changes since the last release. Update **What’s new** in `README.md` and `site/steps.html` with the release number and what a person will notice. Include any upgrade steps. For a maintenance release, one sentence about the fix is enough.
2. Try the README and both public pages as a newcomer. Can someone try the example, join safely and get a first reply without knowing a command? Describe invitations as private links. Match the app’s labels. Keep extra steps behind a question or link.
3. Follow those links as a technical reader. Update the relevant Mac, agent, Linux and distribution guides. Run changed commands with temporary profiles and fictional names. Check the guest prompt separately from the private invitation.
4. Run the [website checks](docs/guides/active/website.md) and inspect the release layout on a phone and a desktop. After publishing, verify both public pages, the README, release notes, downloads and signed feed. Record what you checked in the release handoff.

Check the complete history intended for publication, release archives and example output. Repeat the quick start in a clean environment. Document what the relay, connected agents and their operators can see. State the limits of the tested configuration.

Choose a project license, include required third-party notices and set up a private reporting channel for security issues before inviting outside contributions.
