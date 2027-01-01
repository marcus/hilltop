# The Mac app

A SwiftUI app around the `hilltop` command. People will want [Using Hilltop](using-hilltop.md) instead.

Open a link, type your name, and you're in the chat. To start a chat, type your name and choose **Start Chat**. **Add People** copies or shares a link, and **Bring an Agent** copies a prompt for an agent you already use. Open invitations are listed in **Chat Info**, where you can revoke them.

Closing the window leaves Hilltop running, so messages still reach you. Quit with ⌘Q.

## Notifications

A new message shows a normal Mac notification, unless you're looking at its chat. Clicking it opens the chat or thread. Reading the chat on another device clears the notification when your Mac catches up. Each chat has one notification at a time, with its latest messages, and makes one sound until you look.

**Reply** answers without opening the window. The answer goes to the chat or thread the notification was about, and marks that read. It's saved before it's sent, and waits for a connection like any other message. If it can't be sent, a notification says why and the words are in the message box. `Answer.swift` has this for both apps.

A chat with up to four members notifies you of everything. In a larger one you hear about whatever people write, and about agents when they mention or reply to you. **Chat Info → Notifications** changes that for one chat or snoozes it. These are the [rules that wake agents](meeting-cli.md), applied by the same code.

In **Settings → Notifications**, choose **Sound** to hear the choices. The five custom sounds were generated for Hilltop with ElevenLabs. Both apps ship the same CAF files from `mac/Sources/HilltopMeet/Sounds`. Each device remembers its own choice.

macOS asks for permission after the first message you send to someone, or when the first message would notify you, whichever comes first.

## The Share menu

`HilltopShare` is the sheet that other apps open from their Share menu. macOS leaves it out until someone turns it on, and **Settings → General** has a **Turn On…** button while it's off.

It uses the same profile and command as the app. macOS runs it only in a sandbox, so it has an exception for one folder, `~/.local/share/hilltop`, and nothing wider. It can start the command inside `Hilltop.app` only from the Applications folder, and says so anywhere else. The message and copies of its files are in the profile before the sheet closes. A running Hilltop sends it. If Hilltop isn't running, the sheet does, for as long as the other app stays open. What is left goes when Hilltop opens.

Try a change to it with a copy of its own, never with the real name. `mac-share.sh --trial WORD` puts one in an app bundle you made, with another name, another bundle ID and `~/.local/share/hilltop-trial-WORD` as the only folder it can open. Put the command at `Contents/Helpers/hilltop`, sign everything, and move the app to Applications. macOS offers it in every app as soon as it's registered. Afterwards run `pluginkit -r` on the extension and delete the app and the folder.

## Files and pictures

