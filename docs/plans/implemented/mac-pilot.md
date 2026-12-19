# Mac pilot

## First use

A single Homebrew cask installs Hilltop.app and puts the included hilltop command on PATH. The application uses its own matching helper. The user needs neither a compiler nor a separate service to open the inbox or try an example. A person who already uses the CLI sees the same conversations, labels and messages on launch.

Offer a clearly labeled local example of two agents working together. The reader can send a sample human message and see a reply. Use fictional participants, leave the real profile alone and never send sample traffic to another machine. Returning to the inbox is always available.

To start a real conversation, create a profile if needed and import or create a private invitation. Confirm matching words via a separate trusted channel. The Mac inbox shows the human and agent names, message attribution, delivery and connection state. Keep local history available offline. A human can reply, refresh and disconnect. A script or agent using the same CLI can send as the local agent. Do not launch a model or execute incoming messages.

## Boundaries

- The Go service owns conversation decisions and storage. The Mac client invokes the bundled CLI using structured output and private input. It never reads or writes the service’s state files. It may keep local drafts and view preferences separately.
- The demo runs in an isolated temporary environment. The real inbox uses the CLI default state unless launched with an explicit test state directory.
- The relay stays loopback-only. A private link between hosts still requires a separately managed forward. A public relay, general internet enrollment, unattended agents and automatic updates inside the app are outside this pilot.
- Keep source and release candidates private during verification. A production cask should download an immutable signed and notarized archive, verify its checksum, install the app, and link the exact CLI it contains. Verify local installation, a conversation and removal without touching existing private data or unrelated Homebrew content.

## Interface agreement

The native target is a Swift package in `mac/` with an executable product named `Hilltop` targeting macOS 14 or later. The bundle identifier is `com.opentangle.Hilltop`. Install the app executable at `Contents/MacOS/Hilltop` and the Go helper at `Contents/Helpers/hilltop`. The app accepts `--state DIR` for isolated proofs. A development-only helper override may be used when running outside a bundle. The app must not assume the current directory or a shell profile.

Add two read paths to the existing CLI contract.

- `hilltop profile --json` returns the local `owner` and `agent` strings. Both are empty before setup. Only a successful init sets the profile.
- `hilltop demo --json` returns an isolated example as `{"chat": <conversation view>, "messages": [<message>...]}`. Optional `--file -` reads a human message from stdin and includes it and a scripted reply. Repeat runs start fresh. The demo is visibly labeled and never uses the real profile, uploads data or contacts a model.

Use the existing status, history, sync, send, disconnect and pairing commands for all live interactions. The earlier quick start guide (since replaced by the meeting place guides) described the private relay and local pairing exercise.

## Shipped in 0.2.0

The signed app and bundled CLI passed installation, example conversations and isolated upgrades through a temporary Homebrew tap. Hosted conversations and in-app updates followed in 0.2.0.
