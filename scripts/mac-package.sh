#!/bin/bash
# Build a self-contained app, or stage already built executables without compiling.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd -P)
source "$root/packaging/macos/version.env"
fail() { echo "mac-package: $*" >&2; exit 2; }
usage() {
    cat <<'HELP'
usage: mac-package.sh local|release [--output DIR] [--app-binary FILE --helper-binary FILE --updater-binary FILE --sparkle-framework DIR [--share-binary FILE]]
local: ad hoc signature, private local testing only, never publishable.
release: Developer ID signing, notarization, staple and Gatekeeper checks.
Release requires externally supplied SIGN_IDENTITY and NOTARY_PROFILE.
VERSION and BUILD_NUMBER override the defaults from packaging/macos/version.env.
HILLTOP_SHARE in version.env says whether it's in the Share menu. Programs that are already built are, with --share-binary.
Output directory must not exist. Final stdout is JSON; build diagnostics use stderr.
HELP
}
[[ ${1:-} != --help ]] || { usage; exit 0; }
mode=${1:-}; [[ $# -gt 0 ]] && shift
case "$mode" in local|release) ;; *) usage >&2; exit 2 ;; esac
output="$root/dist/mac-$mode"
app_binary= helper_binary= updater_binary= sparkle_framework= share_binary=
while [[ $# -gt 0 ]]; do
    [[ $# -ge 2 ]] || fail "missing value for $1"
    case "$1" in
        --output) output=$2 ;;
        --app-binary) app_binary=$2 ;;
        --helper-binary) helper_binary=$2 ;;
        --updater-binary) updater_binary=$2 ;;
        --share-binary) share_binary=$2 ;;
        --sparkle-framework) sparkle_framework=$2 ;;
        *) fail "unknown option $1" ;;
    esac
    shift 2
done
version=${VERSION:-$HILLTOP_VERSION}; build=${BUILD_NUMBER:-$HILLTOP_BUILD}
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail 'VERSION must be X.Y.Z'
[[ "$build" =~ ^[1-9][0-9]*$ ]] || fail 'BUILD_NUMBER must be a positive integer'
[[ "$(uname -s)" == Darwin ]] || fail 'macOS is required'
if [[ -n "$app_binary" || -n "$helper_binary" ]]; then
    [[ -f "$app_binary" && -x "$app_binary" && -f "$helper_binary" && -x "$helper_binary" && -x "$updater_binary" && -d "$sparkle_framework" ]] || fail 'provide all three executable inputs and the matching Sparkle framework'
    [[ -z "$share_binary" || -x "$share_binary" ]] || fail 'the share extension program is missing'
fi
sign=(--force --sign -)
if [[ "$mode" == release ]]; then
    [[ -n ${SIGN_IDENTITY:-} && "$SIGN_IDENTITY" != - ]] || fail 'set SIGN_IDENTITY externally to a Developer ID Application identity'
    [[ -n ${NOTARY_PROFILE:-} ]] || fail 'set NOTARY_PROFILE externally to a notarytool keychain profile'
    status=$(git -C "$root" status --porcelain --untracked-files=normal) || fail 'cannot verify the release checkout'
    [[ -z "$status" ]] || fail 'release requires a clean checkout'
    [[ -n ${SPARKLE_PUBLIC_KEY:-} ]] || fail 'supply the app-specific SPARKLE_PUBLIC_KEY externally'
    [[ -z ${PROVISIONING_PROFILE:-} || -f "$PROVISIONING_PROFILE" ]] || fail 'PROVISIONING_PROFILE does not exist'
    sign=(--force --sign "$SIGN_IDENTITY" --options runtime --timestamp)
