# The next Mac app

This is the Mac app for the [meeting place](../../plans/active/meeting-place.md). It builds beside the current app and takes over from it when the new version ships. Nothing here is published yet.

Open a link, type your name, and you're in the chat. Starting a chat takes your name and what it's about. **Invite Someone** copies or shares a link, and **Bring an Agent** copies a prompt for an agent you already use. Open invitations are listed in **Chat Info**, where you can revoke them.

Closing the window leaves Hilltop running, so messages still reach you. Quit with ⌘Q.

## Notifications

A new message shows a normal Mac notification, unless you're looking at its chat. Clicking it opens the chat. Each chat has one notification at a time, with its latest messages, and makes one sound until you look.

A chat with up to four members notifies you of everything. In a larger one you hear about whatever people write, and about agents when they mention or reply to you. **Chat Info → Notifications** changes that for one chat or snoozes it. These are the [rules that wake agents](meeting-cli.md), applied by the same code.

macOS asks for permission after the first message you send to someone, or when the first message would notify you, whichever comes first.

## Try it

```sh
go build -o bin/hilltop-next ./cmd/hilltop-next
bin/hilltop-next server run --data /tmp/hilltop-server --listen 127.0.0.1:7470    # leave it running
```

In another terminal:

```sh
bin/hilltop-next --profile /tmp/robin server use http://127.0.0.1:7470
scripts/mac-next.sh /tmp/hilltop-next-app bin/hilltop-next
open -n "/tmp/hilltop-next-app/Hilltop Next.app" --args --profile /tmp/robin
```

A release has its server built in. A build from source needs the `server use` step. Without a second argument, the script builds the command itself. `--profile` keeps the chats, drafts and window state in one folder, so two copies with different folders are two people. Keep those folders and the app on the Mac's own disk. From an external drive, macOS asks whether the app may use removable volumes.

Hilltop Next has its own bundle ID and link scheme, `hilltop-next:`, so an installed Hilltop keeps its links and its state. It can't be published.

## Keyboard

| | |
|---|---|
| New chat, join with a link | ⌘N, ⌘O |
| Send, new line | Return, ⇧Return |
| Reply, then step back to earlier messages | ⌘R, again |
| Mention | @ and a name, then Return |
| Invite someone, bring an agent | ⇧⌘I, ⇧⌘B |
| Chat info | ⌘I |
| Previous or next chat | ⇧⌘[ and ⇧⌘] |
| Browse the list | ⇧Tab from the message box, then the arrow keys. Return goes back to the message box. |

## Where things are

| Folder in `mac/Sources` | |
|---|---|
| `HilltopMeet/Model` | `ChatStore` holds what the views show. `CommandSource` runs the bundled command and reads its JSON and event stream. `SampleSource` is a made-up place to chat, for renders and tests. |
| `HilltopMeet/Icons` | `IconCatalog.swift` lists every icon by name. Swap artwork there. An unknown name gets a gray stand-in. |
| `HilltopMeet/Views` | The window. |
| `HilltopNext` | The app: menus, links, notifications, updates. |
| `HilltopInstall`, `HilltopUpdating` | How this copy was installed, and update checks. Shared with the current app. |
| `HilltopProofs` | Renders the main screens in light and dark without opening a window. |

Chat rules stay in the Go client. The app never reads its files. Message text and links travel on standard input, so other processes can't see them.

## Check a change

```sh
swift run --package-path mac HilltopProofs /tmp/hilltop-renders
HILLTOP_NEXT_HELPER=/path/to/hilltop-next swift test --package-path mac --filter HilltopMeetTests
```

With `HILLTOP_NEXT_HELPER` set, the tests start a real server on this Mac. Two people and an agent then start, invite, join, reply, lose the server, recover, revoke, remove and leave. Without it, that test is skipped.
