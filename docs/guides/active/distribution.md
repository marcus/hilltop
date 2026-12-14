# Mac builds and Homebrew installation

Hilltop 0.1.0 packages one Apple silicon application for macOS 14 or later. The app contains its matching Go CLI, needs no compiler on the receiving Mac, and invokes the helper directly. Homebrew installs the app and links that same helper as `hilltop`. There is no in-app updater, background service or separate helper installation.

These commands build private artifacts. They do not install an app, change a tap or publish anything. Release candidates remain private until explicitly approved for distribution. Signing proves the package's origin; it does not change the private pilot's [protocol limits](protocol.md).

## Local build

Use a macOS Apple silicon build host with Xcode command-line tools, Swift supporting the package in `mac/`, Go from `go.mod`, and the system Ruby. Homebrew is needed only for cask validation and installation. The build runs up to two compiler jobs at a time.

```sh
make mac-local
```

The output is `dist/mac-local/Hilltop.app`, a ZIP named `Hilltop-0.1.0-macos-arm64-local-adhoc.zip`, `SHA256SUMS` and a small `package.json`. The helper and app have ad hoc signatures. This build is for private development, is not notarized, and must never be presented as publishable. A downloaded ad hoc build may be refused by Gatekeeper; do not remove quarantine or disable Gatekeeper to make a distribution proof pass.

Outputs must be fresh. To build again, choose another output directory rather than overwriting evidence:

```sh
./scripts/mac-package.sh local --output dist/mac-local-next
```

To stage already built products without any compilation, supply both from the same reviewed source revision:

```sh
./scripts/mac-package.sh local \
  --app-binary /absolute/build/Hilltop \
  --helper-binary /absolute/build/hilltop \
  --output dist/mac-prebuilt
```

The Swift package must expose the executable product `Hilltop` in `mac/`, target macOS 14 or later and use system frameworks only. Packaging installs it at `Contents/MacOS/Hilltop`, with the helper at `Contents/Helpers/hilltop`, under bundle identifier `com.opentangle.Hilltop`. Additional SwiftPM resource bundles or third-party dynamic frameworks require an explicit packaging change before use. There is no development helper override in the packaged bundle.

Only the two executables, Info.plist, original generated icon and signatures enter the app. Debug symbols are stripped from staging copies. Go uses `-trimpath` and omits VCS metadata; Swift remaps checkout paths. Both executables must be arm64 and link only system libraries. A private-path scan rejects common home, volume and temporary build paths. This is a safeguard, not a substitute for reviewing source literals, module names, metadata and release contents for personal or private information.

The icon is original vector artwork in `packaging/macos/draw-icon.js`: two green hills and a gold sun on a warm tile. AppKit renders it without downloads. `scripts/mac-icon.sh NEW_DIRECTORY` produces the 1024-pixel master, all ten standard iconset representations and `Hilltop.icns` using native tools.

## Signed release candidate

Start from a clean, reviewed checkout after the independent gate. Supply `SIGN_IDENTITY` and `NOTARY_PROFILE` through the operator's private environment. The identity must select an available Developer ID Application certificate. The profile must already exist in the operator's notarytool keychain. Never put identity names, account details, team identifiers, profiles or credentials into tracked files or examples.

```sh
# SIGN_IDENTITY and NOTARY_PROFILE are supplied externally.
make mac-release
```

`VERSION` defaults to `0.1.0`; `BUILD_NUMBER` defaults to `1`. A repeated candidate can use a fresh directory and a larger build number:

```sh
BUILD_NUMBER=2 ./scripts/mac-package.sh release --output dist/mac-release-next
```

Release mode signs the embedded helper first, then the application, with hardened runtime and secure timestamps. It verifies the certificate class and signatures, submits a private ZIP with `notarytool --wait`, requires `Accepted`, staples and validates the app's ticket, and assesses it with Gatekeeper. It then makes the final ZIP from the stapled app, extracts that ZIP, verifies signatures, ticket and Gatekeeper again, and writes its SHA-256 digest. No signing entitlements or exceptions are granted. A failed step produces no completed output directory. Consult notarytool history privately if submission fails; no private notary report enters the artifact.

`dist/mac-release/` contains the stapled app, `Hilltop-0.1.0-macos-arm64.zip`, `SHA256SUMS` and `package.json`. The script never uploads it anywhere except the explicitly requested Apple notarization submission. It does not create a release, update a tap or publish a download. Confirm current credentials, signing authority and network access before running release mode.

## Generate a digest-pinned cask

The generator requires the exact ZIP and its adjacent `package.json`. The cask token is `hilltop`, the version comes from the package, and the SHA-256 is calculated from the final ZIP. Supply the intended project homepage explicitly; the example domain below is a placeholder, not a published Hilltop site.

For a private file URL, with either a local build or a signed candidate:

```sh
make mac-cask \
  ARCHIVE="$PWD/dist/mac-local/Hilltop-0.1.0-macos-arm64-local-adhoc.zip" \
  HOMEPAGE=https://example.org/hilltop/
```

This writes `dist/cask/hilltop.rb`. Its file URL includes a local path, so keep the generated cask private and untracked. The generator refuses an existing output; use `--output ANOTHER_DIRECTORY/hilltop.rb` when generating another cask. `dist/` and SwiftPM build outputs are ignored.

