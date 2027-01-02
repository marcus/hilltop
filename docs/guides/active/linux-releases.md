# Linux builds, releases and updates

The app for Linux is released by itself, so it can fall behind without holding up the Mac.

## Release

When `main` holds what you want people to have:

```sh
make linux-release
```

It does this:

1. Takes what is on `origin/main` into a separate folder and picks the version.
2. Builds a `.deb` for x86-64 and one for arm64, in Ubuntu 24.04 inside Docker, while the tests run on GitHub.
3. Makes the Arch packages from them in a clean Arch and signs those packages and the APT index. Installs the one for this computer on a clean Ubuntu, opens it where nobody sees it and waits until it has drawn something. The picture is `linux.png`.
4. Publishes: the GitHub release `linux-vX.Y.Z`, `main`, the APT and pacman repositories, then the website.
5. Asks GitHub and the website for it, the way everyone else does.

Before step 4, a failure leaves nothing public. If it stops during step 4, run `scripts/linux-release.py --resume X.Y.Z`. A published file is never replaced. Fix a bad release with another one.

`scripts/linux-release.py --dry-run` does steps 1 to 3 with your own last commit and without GitHub. The first one takes about seven minutes on a Mac, and later ones a little over one.

**The version is the Mac's**, from `packaging/macos/version.env`, so that people can compare. If that one is already out for Linux, a fourth number counts on: 0.17.0, 0.17.0.1, 0.17.0.2. It is built from `main`, so it can hold a little more than the Mac's.

**The first release** also takes what the README and two guides say about Linux out of its comments. After that, edit those pages as usual.

If the server on `main` is newer than the one that runs, it stops. Release for the Mac first, which updates the server. The website goes out as `main` has it, so look at [the pages](website.md) first if they changed since the Mac's last release.

## The key

The Arch packages and the APT index are signed with a key of Hilltop's own. Everyone who installed Hilltop on Omarchy or Arch trusts it, so keep a copy: with another key, each of them would have to run the script again. `arch_key` in the [settings](distribution.md#settings) is a command that starts the one after it with the key, in base64, on its standard input. The public half and its fingerprint are in `site/arch.sh`.

A release also needs Docker, pnpm, Go, `gh` signed in and the rest of the settings.

## The packages

Everything is in `everywhere/linux`. `build.sh` builds the app and the command and lays them out. A `.deb` holds that, and `arch/PKGBUILD` takes the same files out of the `.deb`.

**Omarchy and Arch.** `arch/PKGBUILD` takes our built files out of the `.deb`, so installing takes seconds. The packages live in two GitHub releases that stay, `arch-x86_64` and `arch-aarch64`, with the list that pacman reads. A release adds the new package, replaces the list and keeps the package before it. `site/arch.sh` is what people run once, and Hilltop then updates with the system. If GitHub can't be reached, pacman says so and the update has to be run again.

Omarchy writes `/etc/pacman.conf` anew when someone changes its channel. The script leaves a hook that puts Hilltop back.

`everywhere/linux/PKGBUILD` makes a package from your checkout, for trying it. It has the same name, so the next release takes its place. Chats and settings stay.

**Ubuntu 24.04, Debian 13 and newer**, and systems made from them. The .deb installs a link in `/etc/apt/sources.list.d` to `/usr/share/hilltop/hilltop.sources`. The embedded key from `site/arch.sh` applies only to that source. Removing Hilltop takes both away. People who installed 0.22.0 or earlier need to open the new .deb once. After that a normal system upgrade brings the app and command. Hilltop leaves unattended upgrade settings alone.

The flat repository lives in the GitHub release `apt`. Upload both packages before replacing `Packages`, then replace the signed `InRelease` last. Keep the preceding packages for people with an older list. The release rehearsal checks the index with APT on Ubuntu using a local copy. After publication, try `apt update` and `apt policy hilltop` on a fresh install.

Ubuntu lets no program make a sandbox unless a file in `/etc/apparmor.d` names it, and WebKit stops without one. The package brings that file. A container doesn't show this problem. When you change it, try the package on a real Ubuntu or a virtual machine.

**Someone with the `hilltop` command already** has it in `~/.local/bin`, so nothing collides. Their shell finds that older copy first, though. The guide tells them to remove it. A prompt for an agent on the same computer names the app's own copy in full.

## What we left out

- **The AUR** takes no new accounts at the moment. With one, `hilltop-bin` there would be a second way in. Until then a stranger could take that name, or `hilltop`, so don't tell anyone to look there.
- **An AppImage** came to 86 MB against 11 to 12. It opened on Arch. On Ubuntu 24.04 it stops at once, because a single file can't bring what AppArmor asks for without an administrator. It would also freeze WebKit at the day we built it.
- **Flathub** is the one place that would update Hilltop on every system. Its [rules](https://docs.flathub.org/docs/for-app-authors/requirements) want everything built from source without a network, and a manifest and pull request written without AI. Inside its sandbox, agents wouldn't find the `hilltop` command by itself.
- **Fedora** has WebKitGTK 6 as well. An RPM from the same files is a small step when someone asks. Until then, the command works there.
