#!/usr/bin/env bash
# Opens a -tags measure build on a display nobody sees, says what is on it, and takes a picture.
#   xvfb-run dbus-run-session -- open-headless.sh APP PICTURE
set -eu
app=$1 picture=$2 said=$(mktemp)
HILLTOP_SCRIPT="$(dirname "$0")/opened.js" "$app" > "$said" 2>&1 & running=$!
for _ in $(seq 60); do
  sleep 1
  if grep -q '^on screen:' "$said"; then break; fi
done
sleep 2
import -window root "$picture" || true
kill "$running" || true
cat "$said"
grep -q "^on screen: ${EXPECT:-Synth plugin}" "$said"
