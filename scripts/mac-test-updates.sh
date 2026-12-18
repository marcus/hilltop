#!/bin/bash
# Offline updater packaging contracts. Only private disposable fixture files change.
# No compilation, signing, keys, UI, brew invocation, install or network operations.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd -P)
[[ $# == 1 && -d "$1" ]] || { echo 'usage: mac-test-updates.sh PINNED_SPARKLE_DISTRIBUTION' >&2; exit 2; }
tools=$1
umask 077
work=$(mktemp -d "${TMPDIR:-/tmp}/hilltop-update-test.XXXXXX")
trap 'rm -rf "$work"' EXIT
expect_failure() { if "$@" >"$work/refusal.log" 2>&1; then echo 'Expected refusal' >&2; exit 1; fi; }
framework="$tools/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework"
"$root/scripts/mac-verify-sparkle.sh" "$framework" >/dev/null
ditto "$framework" "$work/changed.framework"
printf 'changed' >> "$work/changed.framework/Versions/B/Sparkle"
expect_failure "$root/scripts/mac-verify-sparkle.sh" "$work/changed.framework"
mkdir "$work/release"
# Inert synthetic bytes and metadata test generation, never a notarization claim.
printf 'disposable archive fixture' > "$work/release/Hilltop-0.2.0-macos-arm64.zip"
printf '%s\n' '{"version":"0.2.0","archive":"Hilltop-0.2.0-macos-arm64.zip","signing":"release","publishable":true}' > "$work/release/package.json"
archive="$work/release/Hilltop-0.2.0-macos-arm64.zip"
"$root/scripts/mac-cask.sh" --archive "$archive" --homepage https://hilltop.opentangle.com/ \
    --url https://github.com/marcus/hilltop/releases/download/v0.2.0/Hilltop-0.2.0-macos-arm64.zip --output "$work/cask/hilltop.rb" > /dev/null
ruby -c "$work/cask/hilltop.rb" >/dev/null
grep -qx '  auto_updates true' "$work/cask/hilltop.rb" || { echo 'The cask must say that Hilltop updates itself' >&2; exit 1; }
# The app does it without asking, and takes nothing without both signatures.
info() { plutil -extract "$1" raw "$root/packaging/macos/Info.plist"; }
for key in SUEnableAutomaticChecks SUAutomaticallyUpdate SUVerifyUpdateBeforeExtraction SURequireSignedFeed; do
    [[ $(info $key) == true ]] || { echo "$key must be true" >&2; exit 1; }
done
[[ $(info SUEnableSystemProfiling) == false && $(info HilltopUpdatesEnabled) == false ]] || { echo 'No profiling, and no updates in a build from source' >&2; exit 1; }
[[ $(info SUFeedURL) == https://hilltop.opentangle.com/appcast.xml ]] || { echo 'Unexpected feed' >&2; exit 1; }
expect_failure env -u SPARKLE_KEY_ACCOUNT -u SPARKLE_PUBLIC_KEY "$root/scripts/mac-appcast.sh" --archive "$archive" --tools "$tools" --output "$work/feed"
expect_failure "$root/scripts/mac-cask.sh" --archive "$archive" --homepage https://hilltop.opentangle.com/ --url https://example.org/latest/Hilltop-0.2.0-macos-arm64.zip --output "$work/latest/hilltop.rb"
printf '%s\n' '{"ok":true,"checks":["pinned-framework","tampered-framework-refused","cask-updates-itself","automatic-and-signed","missing-key-refused","moving-url-refused"],"installed":false,"signed":false,"network":false}'
