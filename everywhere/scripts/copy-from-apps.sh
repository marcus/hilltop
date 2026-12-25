#!/usr/bin/env bash
# Copies the colors, the icons and the welcome art from the Mac app, which is
# where they are made. It runs the app's own drawing code and writes down what
# it draws. Needs a Mac with Swift. Run it after changing any of them there.
set -euo pipefail
cd "$(dirname "$0")/.."
app=../mac/Sources/HilltopMeet out=ui/src/from-apps
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
cp scripts/copy-from-apps.swift "$work/main.swift"
swiftc -suppress-warnings -o "$work/copy" "$work/main.swift" "$app"/Icons/{BirdArt,SkyArt,IconCatalog}.swift
"$work/copy" "$app/Views/Theme.swift" "$out"
cp "$app"/Art/*.webp "$out/"
