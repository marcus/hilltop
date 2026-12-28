# Hilltop for Linux and Windows, and later Android

One app around the same client that the Mac and iPhone apps use. [The plan](../docs/plans/active/everywhere.md) says what it is for and which stage it is in. It has its own Go module, so nothing here reaches the command.

| | |
|---|---|
| `main.go`, `hilltop.go`, `notices.go` | The window, what the screens can ask for, and notifications with **Reply** |
| `files.go`, `waiting.go` | Pictures and files on their way in and out, and the room where a copy waits until it's sent |
| `given.go` | Files another program opens with Hilltop, such as a file manager. They wait in a message box of their own until you pick a chat |
| `marks.go` | Marking up a waiting picture. The screens draw the marks; what was hidden or cut away is taken out of the pixels here |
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
| `windows/` | The installer. [How it is released](../docs/guides/active/windows-releases.md) |

## Build it

You need Go and pnpm. On Arch, also `gtk4` and `webkitgtk-6.0`.

```sh
(cd ui && pnpm install && pnpm build)
go build -o bin/hilltop-desktop .
```

`cd linux && makepkg` makes an Arch package with the app and the command. On Ubuntu, `linux/build.sh FOLDER hilltop.deb` makes one there. `windows/build.sh FOLDER` makes the installer for Windows on a Mac or on Linux. `CGO_ENABLED=0 GOOS=windows go build -ldflags "-H windowsgui"` makes just the app.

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

## The screens on a phone

Android shows the same screens. Open them with `?phone` in a desktop browser, in its phone mode with touch, to work on them without a phone.

- `ui/src/lib/phone.ts` alone decides whether this is a phone. `room.svelte.ts` says what there is room for: one column on a phone, two on a tablet or an open fold.
- What looks different is in each screen's own styles under `:global(.phone)`, and what all of them share is in `ui/src/phone.css`. Linux and Windows never have that class, so a change there can't reach them.
- `sheet.ts` brings up from the bottom what floats beside its button elsewhere. `back.ts` knows what Back closes next: say so there for anything new that opens. `finger.ts` has holding, swiping and the tap you can feel.
- A chat draws its latest messages first and the ones above a few at a time as you scroll, so it opens in a blink however long it is.

Look at 360 wide with text at twice its size, too. That is where things break first.

## Check it

```sh
(cd ui && pnpm check && pnpm test)
go vet . ./look && go test . ./look
```

`ui/test/writing.json` says what typing becomes: these keys, that message. The Mac app's tests read the same file (`WritingCasesTests.swift`), so change a rule in both places and its case once.

Try the message box with a real Chinese or Japanese input method after changing `ui/src/lib/box.ts`. No test here does that. The words must land in the line you are on, Enter while choosing must not send, and one Ctrl+Z must go back one step.
