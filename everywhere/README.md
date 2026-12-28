# Hilltop for Linux, Windows and Android

One app around the same client that the Mac and iPhone apps use. [The plan](../docs/plans/active/everywhere.md) says what it is for and which stage it is in. It has its own Go module, so nothing here reaches the command.

| | |
|---|---|
| `main.go`, `hilltop.go`, `notices.go` | The window, what the screens can ask for, and notifications with **Reply** |
| `shared/client.go`, `shared/files.go`, `shared/waiting.go` | The command, drafts, pictures and files on their way in and out, and the room where a copy waits until it's sent |
| `given.go` | Files another program opens with Hilltop, such as a file manager. They wait in a message box of their own until you pick a chat |
| `shared/marks.go` | Marking up a waiting picture. The screens draw the marks; what was hidden or cut away is taken out of the pixels here |
| `shared/previews.go`, `previews.go`, `videos_linux.go` | The page behind a link before it’s sent. Linux and Windows put a local page around YouTube and Vimeo. Android uses the player directly in a frame. Neither frame can call Hilltop |
| `files_linux.go`, `files_linux.c`, `files_windows.go` | The clipboard, dragging and opening, which the page can't do itself |
| `system_linux.go`, `system_windows.go` | The icon in the bar or by the clock, and whether the window is in front |
| `notices_linux.go`, `notices_windows.go`, `com_windows.go` | How each system shows a notification and takes it back. Wails' own can't take one back on Windows |
| `update.go`, `installed_windows.go` | On Windows, Hilltop [updates itself](../docs/guides/active/windows-releases.md#updates), and helps its installer |
| `sound_linux.go`, `sounds/` | The sound of a notification. Hilltop plays it, because few notification services on Linux do, and not while Omarchy or Windows has been told not to disturb |
| `look/` | Omarchy's theme and window corners, turned into the names in `Theme.swift`, and whether its animations are off |
| `ui/` | The screens. Every rule about chats is in the command, so they only ask, listen and draw |
| `ui/src/from-apps/` | The icons, colors and painting. `scripts/copy-from-apps.sh` copies them and the sounds from the Mac app, which is the source |
| `ui/src/lib/emoji.json` | Every emoji with its name and other words for it. `scripts/emoji.mjs` writes it from Unicode's own lists |
| `linux/` | What the packages for Arch, Ubuntu and Debian are made of. [How it is released](../docs/guides/active/linux-releases.md) |
| `android/` | The Kotlin shell, bundled page, and Go bridge. [Build it and run it in the emulator](#android-emulator) |
| `windows/` | The installer. [How it is released](../docs/guides/active/windows-releases.md) |

## Build it

You need Go and pnpm. On Arch, also `gtk4` and `webkitgtk-6.0`, and `gst-plugins-good` and `gst-libav` for videos.

```sh
(cd ui && pnpm install && pnpm build)
go build -o bin/hilltop-desktop .
```

`cd linux && makepkg` makes an Arch package with the app and the command. On Ubuntu, `linux/build.sh FOLDER hilltop.deb` makes one there. `windows/build.sh FOLDER` makes the installer for Windows on a Mac or on Linux. `CGO_ENABLED=0 GOOS=windows go build -ldflags "-H windowsgui"` makes just the app.

## The screens on a phone

Android shows the same screens. Open them with `?phone` in a desktop browser, in its phone mode with touch, to work on them without a phone.

- `ui/src/lib/phone.ts` alone decides whether this is a phone. `room.svelte.ts` says what there is room for: one column on a phone, two on a tablet or an open fold.
- What looks different is in each screen's own styles under `:global(.phone)`, and what all of them share is in `ui/src/phone.css`. Linux and Windows never have that class, so a change there can't reach them.
- `sheet.ts` brings up from the bottom what floats beside its button elsewhere. `back.ts` knows what Back closes next: say so there for anything new that opens. `finger.ts` has holding, swiping and the tap you can feel.
- A chat draws its latest messages first and the ones above a few at a time as you scroll, so it opens in a blink however long it is.

Look at 360 wide with text at twice its size, too. That is where things break first.

## Try it with made-up people

Never test with your own profile. This starts a server on your computer with Tiny Kart on it:

```sh
(cd .. && make build)
python3 scripts/sample.py /tmp/kart 7497 200
HILLTOP_HOME=/tmp/kart/sam bin/hilltop-desktop
python3 scripts/sample.py /tmp/kart stop
```

`HILLTOP_THEME` names a folder with `theme/colors.toml` and `theme.name` in it, and `HILLTOP_CORNERS` a number, to see a theme on any computer.

**Open at Login** in Settings writes a file in `~/.config/autostart` that starts Hilltop with `--in-bar`: it listens, and there is no window until you open it. Set `XDG_CONFIG_HOME` to a folder of your own when you try it.

To try notifications, run Omarchy's own service on a display and bus of your own: copy `/usr/share/omarchy/shell`, let its `shell.qml` hold nothing but `plugins/notifications`, and start it with `quickshell -p` and another `HOME`. Then `quickshell ipc -p FOLDER call notifications invokeAction 1` presses **Reply**. It has no field to write in, reads the body as markup, and leaves a card up for its eight seconds even after Hilltop has taken it back.

With `-tags server` the same app is a web page at `WAILS_SERVER_HOST` and `WAILS_SERVER_PORT`, for a browser that takes pictures. With `-tags measure` it runs the script named in `HILLTOP_SCRIPT` in the real window. `scripts/switching.js` times switching chats, which has to stay under 33 ms.

## Android emulator

Use Android 10 or newer with a current Android System WebView. The screens need Chromium 110 or later. This debug build runs the desktop app’s screens and Go command. The Android runtime supplies the two calls in `/wails/runtime.js` from the APK. The only page that can call Go is the main frame at the app’s own origin. Links open outside the app. A video connects to its site only after you tap Play. Back leaves full screen first.

Go starts once per process. The listener runs while the screen is open. Stopping also cancels downloads and commands waiting on the network. A final draft save can still come in. The profile lives in `noBackupFilesDir/profile`.

### Set up on an Apple silicon Mac

From `everywhere/`, with Go 1.27.5, Node 26.15.1 and pnpm 12.18.0. The wrapper downloads Gradle 9.9.4 and checks its digest. The Android Gradle plugin is 9.5.3. These commands use Android command-line tools 23.0 and Temurin 21.0.13+9.

```sh
mise install java@temurin-21.0.13+9.0.LTS android-sdk@23.0
export JAVA_HOME="$(mise where java@temurin-21.0.13+9.0.LTS)"
tools="$(mise where android-sdk@23.0)/cmdline-tools/23.0/bin"
export ANDROID_HOME="$HOME/Library/Android/sdk"
export ANDROID_SDK_ROOT="$ANDROID_HOME"
export PATH="$JAVA_HOME/bin:$tools:$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$PATH"
sdkmanager --sdk_root="$ANDROID_HOME" --licenses
sdkmanager --sdk_root="$ANDROID_HOME" 'build-tools;37.0.0' 'platforms;android-37.0' \
  'ndk;29.0.14206865' platform-tools emulator 'system-images;android-36;google_apis;arm64-v8a'
```

The last three packages are rolling downloads. Tested with platform tools 37.0.3, emulator 37.3.10 and the arm64 Google APIs image for API 36 revision 7. The compile platform is API 37.0 revision 2. Accept the licenses if asked. The command-line tools installed by mise live outside the SDK, so point `avdmanager` at it.

```sh
export ANDROID_AVD_HOME="$(mktemp -d /tmp/hilltop-avd.XXXXXX)"
export AVDMANAGER_OPTS="-Dcom.android.sdkmanager.toolsdir=$ANDROID_HOME/cmdline-tools/latest"
echo no | avdmanager create avd -n Hilltop -d pixel_7 -k 'system-images;android-36;google_apis;arm64-v8a'
export ANDROID_SERIAL=emulator-5580
emulator -avd Hilltop -port 5580 -no-window -no-audio -no-snapshot -no-boot-anim -cores 2 -gpu host &
adb wait-for-device
until adb shell getprop sys.boot_completed | grep -q 1; do sleep 2; done
```

Leave out `-no-window` for a window. Use a free port and point `ANDROID_SERIAL` at that emulator only.

### Try a conversation

```sh
(cd .. && make build)
lab=$(mktemp -d /tmp/hilltop-chat.XXXXXX)
python3 scripts/sample.py "$lab" 7497
adb reverse tcp:7497 tcp:7497
(cd ui && pnpm install --frozen-lockfile)
(cd android && ./gradlew assembleDebug -Pserver=http://127.0.0.1:7497)
adb install -r android/build/outputs/apk/debug/Hilltop-debug.apk
adb shell am start -W -n com.opentangle.hilltop/.MainActivity
```

Give a name and choose **Start Chat**. The server for new chats comes from `-Pserver`. Without it, a fresh profile can still join from a link. Use `-Pabi=x86_64` for an Intel emulator. The default is arm64.

To try an invitation, make one for the sample chat and open it in the emulator. Use only a made-up chat here. The join page uses the same `hilltop:` prefix.

```sh
link=$(HILLTOP_HOME="$lab/robin" ../bin/hilltop invite 'Tiny Kart' --history all --json | python3 -c 'import json,sys; print(json.load(sys.stdin)["url"])')
adb shell am start -a android.intent.action.VIEW -d "hilltop:$link" -p com.opentangle.hilltop >/dev/null
unset link
```

Write a reply, leave a draft, rotate and press Home. Try `adb shell am kill com.opentangle.hilltop` while away. Open it again. The draft should still be there. Use `adb exec-out screencap -p > "$lab/screen.png"` for pictures. To finish, stop only the sample server and this emulator.

```sh
python3 scripts/sample.py "$lab" stop
adb emu kill
```

### Files, links and notifications on Android

The **+** in the message box opens Photos, Camera or Files. Android grants access to the items you pick. Go copies a provider’s stream straight into the waiting room, including when the provider has no local file. Share from another app to choose a chat in Hilltop. Share, Open and Copy in Hilltop grant access to a separate copy. Saving to Downloads creates a new item.

For the invitation page at `https://hilltop.opentangle.com/join`, Android checks `/.well-known/assetlinks.json` on that host. It needs the `delegate_permission/common.handle_all_urls` relation for `com.opentangle.hilltop` and the SHA-256 fingerprint of the certificate that signed the installed APK. The `hilltop:` link on a join page works on other hosts too.

The app asks about notifications when a new chat has someone else in it, or from **Settings → Notifications**. The Go client decides what to announce. A background reply goes straight into its outbox before Android schedules the network work. The notification sounds come from `sounds/`, copied by `scripts/copy-from-apps.sh`. Android controls whether a channel makes a sound and whether the launcher shows a number or a dot.

Push is off without a Firebase project. To turn it on, set all four Gradle properties in your own Gradle settings. Release builds take the corresponding public values from the environment or `android/version.env`. These come from the Android app’s Firebase configuration. The server’s service account key stays on the server.

| Gradle property | Release setting | Firebase value |
|---|---|---|
| `fcmProject` | `FCM_PROJECT` | Project ID |
| `fcmApp` | `FCM_APP` | Mobile SDK app ID |
| `fcmKey` | `FCM_KEY` | Android API key |
| `fcmSender` | `FCM_SENDER` | Project number |

The [push protocol](../docs/guides/active/meeting-protocol.md#push-notifications) describes the two data fields. On a **debug** emulator, adb can hand those fields to the same receiver without contacting Google. Use a test server advertising Android push with delivery pointed at a local stand-in. The sample server alone does not advertise push. After granting notification permission, register the emulator’s test address. Then leave the app, send a message and pass the test delivery’s tag as `$tag`.

```sh
adb shell am broadcast -n com.opentangle.hilltop/.DebugPush --ez register true
adb shell input keyevent HOME
adb shell am kill com.opentangle.hilltop
adb shell am broadcast -n com.opentangle.hilltop/.DebugPush --es t "$tag"
```

Use `--es sync chat --es t "$tag"` after a deletion or `--es sync read` alone after reading on a second device. Both should clear the corresponding notification without a sound.

## Check it

```sh
(cd ui && pnpm check && pnpm test)
go vet ./... && go test ./...
```

`ui/test/writing.json` says what typing becomes: these keys, that message. The Mac app's tests read the same file (`WritingCasesTests.swift`), so change a rule in both places and its case once.

Try the message box with a real Chinese or Japanese input method after changing `ui/src/lib/box.ts`. No test here does that. The words must land in the line you are on, Enter while choosing must not send, and one Ctrl+Z must go back one step.