fi
# Refuse a symlink/existing destination and reserve a private staging directory.
[[ ! -e "$output" && ! -L "$output" ]] || fail 'output already exists; choose a fresh directory'
umask 077
mkdir -p "$(dirname "$output")"
parent=$(cd "$(dirname "$output")" && pwd -P)
output="$parent/$(basename "$output")"
work=$(mktemp -d "$parent/.hilltop-package.XXXXXX")
trap 'rm -rf "$work"' EXIT
server="-X github.com/marcus/hilltop/internal/meet/client.DefaultServer=$HILLTOP_SERVER"
if [[ -z "$app_binary" ]]; then
    [[ -f "$root/mac/Package.swift" ]] || fail 'missing mac/Package.swift'
    export MACOSX_DEPLOYMENT_TARGET=14.0
    opts=(--package-path "$root/mac" --scratch-path "$root/mac/.build/packaging" -c release -debug-info-format none --arch arm64 --jobs 2
        -Xswiftc -debug-prefix-map -Xswiftc "$root=/source"
        -Xswiftc -file-prefix-map -Xswiftc "$root=/source")
    export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
    # Swift Build can stamp the deployment target as the SDK, putting AppKit
    # in compatibility mode even on Macs that support Liquid Glass.
    opts+=(-Xlinker -platform_version -Xlinker macos -Xlinker "$MACOSX_DEPLOYMENT_TARGET" -Xlinker "$(xcrun --sdk macosx --show-sdk-version)")
    swift build --disable-keychain --disable-netrc "${opts[@]}" --product Hilltop >&2
    if [[ " $HILLTOP_SHARE " == *' mac '* ]]; then
        swift build --disable-keychain --disable-netrc "${opts[@]}" --product HilltopShare >&2
        share_binary="$(swift build --disable-keychain --disable-netrc "${opts[@]}" --show-bin-path)/HilltopShare"
    fi
    swift build --disable-keychain --disable-netrc --package-path "$root/mac" --scratch-path "$root/mac/.build/packaging" -c release -debug-info-format none --arch arm64 --jobs 2 --product HilltopUpdate \
        -Xswiftc -debug-prefix-map -Xswiftc "$root=/source" -Xswiftc -file-prefix-map -Xswiftc "$root=/source" >&2
    bindir=$(swift build --disable-keychain --disable-netrc "${opts[@]}" --show-bin-path)
    app_binary="$bindir/Hilltop"
    updater_binary="$bindir/HilltopUpdate"
    sparkle_framework="$bindir/Sparkle.framework"
    if [[ ! -d "$sparkle_framework" ]]; then
        sparkle_framework=$(find "$root/mac/.build/packaging/artifacts" -type d -name Sparkle.framework -print -quit)
    fi
    (cd "$root" && GOMAXPROCS=2 CGO_ENABLED=0 GOOS=darwin GOARCH=arm64 go build -p 2 -trimpath -buildvcs=false -ldflags="-s -w -buildid= $server" -o "$work/hilltop" ./cmd/hilltop) >&2
    helper_binary="$work/hilltop"
fi
app="$work/ready/Hilltop.app"
contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Helpers" "$contents/Resources" "$contents/Frameworks"
install -m 755 "$app_binary" "$contents/MacOS/Hilltop"
install -m 755 "$helper_binary" "$contents/Helpers/hilltop"
install -m 755 "$updater_binary" "$contents/MacOS/HilltopUpdate"
programs=(MacOS/Hilltop MacOS/HilltopUpdate Helpers/hilltop)
share_plist=
"$root/scripts/mac-icon.sh" "$work/icon" >/dev/null
if [[ -n "$share_binary" ]]; then
    share_plist=$("$root/scripts/mac-share.sh" --binary "$share_binary" --app "$app" --version "$version" --build "$build" --icon "$work/icon/Hilltop.icns")
    mv "$share_plist" "$work/share.entitlements"; share_plist="$work/share.entitlements"
    programs+=(PlugIns/HilltopShare.appex/Contents/MacOS/HilltopShare)
