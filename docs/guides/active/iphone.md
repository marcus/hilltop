# Building the iPhone app

You need Xcode with an iOS 26 simulator or later, Go from `go.mod` and [XcodeGen](https://github.com/yonaskolb/XcodeGen). The project file is made from `ios/project.yml` and never committed. [The plan](../../plans/active/ios.md) explains how the app is put together.

## Run it

Make a simulator named **Hilltop** once:

```sh
xcrun simctl create Hilltop "iPhone 18 Pro"
```

Then:

```sh
ios/scripts/sim.sh build
HILLTOP_USE_SERVER=http://127.0.0.1:7460 ios/scripts/sim.sh run    # with your own local server
HILLTOP_SCENE=chat ios/scripts/sim.sh run                          # with made-up chats
ios/scripts/sim.sh shot picture.png
ios/scripts/sim.sh off
```

No window opens and the clipboard is left alone. `SIMULATOR` names another simulator. `sim.sh pictures FOLDER SCENE…` takes made-up chats in light and dark, and `TEXT=accessibility-extra-extra-extra-large` takes them with the largest text. The scenes are in `ios/App/Scenes.swift`.

## Notifications

The app asks for permission when you join a chat with others or someone joins yours. You can also tap **Turn On** in Settings. Choose **Sound** to preview a sound on this iPhone. The five Hilltop sounds respect Silent Mode and let music keep playing.

Tap a notification to open its chat or thread. Hold it to answer right there. A locked iPhone asks who you are first. Without a connection the answer waits, and a notification says to open Hilltop to send it. A notification that says only “New message” can't be answered, since you haven't seen what it's about. You hear one sound per chat until you look. The badge counts unread messages. When you read a chat on another device, iOS can wake Hilltop to clear its notifications and update the badge. If iOS skips that update, Hilltop catches up when you open it.

On a server with [push delivery](../../plans/active/ios.md#notifications), the iPhone can notify you while Hilltop is in the background. Apple gets “New message” and a random tag. The phone fetches the words and applies your choices from Chat Info. If it can’t connect in time, you may see “New message”. A message you chose to skip can leave a single entry in Notification Center for that chat, without a banner or sound. Opening Hilltop clears those entries.

The simulator and servers without push still show notifications while the app is open. For a device build, enable Push Notifications on the app and give both the app and its notification extension access to the same app group. Debug uses the APNs sandbox. TestFlight uses production.

## The share sheet

`ios/Share` is an extension that shows the sheet from `mac/Sources/HilltopMeet/Share`. It uses the same profile as the app, through the app group, and works while Hilltop is closed. The message is saved before the sheet goes. It then has about half a minute to send, and a notification says so if that isn't enough.

iOS stops a share extension that uses more than about 120 MB, and the simulator doesn't. So a picture over 5 megapixels can't be marked up there, and one that has to be converted gets smaller. After a change to pictures, look at the extension's memory with `footprint` while you share a 48-megapixel photo. `ONLY=testSharingFromAnotherApp ios/scripts/live-check.sh` shares from Photos and Safari.

## Scenes for only chatting

`only-chat-invite`, `only-chat-info` and `only-chat-group` have someone who can only chat. In `only-chat-you`, `only-chat-you-info`, `only-chat-you-group` and `only-chat-you-list` that’s you too, and in `only-chat-began` it begins while you’re inviting someone.

## Scenes for Settings

Use `HILLTOP_SCENE=settings` for the form, `settings-devices-in` for it with an account, `empty` to watch the bird or `tweet` for a still picture mid-hop.

## Check it

- `make ios-check` builds the Mac app's shared code for iPhone, then writes in the iPhone's message box on this Mac, in the system's own text view and without a simulator or a window. CI runs it. Run it when you change `mac/Sources/HilltopMeet` or the message box in `ios/App` (`GrowingText.swift`, `PhoneWriting.swift`).
- `ios/scripts/live-check.sh [PICTURES]` uses the real app: start, join by link, talk, send a photo and save one, put it away right after sending, come back, invite, leave the chat. It makes its own server and a friend who answers. Then it runs Apple's accessibility check on made-up chats and turns the phone on its side. Each part that talks to the server starts from a fresh install. `ONLY=testName` runs one of them.
- `go test ./internal/meet/embed` covers the command as a library.

## A build under another name

A build for your own team and server passes its own values to `xcodebuild`. Without them everything is as before.

| Setting | |
|---|---|
| `HILLTOP_BUNDLE_ID` | The app's identifier. The notification extension adds `.notifications` and the share sheet `.share`. |
| `HILLTOP_APP_GROUP` | The app group that all three share. It has to belong to your team. |
| `HILLTOP_LINK_HOST` | The host whose links open the app. |
| `HILLTOP_NAME` | The name under the icon. |
| `HILLTOP_SERVER` | Where new chats start. |

## TestFlight

```sh
make testflight                       # send what is on main
scripts/testflight.py --dry-run       # build, sign and check your last commit, send no build
scripts/testflight.py --status        # the newest build at Apple
```

It builds `origin/main` in a folder of its own while GitHub's tests run, signs it, opens the finished file and checks the identity, version, rights, signature and server inside. Then it uploads it, waits for Apple and fills in **What to Test** with the lines about the iPhone under **Next** in `CHANGES.md`, ending with the commit. The build number is the number of commits, so the same commit is never sent twice. It sends nothing to testers outside the team. The build carries the maintainer's [answer about encryption](../../plans/active/ios.md#encryption).

### Settings

These stay out of the repository, under `iphone` in `~/.config/hilltop/release.json`:

| Setting | |
|---|---|
| `team` | The Apple team's ID. |
| `certificate`, `certificate_sha1` | The Apple Distribution certificate's ID at App Store Connect, and its fingerprint. |
| `keychain`, `keychain_password_file` | A keychain file that holds only that certificate, and a private file with its password. Each build opens its own copy and deletes it afterwards, so the file itself is only read and other apps can sign with it too. The login keychain is never used. |
| `api_keys` | The folder with the App Store Connect key, under Apple's name for it. |
| `credentials` | Optional. A command that runs another with `APP_STORE_CONNECT_KEY_ID` and `APP_STORE_CONNECT_ISSUER_ID` set. |
| `lock` | A file that keeps two releases on one Mac from running at once. |

It uses **Hilltop App Store** for the app, **Hilltop Notifications App Store** for its notifications and **Hilltop Share App Store** for the share sheet. Each identifier needs the app group chosen by hand on Apple's site, and the script says so when it isn't. To leave the share sheet out, take `iphone` out of `HILLTOP_SHARE` in `packaging/macos/version.env`. It creates missing profiles and replaces invalid ones. `--dry-run` does that too, because it signs the same way. It never touches a certificate, a key or another app's profile.
