# Switching from 0.7.0 to the new Hilltop

The `switch` branch holds the whole change. It gives the new app and command the real name, deletes the old ones and makes Hilltop update itself. It stays unmerged until release day, because the README on main is public and has to describe what people can download.

## What the change does

| | |
|---|---|
| **App** | One app, `mac/Sources/Hilltop`, on `HilltopMeet`. It updates itself through `HilltopUpdating`. |
| **Command** | `cmd/hilltop`. Its chats are in `~/.local/share/hilltop`. 0.7.0 used `~/.local/state/hilltop`, and the new version never opens that folder. Anyone who tried `hilltop-next` moves their own folder if they want to keep it. |
| **Server** | `HILLTOP_SERVER` in `version.env` is built into the Mac and Linux commands. |
| **Bundle** | The bundle ID, the `hilltop:` scheme, the update feed and its signing key are the ones 0.7.0 used. The entries for `.hilltop` invitation files are gone. |
| **Updates** | A daily check in the background, installed when Hilltop quits or with **Restart**. The app does this with Homebrew too, and the cask says `auto_updates true`. The code that ran `brew` from the app is gone. [How it works](../../guides/active/distribution.md#how-updates-work) |
| **Linux** | The command for x86-64 and arm64. |
| **Website and README** | The new ones, in `site/` and `README.md`. The join page tells people with an old Hilltop to update first. |
| **Deleted** | The old app, its Go packages, the Clara bridge, `hilltop-wake`, and the guides and pages for 0.7.0. `internal/storage` and `internal/cryptokit` stay, because the new core uses them. |

## What someone with 0.7.0 sees

1. They choose **Check for Updates…** once, and the signed update replaces the app. With Homebrew, they choose **Update Hilltop** or run `brew upgrade hilltop`.
2. Hilltop opens on the first screen, where they start a chat or open a link. Their name isn't filled in. macOS asks about notifications later.
3. Their old chats aren't there. The files stay where they were, in `~/.local/state/hilltop` and `~/Library/Application Support/Hilltop`.
4. Every update after that happens by itself.

## What is risky

1. **The update feed shares an address with the server.** If `/appcast.xml` ever reaches the chat server or goes missing, nobody can update, including to a fix. Fetch it after every change to the web server.
2. **An update now reaches everyone within about a day.** Nobody presses a button first, so a bad build spreads by itself. Only a higher build number replaces it, and a copy that has already downloaded the bad one installs that first. Try each release before publishing the feed.
3. **0.7.0 ignores new links.** Pressing **Open in Hilltop** there does nothing. The join page says to update first.
4. **Nobody on 0.7.0 is told to update.** It checks only when asked, so tell the people who use it. The two versions can't talk to each other.
5. **Old agents and scripts stop working.** Most old commands fail with a clear message. `hilltop listen` starts and waits, but reports nothing from old chats. Give those agents a new prompt.
6. **Old friends lose the mailbox** when `relay.hilltop.opentangle.com` stops. Leave it running for a few weeks and choose a date.

## Order on the day

1. Check that the server answers on `/v1/`, its backups are current and `/appcast.xml` is the 0.7.0 feed.
2. Follow [Publish](../../guides/active/distribution.md#publish) with the tested files. Tag the head of `switch`, then fast-forward `main` to it. The website and feed go last.
3. Follow the [release checklist](../../../CONTRIBUTING.md#before-a-public-release).
