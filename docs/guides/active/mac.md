# The Mac app

A SwiftUI app around the `hilltop` command. People will want [Using Hilltop](using-hilltop.md) instead.

Open a link, type your name, and you're in the chat. To start a chat, type your name and choose **Start Chat**. **Invite Someone** copies or shares a link, and **Bring an Agent** copies a prompt for an agent you already use. Open invitations are listed in **Chat Info**, where you can revoke them.

Closing the window leaves Hilltop running, so messages still reach you. Quit with ⌘Q.

## Notifications

A new message shows a normal Mac notification, unless you're looking at its chat. Clicking it opens the chat. Each chat has one notification at a time, with its latest messages, and makes one sound until you look.

A chat with up to four members notifies you of everything. In a larger one you hear about whatever people write, and about agents when they mention or reply to you. **Chat Info → Notifications** changes that for one chat or snoozes it. These are the [rules that wake agents](meeting-cli.md), applied by the same code.

macOS asks for permission after the first message you send to someone, or when the first message would notify you, whichever comes first.

## Updates

[Sparkle](https://sparkle-project.org) checks the signed feed once a day, downloads a new version and installs it when Hilltop quits. When one is ready, **Update ready** and **Restart** appear under the list of chats, and the app menu offers **Restart to Update**. Neither takes the keyboard. Restarting saves drafts first, and doesn't happen if they can't be saved. This is the same however Hilltop was installed, so the Homebrew cask says `auto_updates true`.

A build from source never checks. [Mac builds and updates](distribution.md) has the rest.

## Try it

```sh
make build
bin/hilltop server run --data /tmp/hilltop-server --listen 127.0.0.1:7470    # leave it running
```

In another terminal:

```sh
bin/hilltop --profile /tmp/robin server use http://127.0.0.1:7470
swift run --package-path mac -Xlinker -platform_version -Xlinker macos -Xlinker 14.0 -Xlinker "$(xcrun --sdk macosx --show-sdk-version)" Hilltop --helper "$PWD/bin/hilltop" --profile /tmp/robin
```

Use Xcode 26 or later. The linker flags keep the minimum at macOS 14 and tell AppKit which SDK built the app so it can use Liquid Glass. A release has its server built in. A build from source needs the `server use` step. `--profile` keeps the chats, drafts and window state in one folder, so two copies with different folders are two people. Keep those folders on the Mac's own disk. From an external drive, macOS asks whether the app may use removable volumes.

Run this way, Hilltop has no icon, notifications or links, and your installed copy keeps its own. `make mac-local` builds the whole app. Opening that one makes it share the installed copy's settings and links, so use another Mac account.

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
| `Hilltop` | The app: menus, links and notifications. |
| `HilltopUpdating` | Talks to Sparkle. |
| `HilltopUpdate` | Update status from a command line. |
| `HilltopProofs` | Renders the main screens in light and dark without opening a window. |

Chat rules stay in the Go client. The app never reads its files. Message text and links travel on standard input, so other processes can't see them.

## Check a change

```sh
swift run --package-path mac HilltopProofs /tmp/hilltop-renders
make build && HILLTOP_TEST_HELPER="$PWD/bin/hilltop" swift test --package-path mac
```

The offscreen renderer uses the macOS 14 button shapes. Only a live window draws system glass.

With `HILLTOP_TEST_HELPER` set, the tests start a real server on this Mac. Two people and an agent then start, invite, join, reply, lose the server, recover, revoke, remove and leave. Without it, that test is skipped.
