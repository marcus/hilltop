# Mac builds, releases and updates

Hilltop supports Apple silicon and macOS 14 or later. The app contains its matching command.

The apps for [Linux](linux-releases.md), [Windows](windows-releases.md) and [Android](android-releases.md) have their own releases.

## All platforms

`make release-all-dry-run V=minor` rehearses the next minor release from the last local commit. It builds, signs and checks the apps, including notarization on Mac, without publishing or uploading to TestFlight. The other apps build from the Mac rehearsal commit, so they see the proposed version. The iPhone rehearsal has its own folder, `iphone-dry`.

When a public release is approved, `make release-all V=minor` publishes the Mac and server first. Omit `V` for a patch. A failure there stops the run because the other apps depend on that server and version. Next come Linux, Windows, Android and the usual [TestFlight build](iphone.md#testflight). Each uses its own release command in turn so that two never publish the website at once. A failure in one of these leaves the others free to finish. This command does not submit to the App Store or Google Play.

Progress goes to standard error. Standard output is one JSON object with a result for each attempted platform. The command exits with an error if any failed.

- If a result includes `resume`, run that command to finish publishing the same build. After finishing a stopped Mac release, run `make release-all ONLY="linux windows android testflight"`.
- To retry a failed build, name just the apps you need, for example `make release-all ONLY="windows android"`. This builds from the current Mac version and leaves completed platforms alone. An empty `ONLY` stops before any build starts. Once a newer version of an app has landed, its older releases can no longer replace its update feed.

## Release

Add a line under **Next** in [CHANGES.md](../../../CHANGES.md) with each change someone would notice. When `main` holds what you want people to have:

```sh
make release
```

That makes the next patch version. `make release V=minor` or `V=0.9.0` picks another. It takes about as long as the tests on GitHub, and does this:

1. Takes what is on `origin/main` into a separate folder, so your checkout and anyone else’s work stay as they are.
2. Raises the version and build, and gives **Next** its version in `CHANGES.md`, the README, the website and the release notes.
3. Builds, signs and notarizes the app and builds the Linux commands while the tests run on GitHub. It opens the finished app out of sight and holds a whole meeting with the command inside it.
4. Publishes: the server if its code changed, the GitHub release, `main`, Homebrew, then the website. The website carries the update feed, so people get the update last, when everything it points to is there.
5. Fetches the feed and the download the way everyone else does, and checks both signatures.

Before step 4, a failure leaves nothing public. If it stops during step 4, run `scripts/release.py --resume X.Y.Z`. Each step looks at what is already there and does only the rest. A published file is never replaced. Fix a bad release with another one.

`scripts/release.py --dry-run` does steps 1 to 3 with your own last commit and without GitHub. Use it to try a signed build, for example when a change touches updates or packaging. The result is in the folder it prints.

### Settings

The names of keys and the commands that reach your own server stay out of this repository, in `~/.config/hilltop/release.json`:

| Setting | |
|---|---|
| `work_dir` | Where builds go. The last two releases are kept. |
| `sign_identity`, `notary_profile`, `sparkle_key_account` | The names from [Before the first signed release](#before-the-first-signed-release). |
| `publish_site` | A command that takes a folder and a name, puts that folder online and checks it. |
| `arch_key` | Only for [the Linux app](linux-releases.md#the-key). A command that starts the one after it with the signing key, in base64, on its standard input. |
| `android_key`, `android_sha256` | Only for [the Android app](android-releases.md#the-key). `android_key` is a command that starts the one after it with the signing key and certificate, in base64, on its standard input. `android_sha256` is the certificate SHA-256 fingerprint (or a list of them) for `/.well-known/assetlinks.json`. |
| `server_revision`, `deploy_server` | Optional. One prints the commit the server runs. The other takes a Linux command and a commit, and goes back to the old one if the new one doesn’t answer. |

Commands are lists, such as `["python3", "/path/to/publish.py"]`. It also needs `gh` signed in and a way to push to this repository and the tap.

## How updates work

Hilltop uses [Sparkle](https://sparkle-project.org). It reads `https://hilltop.opentangle.com/appcast.xml` once a day, downloads a newer version in the background and installs it when Hilltop quits. When one is ready, the app offers a restart under the list of chats and in its menu. Nobody is asked anything on first launch, and there is no setting. An administrator who wants it off can run `defaults write com.opentangle.Hilltop SUEnableAutomaticChecks -bool false`.

These stay as strict as they were in 0.7.0:

- The feed must carry a valid signature from Hilltop's key (`SURequireSignedFeed`). A feed that fails this is ignored. If it keeps failing for weeks, Sparkle offers the update and leaves the choice to the person, so that a lost feed signature can't strand everyone. The next check still applies.
- Every download must carry a valid signature from the same key, checked before it is opened (`SUVerifyUpdateBeforeExtraction`). There is no exception.
- The new app's own code signature must be intact, and a lower version is refused.

Sparkle sends no system profile.

**Homebrew.** The app updates itself there too, and the cask says so with `auto_updates true`. Homebrew 7 compares the app that is really installed, so `brew upgrade` leaves a newer one alone and still updates an older one. `brew upgrade hilltop` works on older versions of Homebrew. Publish the cask and the feed together so that both offer the same build.

**Without permission to write.** If Hilltop belongs to another account on the Mac, **Restart** opens Sparkle's window and macOS asks for an administrator.

**A bad release.** Publish a fix with a higher build number at once. A copy that has already downloaded the bad one installs it the next time it quits, then finds the fix at its next daily check.

**From 0.7.0.** That version looks only when someone chooses **Check for Updates…**. Updates only go forward, so a bad release is fixed by a higher build number.

From a command line, `Hilltop.app/Contents/MacOS/HilltopUpdate status` says whether this copy updates itself, and `update` opens Hilltop and checks. Both print one JSON object. `update` refuses while Hilltop is open, because the open app does it already.

## Build without signing

```sh
./scripts/mac-sparkle.sh dist/sparkle-tools
make mac-local
```

Use Xcode, Go from `go.mod` and system Ruby. Sparkle is pinned to **2.11.0**. `mac/Package.resolved` pins its source, and `version.env` the checksum of its tools. The first command downloads those into a new folder and checks them. A local package has an ad hoc signature and never updates itself. It isn't for giving to others.

The package has the share extension in `Contents/PlugIns` when `HILLTOP_SHARE` in `version.env` says `mac`. It needs no profile from Apple. Take the word out to release without it.

`mac-package.sh` also accepts programs that are already built, with `--app-binary`, `--helper-binary`, `--updater-binary`, `--sparkle-framework` and, if you want it, `--share-binary`. It refuses anything that isn't arm64, needs a newer macOS than 14.0, links an unexpected library or contains a path from the build computer.

Both packages build in the server from `HILLTOP_SERVER` in `version.env`. A plain `go build` has none.

## Before the first signed release

The operator does this once, in private. Nobody else makes a key or borrows one.

1. Get a Developer ID Application certificate, and store notarytool credentials in the Keychain. Their names go in `SIGN_IDENTITY` and `NOTARY_PROFILE`.
2. Choose a Sparkle Keychain account only for Hilltop and put its name in `SPARKLE_KEY_ACCOUNT`. Run `bin/generate_keys --account "$SPARKLE_KEY_ACCOUNT"` once and back the key up. Never use the default `ed25519` account or another app's.
3. Read the public half with `bin/generate_keys --account "$SPARKLE_KEY_ACCOUNT" -p` into `SPARKLE_PUBLIC_KEY`.

Every released version has used the same key. An installed Hilltop accepts updates from no other.

## The parts of a release

`scripts/release.py` runs these. Each one also works alone and changes nothing outside this computer.

- `make mac-release` signs everything inside out with the hardened runtime, has Apple notarize it, staples it and checks it with Gatekeeper, then does the same with the app from the finished ZIP. It writes `SHA256SUMS`.
- `linux-package.sh` makes one command for x86-64 and one for arm64, each with a `.sha256` file.
- `mac-appcast.sh` checks the pinned tools, the ZIP and that the key matches the one in the app. It signs the feed and the download, verifies both signatures, and makes the feed point at that exact file on GitHub. Never edit the feed afterwards.
- `mac-cask.sh` writes the cask with the ZIP's checksum.
- `site.mjs release` builds the [website](website.md) with that feed.

When a change touches updating itself, also try an update from the released version on a spare Mac or a virtual machine, and a wrong signature being refused.

## Checks

`make mac-test-updates SPARKLE_TOOLS=dist/sparkle-tools` checks the pinned framework, the update settings above and the cask. It uses no keys and no network, and runs in CI.

`mac-test-package.sh` packages an existing program without running it, and checks the result, the cask and the refusals:

```sh
MAC_TEST_BINARY=build/hilltop \
MAC_TEST_SPARKLE_FRAMEWORK=dist/sparkle-tools/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework \
make mac-test-package
```

References: [Sparkle's settings](https://sparkle-project.org/documentation/customization/), [publishing with Sparkle](https://sparkle-project.org/documentation/publishing/), [Cask Cookbook](https://docs.brew.sh/Cask-Cookbook), [Apple notarization](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution).
