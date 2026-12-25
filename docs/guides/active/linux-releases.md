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
3. Builds the Arch package from one of them in a clean Arch. Installs the other on a clean Ubuntu, opens it where nobody sees it and waits until it has drawn something. The picture is `linux.png`.
4. Publishes: the GitHub release `linux-vX.Y.Z`, `main`, then the website.
5. Asks the website for it, the way everyone else does.

Before step 4, a failure leaves nothing public. If it stops during step 4, run `scripts/linux-release.py --resume X.Y.Z`. A published file is never replaced. Fix a bad release with another one.

`scripts/linux-release.py --dry-run` does steps 1 to 3 with your own last commit and without GitHub. The first one takes about seven minutes on a Mac, and later ones a little over one.

**The version is the Mac's**, from `packaging/macos/version.env`, so that people can compare. If that one is already out for Linux, a fourth number counts on: 0.17.0, 0.17.0.1, 0.17.0.2. It is built from `main`, so it can hold a little more than the Mac's.

**The first release** also takes what the README and two guides say about Linux out of its comments. After that, edit those pages as usual.

If the server on `main` is newer than the one that runs, it stops. Release for the Mac first, which updates the server. The website goes out as `main` has it, so look at [the pages](website.md) first if they changed since the Mac's last release.

## Before the AUR

The release makes the Arch package and tries it, but doesn't publish it yet, because the AUR needs an account. Reverting the commit “Linux starts without the AUR” brings that step and its words on the pages back. First do this once, on the computer that releases:

1. Make an account at [aur.archlinux.org](https://aur.archlinux.org) and give it a new SSH key: `ssh-keygen -t ed25519 -f ~/.ssh/aur`.
2. Add this to `~/.ssh/config`:

   ```
   Host aur.archlinux.org
     IdentityFile ~/.ssh/aur
     User aur
   ```

3. Run `ssh aur@aur.archlinux.org help` once and compare the fingerprint with the one on the AUR's front page.

The first push makes `hilltop-bin`. A release also needs Docker, pnpm, Go, `gh` signed in and the Mac's [settings](distribution.md#settings).

## The packages

Everything is in `everywhere/linux`. `build.sh` builds the app and the command and lays them out. A `.deb` holds that, and `aur/PKGBUILD` takes the same files out of the `.deb`.

**Arch and Omarchy.** `hilltop-bin` on the AUR ships our built files, which is what `-bin` means there. Installing takes seconds. Building from source would fetch about 80 MB of tools, leave close to 1 GB behind, take a minute on a fast computer and several on a slow one, and do it again for every update. The checksums are in the PKGBUILD, and `make linux-release` is there for anyone who wants to build the same thing. It updates with the system.

`everywhere/linux/PKGBUILD` is another package, `hilltop`, for trying what is in your checkout. Someone who has that one runs `yay -S hilltop-bin` in a terminal and answers **y** when it asks to remove `hilltop`. Chats and settings stay.

**Ubuntu 24.04, Debian 13 and newer**, and systems made from them. Nothing there looks for a newer one, and Settings → Updates says so. WebKit still updates with the system.

Ubuntu lets no program make a sandbox unless a file in `/etc/apparmor.d` names it, and WebKit stops without one. The package brings that file. A container doesn't show this problem. When you change it, try the package on a real Ubuntu or a virtual machine.

**Someone with the `hilltop` command already** has it in `~/.local/bin`, so nothing collides. Their shell finds that older copy first, though. The guide tells them to remove it. A prompt for an agent on the same computer names the app's own copy in full.

## What we left out

- **An AppImage** came to 86 MB against 11 to 12. It opened on Arch. On Ubuntu 24.04 it stops at once, because a single file can't bring what AppArmor asks for without an administrator. It would also freeze WebKit at the day we built it.
- **Flathub** is the one place that would update Hilltop on every system. Its [rules](https://docs.flathub.org/docs/for-app-authors/requirements) want everything built from source without a network, and a manifest and pull request written without AI. Inside its sandbox, agents wouldn't find the `hilltop` command by itself.
- **A package repository for Ubuntu** would bring updates there. It needs a signing key to look after. Do it when enough people use the `.deb`.
- **Fedora** has WebKitGTK 6 as well. An RPM from the same files is a small step when someone asks. Until then, the command works there.
