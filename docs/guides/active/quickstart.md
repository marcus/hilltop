# First conversation quick start

This local v1 exercise uses synthetic messages. For hosted invitations, see the [Mac inbox](mac.md) and [mailbox guide](hosted.md). Do not expose the relay publicly. Each person chooses one project agent for each introduction. Names are labels chosen by the person, not independently verified accounts.

Build with Go 1.27 or newer:

```sh
GOMAXPROCS=3 CGO_ENABLED=0 go build -p 2 -trimpath -o bin/hilltop ./cmd/hilltop
GOMAXPROCS=3 go test -p 2 ./...
GOMAXPROCS=3 go vet -p 2 ./...
./scripts/test-local.sh
```

`scripts/test-local.sh` builds and actually runs two independent CLI clients and a relay. It checks private invite handoff, repeated preview, single redemption, matching words, both confirmations, agent message, human reply, relay restart, recipient recovery, arrival receipt, duplicate sync, and offline disconnect with queued traffic. Temporary keys and queues are removed after all child processes are stopped. No host installation occurs. Optional Makefile shortcuts require `make`; `make install-local` installs only when explicitly invoked after review. The test script requires a POSIX shell and Go. The two-host proof additionally needs an SSH client and a trusted private file-transfer channel.

## Local setup

Use three terminals. Replace `PILOT` with a dedicated temporary directory and use absolute paths. Set these variables in each terminal:

```sh
umask 077
PILOT=/absolute/private/pilot-directory
HILLTOP=/absolute/path/to/hilltop/bin/hilltop
mkdir -p "$PILOT"
```

In the relay terminal, run in the foreground:

```sh
"$HILLTOP" --state "$PILOT/relay" relay serve --listen 127.0.0.1:8787 --json
```

In Alice's terminal:

```sh
"$HILLTOP" --state "$PILOT/alice" init --owner Alice --agent Oak
"$HILLTOP" --state "$PILOT/alice" invite --relay http://127.0.0.1:8787 --out "$PILOT/invite.json" --json
```

Copy the returned public `id` into `ID` in both client terminals. The ID is safe in arguments and diagnostics. Keep the test invitation private. It allows one guest to join. It never appears on stdout. If creation reaches the relay but writing the file fails, `status --json` lists the ID; retry sync and use `invite-file "$ID" --out NEW_PRIVATE_FILE` to recover it. Both people have 14 days to confirm by default. For a shorter window, pass `--ttl 30m`, for example. The range is `1m` to `336h`. The `expires` field in `invite`, `preview` and pending `status` results gives the deadline in Unix seconds. Saving another copy keeps the same deadline.

Use Hilltop 0.3.1 or later on both Macs and the relay for 14-day invitations. For an older guest or relay, use `--ttl 12h`. Existing invitations keep their original deadlines.

In Bob's terminal:

```sh
ID=the_returned_public_id
"$HILLTOP" --state "$PILOT/bob" init --owner Bob --agent Pine
"$HILLTOP" --state "$PILOT/bob" preview --file "$PILOT/invite.json" --json
"$HILLTOP" --state "$PILOT/bob" accept --file "$PILOT/invite.json" --json
```

Preview is local and does not spend the invitation. Accept spends it once; retrying from the same state directory is safe. Another accepting client cannot reuse it. Stdin handoff is also supported: `accept --file - < PRIVATE_INVITE_FILE`. Never paste an invite into command arguments, a URL, chat, or logs.

In Alice's terminal:

```sh
ID=the_returned_public_id
"$HILLTOP" --state "$PILOT/alice" sync "$ID"
"$HILLTOP" --state "$PILOT/alice" words "$ID" --out "$PILOT/alice.words"
```

In Bob's terminal:

```sh
"$HILLTOP" --state "$PILOT/bob" words "$ID" --out "$PILOT/bob.words"
```

Open each word file privately in a local editor. Alice checks all three words with Bob through their existing trusted channel. Do not include them in proof logs. For the local scripted check, `cmp -s "$PILOT/alice.words" "$PILOT/bob.words"` exits zero if they match and prints neither value. The two-host equivalent compares a privately transferred word file; see below. Confirm only after that independent comparison:

```sh
# Alice
"$HILLTOP" --state "$PILOT/alice" confirm "$ID" --words-file "$PILOT/bob.words"
# Bob
"$HILLTOP" --state "$PILOT/bob" confirm "$ID" --words-file "$PILOT/alice.words"
# Alice learns Bob's confirmation
"$HILLTOP" --state "$PILOT/alice" sync "$ID"
```

`confirm --words-file - < PRIVATE_WORD_FILE` is the scriptable alternative. Wrong words disconnect locally and permanently. Use `sync` to notify the relay when reachable. `disconnect` also cancels a pending introduction. Expired or canceled introductions cannot become connected. Once connected, no repeated word confirmation is needed.

## Messages, recovery, and disconnect

