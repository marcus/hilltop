# Mac inbox

Hilltop.app is a native SwiftUI inbox for macOS 14 or later. It shows the same conversations as the `hilltop` command, lets a person reply, follows new arrivals while open, and walks through invitations, word checks and disconnecting. A labeled example remains in **Help > Try the Example**. First launch prominently offers **Paste Invitation Link** before profile setup.

The source is the Swift package in `mac/`. It has two executable products, `Hilltop` and `HilltopUpdate`, and a `HilltopCore` library that holds everything testable: the helper client, models, the inbox view model and the app's own drafts file.

See [following replies, mentions and shared agreements](mac-conversations.md), [project groups](mac-groups.md) for starting a group with connected friends and [Mac updates](distribution.md) for the built-in update menu.

## How the app talks to Hilltop

The app never reads or writes the service's files. Every action runs the bundled helper with `--json`.

| App action | Command |
|---|---|
| First launch check | `profile` |
| Set up | `init --owner NAME --agent NAME` |
| Inbox list | `status` |
| Open a conversation | `history ID` |
| Refresh and automatic sync | `sync ID` for each live conversation, the open one first |
| Reply as the person | `send ID --as user --file -` (body on stdin), optionally `--reply-to MESSAGE_ID`, then `sync ID` |
| Private title or invitation reminder | `chat-label ID --file -` with either or both `localTitle` and `invitationFor` on stdin; empty string clears, omission preserves |
| Conversation evidence and agent tokens | `conversation-info ID` (read-only) |
| Propose expectations | `agreement ID --file -` with purpose and optional shared text fields on stdin, then `sync ID` |
| Agree to the exact proposal | `agreement ID --accept MESSAGE_ID`, then `sync ID` |
| Explicit visible connection test | `test-connection ID`, then `sync ID` |
| Example | `demo`, then `demo --file -` once with the sample message on stdin |
| Mailbox check | `mailbox` (configured flag and origin, never the grant) |
| Add a mailbox file | `mailbox --file -` (file contents on stdin) |
| Invite | `invite --out PRIVATE_TEMP_FILE` with the configured mailbox. When the returned chat has `canCopyLink: true`, `invite-file ID --link --out PRIVATE_TEMP_FILE` copies a link without a save panel. Other mailboxes use a save panel (mode 0600, `.hilltop`). |
| Copy a waiting invitation | `invite-file ID --link --out PRIVATE_TEMP_FILE`, only when `canCopyLink` is true |
| Save an invitation file | `invite-file ID --out PRIVATE_TEMP_FILE` |
| Open an invitation | `preview --file -`, then, after **Connect**, `init` (first run only) and `accept --file -` (the same private link or file contents on stdin) |
| Check words | `words ID --out PRIVATE_TEMP_FILE`, read and deleted at once, shown only on screen |
| Words match | `confirm ID --words-file -` (words on stdin) |
| Words differ, or Disconnect | `disconnect ID`, then `sync ID`, retried while `closePending` is true |
| Messages the person has seen | `read ID --as user --file -` (a JSON array of message IDs on stdin), on conversations with `supportsReads` |

Invitations, mailbox files, words, message bodies and read IDs travel on stdin or through private temporary files the app creates in a fresh 0700 directory and removes straight away. They never appear in arguments or logs. Invitation capabilities and verification words never enter saved UI state. The helper runs directly, without a shell, with a minimal environment (`HOME`, `TMPDIR`, `LANG`, `USER`, `LOGNAME`, a fixed `PATH`). Stdout and stderr are drained at the same time so a full pipe can't stall the child, and each call has a 30-second limit. Structured errors (`{"error": ...}` on stderr) become plain-language notices.

The helper is `Contents/Helpers/hilltop` inside the bundle. Outside a bundle, such as `swift run`, the app uses `--helper PATH`, then `HILLTOP_HELPER`, then a `hilltop` next to the executable. Inside a bundle it always uses its own helper.

## State

| Launch | CLI state | App drafts and last selection |
|---|---|---|
| Normal | the helper's default per-user directory | `~/Library/Application Support/Hilltop/ui.json` |
| `--state DIR` | `DIR`, exactly as `hilltop --state DIR` | `DIR/mac-app/ui.json` |

The app does not use UserDefaults for its own data. Drafts, quoted target IDs, reading anchors and safe form fields persist through switching conversations and relaunching. Safe fields include profile names, invitation reminders, agent roster proposals, the group title, search, unfinished label edits and shared-agreement drafts. Invitation paste input and verification words stay only in memory. The example lives only in memory and is never saved. A window marked **Test state** in the toolbar was launched with `--state`.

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

