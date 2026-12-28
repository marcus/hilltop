#!/usr/bin/env bash
# Lose a server and bring it back on another machine, with the real backup
# script and real clients. Everyone is fictional and everything is temporary.
#
#   scripts/restore-rehearsal.sh                  both servers on this computer
#   OLD=host-a OLD_BIN=/path/hilltop NEW=host-b NEW_BIN=/path/hilltop \
#     scripts/restore-rehearsal.sh                servers on two SSH destinations
#
# The clients run here and reach either server at one unchanging address, the
# way a name in DNS would move. BACKUPS=DIR keeps the encrypted backups.
set -euo pipefail
cd "$(dirname "$0")/.."

WORK=$(mktemp -d "${TMPDIR:-/tmp}/hilltop-rehearsal.XXXXXX")
BIN=${HILLTOP_BIN:-$PWD/bin/hilltop}
OLD=${OLD:-local} NEW=${NEW:-local}
OLD_BIN=${OLD_BIN:-$BIN} NEW_BIN=${NEW_BIN:-$BIN}
PORT=${PORT:-7467}
DIR=/tmp/hilltop-rehearsal-$$
PIDS=(); TUNNEL=""; OLD_PID=""; NEW_PID=""

# "local" is reached by a stand-in for ssh that runs the command here.
cat > "$WORK/ssh" <<'SSH'
#!/bin/bash
set -- "$@"
command=${*: -1}; host=${*: -2:1}
if [ "$host" = local ]; then exec sh -c "$command"; fi
exec /usr/bin/ssh "$@"
SSH
chmod 700 "$WORK/ssh"
on() { "$WORK/ssh" -oBatchMode=yes -oConnectTimeout=15 -T -- "$1" "$2"; }

cleanup() {
  for p in "${PIDS[@]:-}" $TUNNEL; do kill "$p" 2>/dev/null || true; done
  [ -z "$OLD_PID" ] || on "$OLD" "kill $OLD_PID" 2>/dev/null || true
  [ -z "$NEW_PID" ] || on "$NEW" "kill $NEW_PID" 2>/dev/null || true
  on "$OLD" "rm -rf $DIR-old" || true
  on "$NEW" "rm -rf $DIR-new" || true
  wait 2>/dev/null || true
  if [ -z "${KEEP:-}" ]; then rm -rf "$WORK"; else echo "kept $WORK"; fi
}
trap cleanup EXIT

say() { printf '\n== %s\n' "$*"; }
fail() { printf 'FAILED: %s\n' "$*" >&2; exit 1; }
as() { local who=$1; shift; "$BIN" --profile "$WORK/$who" "$@"; }
get() { python3 -c 'import json,sys; d=json.load(sys.stdin); print(eval(sys.argv[1]))' "$1"; }
expect() { [ "$2" = "$3" ] || fail "$1: got '$2', want '$3'"; echo "ok  $1"; }
said() { as "$1" messages "${2:-$CHAT}" --limit 200 --json | get '" | ".join(m["text"] for m in d if m["kind"]=="message")'; }
backup() { HILLTOP_BACKUP_HOME="$WORK/backup" python3 scripts/server-backup.py "$@"; }
wait_for() {
  for _ in $(seq 1 300); do grep -q "$2" "$1" 2>/dev/null && return 0; sleep 0.1; done
  fail "nothing matching $2 in $(basename "$1"): $(cat "$1")"
}
# serve HOST BIN DIR: start a server, print its process ID.
serve() {
  on "$1" "cd $3 && { nohup $2 server run --data $3/data --listen 127.0.0.1:$PORT > run.out 2>&1 < /dev/null & echo \$!; }"
}
# reach HOST: answer at the one address from now on, once the server does.
reach() {
  if [ "$1" != local ]; then
    /usr/bin/ssh -oBatchMode=yes -oExitOnForwardFailure=yes -N -L "127.0.0.1:$PORT:127.0.0.1:$PORT" -- "$1" &
    TUNNEL=$!
  fi
  for _ in $(seq 1 100); do curl -s -o /dev/null "http://127.0.0.1:$PORT/" && return 0; sleep 0.1; done
  fail "no server answers for $1"
}

say "A server on $OLD"
on "$OLD" "mkdir -m 700 $DIR-old"
OLD_PID=$(serve "$OLD" "$OLD_BIN" "$DIR-old")
reach "$OLD"
for who in robin sam lee kim late; do as $who server use "http://127.0.0.1:$PORT" > /dev/null; done

say "Robin, Sam, Lee and Sam's agent Scout talk"
CHAT=$(as robin start "Tiny Kart" --name Robin --json | get 'd["id"]')
as sam join "$(as robin invite "$CHAT" --json | get 'd["url"]')" --name Sam > /dev/null
as lee join "$(as robin invite "$CHAT" --json | get 'd["url"]')" --name Lee > /dev/null
as sam bring "$CHAT" --agent Scout > /dev/null
# Run directly, not through as, so that the process recorded is the listener
# itself and ends with this script.
"$BIN" --profile "$WORK/sam" listen --as Scout --wakes --wake-delay 300ms > "$WORK/wakes" 2>&1 &
PIDS+=("$!")
wait_for "$WORK/wakes" '"type":"ready"'
as robin send "$CHAT" "one" > /dev/null
as sam send "$CHAT" "two" > /dev/null
as lee send "$CHAT" "three" > /dev/null
UNUSED=$(as robin invite "$CHAT" --json | get 'd["url"]')
IDEAS=$(as robin start "Ideas" --in "$CHAT" --unlisted --with Sam --json | get 'd["id"]')
GROUP=$(as robin chat "$CHAT" --json | get 'd["group"]')
as robin send "$IDEAS" "a secret" > /dev/null

