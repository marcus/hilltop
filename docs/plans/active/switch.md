# Switching from 0.7.0 to the new Hilltop

The switch is one change that gives the new app and command the real name and deletes the old ones. It was rehearsed from start to finish on 18 December 2026 in a throwaway worktree and not kept. About 110 lines changed in 14 files, and everything else, about 22,000 lines, was deletion.

## What the change does

Nothing here alters how the new app behaves. Review the list below by hand. The rest is deletion.

| | |
|---|---|
| **App** | `mac/Sources/HilltopNext` replaces `mac/Sources/Hilltop`, and the product is called `Hilltop`. `HilltopMeet`, `HilltopInstall`, `HilltopUpdating` and `HilltopUpdate` stay as they are. |
| **Command** | `cmd/hilltop-next` replaces `cmd/hilltop`. |
| **Where chats are kept** | The command's default profile becomes `~/.local/share/hilltop`. 0.7.0 used `~/.local/state/hilltop`, and the new version never opens that folder. Anyone who tried `hilltop-next` moves their own folder if they want to keep it. |
| **Server** | `HILLTOP_SERVER=https://hilltop.opentangle.com` in `version.env`, built into the Mac and Linux commands with `-X …/client.DefaultServer`. |
| **Bundle** | `Info.plist` loses the two entries for `.hilltop` invitation files. The bundle ID `com.opentangle.Hilltop`, the `hilltop:` scheme, the update feed and its signing key are already right and don't change. `hilltop-next:` goes. |
| **Version** | 0.8.0, build 12, in `version.env` and the distribution guide. |
| **Website and README** | `git mv -f README.next.md README.md`, as [its guide](../../guides/active/website.md#the-switch) says. |
| **Build and CI** | `Makefile` and `go-ci.yml` build one command. The two CI steps that run `hilltop demo` check `hilltop chats --json` instead, because the new command has no demo. |
| **Deleted** | The old app, `HilltopCore` and its tests. `cmd/hilltop-clara`, `cmd/hilltop-wake`, `internal/app`, `internal/cli`, `internal/relay`. `mac-next.sh`, `test-local.sh` and the guides that describe 0.7.0. `internal/storage` and `internal/cryptokit` stay, because the new core uses them. |

In the rehearsal the Go tests, `make scenario`, the backup tests and restore rehearsal, the Mac tests, the local Mac package, `mac-test-package`, the Linux package and the new site's preview all passed.

## What someone with 0.7.0 sees

1. They choose **Check for Updates…**, and the signed update replaces the app. Homebrew does the same with **Update Hilltop**.
2. Hilltop opens on the first screen, where they start a chat or open a link. Their name isn't filled in. macOS treats it as the same app and asks about notifications later.
3. Their old chats aren't there. The README and release notes say so. The files stay where they were, in `~/.local/state/hilltop` and `~/Library/Application Support/Hilltop`. The rehearsal checked that the new command leaves the first one unchanged, and the new app uses a different folder from the second.
4. Installing 0.7.0 again by hand brings the old chats back, as long as the old mailbox server is running.

## What is risky

In order of how much it would hurt.

1. **The update feed shares an address with the new server.** If the web server sends `/appcast.xml` to the chat server, or the file is missing for other reasons, nobody with a direct download can update, including to a fix. Put the new server behind `/v1/` first, then fetch `/appcast.xml` before and after and compare.
2. **The real update has not been rehearsed.** Going from an installed 0.7.0 to a signed and notarized 0.8.0 needs the signing identity and Sparkle key. Try it on a spare account or Mac, with a direct download and with Homebrew, before publishing the feed. The release must use the same Sparkle key as 0.7.0.
3. **0.7.0 ignores new links.** Someone who still has it presses **Open in Hilltop** and nothing happens, because it accepts only its own address. The join page's help says to finish step 1, the download. It should also say “Already have Hilltop? Update it first.”
4. **Nobody is told to update.** 0.7.0 checks only when asked. Tell the people who use it, since the two versions can't talk to each other.
5. **Old agents and scripts stop working.** `hilltop` takes different commands now. Most old ones fail with a clear message. `hilltop listen` does not: it starts and waits, but reports nothing from old chats. Stop those agents and give them a new prompt. The separately installed Clara bridge and `hilltop-wake` keep running against old chats until they are removed.
6. **Old friends lose the mailbox.** Deleting the code doesn't turn off `relay.hilltop.opentangle.com`. Leave it running for a few weeks and choose a date to stop it.
7. **Hilltop now stays open when its window closes.** The updater command refuses to run while Hilltop is open and says so. People and agents will meet that more often. Updating from inside the app is unaffected.

Updates only go forward. If 0.8.0 is bad, publish a fixed build with a higher number. 0.7.0 can't be offered as an update.

## Order on the day

1. Run the new server behind `/v1/` with backups, and check `/appcast.xml` still answers.
2. Merge the switch and tag it.
3. Build, sign and notarize the Mac app. Build the Linux command.
4. Try the update from 0.7.0 on a spare account, both ways.
5. Upload the GitHub release, then publish the website and the Homebrew cask.
6. Publish the feed last. That is the moment people can update.
7. Follow the [release checklist](../../../CONTRIBUTING.md#before-a-public-release).
