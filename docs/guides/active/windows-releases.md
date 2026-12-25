# Windows builds, releases and updates

The app for Windows is released by itself, so it can fall behind without holding up the Mac.

## Release

When `main` holds what you want people to have:

```sh
make windows-release
```

It does this:

1. Takes what is on `origin/main` into a separate folder and picks the version.
2. Builds the installer, `Hilltop-Setup-X.Y.Z.exe`, and signs what says that it is the newest. Meanwhile the tests run on GitHub. There, a Windows computer builds the same installer, installs it, opens the app and takes it off again.
3. Publishes: the GitHub release `windows-vX.Y.Z`, `main`, the update, then the website.
4. Asks GitHub and the website for it, the way everyone else does.

Before step 3, a failure leaves nothing public. If it stops during step 3, run `scripts/windows-release.py --resume X.Y.Z`. A published file is never replaced. Fix a bad release with another one.

`scripts/windows-release.py --dry-run` does steps 1 and 2 with your own last commit and without GitHub, in under a minute.

**The version is the Mac's**, as [on Linux](linux-releases.md#release), with a fourth number when that one is already out for Windows.

**The first release** also takes what the README and two guides say about Windows out of its comments. After that, edit those pages as usual, and tell people under **Next** in `CHANGES.md`. Before it, nothing there may name the PowerShell line: the next Mac release would put it on the website, which refuses it. These are the words:

> **Hilltop is on Windows 10 and 11.** Open PowerShell and run `irm https://hilltop.opentangle.com/windows.ps1 | iex`, or download the installer from [hilltop.opentangle.com](https://hilltop.opentangle.com/#windows). It has everything the Mac app has, from marking up pictures to answering in a notification, and it updates itself. It brings the `hilltop` command for your agents.

It needs `makensis` (`brew install makensis`), pnpm, Go, Python, `gh` signed in and the Mac's [settings](distribution.md#settings).

## Updates

Hilltop looks at `newest.json` in the GitHub release `windows`, which stays, when it opens and once a day. The file names the newest version, where its installer is and its SHA-256. It is signed with the Mac's Sparkle key, whose public half the build puts into the app. So whoever can write to GitHub but doesn't have that key can't give anyone a program.

A new installer is downloaded in the background and runs the next time someone quits or chooses **Restart**. `Hilltop-Setup-X.exe /S /OPEN` installs without a window and opens Hilltop. An agent may be listening with the command at that moment, and Windows won't replace a program that runs. The installer gives the old one another name, so the agent carries on with it, and deletes it the next time.

## The installer

Everything is in `everywhere/windows`. `build.sh` builds the app and the command from a Mac or Linux and hands them to `installer.nsi`. It is for one person and never asks for an administrator:

| | |
|---|---|
| `%LOCALAPPDATA%\Programs\Hilltop` | The app, with the command in `bin`. In one folder their names would clash, since Windows doesn't tell `Hilltop.exe` from `hilltop.exe` |
| `%LOCALAPPDATA%\hilltop` | What can be made again: the web view's files, copies that were opened, a downloaded update |
| `%USERPROFILE%\.local\share\hilltop` | The profile with the chats, where the command keeps it on every system. Uninstalling leaves it alone |

It also puts `bin` on the person's path, opens `hilltop:` links in the app and offers Hilltop under **Open with**. Windows 11 has WebView2, which draws the screens. Where it's missing, the installer gets it from Microsoft.

There is one build, for x86-64. Windows 11 on ARM can run those too, and nobody has tried Hilltop there.

## What Windows says about it

The installer isn't signed, because that costs money each month. Downloaded with a browser, it gets a warning in the browser and a second one from SmartScreen when it is opened. A file that PowerShell fetches doesn't carry the mark that causes them, so the one line on the website installs without a question. **Smart App Control**, which some new Windows 11 computers have on, blocks every unsigned program, however it came.

- **[SignPath Foundation](https://signpath.org/)** signs open source programs for nothing. It asks for a project that is already released and used, so apply after the first release. The installer and both programs have to be signed, and each release approved by hand.
- **The Microsoft Store** would sign it too. The maintainer decided against it on 25 December 2026.

## Try it

[`dockur/windows`](https://github.com/dockur/windows) runs Microsoft's own trial of Windows in Docker on a Linux computer with KVM. It turns the administrator prompt off, which no real computer has, so set `EnableLUA` to 1 and restart it before you try installing.

For an update, build two versions with a key of your own in `UPDATE_KEY` and an address of your own in `NEWEST`, install the older one and put the newer one's `newest.json` there.
