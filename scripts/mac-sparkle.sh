#!/bin/bash
# Fetch only the pinned upstream binary distribution, never keys or updates.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd -P)
source "$root/packaging/macos/version.env"
[[ $# == 1 && ! -e "$1" && ! -L "$1" ]] || { echo 'usage: mac-sparkle.sh NEW_DIRECTORY' >&2; exit 2; }
umask 077
mkdir -p "$(dirname "$1")"
work=$(mktemp -d "$(dirname "$1")/.hilltop-sparkle.XXXXXX")
trap 'rm -rf "$work"' EXIT
curl --fail --location --silent --show-error --proto '=https' --tlsv1.2 \
    "https://github.com/sparkle-project/Sparkle/releases/download/$SPARKLE_VERSION/Sparkle-for-Swift-Package-Manager.zip" -o "$work/upstream.zip"
[[ $(shasum -a 256 "$work/upstream.zip" | awk '{print $1}') == "$SPARKLE_SHA256" ]] || { echo 'Sparkle checksum mismatch' >&2; exit 2; }
mkdir "$work/ready"
ditto -x -k "$work/upstream.zip" "$work/ready"
mv "$work/ready" "$1"
printf '{"version":"%s","verified":true}\n' "$SPARKLE_VERSION"
