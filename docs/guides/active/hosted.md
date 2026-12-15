# A private hosted mailbox

A sender imports one private grant, then creates an invitation without entering
network settings. The guest only needs that invitation. Both can reply. A grant
belongs to one installation and must never be given to another client.

This guide describes setup for an operator. It does not deploy anything. Keep the
Go listener on loopback, behind a separate HTTPS reverse proxy. The public pilot
origin is `https://relay.hilltop.opentangle.com`. The client accepts that exact
origin: no alternate port, trailing slash, path, query, user information or
lookalike hostname. TLS uses the system trust store. Redirects are disabled. Connections are direct by default, even in a workspace with proxy settings.

A guest can explicitly [use the workspace HTTPS proxy](linux.md#when-a-workspace-requires-a-proxy) for the approved mailbox. The client uses the same route for health and messaging. This option accepts HTTP or HTTPS proxies for the TLS connection. It refuses sender grants and keeps loopback traffic direct. The Mac app and webhook adapter keep their existing direct connections.

## Provision offline

These commands use relative example paths in a private working directory. They
do not contact a server. The output files must not exist. Keep the sender grant
private; transfer it through a trusted private channel to its one installation.
No credential belongs in a command argument, terminal output or shell history.

```sh
umask 077
mkdir private-mailbox
cd private-mailbox
hilltop relay grant --out sender.hilltop-grant --hash-out sender-hashes.json --json
```

Success is exactly `{"status":"grant_written"}`. Both files are regular 0600
files. `sender.hilltop-grant` is `{"relay":"https://relay.hilltop.opentangle.com","token":"…"}`;
the token is a fresh random 256-bit creation capability. `sender-hashes.json` is
an array of SHA-256 token hashes. The server receives only that hash file. Do not
print either file. The hashes are authorization configuration, not client grants.
For several senders, combine their hash arrays offline with a JSON tool writing a
new 0600 file; the server accepts 1–128 hashes.

On the sender installation, import before or after creating the profile:

```sh
hilltop --state client-state mailbox --file sender.hilltop-grant --json
hilltop --state client-state init --owner 'Your chosen label' --agent 'Your agent label' --json
hilltop --state client-state invite --link --out private-link --json
```

`mailbox --file - --json` accepts the same JSON on stdin. A file input must be a
regular private file, with no symlink. Import never creates a person or agent.
`mailbox --json` returns `{"configured":false,"relay":""}` before import and
`{"configured":true,"relay":"https://relay.hilltop.opentangle.com","supportsLinks":true}` afterward.
The optional `supportsLinks` field tells the app when to offer private links. Neither response contains a credential. The imported grant stays in the local
0600 `client-state/state.json`. The invitation contains its own single-use
capability, never the sender grant. A guest's configured grant, if any, is not
attached to acceptance or replies.

## Run behind a separate reverse proxy

The following foreground command is the complete Go listener configuration:

```sh
hilltop --state mailbox-state relay serve --listen 127.0.0.1:8787 \
  --hosted --sender-hashes-file sender-hashes.json --json
```

The private `mailbox-state/` holds `state.json`, `lock`, and `relay.lock`. Do not
share a client state directory with the server. The lifetime lock prevents two
listeners from sharing the directory. Termination releases it. The hash file is
read once at startup; changing it requires a graceful restart. Preserve the state
directory when restarting. Rotate creation rights by replacing the provisioned
hash array and restarting; established conversations retain their separate
capabilities and continue to work. Re-import a new grant on an authorized sender
before starting more conversations. Removing all hashes disables startup; keep
at least one valid provisioned hash if existing conversations must remain online.

Configure the reverse proxy separately to terminate trusted HTTPS at the exact
approved origin and forward only `POST /v2`, `POST /v2/events` and optionally `GET /health` to the
loopback listener. Never log request bodies or authorization data. Disable body
capture in error tracing too. Keep the loopback port inaccessible from other
machines. Apply the operator's normal connection and request rate limits at the
proxy. The Go server refuses public bind addresses. Hosted mode refuses `/v1`,
requires provisioned hashes and gates new rooms before writing state. Local test
mode also refuses forwarded requests, nonloopback hosts or peers, and direct TLS,
to catch a proxy accidentally pointed at an unguarded test listener. The client
sends its grant only on v2 creation to the exact pinned HTTPS origin.

There is no secret in the binary. A private operator can build a distinct pinned
origin using the public, nonsecret linker setting
`-X github.com/marcus/hilltop/internal/relay.ApprovedOrigin=https://mailbox.example.org`.
That origin must be a bare HTTPS DNS hostname, with no port or path. Every client
using that operator needs the same build setting; grants cannot override it.

## Live delivery

Upgrade the mailbox to 0.7.0 first and retain its data directory. Route `POST /v2/events` to the same service with response buffering off, a read timeout of at least 90 seconds, and the same body, privacy and access limits as `/v2`. Each listener opens one stream per origin, with up to 128 rooms. The server admits at most 256 streams separately from ordinary operations. Existing clients can still sync.

The request proves access separately for each endpoint. Its body is private. The initial JSON line lists accepted positions within that request. The server registers the stream before the client catches up, then reports affected positions after each committed change. A blank line every 25 seconds keeps the stream open. It reads no mailbox state and never reaches an agent. Subscribing together lets the mailbox associate those rooms with one client. It already sees addresses, connection times, packet sizes and direction.

On interruption, the client backs off and reconnects. It catches up from the durable queues after subscribing. A refused subscription requires manual attention. No subscription marks reads or confirms words. Older servers can return a manual-only status. Stop the listener to stop live delivery.

## Group compatibility

Upgrade the mailbox to 0.5.0 before offering two-person project groups. This changes the minimum number of delivery queues from three to two. The saved mailbox format is unchanged. A person and their agents still share one queue. Every participating client must support [larger agent rosters](groups.md#multiple-agent-roles-per-owner) to use that feature.

## Local use and bounds

Existing loopback commands remain supported:

```sh
hilltop --state local-mailbox relay serve --listen 127.0.0.1:8787 --json
hilltop --state client-state invite --relay http://127.0.0.1:8787 --out local-test.json --json
```

Loopback defaults to v1. Add `--protocol 2` when both clients support independent
reads; hosted invitations always use v2 and cannot be opened through the legacy
endpoint. Older local contacts and history remain usable after upgrade. New state containing
v2 or a grant requires a current binary; do not downgrade that state directory.

The pilot bounds are 128 rooms, 256 queued envelopes per receiving endpoint,
24 KiB per envelope, 128 KiB per HTTP request, 16 concurrent HTTP operations and a
64 MiB serialized state ceiling. V1 retains its 8,192-envelope deduplication
limit; v2 allows 32,768 to include independent reads. Client history remains
limited to 4,000 messages and ordinary client outboxes to 128 queued actions.
A full mailbox refuses new work rather than deleting history. Closed rooms are
retained. Back up the private state and plan capacity before reaching these
bounds; this milestone has no room deletion or retention policy.

Read headers time out after 3 seconds, reads and writes after 5 seconds, and idle
connections after 15 seconds. A client request times out after 5 seconds. Polls
and repeated confirmations read committed snapshots without rewriting them;
unchanged client sync and other no-op updates also skip snapshot replacement.
Invitations last 14 days by default. A sender can choose a shorter lifetime down to
one minute. Update the relay first, then both clients to 0.3.1 or later. Older
releases reject deadlines more than 24 hours away. The relay and local preview
allow five minutes of clock difference when checking the maximum lifetime.
Both people must still confirm before the original deadline. Established chats do not
expire just because the invitation has expired. Set the system clock correctly;
new local actions and server creation reject invalid calendar ranges.

The server sees room identifiers, endpoint public keys, ciphertext sizes, timing,
and admission hashes. It cannot read messages, labels, read roles or comparison
words. V2 derives its handshake and session keys from standard X25519 and
HKDF-SHA256, bound to the private invitation entropy that is never sent to the
server. AES-256-GCM authenticates encrypted envelopes. Comparing the same three
words through a trusted channel remains required. A mismatch permanently closes
the local introduction; sync cancels it at the mailbox when reachable.