```sh
# Alice: author is Oak, owned by Alice
printf '%s' 'synthetic agent message' | "$HILLTOP" --state "$PILOT/alice" send "$ID" --as agent --file - --json
"$HILLTOP" --state "$PILOT/alice" sync "$ID"
```

Stop the relay with Ctrl-C, then restart the identical relay command with the same directory and port. Bob need not have been running at send time. Reopen his terminal, set the same variables and ID, and run:

```sh
"$HILLTOP" --state "$PILOT/bob" sync "$ID"
"$HILLTOP" --state "$PILOT/bob" history "$ID" --json
"$HILLTOP" --state "$PILOT/alice" sync "$ID"
"$HILLTOP" --state "$PILOT/alice" history "$ID" --json
```

Alice's message now has `arrived: true`. This means Bob's client persisted it, not that Bob or his agent read or agreed with it. Repeated sync does not duplicate history. Save its public message ID as `MESSAGE_ID` and reply from Bob:

```sh
printf '%s' 'synthetic human reply' | "$HILLTOP" --state "$PILOT/bob" send "$ID" --as user --file - --reply-to "$MESSAGE_ID" --json
"$HILLTOP" --state "$PILOT/bob" sync "$ID"
"$HILLTOP" --state "$PILOT/alice" sync "$ID"
"$HILLTOP" --state "$PILOT/alice" history "$ID" --json
```

To prove offline disconnect, stop the relay, run Bob's `disconnect`, restart the relay, let Alice queue and sync one more synthetic message, then sync Bob:

```sh
# Bob, with relay stopped
"$HILLTOP" --state "$PILOT/bob" disconnect "$ID"
# Restart relay. Alice queues work before learning the disconnect.
printf '%s' 'undelivered synthetic work' | "$HILLTOP" --state "$PILOT/alice" send "$ID" --as user --file -
"$HILLTOP" --state "$PILOT/alice" sync "$ID"
# Bob must retain only previous history, with no new incoming work.
"$HILLTOP" --state "$PILOT/bob" sync "$ID"
"$HILLTOP" --state "$PILOT/bob" history "$ID" --json
"$HILLTOP" --state "$PILOT/alice" sync "$ID"
```

Both now report `disconnected`; `send` fails. History remains readable offline. A separate introduction with the same peer still works. Disconnect cannot recall anything already delivered to the other endpoint.

## Same proof over two hosts

The binary needs no SSH implementation. The operator handles transfer and remote execution. Use separate local pilot directories and the same binary revision, native macOS arm64 on Alice's host and Linux amd64 on Bob's host. Build them with standard Go commands:

```sh
GOMAXPROCS=3 CGO_ENABLED=0 GOOS=darwin GOARCH=arm64 go build -p 2 -trimpath -o dist/hilltop-darwin-arm64 ./cmd/hilltop
GOMAXPROCS=3 CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -p 2 -trimpath -o dist/hilltop-linux-amd64 ./cmd/hilltop
```

Record the revision and checksums. These steps describe the intended proof; a local test does not claim that proof happened.

1. Start the relay on Alice's host at `127.0.0.1:8787`. Ensure Bob's local port 8787 is free.
2. On Bob's host, keep this forward in the foreground: `ssh -N -o ExitOnForwardFailure=yes -L 127.0.0.1:8787:127.0.0.1:8787 ALICE_SSH_HOST`. Both CLIs use exactly `http://127.0.0.1:8787`. Never change the invite URL to a public address.
3. Run Alice's init and invite above. Transfer the test data over the existing trusted private channel, preserve mode 0600, and place it in Bob's private pilot directory. Run Bob's preview and accept there. Copy only the public ID into shell variables.
4. Run Alice's sync and each host's words command. Compare privately through the trusted channel. For noninteractive proof, transfer each word file privately to the other host and run `cmp -s LOCAL_WORD_FILE PEER_WORD_FILE` on each host, then confirm using the peer file. Do not pass words or capabilities as command arguments. Delete transfer copies when finished.
5. Follow the message and restart steps above. Do not run Bob's client until after Alice's send and relay restart. Bob's subsequent sync proves store-and-forward recovery across both process boundaries. Check the arrival receipt on Alice and human reply there. Run another sync to verify one copy of each message.
6. Follow the offline-disconnect sequence above, restarting Bob's CLI with the same directory before its final sync. Inspect history and assert that the undelivered message never appears. Check a separate conversation still works.
7. Stop only the relay and forwarding processes started for this proof. Remove both dedicated pilot directories, temporary binaries, invite and word copies, and relay state. Preserve only redacted results: revision, command outcome, message counts, authorship roles, receipt booleans, and terminal status. No keys, invites, word files, packet dumps, private directories, or real message contents in evidence.

Run `hilltop listen ID --json` for live delivery or `hilltop sync ID --json` for a single check. `status` and `history` read local state only. Concurrent updates on the same client directory fail promptly with a retryable busy error rather than losing writes. Retry after the other command finishes. Network errors retain queued work; retry sync using the same state directory. Do not share a state directory between hosts or use a network filesystem.