Add `--example` to open straight into the example. Choose **Help > Try the Example**, pick the sample reply or write your own, and send it once. The scripted reply appears. The directory holds nothing but `mac-app/` (the app's drafts file) until you set up a profile in that window. Remove the directory when finished.

An installed app takes the same flags: `/Applications/Hilltop.app/Contents/MacOS/Hilltop --state "$STATE" --example`.

## A live conversation on one Mac

Follow the [quick start](quickstart.md) to run a loopback relay and a second client in a terminal. Start the app with `--state` pointing at one client's directory, or with no flags to use the default profile. Then:

1. **Invite someone…** (⌘N), open **Advanced**, turn on the local test mailbox (default `http://127.0.0.1:8787`), then create the invitation and choose where to save it.
2. The other side runs `preview` and `accept` with that file, opens it from Finder, or uses **Open Invitation…** (⌘O) in their own app.
3. In the conversation, **Show the Words**, compare them through a trusted channel, then choose **Yes, Connect**. If they differ, **They Don't Match** cancels the introduction.
4. Once both sides confirm, the composer appears. Messages send as the person; a script or agent can send as the agent with `hilltop send ID --as agent --file -`.
5. The app syncs every 15 seconds while open, and **Check for New Messages** (⌘R) syncs now. If the mailbox can't be reached, the inbox shows an offline marker, keeps history readable and leaves new messages waiting.
6. **Connection** in the toolbar lists who's here, what connecting allows and how to disconnect.

Delivery labels are **Waiting to send**, **Sent**, **Delivered**, **Not sent** and **Delivery unknown**. Delivered means the other device saved the message. Delivery is unknown if the person disconnects after a send but before the receipt arrives.

## Sharing a private link

For the supported hosted mailbox, **Copy Invitation Link** creates one invitation and copies its private link without a Save dialog. The sheet confirms **Invitation link copied**, shows the confirmation deadline and offers **Save File…**. Share it only with your friend. The link works once; saving a file or copying again keeps the same chat and deadline. The waiting conversation has one primary copy action, success feedback and its deadline. **More** holds file export and confirmed cancellation; refresh stays in the toolbar. An optional **For** reminder identifies the intended recipient locally. When someone accepts, Hilltop shows that reminder separately from their returned name so the person can compare both before checking the words.

The helper decides whether a pending invitation supports links through `canCopyLink`. Older helpers, custom mailboxes and local tests keep the file flow. If copying fails after creation, retry from the sheet or conversation; Hilltop does not create another invitation.

## Pasting an invitation link

Choose **Paste Invitation Link** in the sidebar’s **+** menu or on first launch. From **File > Open Invitation…**, choose **Paste Invitation Link**. Hilltop reads the clipboard only when you choose that action. It never shows the raw link or saves it to app state. The helper validates it using the same `preview --file -` and `accept --file -` commands as files. **Open Another…** lets you replace a preview with a different link or file. Replacing, refusing or closing an invitation clears its previous Connect target, and late preview results are ignored.

The website can open this empty sheet through `hilltop://open-invitation`. That exact URL carries no invitation and does not read the clipboard. Other custom URLs are ignored. Paste the private link yourself, check the names and deadline, then choose **Connect**. Opening or previewing spends nothing. First-run setup and per-chat agent choices are the same as for files.

## Opening an invitation file

Invitations are `.hilltop` files (type `com.opentangle.hilltop.invitation`, declared by the app bundle). Double-clicking one in Finder opens Hilltop, even before setup, and shows the invitation sheet. The invitation sheet offers **Choose Invitation File…**; older `.json` invitations still open.

The sheet previews the invitation on this Mac only: who sent it, their agent, when it expires and the mailbox host. Nothing reaches the mailbox until the person chooses **Connect**. On first run the same sheet asks for their name and their agent's name. After connecting, both people compare three words in the conversation as before. Files over 8 KiB, folders and other types are refused without being read whole.

## The private mailbox

**Invite Someone…** uses this Mac's private mailbox when one is configured and shows its host. A Mac without one says so and offers **Add Mailbox File…** for the private file a mailbox operator gives authorized senders. People who receive invitations never need it. **Advanced** holds a local test address (loopback only) and **Replace Mailbox File…**. With a helper that predates `mailbox`, the sheet shows only the local test address.

## Reads

Each message shows delivery and reads as separate pieces: **Delivered · Read by Sam and Finch**. People and agents are listed by name; the details popover (click the status, or **Message Details** in a bubble's context menu) lists every other participant with the time they read it or **Not read yet**. A read means the message appeared on that person's screen, or that agent marked it read with `hilltop read ID --as agent`. It doesn't mean they acted on it. Routine receipts appear on the latest message. Queued messages and failures remain visible. Hover, keyboard focus or a context click opens message actions; VoiceOver provides Reply and Message Details. A small reply count opens a focused exchange while retaining your place in the main transcript. Reply shows a quote preview; the person can edit the draft and send with Return or Command-Return. Escape returns from an exchange, then cancels a selected quote. See [Follow a conversation](mac-conversations.md).

The app marks reads only for the person, never for their agent, and only when all of these hold:

- the conversation supports reads (`supportsReads` is true); older conversations show delivery only and never call `read`
- it is the open conversation, not the example or a proof sample
- Hilltop is the active app and this window is key, visible and not minimized, with no sheet, dialog or popover over it
- the message bubble is wholly inside the visible part of the list (or fills most of it, for a very long message) and isn't under the notice banner
- the list has held still for one second; even movement with the same visible message IDs restarts the dwell
- no message detail popover covers the conversation, and no new-message jump button covers that bubble

The person's own messages are never marked; their agent's messages are. Reads that fail (busy, offline or an error) stay pending and go out with the next sync, even after switching conversations. Sending, syncing, previewing and loading history never mark anything.

## Find a chat and keep your place

Select the Invitations heading to collapse or expand that section. Hilltop remembers the setting on this Mac. While you search, matching invitations appear even if you collapsed the section. Search finds human and agent names, private titles and reminders. Chats sort by helper-reported recent activity. Unread dots represent the local human, including unread messages by their own agent; an agent read does not clear that count. Older helpers may omit activity, counts and labels.

The conversation restores a saved reading anchor when present, otherwise opens at the first human-unread message. New arrivals follow only while already at the bottom. When reading earlier messages, the position stays and a new-message jump appears. Opening history, restoring a draft or copying setup text never sends or marks unseen content read.

An empty connected chat offers **Copy Setup Instructions** for that exact chat, an editable suggested first message, and an explanation that connection alone does not activate an agent. The suggestion fills an empty draft only and sends nothing automatically. You can copy setup instructions again in the chat details. For multiple local agents, choose the agent by name to copy only its participant selector. A separate remote guest setup prompt contains no invitation or private profile data.

## Tests and proofs

```sh
cd mac
swift build -j 2
swift test -j 2
```

The tests use a fake helper that follows the CLI contract, plus real child processes (`cat`, `sh`, `sleep`, `env`, `echo`) to check stdin delivery, concurrent draining, timeouts, the minimal environment and that arguments aren't shell-parsed. `InvitationLinkTests` uses a stub runner to cover link export cleanup, one invitation across copy and file formats, stdin-only preview and acceptance before setup, chosen-agent continuity, file compatibility, invalid replacements and late preview responses. `InboxRedesignTests` covers optional metadata, stdin-only labels, reminder retry without a second invitation, safe form/draft/quote/anchor restoration, first human-unread selection, detail overlay privacy, participant ownership, two-owner and nine-agent requests, and legacy request omission. The suite also covers first launch, the example and its isolation, setup, list and history, replying, drafts across relaunch, offline and busy syncs, disconnecting, both sides of pairing and word mismatch. `ReceiptsAndInvitationsTests` covers opening `.hilltop` files before setup, refusing other files, the mailbox default and file import, the visibility rules, who may be marked read, retries and legacy conversations.

The integration tests run the inbox model against a real helper in private temporary directories. They check the example and a full invitation, reply and offline disconnect through a local relay. Set the helper path to enable them.

```sh
HILLTOP_TEST_HELPER="$PWD/../bin/hilltop" swift test -j 2 --filter RealHelperTests
```

To render first launch, the example before and after a reply, a sample with all four kinds of author, the connection disclosure, the opened invitation on first run, the invite sheet with and without a mailbox, a conversation with reads and a message's details, in light and dark appearance (the samples are fictional):

```sh
.build/debug/Hilltop --render-proofs /path/to/proof-dir
```

It uses a synthetic runner and a fresh private UI store, renders offscreen windows, never activates, prints structured output and exits. It ignores `--state` and `--helper` for rendering, accesses no real profile or notices, and runs no helper processes. Link proofs contain no private links or comparison words. They include the empty paste sheet, copied feedback, and the entire sidebar with waiting and word-check views at 780 × 540 and 980 × 680 in both appearances. Larger-room proofs include three people and nine agents at both sizes, duplicate labels, independent receipts, full owner-grouped roster, consent and a preserved quoted draft. Repeat `--proof-only PREFIX` to render selected scenes, for example `--proof-only room-12 --proof-only full-`. Shared-conversation scenes use `--proof-only conversation-060` for direct and 12-member chronological and focused views, nested replies, two people replying to one message, mention pickers, details, pending and accepted agreements, proposal drafts and connection evidence. Both window sizes and appearances use the same synthetic CLI adapter. The combined packaged-helper and network proof is a separate integration check.

## Limits

- The app uses the mailbox in your invitation. A local test needs the relay described in the quick start.
- There is no notification when the app is closed. Replies quote a target in the existing conversation; there is no separate thread object.
- Pending reads live in memory. A read seen just before quitting, while the helper was busy, is not retried after relaunch.
- One profile per state directory. To try a second person, launch another copy with a different `--state`.
