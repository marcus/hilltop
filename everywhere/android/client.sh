#!/bin/bash
set -eu
cd "$(dirname "$0")"
case "$2" in
  arm64-v8a) arch=arm64; target=aarch64 ;;
  x86_64) arch=amd64; target=x86_64 ;;
  *) echo "Use -Pabi=arm64-v8a or -Pabi=x86_64" >&2; exit 1 ;;
esac

tools="$ANDROID_HOME/ndk/$1/toolchains/llvm/prebuilt"
export CC="$tools/$(uname -s | tr A-Z a-z)-x86_64/bin/$target-linux-android29-clang"
export GOOS=android GOARCH="$arch" CGO_ENABLED=1
flags="-s -w -X github.com/marcus/hilltop/internal/meet/client.DefaultServer=$3"
[[ -n "${APP_VERSION:-}" ]] && flags="$flags -X main.appVersion=$APP_VERSION"
[[ -n "${UPDATE_KEY:-}" ]] && flags="$flags -X main.updateKey=$UPDATE_KEY"
[[ -n "${NEWEST:-}" ]] && flags="$flags -X main.newest=$NEWEST"
rm -rf build/native
go build -buildmode=c-shared -trimpath -buildvcs=false -ldflags "$flags" \
  -o "build/native/$2/libhilltop.so" ./bridge
