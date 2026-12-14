#!/bin/bash
# Private publisher preparation only. Nothing is uploaded or installed.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd -P)
fail() { echo "mac-appcast: $*" >&2; exit 2; }
archive= tools= output=
while [[ $# -gt 0 ]]; do
    [[ $# -ge 2 ]] || fail 'usage: mac-appcast.sh --archive ZIP --tools PINNED_DISTRIBUTION --output NEW_DIRECTORY'
    case "$1" in --archive) archive=$2 ;; --tools) tools=$2 ;; --output) output=$2 ;; *) fail 'unknown option' ;; esac
    shift 2
done
[[ -f "$archive" && -d "$tools" && -n "$output" && ! -e "$output" && ! -L "$output" ]] || fail 'provide an archive, pinned distribution and fresh output'
[[ -n ${SPARKLE_KEY_ACCOUNT:-} && ${SPARKLE_KEY_ACCOUNT} != ed25519 ]] || fail 'supply an explicit Hilltop-only SPARKLE_KEY_ACCOUNT, never the default account'
[[ -n ${SPARKLE_PUBLIC_KEY:-} ]] || fail 'supply SPARKLE_PUBLIC_KEY externally'
"$root/scripts/mac-verify-sparkle.sh" "$tools/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework" >/dev/null
# Tools must also match the checksum-pinned distribution, not a caller-supplied signing program.
for tool in generate_appcast sign_update generate_keys; do
    expected=$(ruby -rjson -e 'puts JSON.parse(File.read(ARGV[0])).fetch(ARGV[1])' "$root/packaging/macos/sparkle-tools.json" "$tool")
    [[ $(shasum -a 256 "$tools/bin/$tool" | awk '{print $1}') == "$expected" ]] || fail 'Sparkle tool checksum mismatch'
done
[[ $("$tools/bin/generate_keys" --account "$SPARKLE_KEY_ACCOUNT" -p) == "$SPARKLE_PUBLIC_KEY" ]] || fail 'Hilltop account public key does not match'
umask 077
mkdir -p "$(dirname "$output")"
work=$(mktemp -d "$(dirname "$output")/.hilltop-appcast.XXXXXX")
trap 'rm -rf "$work"' EXIT
archive=$(cd "$(dirname "$archive")" && pwd -P)/$(basename "$archive")
version=$(plutil -extract version raw "$(dirname "$archive")/package.json")
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail 'invalid version'
[[ $(plutil -extract publishable raw "$(dirname "$archive")/package.json") == true ]] || fail 'release metadata required'
[[ $(basename "$archive") == "Hilltop-$version-macos-arm64.zip" ]] || fail 'unexpected archive filename'
(cd "$(dirname "$archive")" && shasum -a 256 -c SHA256SUMS) >&2
ditto -x -k "$archive" "$work/unpacked"
app="$work/unpacked/Hilltop.app"
[[ $(plutil -extract SUPublicEDKey raw "$app/Contents/Info.plist") == "$SPARKLE_PUBLIC_KEY" ]] || fail 'archive public key mismatch'
[[ $(plutil -extract SURequireSignedFeed raw "$app/Contents/Info.plist") == true ]] || fail 'archive must require a signed feed'
codesign --verify --deep --strict "$app" >&2
xcrun stapler validate "$app" >&2
spctl --assess --type execute "$app" >&2
mkdir -p "$work/ready/archives"
cp "$archive" "$work/ready/archives/"
prefix="https://github.com/marcus/hilltop/releases/download/v$version/"
"$tools/bin/generate_appcast" --account "$SPARKLE_KEY_ACCOUNT" --download-url-prefix "$prefix" \
    --maximum-deltas 0 -o "$work/ready/appcast.xml" "$work/ready/archives" >&2
"$tools/bin/sign_update" --account "$SPARKLE_KEY_ACCOUNT" --verify "$work/ready/appcast.xml" >&2
signature=$(xmllint --xpath 'string(/rss/channel/item/enclosure/@*[local-name()="edSignature"])' "$work/ready/appcast.xml")
[[ -n "$signature" ]] || fail 'missing enclosure signature'
"$tools/bin/sign_update" --account "$SPARKLE_KEY_ACCOUNT" --verify "$archive" "$signature" >&2
url=$(xmllint --xpath 'string(/rss/channel/item/enclosure/@url)' "$work/ready/appcast.xml")
[[ "$url" == "$prefix$(basename "$archive")" ]] || fail 'enclosure does not link the immutable GitHub release artifact'
length=$(xmllint --xpath 'string(/rss/channel/item/enclosure/@length)' "$work/ready/appcast.xml")
[[ "$length" == "$(stat -f %z "$archive")" ]] || fail 'enclosure length mismatch'
rm -rf "$work/ready/archives"
mv "$work/ready" "$output"
printf '{"version":"%s","feedVerified":true,"enclosureVerified":true,"published":false}\n' "$version"
