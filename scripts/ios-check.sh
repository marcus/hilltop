#!/bin/bash
# Checks that the shared Swift code still builds for the iPhone. Takes seconds and writes nothing.
# A screen that is only for the Mac goes inside `#if os(macOS)`.
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
find mac/Sources/HilltopMeet -name '*.swift' -print0 |
    xargs -0 xcrun --sdk iphonesimulator swiftc -typecheck -swift-version "${1:-6}" -module-name HilltopMeet \
        -target arm64-apple-ios26.0-simulator -sdk "$sdk"