say "The hourly backup"
backup install --destination "${BACKUPS:-$WORK/backups}" --hilltop "$BIN" --ssh "$WORK/ssh"
python3 - "$WORK/backup/config.json" "$OLD" "$OLD_BIN server" "$DIR-old/data" <<'PY'
import json, sys
path, host, server, data = sys.argv[1:]
c = json.load(open(path)); c.update(host=host, server=server, data=data)
json.dump(c, open(path, "w"))
PY
backup pull
backup verify

say "Life goes on after it: messages, a removal, someone new and a new chat"
as sam send "$CHAT" "four" > /dev/null
SOUND=$(as sam start "Sound" --in "$GROUP" --json | get 'd["id"]')
as lee enter Sound > /dev/null
as lee send "$SOUND" "a hum" > /dev/null
as robin remove "$GROUP" Lee > /dev/null
as kim join "$(as robin invite "$CHAT" --json | get 'd["url"]')" --name Kim > /dev/null
as kim send "$CHAT" "five" > /dev/null
as robin send "$CHAT" "six" > /dev/null
as robin add "$IDEAS" Kim > /dev/null
as sam send "$IDEAS" "hello Kim" > /dev/null
for who in robin sam kim; do as $who catch-up "$IDEAS" > /dev/null; done
for who in robin sam kim; do as $who catch-up "$CHAT" > /dev/null; done

say "The server and its disk are gone"
on "$OLD" "kill -9 $OLD_PID; rm -rf $DIR-old"; OLD_PID=""
[ -z "$TUNNEL" ] || { kill "$TUNNEL"; wait "$TUNNEL" 2>/dev/null || true; TUNNEL=""; }
expect "the next backup fails" "$(backup pull 2>/dev/null | get 'd["error"]')" "snapshot_failed"
expect "what Sam writes meanwhile waits" "$(as sam send "$CHAT" "seven" --json | get 'd["pending"]')" "True"

say "The one command, onto $NEW"
on "$NEW" "mkdir -m 700 $DIR-new"
SECONDS=0
age -d -i "${IDENTITY:-$HOME/.config/age/key.txt}" "$WORK/backup/newest.db.age" |
  "$WORK/ssh" -T -- "$NEW" "$NEW_BIN server restore --data $DIR-new/data"
NEW_PID=$(serve "$NEW" "$NEW_BIN" "$DIR-new")
reach "$NEW"
echo "ok  answering again after ${SECONDS}s"

say "The same people carry on"
as robin sync > /dev/null
as sam sync > /dev/null
expect "Robin has everything once" "$(said robin | tr -d ' ' | tr '|' '\n' | sort | tr '\n' ' ')" "five four one seven six three two "
as robin send "$CHAT" "@Scout eight" > /dev/null
wait_for "$WORK/wakes" '"reason":"mention"'
echo "ok  Scout's listener came back by itself and woke for a mention"
expect "Robin and Sam see the same conversation" "$(said sam)" "$(said robin)"
expect "Ideas is as it was" "$(said robin "$IDEAS"), $(said sam "$IDEAS")" "a secret | hello Kim, a secret | hello Kim"
expect "Sound, which this server never had, is back" "$(said sam "$SOUND")" "a hum"
expect "and Robin finds it" "$(as robin browse "$GROUP" --json | get '[c["title"] for c in d]')" "['Sound']"
expect "only the new message is unread for Sam" "$(as sam catch-up "$CHAT" --json | get '[m["text"] for m in d["messages"] if m["kind"]=="message"]')" "['@Scout eight']"

say "Nobody gets back in who should not"
if as lee send "$CHAT" "let me in" --json > "$WORK/lee.out" 2>&1; then
  [ "$(get 'd.get("pending", False)' < "$WORK/lee.out")" = True ] || fail "Lee, removed after the backup, could post"
fi
expect "Lee is still out" "$(as robin members "$CHAT" --json | get '[m["state"] for m in d if m["name"]=="Lee"]')" "['removed']"
expect "and out of Sound" "$(as sam members "$SOUND" --json | get '[(m["name"], m["state"]) for m in d]')" "[('Sam', 'in'), ('Lee', 'removed')]"
expect "nothing from Lee arrived" "$(said robin | grep -c 'let me in' || true)" "0"
if as late join "$UNUSED" --name Late > /dev/null 2>&1; then fail "an invitation from before the restore worked"; fi
echo "ok  the unused invitation no longer works"

say "Kim joined after the backup, and needs a new link"
as kim sync > "$WORK/kim.out" 2>&1 || true
as kim join "$(as robin invite "$CHAT" --json | get 'd["url"]')" --name Kim > /dev/null
as kim send "$CHAT" "nine" > /dev/null
expect "Robin hears Kim" "$(said robin | grep -c 'nine$')" "1"
expect "Kim kept what Kim saw" "$(said kim | grep -c 'five.*six')" "1"
as robin sync > /dev/null
as kim send "$IDEAS" "ten" > /dev/null
expect "Kim is in Ideas again, from where Kim came in" "$(said kim "$IDEAS"), $(said sam "$IDEAS")" "hello Kim | ten, a secret | hello Kim | ten"

say "The new server is backed up in turn"
python3 - "$WORK/backup/config.json" "$NEW" "$NEW_BIN server" "$DIR-new/data" <<'PY'
import json, sys
path, host, server, data = sys.argv[1:]
c = json.load(open(path)); c.update(host=host, server=server, data=data)
json.dump(c, open(path, "w"))
PY
expect "it isn't taken for the old one" "$(backup pull 2>/dev/null | get 'd["error"]')" "server_started_over"
rm "$WORK/backup/last-success.json" # `enable` accepts the new server, and would also schedule a job here
backup pull
backup verify
say "All of it worked"
