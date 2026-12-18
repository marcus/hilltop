#!/bin/bash
# Build the next Mac app for trying out. It has its own name, bundle ID and link scheme,
# so it never takes links or state from an installed Hilltop. Never publishable.
#
#   scripts/mac-next.sh OUTPUT_DIR [HELPER]    HELPER defaults to building cmd/hilltop-next
#   open "OUTPUT_DIR/Hilltop Next.app" --args --profile /some/temporary/folder
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd -P)
[[ $# -ge 1 ]] || { sed -n '2,7p' "$0" >&2; exit 2; }
output=$1 helper=${2:-}
source "$root/packaging/macos/version.env"
scratch=${SWIFT_SCRATCH:-$root/mac/.build}
app="$output/Hilltop Next.app" contents="$output/Hilltop Next.app/Contents"
[[ ! -e "$app" ]] || { echo "mac-next: $app already exists" >&2; exit 2; }
mkdir -p "$contents/MacOS" "$contents/Helpers" "$contents/Resources" "$contents/Frameworks"
if [[ -z "$helper" ]]; then
    helper="$contents/Helpers/hilltop"
    (cd "$root" && CGO_ENABLED=0 go build -p 2 -trimpath -o "$helper" ./cmd/hilltop-next)
else install -m 755 "$helper" "$contents/Helpers/hilltop"; fi
opts=(--package-path "$root/mac" --scratch-path "$scratch" -c release --jobs 4 --product HilltopNext)
swift build "${opts[@]}" >&2
bin=$(swift build "${opts[@]}" --show-bin-path)
install -m 755 "$bin/HilltopNext" "$contents/MacOS/HilltopNext"
ditto "$bin/Sparkle.framework" "$contents/Frameworks/Sparkle.framework"
plist="$contents/Info.plist"
cp "$root/packaging/macos/Info.plist" "$plist"
plutil -replace CFBundleShortVersionString -string "$HILLTOP_VERSION" "$plist"
plutil -replace CFBundleVersion -string "$HILLTOP_BUILD" "$plist"
plutil -replace CFBundleIdentifier -string com.opentangle.Hilltop.next "$plist"
plutil -replace CFBundleExecutable -string HilltopNext "$plist"
plutil -replace CFBundleName -string "Hilltop Next" "$plist"
plutil -replace CFBundleDisplayName -string "Hilltop Next" "$plist"
plutil -replace CFBundleURLTypes -json '[{"CFBundleURLName":"com.opentangle.hilltop.next.open","CFBundleURLSchemes":["hilltop-next"]}]' "$plist"
# The next app has no invitation files.
plutil -remove CFBundleDocumentTypes "$plist"
plutil -remove UTExportedTypeDeclarations "$plist"
icons=$(mktemp -d)
trap 'rm -rf "$icons"' EXIT
"$root/scripts/mac-icon.sh" "$icons/icon" >/dev/null
cp "$icons/icon/Hilltop.icns" "$contents/Resources/"
codesign --force --sign - "$contents/Frameworks/Sparkle.framework" >&2
codesign --force --sign - "$contents/Helpers/hilltop" >&2
codesign --force --sign - "$app" >&2
codesign --verify --deep --strict "$app" >&2
echo "$app"
