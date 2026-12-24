#!/bin/bash
# Uses the real iPhone app in a simulator: start, join by link, talk, leave it and come back, invite, leave the chat.
# The server, the people and their profiles are made up and temporary. Pictures go to the folder given.
#   live-check.sh [PICTURES]
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
name=${SIMULATOR:-Hilltop} made=${DERIVED:-"$HOME/Library/Caches/ios-kit/Hilltop/DerivedData"} work=$(mktemp -d "${TMPDIR:-/tmp}/hilltop-live.XXXXXX")
pids=()
# Several iOS versions can have a simulator of the same name, so it is found once and used by its number.
id=$(xcrun simctl list devices available -j | python3 -c 'import json,sys; print(next((d["udid"] for l in json.load(sys.stdin)["devices"].values() for d in l if d["name"]==sys.argv[1]),""))' "$name")
[ -n "$id" ] || { echo "live check: there is no simulator named $name" >&2; exit 2; }
cleanup() { for p in "${pids[@]:-}"; do [ -z "$p" ] || { pkill -P "$p" 2>/dev/null || true; kill "$p" 2>/dev/null || true; }; done; rm -rf "$work"; }
trap cleanup EXIT

(cd .. && go build -o "$work/hilltop" ./cmd/hilltop)
"$work/hilltop" server run --data "$work/server" --listen 127.0.0.1:0 > "$work/server.out" 2>&1 & pids+=($!)
until [ -s "$work/server.out" ]; do kill -0 "${pids[0]}"; sleep 0.1; done
server=$(head -1 "$work/server.out" | python3 -c 'import json,sys; print(json.load(sys.stdin)["listening"])')
python3 scripts/robin.py "$work/hilltop" "$work/robin" "$server" "$work/link" > "$work/robin.out" 2>&1 & pids+=($!)
until [ -s "$work/link" ]; do kill -0 "${pids[1]}" || { cat "$work/robin.out"; exit 1; }; sleep 0.1; done

HILLTOP_TEAM="${HILLTOP_TEAM:-}" xcodegen generate --quiet
xcrun simctl boot "$id" 2>/dev/null || true
xcrun simctl bootstatus "$id" > /dev/null
# A simulator that has never been dark doesn't turn dark when a test asks for it.
xcrun simctl ui "$id" appearance dark; sleep 2; xcrun simctl ui "$id" appearance light; sleep 1
xcrun simctl uninstall "$id" com.opentangle.Hilltop 2>/dev/null || true
# A photo that says when and where it was taken, for Sam to send.
xcrun simctl addmedia "$id" "$work/desk/windmill.jpg"
# An open Simulator shares its clipboard with the Mac, and that one belongs to its owner.
pgrep -xq Simulator || export TEST_RUNNER_HILLTOP_PASTE=1
status=0
TEST_RUNNER_HILLTOP_LINK=$(cat "$work/link") TEST_RUNNER_HILLTOP_USE_SERVER=$server \
    xcodebuild test -project Hilltop.xcodeproj -scheme Journey -destination "platform=iOS Simulator,id=$id" \
    -derivedDataPath "$made" -resultBundlePath "$work/result.xcresult" -jobs "${JOBS:-6}" ${ONLY:+-only-testing:Journey/JourneyTests/$ONLY} -quiet || status=$?
cat "$work/robin.out"
[ $status = 0 ] || xcrun xcresulttool get test-results tests --path "$work/result.xcresult" 2>/dev/null | python3 -c '
import json, sys
def walk(n, test=""):
    if n.get("nodeType") == "Test Case": test = n["name"]
    if n.get("nodeType") == "Failure Message": print("live check:", test, n["name"])
    for c in n.get("children", []): walk(c, test)
for n in json.load(sys.stdin)["testNodes"]: walk(n)' || true
if [ -n "${1:-}" ] && [ -d "$work/result.xcresult" ]; then
    mkdir -p "$1"
    xcrun xcresulttool export attachments --path "$work/result.xcresult" --output-path "$work/pictures" > /dev/null
    python3 - "$work/pictures" "$1" <<'PY'
import json, pathlib, shutil, sys
made, out = map(pathlib.Path, sys.argv[1:])
for test in json.load(open(made / "manifest.json")):
    for a in test["attachments"]:
        shutil.copy(made / a["exportedFileName"], out / (a["suggestedHumanReadableName"].split("_")[0] + pathlib.Path(a["exportedFileName"]).suffix))
PY
fi
[ $status = 0 ] && echo "live check: passed"
exit $status
