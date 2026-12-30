#!/usr/bin/env bash
# The meeting place, end to end, with real processes: three people, two agents
# on their people's computers and one agent on its own computer start, join,
# talk, reply, catch up, wake, invite, open more chats beside the first, leave
# and revoke. Everything is fictional, temporary and on loopback.
#
#   scripts/meeting-scenario.sh            build and run
#   HILLTOP_BIN=/path/to/hilltop scripts/meeting-scenario.sh
#   KEEP=1 ...                             leave the work directory behind
#
# To put a member on another machine, give the command that reaches it and
# the path of a hilltop built for it, and forward the server's port:
#   REMOTE_LEE="ssh somehost" REMOTE_LEE_BIN=/tmp/hilltop PORT=7461 ...
#   (with: ssh -R 7461:127.0.0.1:7461 somehost)
set -euo pipefail
cd "$(dirname "$0")/.."

WORK=$(mktemp -d "${TMPDIR:-/tmp}/hilltop-scenario.XXXXXX")
BIN=${HILLTOP_BIN:-}
if [ -z "$BIN" ]; then
  BIN=$WORK/hilltop
  CGO_ENABLED=0 go build -o "$BIN" ./cmd/hilltop
fi
PORT=${PORT:-0}
PIDS=()
cleanup() {
  for p in "${PIDS[@]:-}"; do kill "$p" 2>/dev/null || true; done
  wait 2>/dev/null || true
  for who in ROBIN SAM LEE ROVER; do
    via=REMOTE_$who; if [ -n "${!via:-}" ]; then ${!via} "rm -rf /tmp/hilltop-scenario-$$" 2>/dev/null || true; fi
  done
  if [ -z "${KEEP:-}" ]; then rm -rf "$WORK"; else echo "kept $WORK"; fi
}
trap cleanup EXIT

