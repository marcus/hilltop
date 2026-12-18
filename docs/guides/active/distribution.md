# Mac builds, releases and updates

Hilltop 0.8.0 (build 12) supports Apple silicon and macOS 14 or later. The app contains its matching command. Change `packaging/macos/version.env` for the next release, and raise the build number every time, because updates compare that.

The scripts here prepare files on this computer. None of them installs, uploads, tags, or changes a tap, a website or a feed.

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

`mac-package.sh` also accepts programs that are already built, with `--app-binary`, `--helper-binary`, `--updater-binary` and `--sparkle-framework`. It refuses anything that isn't arm64, needs a newer macOS than 14.0, links an unexpected library or contains a path from the build computer.

Both packages build in the server from `HILLTOP_SERVER` in `version.env`. A plain `go build` has none.

## Before the first signed release

The operator does this once, in private. Nobody else makes a key or borrows one.

1. Get a Developer ID Application certificate, and store notarytool credentials in the Keychain. Their names go in `SIGN_IDENTITY` and `NOTARY_PROFILE`.
2. Choose a Sparkle Keychain account only for Hilltop and put its name in `SPARKLE_KEY_ACCOUNT`. Run `bin/generate_keys --account "$SPARKLE_KEY_ACCOUNT"` once and back the key up. Never use the default `ed25519` account or another app's.
3. Read the public half with `bin/generate_keys --account "$SPARKLE_KEY_ACCOUNT" -p` into `SPARKLE_PUBLIC_KEY`.

Every released version has used the same key. An installed Hilltop accepts updates from no other.

## Prepare a release

From a clean, reviewed checkout, with those four set:

```sh
make mac-release
./scripts/linux-package.sh
./scripts/mac-appcast.sh \
  --archive dist/mac-release/Hilltop-0.8.0-macos-arm64.zip \
  --tools dist/sparkle-tools \
  --output dist/feed-candidate
./scripts/mac-cask.sh \
  --archive dist/mac-release/Hilltop-0.8.0-macos-arm64.zip \
  --homepage https://hilltop.opentangle.com/ \
  --url https://github.com/marcus/hilltop/releases/download/v0.8.0/Hilltop-0.8.0-macos-arm64.zip \
  --output dist/cask/hilltop.rb
node scripts/site.mjs release dist/site-live dist/feed-candidate/appcast.xml
```

- `make mac-release` signs everything inside out with the hardened runtime, has Apple notarize it, staples it and checks it with Gatekeeper, then does the same with the app from the finished ZIP. It writes `SHA256SUMS`.
- `linux-package.sh` makes one command for x86-64 and one for arm64, each with a `.sha256` file.
- `mac-appcast.sh` checks the pinned tools, the ZIP and that the key matches the one in the app. It signs the feed and the download, verifies both signatures, and makes the feed point at that exact file on GitHub. Never edit the feed afterwards.
- `mac-cask.sh` writes the cask with the ZIP's checksum.

Try the result before publishing, on a spare Mac or a virtual machine: an update from the released version, a restart into it, and a wrong signature being refused.

## Publish

1. Tag the release commit and create the GitHub release with the Mac ZIP, `SHA256SUMS`, and both Linux commands with their checksums. Download them again and compare.
2. Put that commit on `main`, because the README and website link to the release and the guides.
3. Put the cask in `marcus/homebrew-tap` as `Casks/hilltop.rb`.
4. Publish the [website](website.md). It includes the feed, so this is the moment people get the update.
5. Fetch the feed and the ZIP from their public addresses and verify both signatures.

The README, website, feed and cask must all name the same ZIP. Never replace a published file.

## Checks

`make mac-test-updates SPARKLE_TOOLS=dist/sparkle-tools` checks the pinned framework, the update settings above and the cask. It uses no keys and no network, and runs in CI.

`mac-test-package.sh` packages an existing program without running it, and checks the result, the cask and the refusals:

```sh
MAC_TEST_BINARY=build/hilltop \
MAC_TEST_SPARKLE_FRAMEWORK=dist/sparkle-tools/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework \
make mac-test-package
```

References: [Sparkle's settings](https://sparkle-project.org/documentation/customization/), [publishing with Sparkle](https://sparkle-project.org/documentation/publishing/), [Cask Cookbook](https://docs.brew.sh/Cask-Cookbook), [Apple notarization](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution).