fi
[[ $(plutil -extract CFBundleShortVersionString raw "$sparkle_framework/Resources/Info.plist") == "$SPARKLE_VERSION" ]] || fail 'Sparkle framework version mismatch'
# The caller must use the checksum-verified upstream distribution, including for prebuilt products.
"$root/scripts/mac-verify-sparkle.sh" "$sparkle_framework" >&2
ditto "$sparkle_framework" "$contents/Frameworks/Sparkle.framework"
cp "$root/packaging/macos/Sparkle-LICENSE" "$contents/Resources/Sparkle-LICENSE"
# Copy only reviewed products and the pinned framework, never a build tree or private state.
for binary in "${programs[@]/#/$contents/}"; do
    [[ "$(lipo -archs "$binary")" == arm64 ]] || fail 'all executables must be macOS arm64 only'
    otool -l "$binary" | awk '
      /LC_BUILD_VERSION/ { active=1 }
      active && $1 == "platform" { platform=$2 }
      active && $1 == "minos" {
        split($2, v, ".")
        if (platform != 1 || v[1] > 14 || (v[1] == 14 && (v[2] > 0 || v[3] > 0))) exit 1
        found=1; active=0
      }
      END { if (!found) exit 1 }
    ' || fail 'executables must target macOS with a minimum version no newer than 14.0'
    strip -S "$binary" >&2
    # strip may replace the file under the private staging umask.
    chmod 755 "$binary"
    # Reject non-system linked libraries and absolute build-machine paths.
    if otool -L "$binary" | tail -n +2 | awk '{print $1}' | LC_ALL=C grep -Ev '^(/usr/lib/|/System/Library/|@rpath/libswift|@rpath/Sparkle.framework/Versions/B/Sparkle$)' >&2; then
        fail 'executable depends on a non-system library'
    fi
    if LC_ALL=C grep -aEq '/Users/|/Volumes/|/home/|/private/(tmp|var)/' "$binary"; then
        fail 'executable retains a private build path; rebuild with path remapping'
    fi
done
cp "$root/packaging/macos/Info.plist" "$contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "$version" "$contents/Info.plist"
plutil -replace CFBundleVersion -string "$build" "$contents/Info.plist"
if [[ -n ${SPARKLE_PUBLIC_KEY:-} ]]; then
    [[ "$SPARKLE_PUBLIC_KEY" =~ ^[A-Za-z0-9+/]{43}=$ ]] || fail 'SPARKLE_PUBLIC_KEY must encode a 32-byte Ed25519 public key'
    plutil -insert SUPublicEDKey -string "$SPARKLE_PUBLIC_KEY" "$contents/Info.plist"
fi
if [[ "$mode" == release ]]; then plutil -replace HilltopUpdatesEnabled -bool true "$contents/Info.plist"; fi
plutil -lint "$contents/Info.plist" >&2
cp "$root/mac/Sources/HilltopMeet/Sounds/"hilltop-*.caf "$contents/Resources/"
cp "$work/icon/Hilltop.icns" "$root/mac/Sources/HilltopMeet/Art/"{valley,sky}-{day,night}.webp "$contents/Resources/"
entitlements_plist=
if [[ "$mode" == release && -n ${PROVISIONING_PROFILE:-} ]]; then
    cp "$PROVISIONING_PROFILE" "$contents/embedded.provisionprofile"
    chmod 644 "$contents/embedded.provisionprofile"
    security cms -D -i "$contents/embedded.provisionprofile" > "$work/profile.plist"
    python3 - "$work/profile.plist" "$work/entitlements.plist" "$HILLTOP_SERVER" <<'PY'
import plistlib, sys, urllib.parse
with open(sys.argv[1], 'rb') as f:
    profile = plistlib.load(f)
ent = profile.get('Entitlements') or {}
app_id = ent.get('com.apple.application-identifier', '')
team_id = ent.get('com.apple.developer.team-identifier', '')
if not app_id.endswith('.com.opentangle.Hilltop') or not team_id:
    raise SystemExit('provisioning profile does not match com.opentangle.Hilltop')
if 'com.apple.developer.associated-domains' not in ent:
    raise SystemExit('provisioning profile is missing associated domains')
host = urllib.parse.urlparse(sys.argv[3]).hostname or ''
if not host:
    raise SystemExit('HILLTOP_SERVER has no hostname for associated domains')
out = {
    'com.apple.application-identifier': app_id,
    'com.apple.developer.team-identifier': team_id,
    'com.apple.developer.associated-domains': [f'webcredentials:{host}'],
}
with open(sys.argv[2], 'wb') as f:
    plistlib.dump(out, f)
