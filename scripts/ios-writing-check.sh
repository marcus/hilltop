#!/bin/bash
# Writes in the iPhone's message box, in the system's real text view, on this Mac and without a simulator or a window.
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
sdk=$(xcrun --sdk macosx --show-sdk-path) twin=$(xcrun --sdk macosx --show-sdk-path)/System/iOSSupport
work=$(mktemp -d "${TMPDIR:-/tmp}/hilltop-writing.XXXXXX")
trap 'rm -rf "$work"' EXIT
find mac/Sources/HilltopMeet -name '*.swift' -print0 |
    xargs -0 swiftc -swift-version 6 -module-name Writing -target "$(uname -m)-apple-ios26.0-macabi" -sdk "$sdk" \
        -Fsystem "$twin/System/Library/Frameworks" -I "$twin/usr/lib/swift" -L "$twin/usr/lib/swift" \
        ios/App/{PhoneWriting,GrowingText,PhoneFormatting}.swift ios/Checks/Writing/main.swift -o "$work/writing"
"$work/writing"