For a future explicitly approved immutable HTTPS download:

```sh
./scripts/mac-cask.sh \
  --archive dist/mac-release/Hilltop-0.1.0-macos-arm64.zip \
  --homepage https://example.org/hilltop/ \
  --url https://example.org/releases/0.1.0/Hilltop-0.1.0-macos-arm64.zip \
  --output dist/https-cask/hilltop.rb
```

HTTPS generation requires release metadata and a versioned ZIP URL with the exact archive filename. URLs cannot contain credentials, queries or fragments. Never overwrite a published archive or use a moving `latest` URL. The SHA-256 still pins the exact bytes. Generating a cask does not publish the archive or prove the remote URL exists. Verify the remote download and digest separately when publication is authorized.

The cask uses `app "Hilltop.app"` and `binary "#{appdir}/Hilltop.app/Contents/Helpers/hilltop"`, with arm64 and macOS Sonoma minimum requirements. A custom `--appdir` is respected. It has no install scripts, launch agents, auto-updater, uninstall hooks or data-deleting `zap` actions. See the current [Homebrew Cask Cookbook](https://docs.brew.sh/Cask-Cookbook) and Apple's [notarization guidance](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution).

## Offline packaging check

This check never compiles, executes the supplied fixture, installs an app or contacts Apple. Supply an existing macOS arm64 executable with remapped build paths. A previously built Hilltop CLI is suitable; it serves only as inert staging input for both executable slots.

```sh
MAC_TEST_BINARY=/absolute/build/hilltop make mac-test-package
```

It creates and removes private temporary output, builds the native icon, signs staging copies ad hoc, verifies the ZIP round trip, digest and metadata, and exercises important refusals. Homebrew's content parser validates file and synthetic HTTPS casks offline, including a custom application directory. The HTTPS fixture tests generation only; it is not a notarization proof. The final line is structured JSON. Actual Swift/Go builds, app launch, Developer ID signing, notarization and installation remain separate integration checks.

## Private local-tap smoke proof

An operator performs these steps after integration. Homebrew 7 requires a named tap for `info` and installation; passing a loose Ruby path is no longer supported. Do not change a public tap. Before proceeding, check for an existing Hilltop cask, formula, app or executable at the Homebrew destination. If any exist there, use a separate Homebrew installation. A standalone CLI elsewhere on PATH can shadow the Homebrew command. The steps below check the Homebrew binary directly. Never use `--force`, overwrite an existing link or remove an existing app to make the test pass.

Create a fresh proof directory and generate the private file-URL cask above. A signed candidate is required for the full Gatekeeper installation proof. The local ad hoc package proves staging only.

```sh
proof=$(mktemp -d)
mkdir "$proof/Applications"
export HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_ANALYTICS=1
export HOMEBREW_CACHE="$proof/cache"
brew tap-new --no-git local/hilltop-proof
tap=$(brew --repository local/hilltop-proof)
mkdir -p "$tap/Casks"
cp dist/cask/hilltop.rb "$tap/Casks/hilltop.rb"
brew info --json=v2 --cask local/hilltop-proof/hilltop
brew install --cask --appdir="$proof/Applications" local/hilltop-proof/hilltop

test "$(readlink "$(brew --prefix)/bin/hilltop")" = \
  "$proof/Applications/Hilltop.app/Contents/Helpers/hilltop"
codesign --verify --deep --strict "$proof/Applications/Hilltop.app"
xcrun stapler validate "$proof/Applications/Hilltop.app"
spctl --assess --type execute "$proof/Applications/Hilltop.app"
"$(brew --prefix)/bin/hilltop" --state "$proof/state" profile --json
"$(brew --prefix)/bin/hilltop" --state "$proof/state" demo --json > "$proof/demo.json"
open -n "$proof/Applications/Hilltop.app" --args --state "$proof/state"
```

Check that the fresh inbox offers the local example, the example can receive a sample human reply, and returning to the inbox works. Confirm that app and linked CLI see the same isolated conversation using the [quick start](quickstart.md). Keep invitations and comparison words private; never attach them to proof logs.

For a same-version candidate replacement, generate another file cask from the new ZIP into a fresh output directory, copy it over this proof tap's `Casks/hilltop.rb`, then run `brew reinstall --cask --appdir="$proof/Applications" local/hilltop-proof/hilltop`. Verify the new digest, app signatures and exact helper link again. For a future version, rebuild with the new `VERSION`, generate its pinned cask and use `brew upgrade --cask local/hilltop-proof/hilltop` after updating the private tap. Quit the app before either operation. Never repoint an existing version's HTTPS archive to different bytes.

After quitting the proof app:

```sh
brew uninstall --cask local/hilltop-proof/hilltop
test ! -e "$proof/Applications/Hilltop.app"
test ! -L "$(brew --prefix)/bin/hilltop"
brew untap local/hilltop-proof
rm -rf "$proof"
```

Uninstall removes the app and helper link, preserving conversation data. Delete only the dedicated proof directory above. A normal user's state remains available after reinstall; removal of conversation history is a separate, deliberate operation. Retain only redacted outcomes, revision, checksums and pass/fail results as evidence.
