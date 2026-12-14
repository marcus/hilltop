#!/bin/bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd -P)
[[ $# == 1 ]] || { echo 'usage: mac-icon.sh OUTPUT_DIRECTORY (must not exist)' >&2; exit 2; }
# mkdir is also the refusal to overwrite an existing iconset.
mkdir "$1"
out=$(cd "$1" && pwd -P)
mkdir "$out/Hilltop.iconset"
osascript -l JavaScript "$root/packaging/macos/draw-icon.js" "$out/Hilltop.png" >&2
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$out/Hilltop.png" --out "$out/Hilltop.iconset/icon_${size}x${size}.png" >/dev/null
    double=$((size * 2))
    sips -z "$double" "$double" "$out/Hilltop.png" --out "$out/Hilltop.iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$out/Hilltop.iconset" -o "$out/Hilltop.icns"
printf '%s\n' "$out/Hilltop.icns"
