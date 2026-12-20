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

While Hilltop is open, a notification from another chat opens that chat or thread. The badge counts unread messages. Reading on another device clears the notification when this iPhone catches up. Notifications while the app is suspended still need [push delivery](../../plans/active/ios.md).

Use `HILLTOP_SCENE=settings` for the form, `empty` to watch the bird or `tweet` for a still picture mid-hop.

## Check it

- `make ios-check` builds the Mac app's shared code for iPhone, then writes in the iPhone's message box on this Mac, in the system's own text view and without a simulator or a window. CI runs it. Run it when you change `mac/Sources/HilltopMeet` or the message box in `ios/App` (`GrowingText.swift`, `PhoneWriting.swift`).
- `ios/scripts/live-check.sh [PICTURES]` uses the real app: start, join by link, talk, send a photo and save one, put it away right after sending, come back, invite, leave the chat. It makes its own server and a friend who answers. Then it runs Apple's accessibility check on made-up chats and turns the phone on its side. It takes about three minutes.
- `go test ./internal/meet/embed` covers the command as a library.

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

It makes the App Store profiles it needs, named **Hilltop App Store**, and makes one again when Apple has marked it invalid. `--dry-run` does that too, because it signs the same way. It never touches a certificate, a key or another app's profile.
