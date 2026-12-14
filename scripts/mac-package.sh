#!/bin/bash
# Build a self-contained app, or stage already built executables without compiling.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd -P)
fail() { echo "mac-package: $*" >&2; exit 2; }
usage() {
    cat <<'HELP'
usage: mac-package.sh local|release [--output DIR] [--app-binary FILE --helper-binary FILE]
local: ad hoc signature, private local testing only, never publishable.
release: Developer ID signing, notarization, staple and Gatekeeper checks.
Release requires externally supplied SIGN_IDENTITY and NOTARY_PROFILE.
VERSION (default 0.1.0) and BUILD_NUMBER (default 1) set bundle metadata.
Output directory must not exist. Final stdout is JSON; build diagnostics use stderr.
HELP
}
[[ ${1:-} != --help ]] || { usage; exit 0; }
mode=${1:-}; [[ $# -gt 0 ]] && shift
case "$mode" in local|release) ;; *) usage >&2; exit 2 ;; esac
output="$root/dist/mac-$mode"
app_binary= helper_binary=
while [[ $# -gt 0 ]]; do
    [[ $# -ge 2 ]] || fail "missing value for $1"
    case "$1" in
        --output) output=$2 ;;
        --app-binary) app_binary=$2 ;;
        --helper-binary) helper_binary=$2 ;;
        *) fail "unknown option $1" ;;
    esac
    shift 2
done
version=${VERSION:-0.1.0}; build=${BUILD_NUMBER:-1}
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail 'VERSION must be X.Y.Z'
[[ "$build" =~ ^[1-9][0-9]*$ ]] || fail 'BUILD_NUMBER must be a positive integer'
[[ "$(uname -s)" == Darwin ]] || fail 'macOS is required'
if [[ -n "$app_binary" || -n "$helper_binary" ]]; then
    [[ -f "$app_binary" && -x "$app_binary" && -f "$helper_binary" && -x "$helper_binary" ]] || fail 'provide both executable input files'
fi
sign=(--force --sign -)
if [[ "$mode" == release ]]; then
    [[ -n ${SIGN_IDENTITY:-} && "$SIGN_IDENTITY" != - ]] || fail 'set SIGN_IDENTITY externally to a Developer ID Application identity'
    [[ -n ${NOTARY_PROFILE:-} ]] || fail 'set NOTARY_PROFILE externally to a notarytool keychain profile'
    status=$(git -C "$root" status --porcelain --untracked-files=normal) || fail 'cannot verify the release checkout'
    [[ -z "$status" ]] || fail 'release requires a clean checkout'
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
if [[ -z "$app_binary" ]]; then
    [[ -f "$root/mac/Package.swift" ]] || fail 'missing mac/Package.swift'
    export MACOSX_DEPLOYMENT_TARGET=14.0
    opts=(--package-path "$root/mac" --scratch-path "$root/mac/.build/packaging" -c release -debug-info-format none --arch arm64 --jobs 2 --product Hilltop
        -Xswiftc -debug-prefix-map -Xswiftc "$root=/source"
        -Xswiftc -file-prefix-map -Xswiftc "$root=/source")
    swift build "${opts[@]}" >&2
    bindir=$(swift build "${opts[@]}" --show-bin-path)
    app_binary="$bindir/Hilltop"
    (cd "$root" && GOMAXPROCS=3 CGO_ENABLED=0 GOOS=darwin GOARCH=arm64 go build -p 2 -trimpath -buildvcs=false -ldflags='-s -w -buildid=' -o "$work/hilltop" ./cmd/hilltop) >&2
    helper_binary="$work/hilltop"
fi
app="$work/ready/Hilltop.app"
contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Helpers" "$contents/Resources"
install -m 755 "$app_binary" "$contents/MacOS/Hilltop"
install -m 755 "$helper_binary" "$contents/Helpers/hilltop"
# Copy only the two products, never a build tree, profile, invitation or key.
for binary in "$contents/MacOS/Hilltop" "$contents/Helpers/hilltop"; do
    [[ "$(lipo -archs "$binary")" == arm64 ]] || fail 'both executables must be macOS arm64 only'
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
    if otool -L "$binary" | tail -n +2 | awk '{print $1}' | LC_ALL=C grep -Ev '^(/usr/lib/|/System/Library/|@rpath/libswift)' >&2; then
        fail 'executable depends on a non-system library'
    fi
    if LC_ALL=C grep -aEq '/Users/|/Volumes/|/home/|/private/(tmp|var)/' "$binary"; then
        fail 'executable retains a private build path; rebuild with path remapping'
    fi
done
cp "$root/packaging/macos/Info.plist" "$contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "$version" "$contents/Info.plist"
plutil -replace CFBundleVersion -string "$build" "$contents/Info.plist"
plutil -lint "$contents/Info.plist" >&2
"$root/scripts/mac-icon.sh" "$work/icon" >/dev/null
cp "$work/icon/Hilltop.icns" "$contents/Resources/"
find "$app" -type d -exec chmod 755 {} +
find "$contents/Resources" -type f -exec chmod 644 {} +
chmod 644 "$contents/Info.plist"
# Remove inherited metadata from these staging copies only, before signing.
xattr -cr "$app"
# Other accounts need to read the signature as well as launch the app.
# The staging root stays private. Only the shipped files use ordinary modes.
umask 022
codesign "${sign[@]}" --identifier com.opentangle.Hilltop.helper "$contents/Helpers/hilltop" >&2
codesign "${sign[@]}" "$app" >&2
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
for executable in "$unpacked/MacOS/Hilltop" "$unpacked/Helpers/hilltop"; do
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
