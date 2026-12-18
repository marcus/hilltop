#!/usr/bin/env bash
# Build the Linux command for x86-64 and arm64, each with its own checksum.
set -euo pipefail
cd "$(dirname "$0")/.."
source packaging/macos/version.env
out=${1:-dist/linux-release}
version=${VERSION:-$HILLTOP_VERSION}
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo 'Invalid version' >&2; exit 1; }
mkdir -p "$(dirname "$out")"
[[ ! -e "$out" ]] || { echo 'Choose a fresh output directory' >&2; exit 1; }
stage=$(mktemp -d "$(dirname "$out")/.linux.XXXXXX")
trap 'rm -rf "$stage"' EXIT
for arch in amd64 arm64; do
    name="hilltop-$version-linux-$arch"
    CGO_ENABLED=0 GOOS=linux GOARCH=$arch go build -p 2 -buildvcs=false -trimpath \
        -ldflags="-s -w -buildid= -X github.com/marcus/hilltop/internal/meet/client.DefaultServer=$HILLTOP_SERVER" -o "$stage/$name" ./cmd/hilltop
    (cd "$stage" && shasum -a 256 "$name" > "$name.sha256" && shasum -a 256 -c "$name.sha256" >&2)
done
chmod 755 "$stage"
mv "$stage" "$out"
printf '{"version":"%s","binaries":["hilltop-%s-linux-amd64","hilltop-%s-linux-arm64"]}\n' "$version" "$version" "$version"
