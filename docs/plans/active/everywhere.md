# Hilltop everywhere else

24 December 2026. Every source was read that day. **Stage 1 is done**: the maintainer tried it on an Omarchy computer and asked for everything the Mac has. **Stage 2 is out** since 0.16.1. **Stage 3 is under way**: on 25 December the maintainer asked for all of Windows, and for a way in that isn't the Microsoft Store. **Stage 4 is under way**: on 28 December they asked for [all of Android](android.md).

**Recommendation: build one Wails v3 app for Omarchy, then Windows, then Android, in that order, and skip the web.** On Linux and Windows, Wails is ready and fits what we have: it is Go, so our client goes straight in. On Android, Wails gives us a window and little else a chat app needs. There, use the same screens inside a small Kotlin shell of our own, and let one test on real phones decide whether those screens are good enough. Where one isn't, we draw that screen in Compose and keep everything else. The Mac and iPhone apps stay native, come first, and are never touched or held up by any of this.

## What we found out

**Wails v3 is finished enough on the desktop.** [3.0.0](https://github.com/wailsapp/wails/releases/tag/v3.0.0) came out on 26 October 2026 with a promise of stability for Windows, macOS and Linux. [3.2.0](https://github.com/wailsapp/wails/releases/tag/v3.2.0) is from 23 December. Tray, one running copy, links, start at login, updates and packages for Arch, Debian, Fedora and Windows are all there.

**Its Android support is very new.** 3.0.0 called it experimental. 3.2.0 says it no longer is, while the [README still says so](https://github.com/wailsapp/wails/issues/6781) (23 December). We read the [3.2.0 source](https://github.com/wailsapp/wails/tree/v3.2.0/v3/internal/commands/build_assets/android/app/src/main/java/com/wails/app):

| Needed on Android | In Wails 3.2.0 |
|---|---|
| Files, camera, sharing out, keyboard height, haptics | Yes |
| Push | No |
| Opening a link or a shared picture in the running app | No |
| A tapped notification opening its chat | No. It shows a title and text, with a stock icon, and leads nowhere |
| Surviving Android closing and reopening the screen | [The whole program starts a second time](https://github.com/wailsapp/wails/blob/v3.2.0/v3/pkg/application/application_android.go#L687) in the same process, and [closing it can crash](https://github.com/wailsapp/wails/issues/5859) |

The Java part is copied into each project for its owner to change, so all of this can be added. We would be writing it ourselves.

**We tried it.** A stock Wails 3.2.0 window over our real client, through the same doorway the iPhone uses (`internal/meet/embed`), took 80 lines including the page. It listed chats, opened one, and showed a message sent by someone else as it arrived. On a very busy Mac it read 62 rows in 11 ms and had them on screen within 150 ms. The program is 18 MB with everything in it. The same code builds for Windows and Linux from a Mac. With an Omarchy theme file it took on Tokyo Night. It has **not** been run on Linux, Windows or Android.

**Our client is nearly ready.** The command already builds for Android. Windows needs one file changed: `internal/storage/store.go` uses a Unix file lock, and its check for a private folder would refuse every Windows folder.

## What it feels like

**Omarchy.** Hilltop opens as a tile with no title bar, in your theme's colors, with your corners. Change the theme and it changes with everything else. Everything works from the keyboard: `Ctrl+K` to jump, `J` and `K` through messages, `R` to reply. `Super` stays Hyprland's. In a narrow tile it becomes one column, the way it is on a phone. Close it and it keeps listening from the bar. A notification opens its chat.

- Omarchy writes each theme to [`colors.toml`](https://github.com/basecamp/omarchy/blob/v4.6.3/themes/tokyo-night/colors.toml), and other apps already follow it. We read that file and watch it. Themes choose the colors, and we keep the contrast in [the design guide](../../../DESIGN.md#color) by adjusting text that falls short. The birds keep their own colors.
- It installs from the AUR and updates with the system, so our own updater is off there. The app is 18 MB. [WebKitGTK](https://archlinux.org/packages/extra/x86_64/webkitgtk-6.0/) is not part of Omarchy and adds 38 MB to download, 136 installed.
- WebKitGTK should be good enough for a chat. NVIDIA is the worry: Wails [turns off the faster drawing path](https://github.com/wailsapp/wails/blob/v3.2.0/v3/pkg/application/application_linux.go#L25) there to avoid blank windows. So nothing in the design may depend on blur or glass.
- **Not a terminal app, for now.** These are people who would enjoy one, and `hilltop` is already in their terminal. A full one would be a fourth set of screens, without pictures or formatting as you type. Ask the first users.

**Windows.** An ordinary Windows app: its own title bar, Segoe, light and dark, and a tray icon that keeps it listening. A notification opens the right chat even after a restart, because [Wails puts the details in the notification](https://github.com/wailsapp/wails/blob/v3.2.0/v3/pkg/services/notifications/notifications_windows.go#L66). Two things there are broken for a chat app. A notification with [most emoji in it never appears](https://github.com/wailsapp/wails/issues/6637) (open since 1 December), and one can't be taken back after you read the message elsewhere. So `notices_windows.go` shows and removes them itself, and Wails only hears the answers.

- **The way in** is one line in PowerShell or an installer from our site, and Hilltop updates itself. [How that works, and what Windows says about an unsigned one](../../guides/active/windows-releases.md). The first idea was the Microsoft Store. An account is [free](https://blogs.windows.com/windowsdeveloper/2025/09/10/free-developer-registration-for-individual-developers-on-microsoft-store/), Microsoft [signs the app for nothing](https://learn.microsoft.com/en-us/windows/apps/package-and-deploy/code-signing-options), nobody sees a warning, and it updates itself. Invitation links open in the app. The same package carries the `hilltop` command for agents.

**Android.** The iPhone app's layout with Android's manners: the back gesture, Android's share sheet, edge to edge, its own text sizes. Notifications show the real words, grouped by chat, and can be answered in place.

- **Push that says nothing.** Google's push service works the way Apple's does for us. The server sends "New message" and the random number, and the phone fetches and decrypts the rest with the `push wake` command we already have. Google's [new push format](https://firebase.google.com/docs/cloud-messaging/send/v2-api) describes exactly this and allows 20 seconds. It is a preview, and the [older one](https://firebase.google.com/docs/cloud-messaging/android-message-priority) also works, with less time.
- An app may hide at most a quarter of those pushes. Messages you chose not to hear about therefore appear without sound, as on the iPhone. Google sees that a phone was told something, and when.
- The server needs a sender for Google beside the one for Apple, and must accept Google's addresses, which look different. Both are additions. The iPhone's path stays as it is.
- **Can a web view match our iPhone app?** I expect good, not equal. Scrolling and TalkBack should be fine. The risks are formatting as you type with Android keyboards, the back gesture's preview, and how fast it opens from a notification. Compose would do all three well.

**Web.** Skip it. A browser would keep the keys in a page that the server hands out again on every visit. Whoever runs that server could change the page and read the chats, so "the server can't read your chats" would become a promise instead of a fact. Our client also doesn't build for browsers, because its SQLite doesn't. The useful part is small: the join page we have learns to offer the Windows, Linux and Android apps.

## How it is built

```
everywhere/          its own Go module, so Wails never enters the main go.mod
  main.go            windows, tray, notifications, links
  ui/                one set of screens, in TypeScript and Svelte
  android/           our Kotlin shell: push, links, sharing, notifications
      │
internal/meet/embed  the same commands and JSON as every other app
```

- No chat rule is written in TypeScript or Kotlin. If the screens need something the command can't say, the command learns it.
- The app shares its profile with the command, so an agent on the same computer works as it does on a Mac.
- It has its own CI file, version and release. It can fail or fall behind without stopping a Mac or iPhone release.
- If Wails disappoints, the screens and the client are plain web and Go and can move to another shell.

## Stages

Each is useful alone. We can stop after any of them. The next starts only when the maintainer says so.

1. **Talk on Omarchy.** Join from a link, read, write, open and answer threads, get notified, follow the theme. An Arch package given to two or three people. Alongside it, two cheap looks ahead: with the storage fix made, the same build opens on a Windows CI machine, and the message box is tried in Chrome on an Android phone.
   - **Go on if** switching chats takes under 33 ms (the aim in [the delight plan](delight.md)), it runs for a week without a blank or frozen window on both an NVIDIA and another graphics card, an input method for Chinese or Japanese works, and those people choose it over the command.
   - **Stop if** WebKitGTK can't do that after one round of fixes. We have lost one small app, and Linux still has the command.
   - **What we measured, and the choice.** On 24 December, on an Omarchy computer with NVIDIA graphics that was busy with other work, after that one round of fixes. From the key to the new chat on screen:

     | Window | Middle | 95 of 100 | Slowest |
     |---|---|---|---|
     | 1200×900 | 10 to 11 ms | 17 ms | 23 ms |
     | 1920×1080 | 12 ms | 22 ms | 26 ms |
     | 1100×760 at double scale | 15 to 18 ms | 29 to 34 ms | 49 ms |
     | Half of a 6K screen | 25 ms | 48 to 72 ms | 94 ms |
     | All of a 6K screen | 64 to 71 ms | about 120 ms | 153 ms |

     Ordinary windows meet the 33 ms. Very large ones don't, because WebKitGTK paints more slowly the more there is to paint. No window was blank or frozen, and typing Chinese and Japanese works. By the rule above that is a miss. **The maintainer chose to go on with WebKitGTK**, with the speed of very large windows as a known limit. The week of use, another graphics card and the people who choose it are still to come.
2. **All of Hilltop on Linux.** Files, reactions, formatting, Chat Info, accounts. Published on the AUR, with a package for Ubuntu and Debian.
3. **Windows.** The notifier, the tray, files, an installer and updates. Everything Linux has comes along, since the screens are the same. Tried on Windows 11 in a virtual machine. Next, someone with a real computer.
4. **Android's foundation, then a decision.** The Kotlin shell and Google push, with the same screens inside. Try it on a cheap phone and a recent one: swiping and autocorrect with formatting, a thousand messages, the back gesture, TalkBack, the largest text, opening from a notification. **A screen that still falls short after one round is drawn in Compose, and only that one.** The shell, push and client stay either way.
5. **Android for everyone**, through Google Play.

## Stage 2: everything the Mac has

What a person can do in 0.16.0 on a Mac, they can do on Linux. [Using Hilltop](../../guides/active/using-hilltop.md) is the full list, and the Mac app settles any question about words, icons, order or what an action does. A part is finished when its rows are done, by pointer and by keyboard, in light and dark themes and in a narrow tile.

| Part | What it brings | |
|---|---|---|
| **Words** | Formatting as you type and its buttons, links over selected words, pasted code, reactions with an emoji picker, the message menu, **React** and **Reply in Thread** at the bottom right, editing and deleting your own messages, names for links, code that folds and copies, **Ask Agents to Wait** beside Send, “hasn’t seen this yet” under an unread @mention, adding a group agent by typing @ and its name, a thread as wide as you drag it, and how messages move | Built |
| **Files** | Attach, drop and paste, the tray above your words, progress, pictures in the chat and the large view, open, save and drag out, everything shared in a chat, **Mark Up**, and sending a file from the file manager | Built |
| **Chats** | Starting one, the welcome, groups with open, unlisted and direct chats, Browse Chats (`Ctrl+Alt+B`), Group Info, inviting by link or username, letting someone in to only chat, bringing an agent you already have from any of your devices or with a prompt, Chat Info, the menu on a chat or group in the list, a list of only icons, and search through everything said | Built |
| **You** | Settings, your name and icon, light, dark or the system's theme, sounds, accounts and devices, **Open to Invitations** and incoming username invitations in the list, answering from a notification, and starting when you log in | Built |
| **Out** | A package anyone can install, updates, the join page and the guides | Out since 0.16.1, for Ubuntu and Debian and from our own repository for Omarchy and Arch. Next, ask Omarchy to take it into theirs |

Different on purpose:

- **Updates** come from the system's package manager on Arch, so Settings shows the version and says so. On Ubuntu and Debian the package is a file from the website, and Settings says that too.
- **Sharing.** Linux has no share menu. **Open With → Hilltop** in the file manager does the same job.
- **Shortcuts** use Ctrl where the Mac uses ⌘. `Super` stays the system's.

## Keeping parity

Today, one feature costs the client plus Swift screens, much of them shared by Mac and iPhone. This adds **one** more set of screens for three systems. Compose on Android would add a second. That is the real price, and it never ends.

- **Mac and iPhone go first.** A feature ships there when it's ready. It then gets one td issue for `everywhere`, and one table in the docs shows what is missing where. Nobody waits.
- **Aim to be one release behind, not level.** If the table grows for two releases, stop adding platforms until it shrinks.
- **Copied one way, by a script:** the colors in `Theme`, the birds and sky icons drawn in Swift, the sounds, the welcome art and the Tiny Kart samples. The apps are the source.
- **The one rule living in Swift** is how typing becomes formatting (`Typing.swift`, `MessageBlock.swift`). Its cases are in `everywhere/ui/test/writing.json`, and both the Mac app's tests and the TypeScript's read them.
- **May differ on purpose:** window frames, menus, shortcuts, fonts, themes on Omarchy, how a notification looks. **May not:** words, icons, what each action does, the order of things in Chat Info, never losing a draft.

Upkeep is one Wails update a month (they ship [every two weeks](https://github.com/wailsapp/wails/releases)), a look at each system before a release, and yearly Android target changes. Someone has to own a Windows PC, an Omarchy computer and two Android phones.

## Money that needs approval

| | Cost | Needed |
|---|---|---|
| Google push | Free | Stage 4 |
| [Google Play](https://support.google.com/googleplay/android-developer/answer/6112435) | $25 once | Stage 5 |
| Signing for a Windows download outside the Store | [About $10 a month](https://learn.microsoft.com/en-us/windows/apps/package-and-deploy/code-signing-options). Individuals must be in the US or Canada. Warnings still show until the app is known | Only if we want one |
| Test devices we don't have | Depends | Stages 1, 3, 4 |

A new personal Play account must first run a [test with 12 people for 14 days](https://support.google.com/googleplay/android-developer/answer/14151465). From 2027 Google also wants [every Android developer verified](https://support.google.com/android-developer-console/answer/16561738), inside Play or not.

## Other ways

| | For | Against |
|---|---|---|
| Tauri 2 | Older on phones, with community push plugins | A Rust shell around a Go client. Same web views, so the same limits. [Version 3 is in alpha](https://github.com/tauri-apps/tauri/releases) (13 December) |
| Electron | The same browser everywhere, no WebKitGTK | Carries a browser with it, and no Android |
| Flutter | One set of screens that draws itself | A new language, and it feels native nowhere |
| Compose Multiplatform | The best Android app. [1.13](https://github.com/JetBrains/compose-multiplatform/releases) is from 1 December | Brings Java to the desktop, and we found no official word on native Wayland |
| Web first, then wrapped | One address, nothing to install | Gives up the promise about the server |
| Native for each | The best feel | Three more sets of screens, for good |
| Terminal app on Linux | Small, and loved there | Helps nobody on Windows or Android |

## The strongest argument against this

Our design guide says native before novel, and people choose Hilltop because it feels made for their Mac. This makes a second kind of Hilltop that will be good and seldom great, on three web views that each break in their own way, while the Mac and iPhone apps still have a long list. If only one of these systems really matters, a native app for that one would be better and cheaper to keep.

I still recommend it because the first stage is small, tests the weakest part of the desktop plan, and leaves nothing behind in the apps we have.

## Other risks

- **Wails is young and rests on few people.** Two accounts wrote 99 of its last 100 changes. Pin exact versions and wait two weeks before taking a new one.
- **Listening needs a running app** on Linux and Windows. When it's closed completely, messages wait until it opens.
- **Google's new push format may change** before it is final. Keep the older one working.

## What the maintainer must decide

Decided on 24 December:

- **Stage 1** starts after the delight plan's first wave, and is tested on an Omarchy computer with NVIDIA graphics. Threads are part of it.
- **WebKitGTK** stays, though very large windows miss the speed we aimed for. The numbers are under [stage 1](#stages).
- **Android** uses the shared screens, to the highest standard they can reach, so it keeps sharing its code with Linux and Windows. Native screens are the exception, one at a time, where the shared one falls short on a real phone. There is no Android phone to test on yet, so nothing on Android is called finished until there is.

Decided on 25 December: **Windows without the Store**, and without paying for a signature.

Still open:

1. May the server send through Google, which means a Google project tied to someone's account?
2. Who has Android phones to test on?
3. Agree to skip the web?
