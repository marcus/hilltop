#!/bin/bash
# Builds and runs the iPhone app in a simulator, without opening a window or touching the clipboard.
#   sim.sh build                    build it
#   sim.sh run [ARGUMENT…]          install and open it. HILLTOP_USE_SERVER names a local server,
#                                   HILLTOP_SCENE opens made-up chats instead (see App/Scenes.swift)
#   sim.sh shot FILE.png            take a picture
#   sim.sh pictures DIR SCENE…      made-up chats in light and dark. TEXT sets a text size, such as
#                                   accessibility-extra-extra-extra-large
#   sim.sh off                      shut the simulator down
# SIMULATOR names the one to use. The default is “Hilltop”. DERIVED is the build folder: give each worktree its own.
set -euo pipefail
self=$(cd "$(dirname "$0")" && pwd)/sim.sh
cd "$(dirname "$self")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
name=${SIMULATOR:-Hilltop} made=${DERIVED:-"$HOME/Library/Caches/ios-kit/Hilltop/DerivedData"}
id=$(xcrun simctl list devices available -j | python3 -c 'import json,sys; print(next((d["udid"] for l in json.load(sys.stdin)["devices"].values() for d in l if d["name"]==sys.argv[1]),""))' "$name")
[ -n "$id" ] || { echo "sim: there is no simulator named $name" >&2; exit 2; }
command=${1:-run}; shift || true
ready() { xcrun simctl boot "$id" 2>/dev/null || true; xcrun simctl bootstatus "$id" >/dev/null; }
shot() { xcrun simctl io "$id" screenshot "$1" >/dev/null 2>&1; }
# Waits until two pictures in a row are the same, so nothing is caught moving.
settled() {
    shot "$1"
    for _ in 1 2 3 4 5 6 7 8; do sleep 0.6; cp "$1" "$1.before"; shot "$1"; cmp -s "$1" "$1.before" && break; done
    rm -f "$1.before"
}
case $command in
    build)
        HILLTOP_TEAM="${HILLTOP_TEAM:-}" xcodegen generate --quiet
        xcodebuild -project Hilltop.xcodeproj -scheme Hilltop -destination "id=$id" -derivedDataPath "$made" -jobs "${JOBS:-6}" build -quiet ;;
    run)
        ready
        xcrun simctl install "$id" "$made/Build/Products/Debug-iphonesimulator/Hilltop.app"
        SIMCTL_CHILD_HILLTOP_USE_SERVER="${HILLTOP_USE_SERVER:-}" SIMCTL_CHILD_HILLTOP_SCENE="${HILLTOP_SCENE:-}" xcrun simctl launch --terminate-running-process "$id" com.opentangle.Hilltop "$@" ;;
    shot) shot "$1" ;;
    pictures)
        dir=$1; shift; mkdir -p "$dir"
        ready
        xcrun simctl status_bar "$id" override --time 9:50 --batteryState discharging --batteryLevel 100 --wifiBars 3 --cellularBars 4 --dataNetwork wifi
        xcrun simctl ui "$id" content_size "${TEXT:-large}"
        # The keyboard introduces itself once on every new simulator.
        xcrun simctl spawn "$id" defaults write com.apple.keyboard.preferences DidShowContinuousPathIntroduction -bool true
        for look in light dark; do
            xcrun simctl ui "$id" appearance $look
            for scene in "$@"; do HILLTOP_SCENE=$scene "$self" run >/dev/null; sleep 1; settled "$dir/$scene-$look.png"; done
        done
        xcrun simctl ui "$id" content_size large; xcrun simctl ui "$id" appearance light ;;
    off) xcrun simctl shutdown "$id" ;;
    *) sed -n '2,11p' "$self" >&2; exit 2 ;;
esac