say() { printf '\n== %s\n' "$*"; }
fail() { printf 'FAILED: %s\n' "$*" >&2; exit 1; }
# as WHO COMMAND...: run hilltop as one installation.
as() {
  local who=$1; shift
  local upper; upper=$(printf '%s' "$who" | tr a-z A-Z)
  local via=REMOTE_$upper bin=REMOTE_${upper}_BIN
  if [ -n "${!via:-}" ]; then
    local q=""; for x in "$@"; do q+=" $(printf '%q' "$x")"; done
    ${EXEC:-} ${!via} "${!bin} --profile /tmp/hilltop-scenario-$$/$who$q"
  else
    ${EXEC:-} "$BIN" --profile "$WORK/$who" "$@"
  fi
}
# get EXPRESSION: read JSON on stdin as d and print a Python expression of it.
get() { python3 -c 'import json,sys; d=json.load(sys.stdin); print(eval(sys.argv[1]))' "$1"; }
expect() { [ "$2" = "$3" ] || fail "$1: got '$2', want '$3'"; echo "ok  $1"; }
texts() { get '" | ".join(m["text"] for m in (d["messages"] if isinstance(d, dict) else d))'; }
# wait_for FILE PATTERN: wait until a listener has printed a matching line.
wait_for() {
  for _ in $(seq 1 100); do grep -q "$2" "$1" 2>/dev/null && return 0; sleep 0.1; done
  fail "nothing matching $2 in $(basename "$1"): $(cat "$1")"
}
start_server() {
  "$BIN" server run --data "$WORK/server" --listen "127.0.0.1:$PORT" > "$WORK/server.out" 2>&1 &
  SERVER=$!; PIDS+=("$SERVER")
  for _ in $(seq 1 50); do [ -s "$WORK/server.out" ] && break; sleep 0.1; done
  URL=$(head -1 "$WORK/server.out" | get 'd["listening"]')
  PORT=${URL##*:}
}
listen() { # listen WHO AGENT: run the agent's wake listener in the background
  local via; via=REMOTE_$(printf '%s' "$1" | tr a-z A-Z)
  if [ -n "${!via:-}" ]; then
    # On another machine the listener ends when this connection does.
    mkfifo "$WORK/$2.hold"
    sleep 900 > "$WORK/$2.hold" &
    PIDS+=("$!")
    (EXEC=exec; as "$1" listen --as "$2" --wakes --wake-delay 300ms --until-eof < "$WORK/$2.hold" > "$WORK/$2.wakes" 2>&1) &
  else
    # exec, so that the process recorded here is the listener itself.
    (EXEC=exec; as "$1" listen --as "$2" --wakes --wake-delay 300ms > "$WORK/$2.wakes" 2>&1) &
  fi
  PIDS+=("$!")
  wait_for "$WORK/$2.wakes" '"type":"ready"'
}

say "A server on loopback"
start_server
echo "$URL"

say "Robin starts a chat"
for who in robin sam lee rover; do as $who server use "$URL" > /dev/null; done
as robin name Robin
CHAT=$(as robin start "Tiny Kart" --icon bird-1 --json | get 'd["id"]')
as robin chats

say "Sam opens Robin's link, gives a name and joins"
LINK=$(as robin invite "$CHAT" --json | get 'd["url"]')
expect "the link says who and what" "$(printf '%s' "$LINK" | as sam look - --json | get 'd["text"]')" "Robin invited you to Tiny Kart"
printf '%s' "$LINK" | as sam join - --name Sam --icon bird-2
expect "the link works once" "$(as lee join "$LINK" --name Lee --json | get 'd["error"]["code"]')" "link_used"

say "Sam brings an agent, pasting one prompt"
as sam prompt "$CHAT" > "$WORK/prompt"
sed 's/^/    /' "$WORK/prompt"
grep -o "https\{0,1\}://[^']*/join#[^']*" "$WORK/prompt" | head -1 | as sam join - --agent Scout --icon comet-1
expect "Scout joined beside Sam, and nobody else can use the link" "$(as sam links "$CHAT" --json | get '[l["state"] for l in d if l.get("mine")]')" "['revoked']"
expect "a new chat has agents wait for their name, and says nothing about it" "$(as robin chat "$CHAT" --json | get 'd["agents_paused"]') $(as robin messages "$CHAT" --json | get '[m["kind"] for m in d]')" "True ['joined', 'joined', 'agent']"
listen sam Scout

say "Sam invites Lee, sharing everything so far. Nobody approves it"
as robin send "$CHAT" "The track editor lands this week."
LINK=$(as sam invite "$CHAT" --history all --json | get 'd["url"]')
as lee join "$LINK" --name Lee --icon bird-3
expect "everyone sees who joined" "$(as robin messages "$CHAT" --json | get 'd[-1]["text"]')" "Lee joined, invited by Sam"
expect "Lee sees what Sam could see, and no further back" "$(as lee messages "$CHAT" --json | texts)" "Sam joined, invited by Robin | Scout (Sam's agent) joined | The track editor lands this week. | Lee joined, invited by Sam"
as lee bring "$CHAT" --agent Pip
listen lee Pip

say "Robin gives an agent on its own computer its own link"
LINK=$(as robin invite "$CHAT" --json | get 'd["url"]')
as rover join "$LINK" --agent Rover
listen rover Rover
as robin members "$CHAT"
expect "six members" "$(as robin chat "$CHAT" --json | get 'len(d["members"])')" "6"

say "They talk, reply and mention"
FIRST=$(as robin send "$CHAT" "What should we build after the track editor?" --json | get 'd["id"]')
as sam send "$CHAT" "Ghost laps were fun in the prototype." --reply "$FIRST"
as robin send "$CHAT" "@Scout what do you think? @Rover, is the build server fast enough?"
wait_for "$WORK/Scout.wakes" '"reason":"mention"'
wait_for "$WORK/Rover.wakes" '"reason":"mention"'
echo "ok  the mention woke Scout and Rover"
expect "and nothing before it did, neither joining nor what was said" "$(cat "$WORK/Scout.wakes" "$WORK/Rover.wakes" | grep -c '"type":"wake"')" "2"
expect "Scout got what was said just before, too" "$(tail -1 "$WORK/Scout.wakes" | get 'd["wake"]["context"]' | grep -c "What should we build")" "1"
expect "Pip was not mentioned and was not woken" "$(grep -c '"reason":"mention"' "$WORK/Pip.wakes" || true)" "0"

say "The agents catch up and answer"
as rover catch-up "$CHAT"
as rover send "$CHAT" "Four minutes a build. Fast enough."
as sam catch-up "$CHAT" --as Scout > /dev/null
ANSWER=$(as sam send "$CHAT" --as Scout "Ghost laps, and a lap timer to race them against." --json | get 'd["id"]')
as robin send "$CHAT" "A lap timer it is." --reply "$ANSWER"
as robin send "$CHAT" "@Scout witch part first?" --reply "$ANSWER"
wait_for "$WORK/Scout.wakes" "witch part first"
expect "a reply to Scout let it sleep, and its name woke it in the thread" "$(tail -1 "$WORK/Scout.wakes" | get '[m["text"] for m in d["wake"]["messages"]]')" "['@Scout witch part first?']"

say "Scout answers in the thread it was asked in"
COMMAND=$(tail -1 "$WORK/Scout.wakes" | get 'd["wake"]["answer"]')
as sam $COMMAND "Best lap first, then the ghost." > /dev/null
as robin messages "$CHAT"
expect "the thread has all of it" "$(as robin messages "$CHAT" --thread "$ANSWER" --json | texts)" "Ghost laps, and a lap timer to race them against. | A lap timer it is. | @Scout witch part first? | Best lap first, then the ghost."
expect "the chat has only what started it" "$(as robin messages "$CHAT" --limit 1 --json | get '(d[-1]["text"], d[-1]["replies"]["count"])')" "('Ghost laps, and a lap timer to race them against.', 3)"
expect "Robin hears of the answer in the thread" "$(as robin threads "$CHAT" --limit 1 --json | get '(d[0]["id"], d[0]["replies"]["unread"])')" "('$ANSWER', 1)"
expect "a search finds the answer in its thread" "$(as robin search "best lap" --json | get '[(m["from"]["name"], m["in_chat"]) for m in d["messages"]]')" "[('Scout', False)]"
expect "Rover has four new messages, and its own is not one of them" "$(as rover catch-up "$CHAT" --peek --json | texts)" "Ghost laps, and a lap timer to race them against. | A lap timer it is. | @Scout witch part first? | Best lap first, then the ghost."
as rover catch-up "$CHAT" > /dev/null
expect "after catching up, nothing is unread" "$(as rover catch-up "$CHAT" --peek --json | get 'len(d["messages"])')" "0"

say "Robin corrects a word. Everyone sees it and nobody is told"
TYPO=$(as robin messages "$CHAT" --thread "$ANSWER" --json | get 'd[2]["id"]')
as robin edit "$CHAT" "$TYPO" "@Scout @Pip which part first?"
expect "Sam sees the new words" "$(as sam messages "$CHAT" --thread "$ANSWER" --json | get '(d[2]["text"], d[2]["edited"])')" "('@Scout @Pip which part first?', True)"
expect "Sam can't edit Robin's" "$(as sam edit "$CHAT" "$TYPO" "Mine now" --json | get 'd["error"]["code"]')" "not_yours"
expect "Rover has nothing to read" "$(as rover catch-up "$CHAT" --peek --json | get 'len(d["messages"])')" "0"

say "Robin deletes a message. It is gone for everyone"
OOPS=$(as robin send "$CHAT" "Wrong chat, sorry" --json | get 'd["id"]')
as sam sync
expect "Sam can't delete Robin's" "$(as sam delete "$CHAT" "$OOPS" --json | get 'd["error"]["code"]')" "not_yours"
as robin delete "$CHAT" "$OOPS"
expect "Sam doesn't find it any more" "$(as sam search "wrong chat" --json | get 'len(d["messages"])')" "0"
expect "Rover still has nothing to read" "$(as rover catch-up "$CHAT" --peek --json | get 'len(d["messages"])')" "0"

say "Robin sends a picture and a file. Rover gets them"
python3 - "$WORK/corner.png" "$WORK/laps.csv" <<'PY'
import struct, sys, zlib
w, h = 320, 200
rows = b"".join(b"\0" + bytes(v for x in range(w) for v in (x * 255 // w, y * 255 // h, 140)) for y in range(h))
chunk = lambda kind, data: struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
open(sys.argv[1], "wb").write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b""))
open(sys.argv[2], "w").write("lap,seconds\n" + "".join(f"{n},{60 + n % 7}.25\n" for n in range(200000)))
PY
if [ -z "${REMOTE_ROBIN:-}" ]; then
  SENT=$(as robin send "$CHAT" "@Rover the new corner, and every lap so far." --file "$WORK/corner.png" --file "$WORK/laps.csv" --json | get 'd["id"]')
  wait_for "$WORK/Rover.wakes" '"fetch":"fetch '"$CHAT $SENT"'"'
  echo "ok  the wake says what came and how to get it"
  as rover catch-up "$CHAT"
  SUMS=$(as rover fetch "$CHAT" "$SENT" --json | get '[(f["name"], f["size"]) for f in d]')
  expect "Rover has both" "$SUMS" "[('corner.png', $(wc -c < "$WORK/corner.png" | tr -d ' ')), ('laps.csv', $(wc -c < "$WORK/laps.csv" | tr -d ' '))]"
  if [ -z "${REMOTE_ROVER:-}" ]; then
    as rover fetch "$CHAT" "$SENT" 2 | { read -r path; cmp "$path" "$WORK/laps.csv"; }
    echo "ok  byte for byte"
  fi
  as rover fetch "$CHAT" "$SENT" 1 --preview small > /dev/null
  if grep -r -a -q -e "lap,seconds" -e "corner.png" -e "laps.csv" "$WORK/server"; then fail "the server can read the files"; fi
  echo "ok  the server cannot read them"
fi

say "The agents may answer without their name. Pip chooses to be woken by everything"
expect "the edit woke nobody, not even Pip, whom only the new words name" "$(cat "$WORK"/Scout.wakes "$WORK"/Pip.wakes | grep -c '"type":"wake"')" "2"
as sam resume "$CHAT"
expect "everyone sees who did it" "$(as robin messages "$CHAT" --limit 1 --json | get 'd[-1]["text"]')" "Sam let agents answer without their name"
as lee wake "$CHAT" --as Pip everything
as lee send "$CHAT" "I can have kart sprites by Saturday."
as robin send "$CHAT" "Lovely."
wait_for "$WORK/Pip.wakes" '"reason":"message"'
echo "ok  Pip woke for an ordinary message"

say "The server goes away. Lee keeps writing"
kill "$SERVER"; wait "$SERVER" 2>/dev/null || true
expect "a message sent offline waits" "$(as lee send "$CHAT" "Sent from the train with no signal." --json | get 'd["pending"]')" "True"
as lee chats
start_server
# Lee runs nothing more. Pip's listener notices the server is back and sends
# what waited.
for _ in $(seq 1 40); do
  LAST=$(as robin messages "$CHAT" --limit 1 --json | get 'd[-1]["text"]')
  [ "$LAST" = "Sent from the train with no signal." ] && break
  sleep 0.5
done
expect "it arrived by itself once the server came back" "$LAST" "Sent from the train with no signal."
expect "and only once" "$(as robin messages "$CHAT" --limit 100 --json | get 'sum(m["text"].startswith("Sent from") for m in d)')" "1"

say "Robin makes a link, thinks better of it and revokes it"
LINK=$(as robin invite "$CHAT" --json | get 'd["url"]')
as robin revoke "$CHAT" "$(as robin links "$CHAT" --json | get '[l["id"] for l in d if l["state"]=="open" and l.get("mine")][0]')"
expect "a revoked link says so" "$(as sam look "$LINK" --json | get 'd["error"]["code"]')" "link_revoked"
expect "Sam cannot revoke a link" "$(as sam revoke "$CHAT" abcd1234 --json | get 'd["error"]["code"]')" "no_link"

say "Robin opens Sound beside the chat, and the chat becomes a group"
SOUND=$(as robin start Sound --in "$CHAT" --json | get 'd["id"]')
GROUP=$(as robin chat "$CHAT" --json | get 'd["group"]')
expect "the group has the name now" "$(as robin group "$GROUP" --json | get 'd["title"]'), $(as robin chats --json | get '[c["title"] for c in d]')" "Tiny Kart, ['General', 'Sound']"
expect "everything said is still in its first chat" "$(as lee messages General --limit 2 --json | texts)" "Sent from the train with no signal. | Robin started Sound"
as robin send "$SOUND" "An engine hum, or a squeak?"
expect "Lee can read it without joining" "$(as lee messages Sound --limit 1 --json | texts)" "An engine hum, or a squeak?"
expect "and isn't in it" "$(as lee browse "$GROUP" --json | get '[(c["title"], c.get("joined", False)) for c in d]')" "[('Sound', False)]"
as lee enter Sound --as Pip
as robin send "$SOUND" "@Pip could you draw the hum?"
wait_for "$WORK/Pip.wakes" 'draw the hum'
echo "ok  Pip woke for its name there"

say "Robin and Sam plan something for Lee in an unlisted chat"
IDEAS=$(as robin start "Surprise party" --in "$GROUP" --unlisted --with Sam --json | get 'd["id"]')
as robin send "$IDEAS" "Cake at four?"
expect "Sam has it" "$(as sam messages "Surprise party" --limit 1 --json | texts)" "Cake at four?"
as lee sync
expect "Lee's group has two chats" "$(as lee group "$GROUP" --json | get 'len(d["chats"])')" "2"
expect "Lee isn't told of it" "$(as lee browse "$GROUP" --json | get '[c["title"] for c in d]')" "['Sound']"
expect "even when Lee knows its ID" "$(as lee messages "$IDEAS" --json | get 'd["error"]["code"]')" "no_chat"
expect "Lee's Pip can't be there without Lee" "$(as robin add "$IDEAS" Pip --json | get 'd["error"]["code"]')" "needs_human"
as robin add "$IDEAS" Scout
as robin send "$IDEAS" "@Scout which cake does Lee like?"
wait_for "$WORK/Scout.wakes" 'which cake'
echo "ok  Sam's Scout came when Robin picked it, and woke for its name"

say "Sam asks Lee into another group, in the chat between the two"
RACE=$(as sam start "Night race" --json | get 'd["id"]')
expect "Lee is asked, and not in it yet" "$(as sam invite "$RACE" --to Lee --json | get 'd["name"]'), $(as sam members "$RACE" --json | get 'len(d)')" "Lee, 1"
as lee sync
ASKED='[m for c in d for m in [c.get("last") or {}] if m.get("invitation")][0]'
expect "Lee sees who asks and into what" "$(as lee chats --json | get "$ASKED[\"from\"][\"name\"] + \", \" + $ASKED[\"invitation\"][\"title\"]")" "Sam, Night race"
as lee join "$(as lee chats --json | get "$ASKED[\"invitation\"][\"url\"]")" --name Lee
expect "and joins" "$(as sam members "$RACE" --json | get 'sorted(m["name"] for m in d)')" "['Lee', 'Sam']"

say "Robin leaves the group. It carries on"
as robin leave "$GROUP"
expect "Robin is out of every chat in it" "$(as robin send "$IDEAS" "One more thing" --json | get 'd["error"]["code"]')" "left"
as sam send "$CHAT" "Thanks Robin. See everyone Saturday."
expect "Lee still hears Sam" "$(as lee catch-up "$CHAT" --json | get 'd["messages"][-1]["text"]')" "Thanks Robin. See everyone Saturday."
expect "Robin is out" "$(as robin send "$CHAT" "Still here?" --json | get 'd["error"]["code"]')" "left"
expect "Rover left with Robin, whose agent it is, from its own computer" "$(as sam chat "$CHAT" --json | get 'sorted(m["name"] for m in d["members"])')" "['Lee', 'Pip', 'Sam', 'Scout']"

say "One person on three devices: create account, QR pair, sign in, remove, sign out"
for who in alex1 alex2 alex3; do as $who server use "$URL" > /dev/null; done
as alex1 name Alex
ALEX_CHAT=$(as alex1 start "Design Sync" --icon bird-4 --json | get 'd["id"]')
as alex1 send "$ALEX_CHAT" "Notes from my Mac." > /dev/null
printf '{"username":"alex","password":"alex-test-password-1","device_name":"Alex Mac","device_kind":"mac"}' \
  | as alex1 account create --from-json --json | get 'd["username"]' > /dev/null
expect "alex1 signed in" "$(as alex1 account --json | get 'd["signed_in"]')" "True"

PAIR_JSON=$(as alex1 pair start --json)
PAIR_ID=$(printf '%s' "$PAIR_JSON" | get 'd["id"]')
PAIR_URL=$(printf '%s' "$PAIR_JSON" | get 'd["url"]')
printf '{"url":"%s","device_name":"Alex iPhone","device_kind":"iphone"}' "$PAIR_URL" \
  | as alex2 pair join --from-json --timeout 15s --json > "$WORK/alex2.pair" 2>&1 &
PAIR_PID=$!; PIDS+=("$PAIR_PID")
for _ in $(seq 1 50); do
  PSTATE=$(as alex1 pair status "$PAIR_ID" --json | get 'd["state"]')
  [ "$PSTATE" = "requested" ] && break
  sleep 0.1
done
expect "alex2 requested pairing" "$PSTATE" "requested"
expect "alex1 sees decrypted device name" "$(as alex1 pair status "$PAIR_ID" --json | get 'd["device_name"]')" "Alex iPhone"
ALEX2_DEV=$(as alex1 pair approve "$PAIR_ID" --json | get 'd["device_id"]')
wait "$PAIR_PID"
expect "alex2 sees Design Sync after QR pair" "$(as alex2 chats --json | get '[c["id"] for c in d]')" "['$ALEX_CHAT']"

printf '{"username":"alex","password":"alex-test-password-1","device_name":"Alex Linux","device_kind":"linux"}' \
  | as alex3 sign-in --from-json --json > /dev/null
expect "alex3 sees Design Sync after sign-in" "$(as alex3 chats --json | get '[c["id"] for c in d]')" "['$ALEX_CHAT']"
expect "three active devices" "$(as alex1 devices --json | get 'len(d["devices"])')" "3"

as alex1 bring "$ALEX_CHAT" --agent Helper > /dev/null
as alex1 sync > /dev/null
expect "alex2 sees Helper's device" "$(as alex2 members "$ALEX_CHAT" --json | get '[m["device_name"] for m in d if m.get("agent")=="Helper"]')" "['Alex Mac']"

printf '{"device_id":"%s","password":"alex-test-password-1","new_password":"alex-test-password-2"}' "$ALEX2_DEV" \
  | as alex1 remove-device --from-json --json > /dev/null
as alex2 sync > /dev/null || true
expect "removed device wiped locally" "$(as alex2 account --json | get 'd["signed_in"]')" "False"
expect "removed device has no chats" "$(as alex2 chats --json | get 'len(d)')" "0"

say "Juniper invites Alex by username. Alex sees it on both devices and joins"
as juniper server use "$URL" > /dev/null
as juniper name Juniper > /dev/null
JUNIPER_CHAT=$(as juniper start "Tiny Kart" --json | get 'd["id"]')
expect "without an account Juniper can't" "$(as juniper invite "$JUNIPER_CHAT" --username alex --json | get 'd["error"]["code"]')" "needs_account"
printf '{"username":"juniper","password":"juniper-test-password-1"}' | as juniper account create --from-json --json > /dev/null
expect "nobody has this name" "$(as juniper invite "$JUNIPER_CHAT" --username alexa --json | get 'd["error"]["code"]')" "no_user"
expect "Juniper is told it was sent" "$(as juniper invite "$JUNIPER_CHAT" --username alex --json | get 'd["state"]')" "sent"
expect "an agent sees no invitations" "$(as alex1 invitations --as Helper --json | get 'd["error"]["code"]')" "people_only"
expect "Alex's Linux sees who asks and for what" "$(as alex3 invitations --json | get '[(i["from"], i["username"], i["group_title"]) for i in d]')" "[('Juniper', 'juniper', 'Tiny Kart')]"
expect "Alex joins on the Mac" "$(as alex1 accept "$(as alex1 invitations --json | get 'd[0]["id"]')" --json | get 'd["title"]')" "Tiny Kart"
expect "and it is answered on Linux too" "$(as alex3 invitations --json | get 'len(d)')" "0"
HELPER=$(as alex3 agents --json | get '[a["id"] for a in d if a["name"]=="Helper" and a["device"]=="Alex Mac" and not a.get("here")][0]')
expect "Alex brings the Mac's Helper there from Linux" "$(as alex3 bring "$JUNIPER_CHAT" "$HELPER" --json | get '[m.get("waiting") for m in d["members"] if m["name"]=="Helper"]')" "[True]"
as alex1 sync > /dev/null
as juniper sync > /dev/null
expect "Helper comes when the Mac is back" "$(as juniper members "$JUNIPER_CHAT" --json | get '[m["label"] for m in d if m["kind"]=="agent" and not m.get("waiting")]')" "[\"Helper (Alex's agent)\"]"

as alex3 sign-out --json > /dev/null
expect "signed-out device has no chats" "$(as alex3 chats --json | get 'len(d)')" "0"
expect "signed-out device not signed in" "$(as alex3 account --json | get 'd["signed_in"]')" "False"
expect "one device remains" "$(as alex1 devices --json | get 'len(d["devices"])')" "1"

say "A snapshot of the running server opens and holds nothing readable"
"$BIN" server snapshot --data "$WORK/server" > "$WORK/snapshot.db"
"$BIN" server check "$WORK/snapshot.db"
# Names are looked for as they were typed. Sealed text is random letters, which spell a
# five letter name in some mix of capitals about once in 800 runs.
readable() { grep -a -q -i -e sprites -e "Tiny Kart" -e "lap timer" -e "Surprise party" -e "Cake at" -e "engine hum" -e "Design Sync" -e "Notes from my Mac" -e "alex-test-password" -e "Alex iPhone" -e "Alex Mac" -e "juniper-test-password" "$1" || grep -a -q -e Robin -e Scout "$1"; }
if readable "$WORK/snapshot.db"; then fail "the snapshot contains readable text"; fi
echo "ok  no names, titles or message text in the snapshot"

say "All of it worked"
