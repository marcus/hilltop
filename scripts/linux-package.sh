#!/usr/bin/env bash
# Stage the standalone Linux client and its own checksum beside the Mac release.
set -euo pipefail
cd "$(dirname "$0")/.."
source packaging/macos/version.env
out=${1:-dist/linux-release}
version=${VERSION:-$HILLTOP_VERSION}
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo 'Invalid version' >&2; exit 1; }
name="hilltop-$version-linux-amd64"
mkdir -p "$out"
[[ ! -e "$out/$name" && ! -e "$out/$name.sha256" ]] || { echo 'Choose a fresh output directory' >&2; exit 1; }
stage=$(mktemp -d "$out/.linux.XXXXXX")
trap 'rm -rf "$stage"' EXIT
CGO_ENABLED=0 GOOS=linux GOARCH=amd64 GOAMD64=v1 go build -p 2 -buildvcs=false -trimpath -ldflags='-s -w' -o "$stage/$name" ./cmd/hilltop
(cd "$stage" && shasum -a 256 "$name" > "$name.sha256" && shasum -a 256 -c "$name.sha256" >&2)
mv "$stage/$name" "$stage/$name.sha256" "$out/"
printf '{"version":"%s","binary":"%s","checksum":"%s.sha256"}\n' "$version" "$name" "$name"
