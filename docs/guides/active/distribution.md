# Mac builds and updates

Hilltop 0.6.0 (build 9) supports Apple silicon and macOS 14 or later. The app contains its matching CLI and updater command. Change `packaging/macos/version.env` for the next release; `VERSION` and `BUILD_NUMBER` may override those defaults for a candidate. Increase the build number for every published update.

The one **Hilltop → Check for Updates…** menu entry chooses the installation channel. A direct download uses Sparkle's signed update window. A Homebrew installation offers **Update Hilltop**, shows progress, then **Restart Hilltop**. An unreadable Homebrew receipt, missing brew, unfamiliar installation owner or unsupported location produces a repair message. It never falls back to Sparkle for that installation.

For every release, follow the [public documentation checklist](../../../CONTRIBUTING.md#before-a-public-release) and build the [website](website.md) with the same version.

These scripts prepare private artifacts. They do not install, push, upload a GitHub release, change a tap, publish a website or change DNS. Developer ID signing and notarization are explicit release-operator actions. Keep candidates private until the independent review and cross-network pairing gate pass.

## Update behavior and command access

Homebrew detection reads the standard `/opt/homebrew` and `/usr/local` Caskroom receipts, including `.metadata/config.json`. The receipt's effective application directory must resolve to the running app. This supports custom `--appdir` installations and distinguishes a separate direct copy. An ambiguous receipt blocks updates. The cask also sets a non-sealed `com.opentangle.Hilltop.install-channel` extended attribute on the staged app before each installation and upgrade. Any marked app with a missing receipt or unsupported Homebrew prefix refuses Sparkle and offers repair. This works without changing the signed archive. Custom Homebrew prefixes are deliberately unsupported for in-app upgrades.

The app runs a known brew launcher after checking its owner and writable permissions, including its resolved target and parent directories. The usual admin-writable Homebrew bin directory is supported. Only the owner may write the executable. The updater requires the app to belong to the current, non-root user and the application folder to be writable. It never elevates privileges, reads PATH to choose a launcher or accepts a command, cask token or update URL from a user.

A check refreshes only the Hilltop tap using `/usr/bin/git`: a fixed HTTPS fetch from `https://github.com/marcus/homebrew-tap.git`, followed by a fast-forward-only merge. Hooks, filesystem-monitor commands, credential helpers and terminal prompts are disabled. A divergent, missing or broken tap stops the check with a repair message. It never resets local tap work or updates other taps. Then it runs:

```text
brew info --json=v2 --cask marcus/tap/hilltop
brew upgrade --cask --appdir=CONFIRMED_APPLICATION_DIRECTORY marcus/tap/hilltop
```

Only an installed, unpinned `hilltop` from `marcus/tap` with an available update can reach the second command. The service rechecks before updating. Each argument is passed directly, without a shell. The environment disables Homebrew automatic catalog updates, analytics and install cleanup and drops inherited brew options. Checks have a 60-second process limit; upgrades have a 15-minute limit. A private child process group bounds cleanup, including subprocesses. Errors omit raw command output and private paths.

Before replacing the app, Hilltop requires saved drafts, no active send or sync, and no open invitation or unfinished example. It pauses automatic sync during replacement and blocks quitting during the Homebrew action. A failed upgrade resumes sync. A successful upgrade leaves the app open until **Restart Hilltop** is chosen. Restart saves drafts again. Sparkle also checks the installation channel before checking and before permitting replacement; it postpones installation when the app cannot safely finish, offering **Continue Update**.

Agents use the same service:

```sh
Hilltop.app/Contents/MacOS/HilltopUpdate status
Hilltop.app/Contents/MacOS/HilltopUpdate update
```

Both return one JSON object with `channel`, `state`, `message` and optional `version`; errors exit nonzero. `status` refreshes only the Hilltop tap for a managed installation; `update` runs the scoped upgrade when Hilltop is closed. When Hilltop is running, it returns `app_running`, so it cannot bypass draft safety. For a direct installation, `update` opens Hilltop with the fixed `--check-for-updates` argument and returns `opened_direct_updater`. Sparkle owns download consent, signed installation and relaunch in that native window. This deliberate surface difference preserves Sparkle's confirmation and error presentation rather than adding an unattended installer. `status` never starts Sparkle or opens a window.

## Build inputs and offline development

Use Xcode, the Swift version required by `mac/Package.swift`, Go from `go.mod` and system Ruby. Compiler limits are two jobs. Builds disable SwiftPM Keychain and netrc access. No signing identities or Sparkle private keys are needed for development.

Sparkle is pinned to upstream release **2.11.0**, revision `bef2743ccad93e1c04e70c44cd80252d90d2637f`. Its SwiftPM archive SHA-256 is `f5328479d1cc4474e22ee872b4bba05f1db736490aedf9edfa50cf07f98a6c15`. `mac/Package.resolved` pins the source revision; the upstream manifest pins the binary checksum. The same checksum is used by the explicit tool download:

```sh
./scripts/mac-sparkle.sh dist/sparkle-tools
make mac-local
```

The fetch creates a fresh directory and verifies the archive before extraction. It neither generates keys nor contacts the Keychain. A local package has ad hoc signatures and updates disabled. It is private developer material, not a Gatekeeper distribution. Do not disable Gatekeeper or remove quarantine to make a downloaded development build pass.

For an offline build, use cached SwiftPM dependencies or stage matching prebuilt products from the same reviewed source revision. Nothing compiles or downloads in this route:

```sh
./scripts/mac-package.sh local \
  --app-binary build/app/Hilltop \
  --helper-binary build/helper/hilltop \
  --updater-binary build/updater/HilltopUpdate \
  --sparkle-framework dist/sparkle-tools/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework \
  --output dist/mac-prebuilt
```

All three executables must be arm64, target macOS no newer than 14.0 and have checkout paths remapped. Swift compilation uses `-debug-prefix-map` and `-file-prefix-map`; Go uses `-trimpath` and omits VCS metadata. Packaging strips staging copies and rejects private build paths and unexpected dynamic libraries. Sparkle is the only permitted third-party framework. Its full contents and symlinks must match the checksum-pinned upstream distribution before signing. The framework and tools manifests under `packaging/macos/` are derived from that distribution; regenerate them only when deliberately updating the pin.

The bundle preserves the registered `.hilltop` invitation type. It contains the helper in `Contents/Helpers`, `HilltopUpdate` beside the app executable, the framework in `Contents/Frameworks`, and original icon resources. The app's runtime search path includes `@executable_path/../Frameworks`. The upstream Sparkle license is tracked as `packaging/macos/Sparkle-LICENSE` and copied into `Contents/Resources`. Preserve the framework's own license notices too. The Mac icon uses the Clearing artwork in `site/icon.svg` with an 80-pixel inset on a 1024-pixel canvas.

## Release operator setup

The release operator must do these steps privately. Builders must not generate a key, borrow another app's key or supply an actual signing identity.

1. Obtain a Developer ID Application certificate and private signing key through the operator's Apple Developer account. Prepare a notarytool Keychain profile using the operator's own authorized credentials. Supply `SIGN_IDENTITY` and `NOTARY_PROFILE` externally; never commit names, identifiers, passwords or profiles.
2. Choose a unique, Hilltop-only Sparkle Keychain account label and keep it in the private `SPARKLE_KEY_ACCOUNT` environment variable. Run the pinned `bin/generate_keys --account "$SPARKLE_KEY_ACCOUNT"` once. Back up its private key securely using Sparkle's documented export procedure. Do not use the default `ed25519` account or another product's account.
3. Read only that account's public part using `bin/generate_keys --account "$SPARKLE_KEY_ACCOUNT" -p`. Supply the resulting 32-byte base64 public key as `SPARKLE_PUBLIC_KEY` to packaging. Share only this public part with builders if a tracked key is later desired. The script injects `SUPublicEDKey`; no placeholder or private key is checked in.
4. Keep this account explicit on **every** `generate_keys`, `generate_appcast` and `sign_update` invocation, including verification. `mac-appcast.sh` requires the account and public key and verifies that they match. It refuses the default account.

The first distributable version must already contain the correct public key, `SUFeedURL=https://hilltop.opentangle.com/appcast.xml`, signed-feed enforcement and signature verification before extraction. Automatic checking, automatic installation and system profiling are off. A cask installation never starts a Sparkle controller, regardless of saved Sparkle preferences.

## Signed release and appcast preparation

From a clean, independently reviewed checkout, with the operator's environment supplied:

```sh
make mac-release
# The same prebuilt flags are supported by mac-package.sh release.
./scripts/mac-appcast.sh \
  --archive dist/mac-release/Hilltop-0.6.0-macos-arm64.zip \
  --tools dist/sparkle-tools \
  --output dist/feed-candidate
```

Packaging signs every nested Mach-O and Sparkle bundle inside-out, then the updater command, helper and application, using hardened runtime and secure timestamps. It verifies strict signatures and the Developer ID certificate requirement, submits a private ZIP through `notarytool --wait`, requires `Accepted`, staples and validates the app and assesses it with Gatekeeper. It creates the final ZIP from the stapled app, extracts it and repeats verification. No entitlements or signing exceptions are granted. A failure leaves no completed output directory. No notary report or operator identity enters the artifact metadata.

The publisher script verifies the pinned tools and framework, release metadata, final ZIP digest, embedded public key, signed-feed requirement, app signature, staple and Gatekeeper assessment. It invokes `generate_appcast` with the explicit account and `--maximum-deltas 0`, then verifies both the signed feed and the archive's EdDSA enclosure signature with `sign_update --account … --verify`. The enclosure length must match the ZIP and its URL must be exactly:

```text
https://github.com/marcus/hilltop/releases/download/v0.6.0/Hilltop-0.6.0-macos-arm64.zip
```

It prepares only `appcast.xml`; it never uploads. Keep a private copy of earlier feed candidates for rollback diagnosis. This initial publisher emits one full update and no delta or externally hosted release-note files. It intentionally replaces the feed with the current reviewed full release, suitable for every earlier supported build. Never edit a signed feed after generation.

After the cross-network and review gates, publish that exact ZIP as an immutable GitHub release asset, verify the downloaded bytes against `SHA256SUMS`, and publish the already verified feed at `https://hilltop.opentangle.com/appcast.xml`. The direct website link, appcast and cask must all refer to the same versioned ZIP. Do not publish an archive first and later overwrite its bytes. Verify HTTPS, enclosure downloads and signatures from the public URLs as a separate authorized publication proof.

## Homebrew cask preparation

Generate the digest-pinned cask from the final release package:

```sh
./scripts/mac-cask.sh \
  --archive dist/mac-release/Hilltop-0.6.0-macos-arm64.zip \
  --homepage https://hilltop.opentangle.com/ \
  --url https://github.com/marcus/hilltop/releases/download/v0.6.0/Hilltop-0.6.0-macos-arm64.zip \
  --output dist/cask/hilltop.rb
```

A private file cask can omit `--url`; keep its generated local paths untracked. HTTPS generation requires publishable release metadata and a versioned URL. The cask uses `app "Hilltop.app"` and `binary "#{appdir}/Hilltop.app/Contents/Helpers/hilltop"`, with arm64 and Sonoma requirements. Its only preflight action writes the fixed Homebrew channel marker to the staged app with no elevation. It has no launch agents or data-deleting uninstall actions. A custom appdir is respected. Generating a cask does not change a tap or prove a remote URL exists. Publishing it to `marcus/tap` remains a separate authorized operation.

## Verification

`swift test --package-path mac --disable-keychain --disable-netrc -j 2 --filter UpdateTests` runs synthetic install-channel and mock-runner journeys. It never invokes brew, git fetch, a real upgrade, Sparkle or a Keychain. Coverage includes custom appdir, corrupt/missing receipts, missing brew, separate direct copies, unavailable developer builds, fixed scope, failed tap refresh, pinned/current/wrong-tap refusals, recheck before mutation and private-error redaction.

`make mac-test-updates SPARKLE_TOOLS=dist/sparkle-tools` checks the pinned framework, tamper refusal, generated cask marker and custom appdir, publisher missing-key refusal and moving-URL refusal. It uses inert fixture bytes and a recording Ruby DSL, with no signing, keys, UI, network or brew invocation.

The packaging smoke script is an operator-run, offline ad hoc staging proof, separate from production signing:

```sh
MAC_TEST_BINARY=build/helper/hilltop \
MAC_TEST_SPARKLE_FRAMEWORK=dist/sparkle-tools/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework \
make mac-test-package
```

It never executes the inert input, compiles, installs or contacts Apple. It verifies the framework pin, license, disabled developer updates, bundle and ZIP, digest, permissions, cask parsing and refusals in disposable output. The operator still needs a private native acceptance pass for direct Sparkle consent/errors/postponed drafts/relaunch and managed-cask progress/failure/relaunch using disposable fixtures. Developer ID signing, notarization, public feed verification and actual installation/update are separate operator gates. No production signing or actual upgrade is claimed by the mock tests.

References: [Sparkle setup](https://sparkle-project.org/documentation/), [publishing](https://sparkle-project.org/documentation/publishing/), [configuration](https://sparkle-project.org/documentation/customization/), [upstream pinned manifest](https://github.com/sparkle-project/Sparkle/blob/2.11.0/Package.swift), [Homebrew command reference](https://docs.brew.sh/Manpage), [Cask Cookbook](https://docs.brew.sh/Cask-Cookbook), [Apple notarization](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution).


## Linux guest

Run `./scripts/linux-package.sh` to stage the standalone x86-64 executable and its companion .sha256 file in a new dist/linux-release directory. Publish both on the same release as the Mac package. Leave the Mac SHA256SUMS file unchanged. Verify both downloads against the staged files and run the [guest check](linux.md) from Linux before switching the site.