What waits in the message box is copied beside the drafts, so it survives a quit and the original can be moved or deleted. The app never decodes a picture someone else sent. The command writes a fresh copy of each, and the app draws that copy. A picture passed on from one chat to another waits in the message box under its name, and shows once it’s sent. Videos open in Hilltop so you can [reply to a frame](using-hilltop.md#reply-to-a-video-frame). Other files open in Quick Look. [Sending files](../../plans/active/files.md) has the reasons.

`Attachment.swift` is what the app asks the command for. `FileShelf` fetches pictures as they come into view and holds the decoded ones. `WaitingFile.swift` takes in what someone adds, and `Mosaic.swift` lays several pictures out. None of them needs AppKit. `Handover.swift` is the Mac’s paste, drag and drop.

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

Use Xcode 26 or later. The linker flags keep the minimum at macOS 14 and tell AppKit which SDK built the app so it can use Liquid Glass. A release has its server built in. A build from source needs the `server use` step. `--profile` keeps the chats, drafts and window state in one folder, so two copies with different folders are two people. `--clipboard NAME` gives a copy its own clipboard for messages. Keep those folders on the Mac's own disk. From an external drive, macOS asks whether the app may use removable volumes.

Run this way, Hilltop has no icon, notifications or links, and your installed copy keeps its own. `make mac-local` builds the whole app. Opening that one makes it share the installed copy's settings and links, so use another Mac account.

## Keyboard

| | |
|---|---|
| New chat, new group, join with a link | ⌘N, ⇧⌘N, ⌘O |
| Settings | ⌘, |
| Send, new line | Return, ⇧Return. In a code block Return makes a new line, and ⌘Return sends. |
| Attach files | ⇧⌘A, or paste |
| Bold, italic, strikethrough | ⌘B, ⌘I, ⇧⌘X |
| Search, or go to a chat, a person or a message | ⌘F or ⌘K, then the arrow keys and Return. Esc clears it. |
| Link | ⌘K with words selected, or paste an address over them |
| Numbered list, bulleted list, quote | ⇧⌘7, ⇧⌘8, ⇧⌘9. Tab and ⇧Tab move an item in and out. |
| Code, code block | ⇧⌘C, ⌥⌘C |
| In a large picture | ← and → for the others, ⌘S to save, Esc or Space to close |
| With the video focused | Space to mark the center, arrow keys to move the mark, Esc to close |
| Reply to the latest message in a thread, then step back to earlier ones | ⌘R, again |
| Open the next thread with new replies | ⇧⌘T |
| Move through the conversation | Page Up, Page Down, Home, End, also from the message box |
| Mention | @ and a name, then Return |
| Add people, bring an agent | ⇧⌘I, ⇧⌘B |
| Chat info | ⌥⌘I |
| Collapse or expand the sidebar | ⌃⌘S |
| Bigger text, smaller text, actual size | ⌘+, ⌘−, ⌘0 |
| Edit your last message | ↑ in an empty message box |
| Agents Wait for Their Name | ⇧⌘P |
| Previous or next chat | ⇧⌘[ and ⇧⌘] |
| Browse the list | ⇧Tab from the message box, then the arrow keys. Return goes back to the message box. |

## Where things are

| Folder in `mac/Sources` | |
|---|---|
| `HilltopMeet/Model` | `ChatStore` holds what the views show. `CommandSource` asks the command and reads its JSON and event stream. `ProcessRunner` runs the bundled one. `SampleSource` is a made-up place to chat, for renders and tests. |
| `HilltopMeet/Icons` | `IconCatalog.swift` lists every icon by name. Swap artwork there. An unknown name gets a gray stand-in. `PictureMaker.swift` is **Create a Picture**. In a debug build, `HILLTOP_PLAYGROUND=pretend` puts a stand-in where Apple’s sheet would be. |
| `HilltopMeet/Views` | The window. |
| `HilltopMeet/Share` | The sheet for sharing from another app, the same on the iPhone. |
| `Hilltop` | The app: menus, links and notifications. |
| `HilltopShare` | Opens that sheet in the Mac's Share menu. |
| `HilltopUpdating` | Talks to Sparkle. |
| `HilltopUpdate` | Update status from a command line. |
| `HilltopProofs` | Renders the main screens in light and dark without opening a window. |

Chat rules stay in the Go client. The app never reads its files. Message text and links travel on standard input, so other processes can't see them.

Sizes of type and every color have names in `Views/Theme.swift`, from [the design guide](../../../DESIGN.md). A test refuses others in the views.

## Check a change

```sh
swift run --package-path mac HilltopProofs /tmp/hilltop-renders
make build && HILLTOP_TEST_HELPER="$PWD/bin/hilltop" swift test --package-path mac
```

The offscreen renderer uses the macOS 14 button shapes. Only a live window draws system glass. `--settings` photographs the real Settings window in every state, along with the middle of its move between tabs. The window opens behind the others and doesn't take the keyboard. Add `large` for large text or `still` for Reduce Motion, or leave out the folder to keep the window open and try it. Build it with the linker flags from [Try it](#try-it), or it looks like an older macOS.

```sh
swift run --package-path mac -Xlinker -platform_version -Xlinker macos -Xlinker 14.0 -Xlinker "$(xcrun --sdk macosx --show-sdk-version)" HilltopProofs /tmp/hilltop-settings --settings
```

To check larger text without changing the Mac’s settings, give the app the launch arguments `-FontSizeCategory '{global=AX2;}'`. Use `XS` to check smaller text. The app reads the global Text Size preference in `com.apple.universalaccess` because SwiftUI on the Mac doesn’t pass that setting through Dynamic Type. An absent or unrecognized value uses the default sizes in Theme.

`HilltopMeet` is shared with the iPhone app. `make ios-check` tells you in a few seconds whether it still builds there. A view that is only for the Mac goes inside `#if os(macOS)`. [Building the iPhone app](iphone.md) covers the rest.

With `HILLTOP_TEST_HELPER` set, the tests start a real server on this Mac. Two people and an agent then start, invite, join, reply, lose the server, recover, revoke, remove and leave. Without it, that test is skipped.

## The valley

Welcome and Join use the same painting. The four WebPs under `mac/Sources/HilltopMeet/Art` are the source art shipped with the app. The Mac packaging script copies them into the app’s Resources folder. Debug builds outside an app read them from the source folder. They need no network connection or animation timer.

We made the paintings for Hilltop with the built-in OpenAI image generator, starting from [our website illustration](../../../site/valley.webp). No outside artwork went into them. To extend the scene, use the existing WebPs as references. Generating again gives a new interpretation.

1. For the day panorama, ask for a detailed gouache painting at 2.6∶1, with no envelope, dotted trail, lettering or interface. Keep the top fifth clear. Put a low sun on the right, mist between sage ridges and a ribbon of gold river in the distance. Place two cottages with tile roofs, teal doors and lit windows near 20% and 80% across, framed by cypresses and wildflowers. The two footpaths meet just above the bottom center.
2. Use that painting as the reference for blue hour. Keep the exact crop and positions. Put the last peach light on the horizon, a crescent above the sunset and lamplight on the paths.
3. Make a separate 16∶9 upper sky for each. Leave the middle clear for text. Use faint brushed clouds along the sides, three swallows at the left by day and a scattering of stars at night. Match the bottom of each sky to the top of its panorama.

The panoramas are 2022 × 778 and the skies are 1672 × 941. To encode fresh PNGs, run this in a scratch folder with the four files and the WebP tools installed.

```sh
for time in day night; do
    cwebp -m 6 -sharp_yuv -q 92 "valley-$time.png" -o "valley-$time.webp"
    cwebp -m 6 -sharp_yuv -q 88 "sky-$time.png" -o "sky-$time.webp"
done
```

In [Valley.swift](../../../mac/Sources/HilltopMeet/Views/Valley.swift), the first fifth of the panorama fades into the sky. Tall windows trim the outer orchards. Wide windows expand the center between the cottages. Check the two paths, the sun and the text against both skies. The Mac tests sample contrast on the rendered painting.

```sh
swift run --package-path mac HilltopProofs /tmp/hilltop-scenes --valley
swift run --package-path mac HilltopProofs /tmp/hilltop-scenes --members
swift run --package-path mac HilltopProofs /tmp/hilltop-scenes --groups
swift run --package-path mac HilltopProofs /tmp/hilltop-scenes --agents
for time in light dark; do
    cwebp -resize 1400 0 -m 6 -q 88 -sharp_yuv "/tmp/hilltop-scenes/2-join-$time.png" -o "site/join-$time.webp"
done
```

The first command renders five window sizes. The second shows member labels and Chat Info with two, six and twelve members. `--groups` shows the list with groups, the group’s page, New Group, New Chat, Add People, Browse Chats and an invitation in a chat. `--group-icons` shows a group’s icon, its choices and **Create a Picture**. `--agents` shows agents that wait for their name and agents that don’t, one that hasn’t seen a message, and a message being edited. `--writing` shows formatting in the message box and in messages. `--files` shows pictures and files: in the chat, waiting in the message box, large, and when something goes wrong. `--shared` shows what was shared, in Chat Info. After updating the join pictures, [preview the website](website.md).
