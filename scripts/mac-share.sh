#!/bin/bash
# Make the share extension from its program: mac-package.sh does it for Hilltop.app, and a trial copy is made with a name of its own.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd -P)
fail() { echo "mac-share: $*" >&2; exit 2; }
usage() {
    cat <<'HELP'
usage: mac-share.sh --binary FILE --app APP --version X.Y.Z --build N --icon FILE [--trial WORD]
Puts HilltopShare.appex in APP/Contents/PlugIns and prints the file with its entitlements, to sign it with.
--trial WORD: a copy to try on a Mac where someone uses Hilltop. It gets another name and bundle ID, and can open
              only ~/.local/share/hilltop-trial-WORD. macOS offers it in every app as soon as it's registered.
HELP
}
[[ ${1:-} != --help ]] || { usage; exit 0; }
binary= app= version= build= icon= trial=
while [[ $# -gt 0 ]]; do
    [[ $# -ge 2 ]] || fail "missing value for $1"
    case "$1" in
        --binary) binary=$2 ;; --app) app=$2 ;; --version) version=$2 ;; --build) build=$2 ;; --icon) icon=$2 ;; --trial) trial=$2 ;;
        *) fail "unknown option $1" ;;
    esac
    shift 2
done
[[ -x "$binary" && -d "$app/Contents" && -n "$version" && -n "$build" && -f "$icon" ]] || { usage >&2; exit 2; }
[[ -z "$trial" || "$trial" =~ ^[a-z]+$ ]] || fail '--trial takes one word in small letters'
bundle="$app/Contents/PlugIns/HilltopShare.appex/Contents"
rights="$(dirname "$app")/HilltopShare.entitlements"
mkdir -p "$bundle/MacOS" "$bundle/Resources"
install -m 755 "$binary" "$bundle/MacOS/HilltopShare"
install -m 644 "$icon" "$bundle/Resources/Hilltop.icns"
# The comments are for people. Not everything that reads a signature can read them.
plutil -convert xml1 -o "$bundle/Info.plist" "$root/packaging/macos/Share-Info.plist"
plutil -convert xml1 -o "$rights" "$root/packaging/macos/HilltopShare.entitlements"
plutil -replace CFBundleShortVersionString -string "$version" "$bundle/Info.plist"
plutil -replace CFBundleVersion -string "$build" "$bundle/Info.plist"
if [[ -n "$trial" ]]; then
    plutil -replace CFBundleIdentifier -string "com.example.hilltop-trial-$trial.share" "$bundle/Info.plist"
    for key in CFBundleName CFBundleDisplayName; do plutil -replace "$key" -string "Trial $trial" "$bundle/Info.plist"; done
    plutil -replace HilltopProfile -string ".local/share/hilltop-trial-$trial" "$bundle/Info.plist"
    plutil -replace 'com\.apple\.security\.temporary-exception\.files\.home-relative-path\.read-write' -json "[\"/.local/share/hilltop-trial-$trial/\"]" "$rights"
fi
chmod 644 "$bundle/Info.plist"
# What the program opens and what the sandbox allows have to be the same folder.
[[ "$(plutil -extract 'com\.apple\.security\.temporary-exception\.files\.home-relative-path\.read-write' json -o - "$rights")" == "[\"\\/$(plutil -extract HilltopProfile raw "$bundle/Info.plist" | sed 's,/,\\/,g')\\/\"]" ]] || fail 'the profile and the entitlements name different folders'
echo "$rights"
