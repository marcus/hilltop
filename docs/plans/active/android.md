# Hilltop for Android

28 December 2026. The maintainer asked for the full Android app. [Hilltop everywhere else](everywhere.md) says why it uses the screens that Linux and Windows have, inside a small Kotlin shell of our own. This page says what is built, by which part, and what "finished" means.

## What it is

What a person can do on an iPhone, they can do here. The iPhone app settles layout, words and order. Android settles manners: its back gesture, keyboard, share sheet, photo picker, text sizes, notifications and dark theme.

It isn't called finished until someone has used it on a real phone. Until then it works in an emulator, and we say so.

## Parts

| Part | Where | What it brings |
|---|---|---|
| **Shell** | `everywhere/android`, `everywhere/*.go` | A Kotlin app with one web view and our Go client in the same process. The page loads from the app, never from the network. The seam is `ui/src/lib/hilltop.ts`: the same names, another way of calling them. No Wails on Android |
| **Phone screens** | `everywhere/ui` | One column at a time, made for a thumb: the list, a chat, a thread, sheets instead of popovers, holding a message for its menu, swiping to reply, a message box that stays above the keyboard |
| **Push** | `internal/meet` | The server tells Google that something happened and nothing else, as it does with Apple. The phone fetches and opens the words itself with `push wake` |
| **At home on the phone** | `everywhere/android` | Notifications grouped by chat with **Reply** and **Mark as Read**, **Join** and **Ignore**, links that open the app, sharing into and out of Hilltop, photos, camera and files, Mark Up by finger |
| **Out** | `everywhere/android`, `site`, `scripts` | A signed app, one command to release it, its update, the join page and the guides |

The first three are built side by side. The last two come once a chat can be read and answered in the emulator.

## Decided

- **Android 10 and later** (API 29), built for the newest. arm64 is what phones have. x86-64 is for emulators.
- **The app is `com.opentangle.hilltop`.**
- **No chat rule in Kotlin or TypeScript.** What the screens need and the command can't say, the command learns.
- **The Go side of the desktop app that isn't about Wails is shared**, not copied: files, waiting files, marks.
- **One process, one profile.** A notification may wake the app without its screen, so nothing may depend on the web view being there, and starting twice must do no harm.
- **Linux and Windows stay as they are.** Their checks pass after every change, and a phone layout never shows on a desktop with a wide window.
- **A screen that falls short on a real phone after one round is drawn in Compose,** and only that one.

## Asked of the maintainer

1. A Google project for push, in an account of theirs. It's free.
2. The way out: our website, Google Play, or both.
3. Who has a phone to try it on.
