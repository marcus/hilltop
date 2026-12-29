#!/bin/bash
# Runs every test of the shared client, in parts side by side, because one after another they take too long on Windows.
#   test-client.sh [PARTS]
set -euo pipefail
cd "$(dirname "$0")/../internal/meet/client"
parts=${1:-3} work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
go test -c -o "$work/client.test.exe" .
"$work/client.test.exe" -test.list . | tr -d '\r' | grep '^Test' > "$work/names"
pids=() failed=0 ran=0
for ((p = 0; p < parts; p++)); do
    names=$(awk -v n="$parts" -v p="$p" 'NR % n == p' "$work/names" | paste -sd '|' -)
    "$work/client.test.exe" -test.timeout 10m -test.v -test.run "^($names)\$" > "$work/$p.log" 2>&1 & pids+=($!)
done
for p in "${!pids[@]}"; do
    wait "${pids[$p]}" || { failed=1; echo "part $p failed"; grep -vE '^(=== |--- PASS)' "$work/$p.log" || true; }
    ran=$((ran + $(grep -cE '^--- (PASS|SKIP|FAIL)' "$work/$p.log" || true)))
done
echo "$ran of $(wc -l < "$work/names" | tr -d ' ') client tests ran, in $parts parts"
[ "$failed" = 0 ] && [ "$ran" = "$(wc -l < "$work/names" | tr -d ' ')" ]