PY
    entitlements_plist="$work/entitlements.plist"
fi
find "$app" -type d -exec chmod 755 {} +
find "$contents/Resources" -type f -exec chmod 644 {} +
chmod 644 "$contents/Info.plist"
# Remove inherited metadata from these staging copies only, before signing.
xattr -cr "$app"
# Other accounts need to read the signature as well as launch the app.
# The staging root stays private. Only the shipped files use ordinary modes.
umask 022
# Sign nested code inside-out. Never sign the final app with --deep.
while IFS= read -r -d '' nested; do
    if file -b "$nested" | grep -q 'Mach-O'; then codesign "${sign[@]}" "$nested" >&2; fi
done < <(find "$contents/Frameworks" -type f -print0)
while IFS= read -r -d '' nested; do codesign "${sign[@]}" "$nested" >&2; done < <(find "$contents/Frameworks" -depth -type d \( -name '*.xpc' -o -name '*.app' -o -name '*.framework' \) -print0)
codesign "${sign[@]}" "$contents/MacOS/HilltopUpdate" >&2
codesign "${sign[@]}" --identifier com.opentangle.Hilltop.helper "$contents/Helpers/hilltop" >&2
[[ -z "$share_plist" ]] || codesign "${sign[@]}" --entitlements "$share_plist" "$contents/PlugIns/HilltopShare.appex" >&2
if [[ -n "$entitlements_plist" ]]; then
    codesign "${sign[@]}" --entitlements "$entitlements_plist" "$app" >&2
else
    codesign "${sign[@]}" "$app" >&2
fi
codesign --verify --deep --strict "$app" >&2
if [[ "$mode" == release ]]; then
    # Verify the Developer ID Application requirement directly (Apple TN3127).
    requirement='anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists'
    for target in "$app" "$contents/Helpers/hilltop"; do
        codesign --verify --strict -R="$requirement" "$target" || fail 'a Developer ID Application certificate is required'
    done
    ditto -c -k --norsrc --keepParent "$app" "$work/submission.zip"
    xcrun notarytool submit "$work/submission.zip" --keychain-profile "$NOTARY_PROFILE" --wait --output-format plist > "$work/notary.plist"
    [[ "$(plutil -extract status raw "$work/notary.plist")" == Accepted ]] || fail 'notarization was not accepted; inspect notarytool history privately'
    xcrun stapler staple "$app" >&2
    xcrun stapler validate "$app" >&2
    spctl --assess --type execute "$app" >&2
fi
stem="Hilltop-$version-macos-arm64"
[[ "$mode" != local ]] || stem="$stem-local-adhoc"
archive="$work/ready/$stem.zip"
ditto -c -k --norsrc --keepParent "$app" "$archive"
ditto -x -k "$archive" "$work/unpacked"
unpacked="$work/unpacked/Hilltop.app/Contents"
for executable in "${programs[@]/#/$unpacked/}"; do
    [[ $(stat -f '%Lp' "$executable") == 755 ]] || fail 'archive executable permissions changed'
done
[[ $(stat -f '%Lp' "$unpacked/_CodeSignature/CodeResources") == 644 ]] || fail 'signature must be readable'
codesign --verify --deep --strict "$work/unpacked/Hilltop.app" >&2
if [[ "$mode" == release ]]; then
    xcrun stapler validate "$work/unpacked/Hilltop.app" >&2
    spctl --assess --type execute "$work/unpacked/Hilltop.app" >&2
fi
(cd "$work/ready" && shasum -a 256 "$stem.zip" > SHA256SUMS && shasum -a 256 -c SHA256SUMS >&2)
# Final outputs carry no staging paths, signing identities or notary reports.
printf '{"version":"%s","build":"%s","arch":"arm64","signing":"%s","publishable":%s,"archive":"%s.zip"}\n' \
    "$version" "$build" "$mode" "$([[ "$mode" == release ]] && echo true || echo false)" "$stem" > "$work/ready/package.json"
[[ ! -e "$output" && ! -L "$output" ]] || fail 'output appeared during packaging'
mv "$work/ready" "$output"
cat "$output/package.json"
