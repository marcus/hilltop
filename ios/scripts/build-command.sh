#!/bin/bash
# Builds the hilltop command as a library for the iPhone app.
#   build-command.sh iphoneos|iphonesimulator OUTPUT.a [SERVER]
# SERVER is where new chats start, as in a release for the Mac. Without it, the build has none.
set -euo pipefail
platform=$1 out=$2 server=${3:-}
cd "$(dirname "$0")/../.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
# Xcode runs scripts with a bare PATH.
export PATH="$PATH:$HOME/.local/share/mise/shims:/opt/homebrew/bin:/usr/local/go/bin"
case $platform in
    iphoneos) target=arm64-apple-ios26.0 ;;
    iphonesimulator) target=arm64-apple-ios26.0-simulator ;;
    *) echo "build-command: use iphoneos or iphonesimulator" >&2; exit 2 ;;
esac
export CC="$(xcrun --sdk "$platform" -f clang) -target $target -isysroot $(xcrun --sdk "$platform" --show-sdk-path)"
export CGO_ENABLED=1 GOOS=ios GOARCH=arm64 GOMAXPROCS="${GOMAXPROCS:-3}"
mkdir -p "$(dirname "$out")"
go build -p 2 -trimpath -buildvcs=false -buildmode=c-archive \
    -ldflags="-s -w -X github.com/marcus/hilltop/internal/meet/client.DefaultServer=$server" -o "$out" ./ios/Command
