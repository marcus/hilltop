# Mac inbox

Hilltop.app is a native SwiftUI inbox for macOS 14 or later. It shows the same conversations as the `hilltop` command, lets a person reply, follows new arrivals while open, and walks through invitations, word checks and disconnecting. It includes a labeled example that needs no setup.

The source is the Swift package in `mac/`. It has one executable product, `Hilltop`, and a `HilltopCore` library that holds everything testable: the helper client, models, the inbox view model and the app's own drafts file.

## How the app talks to Hilltop

The app never reads or writes the service's files. Every action runs the bundled helper with `--json`.

| App action | Command |
|---|---|
| First launch check | `profile` |
| Set up | `init --owner NAME --agent NAME` |
| Inbox list | `status` |
| Open a conversation | `history ID` |
| Refresh and automatic sync | `sync ID` for each live conversation, the open one first |
| Reply as the person | `send ID --as user --file -` (body on stdin), then `sync ID` |
| Example | `demo`, then `demo --file -` once with the sample message on stdin |
| Invite | `invite --relay URL --out PRIVATE_TEMP_FILE`, then a save panel moves it (mode 0600) |
| Save an invitation again | `invite-file ID --out PRIVATE_TEMP_FILE` |
| Open an invitation | `preview --file -`, then `accept --file -` (file contents on stdin) |
| Check words | `words ID --out PRIVATE_TEMP_FILE`, read and deleted at once, shown only on screen |
| Words match | `confirm ID --words-file -` (words on stdin) |
| Words differ, or Disconnect | `disconnect ID`, then `sync ID`, retried while `closePending` is true |

Invitations, words and message bodies travel on stdin or through private temporary files the app creates in a fresh 0700 directory and removes straight away. They never appear in arguments, logs or the drafts file. The helper runs directly, without a shell, with a minimal environment (`HOME`, `TMPDIR`, `LANG`, `USER`, `LOGNAME`, a fixed `PATH`). Stdout and stderr are drained at the same time so a full pipe can't stall the child, and each call has a 30-second limit. Structured errors (`{"error": ...}` on stderr) become plain-language notices.

The helper is `Contents/Helpers/hilltop` inside the bundle. Outside a bundle, such as `swift run`, the app uses `--helper PATH`, then `HILLTOP_HELPER`, then a `hilltop` next to the executable. Inside a bundle it always uses its own helper.

## State

| Launch | CLI state | App drafts and last selection |
|---|---|---|
| Normal | the helper's default per-user directory | `~/Library/Application Support/Hilltop/ui.json` |
| `--state DIR` | `DIR`, exactly as `hilltop --state DIR` | `DIR/mac-app/ui.json` |

The app does not use UserDefaults for its own data. Drafts persist through switching conversations and relaunching. The example lives only in memory and is never saved. A window marked **Test state** in the toolbar was launched with `--state`.

## Try the first launch without touching real state

Build the helper from the repository root and the app from `mac/`:

```sh
GOMAXPROCS=3 CGO_ENABLED=0 go build -p 2 -trimpath -o bin/hilltop ./cmd/hilltop
cd mac
swift build -j 2
```

Open the welcome screen with a throwaway state directory:

```sh
STATE=$(mktemp -d)
.build/debug/Hilltop --state "$STATE" --helper ../bin/hilltop
```

Add `--example` to open straight into the example. Choose **Try an example conversation**, pick the sample reply or write your own, and send it once. The scripted reply appears. The directory holds nothing but `mac-app/` (the app's drafts file) until you set up a profile in that window. Remove the directory when finished.

An installed app takes the same flags: `/Applications/Hilltop.app/Contents/MacOS/Hilltop --state "$STATE" --example`.

## A live conversation on one Mac

Follow the [quick start](quickstart.md) to run a loopback relay and a second client in a terminal. Start the app with `--state` pointing at one client's directory, or with no flags to use the default profile. Then:

1. **Invite someone…** (⌘N) creates the invitation with the mailbox address you enter (default `http://127.0.0.1:8787`) and asks where to save it. Only loopback addresses work in this pilot.
2. The other side runs `preview` and `accept` with that file, or uses **Open Invitation…** (⌘O) in their own app.
3. In the conversation, **Show the Words**, compare them through a trusted channel, then choose **Yes, Connect**. If they differ, **They Don't Match** cancels the introduction.
4. Once both sides confirm, the composer appears. Messages send as the person; a script or agent can send as the agent with `hilltop send ID --as agent --file -`.
5. The app syncs every 15 seconds while open, and **Check for New Messages** (⌘R) syncs now. If the mailbox can't be reached, the inbox shows an offline marker, keeps history readable and leaves new messages waiting.
6. **Connection** in the toolbar lists who's here, what connecting allows and how to disconnect.

Delivery labels are **Waiting to send**, **Sent**, **Delivered**, **Not sent** and **Delivery unknown**. Delivered means the other device saved the message. Delivery is unknown if the person disconnects after a send but before the receipt arrives.

## Tests and proofs

```sh
cd mac
swift build -j 2
swift test -j 2
```

The tests use a fake helper that follows the CLI contract, plus real child processes (`cat`, `sh`, `sleep`, `env`, `echo`) to check stdin delivery, concurrent draining, timeouts, the minimal environment and that arguments aren't shell-parsed. They cover first launch, the example and its isolation, setup, list and history, replying, drafts across relaunch, offline and busy syncs, disconnecting, both sides of pairing and word mismatch.

The integration tests run the inbox model against a real helper in private temporary directories. They check the example and a full invitation, reply and offline disconnect through a local relay. Set the helper path to enable them.

```sh
HILLTOP_TEST_HELPER="$PWD/../bin/hilltop" swift test -j 2 --filter RealHelperTests
```

To render the welcome screen, the example before and after a reply, a sample with all four kinds of author and the connection disclosure in light and dark appearance:

```sh
.build/debug/Hilltop --render-proofs /path/to/proof-dir --state "$(mktemp -d)" --helper ../bin/hilltop
```

It renders offscreen windows, never activates, prints a JSON list of written files and exits.

## Limits

- The app doesn't start a relay. Run `hilltop relay serve` or the forward described in the quick start.
- There is no notification when the app is closed, no unread count and no per-message reply threading.
- One profile per state directory. To try a second person, launch another copy with a different `--state`.
