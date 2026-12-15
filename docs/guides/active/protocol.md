# Protocol and limits

New hosted invitations use [v2](hosted.md), with a sender grant, an HTTPS mailbox, independent [reads](receipts.md) and optional [project groups](groups.md). Guests only need an invitation. Invitation entropy additionally binds v2 session keys. Group participants can chat while the organizer is away once everyone has joined. See those guides for the v2 state, delivery model and limits.

## Local v1 compatibility

The rest of this guide describes the original two-person protocol, still available for local testing and existing conversations.

Hilltop v1 is a bounded development pilot for two trusted endpoint operators. It is not a production messenger, an agent execution service, or a public relay. The relay cannot bind a public listener; the transport accepts literal loopback HTTP URLs with an explicit port, no credentials, query, or path. HTTP proxies and redirects are disabled. An SSH forward supplies the private cross-network transport during the pilot.

## Application boundary and surfaces

`cmd/hilltop` delegates to `internal/cli`, which adapts flags, private files, stdin, and JSON output to `internal/app`. App owns identities, invitation state, confirmation, attribution, messages, deduplication, receipt timing, and disconnect. `relay.Transport` is the replaceable mailbox seam. Both app and relay use the same `storage.Store` for snapshot reads and atomic updates; file paths do not enter application behavior. There are no harness or model dependencies.

| Owned capability | Human and agent CLI | Relay API |
| --- | --- | --- |
| Choose owner and project agent | `init` | Not required |
| Create, hand off, inspect invitation | `invite`, `invite-file`, `preview` | `create`; preview stays local |
| Accept and compare | `accept`, `words`, `confirm` | `accept`, `poll`, `confirm` |
| Participants and local history | `status`, `history` | Opaque encrypted queues only |
| Authored message and reply | `send --as user/agent --reply-to` | `send` |
| Durable arrival and recovery | `sync` | `poll`, `ack`, encrypted receipt via `send` |
| Conversation-specific offline end | `disconnect`, then `sync` | `close` |

Every CLI command has human-readable JSON or compact `--json` output. Errors use stderr and a nonzero exit. The relay API is an internal versioned pilot transport, not a general user API. The [Mac inbox](mac.md) runs the same commands through its bundled helper. Automatic agent wake, account recovery, public relay operation and multiple agents on one side of an introduction are outside the pilot. A person's agent is a named participant. The state belongs to the conversation and survives changes in sessions or processes.

## Invitation and confirmation

Each conversation has an independent random 128-bit public ID, independent X25519 private keys at each endpoint, and independent random 256-bit relay capabilities per endpoint. An invitation also has a random 256-bit redemption capability. The file includes version, conversation ID, loopback relay URL, inviter public key and labels, deadline, and that capability. The CLI writes the invitation to a new 0600 file and omits it from both human and JSON output. Handoff uses private files or stdin.

The inviter's local record is committed before creating the relay room. The acceptor commits its key and capability before redeeming. Relay admission atomically spends the invite and pins the acceptor public key and authentication capability. A retry with the identical local identity is idempotent, including after a lost response; a new client cannot redeem the spent invite. Preview only parses the file locally. Canceled and expired introductions cannot connect. Pending introductions expire on relay operations after their deadline. A fully confirmed conversation does not expire because a device sleeps or a process restarts.

Standard-library X25519 and HKDF-SHA256 derive a base key bound to protocol version, ID, and both ordered public keys. AES-256-GCM encrypts the acceptor identity under that key. A second HKDF derivation binds both ordered owner/agent label pairs to the session key. Three words derive from that session key, independently at both endpoints. The fixed 256-word list gives **24 bits of comparison**, a random false match probability of 1 in 16,777,216 per attempted introduction. This pilot comparison strength and its lack of a formal protocol audit are explicit limits; widen or replace it before broader exposure.

Each operator must compare all three words through an existing trusted channel. Automation can compare privately transferred files with `cmp -s` and feed peer words through stdin or a 0600 file. Words never appear in CLI output or arguments. A first incorrect local confirmation durably disconnects that introduction. Both endpoints must confirm. Each confirmation is encrypted under the session key with its direction and conversation as authenticated context. The client requires authenticated peer confirmation before sending or accepting messages. Reconfirmation after a successful introduction is unnecessary.

AES-GCM uses fresh cryptographically random 96-bit nonces. Messages and receipts authenticate their direction and conversation. Independent keys prevent cross-conversation reuse. The protocol uses Go's standard-library primitives, with no custom cipher or third-party crypto package. It has not been independently cryptographically audited.

## Delivery, receipts, and concurrency

`send` validates the local author role, known reply target, and body, then atomically saves local history and an encrypted outbox packet. It does not require the network. `sync` sends those already committed packets, checks peer state, and receives a nondestructive mailbox snapshot. Only authenticated, confirmed peer payloads can enter history. Owner and display name come from the established direction and participant record. This establishes conversation attribution, not proof that a particular human typed the message. Any authorized local process with access to the state can send as either local role.

A recipient atomically commits the new messages, inbound packet IDs, and encrypted arrival receipts **before** acknowledging queue entries at the relay. It then acknowledges before flushing the outbox, including persisted receipts. A blocked send cannot hold up inbox storage. A crash before acknowledgement redelivers the same packet; the local seen set prevents duplicates. A crash after sending an outbox packet resends its stable ID; the relay's durable seen set prevents another enqueue. Repeated sync also remains safe after a lost acknowledgement response. An arrival receipt means local persistence at the receiving client, not reading, approval, agent execution, or a reply. `sent`, `arrived`, and `canceled` are separate local history fields.

Persistence is a private JSON snapshot with a stable advisory lock file, a 0600 staged file, file fsync, atomic rename, and directory fsync. The relay queues simultaneous requests behind its single writer. Client updates hold an exclusive lock. A competing client update reports a retryable busy error. Client status and history read the last committed snapshot without waiting for an update. A snapshot lets one atomic commit cover the inbox, seen IDs, receipts, and outbox without a separate journal recovery protocol. SQLite is unnecessary at the current bounded volume. One narrow interface preserves the migration path if whole-file rewrites or competing commands become concrete pain. A relay started without an explicit state path uses a separate relay subdirectory. The store refuses a snapshot with unexpected fields to prevent one role from overwriting the other. Use a trusted local filesystem, one state directory per client and relay, and no shared network filesystem. The relay also has a lifetime lock to prevent two servers sharing a directory.

Operations can contact the relay while holding the client transaction lock. Each one-shot HTTP call has a five-second timeout. A failed call leaves committed local work for retry. Side effects already accepted by the relay are idempotent on retry. The Mac inbox uses [live delivery](hosted.md#live-delivery). The wire operation named `poll` fetches a snapshot during a sync. No timer requests snapshots. The listener syncs on connection and mailbox events, and retries a failed disconnect with increasing delays until the mailbox accepts it or the listener stops. This retries only the saved closure, even if no other chats are open. A restart resumes pending closures. Relay admission, queue mutation, acknowledgement, and closure use the same atomic storage boundary. Mutually confirmed rooms survive relay restarts with no repeated introduction.

## Disconnect

`disconnect` succeeds offline by committing a tombstone and clearing pending outbox work before returning. Unarrived outgoing history is marked canceled. Later sync sends closure before polling or exposing any incoming packets. Restarted clients retain the tombstone. Authenticated relay closure erases both queues and refuses future work; the peer learns closure on its next sync. Canceling before admission succeeds even when the relay never received the introduction. Existing local history remains readable. Another conversation with the same person has independent keys, identity, queues, and tombstone.

There is no recall promise: the other endpoint may already have a copy, may be offline, or may receive previously transmitted work before learning the disconnect. A local disconnect guarantees that this endpoint accepts no further incoming work in that conversation. Relay state and endpoint backups retain metadata and history until the operator deletes their dedicated pilot directories.

## Trust and operational bounds

Endpoint compromise, malicious same-account processes, and an untrusted filesystem are outside this pilot's protection. Private keys, relay capabilities, and local plaintext history are protected by 0700 directories and 0600 files. At-rest encryption and keychain storage are deferred. Secure erasure is not guaranteed. There is no forward secrecy or key rotation: obtaining a retained conversation private key can expose that conversation's retained ciphertext. Losing the state directory loses the local identity and history; there is no recovery or device migration flow. Protect and remove temporary copies accordingly.

The relay stores public conversation IDs, deadlines, public keys, hashed admission capabilities, encrypted identity/confirmations, encrypted envelopes, and deduplication IDs. It sees connection timing, IP addresses, packet lengths, direction, and queue activity. It can deny service, delay or reorder traffic, omit packets, or falsely acknowledge sends. It cannot supply an authentic peer arrival receipt or decrypt content without an endpoint key. Matching-word verification assumes a trusted independent channel and a private invitation handoff. Do not assume the relay or a delivery receipt provides trustworthy ordering or agreement. Message timestamps are peer-supplied, and local history follows arrival order. Incoming messages are data for the receiving agent to judge; Hilltop never invokes a shell, tool, model, or harness on their behalf.

The pilot bounds each state directory to 128 conversations, each relay queue to 256 packets, and each room to 8,192 transmitted packet IDs including receipts. Local history is capped at 4,000 messages and the local message outbox at 128 packets. Message bodies are limited to 8,192 bytes of UTF-8 and reject terminal control characters other than newline and tab. Full queues and limits refuse work explicitly. A packet that fails authentication or cannot fit in the remaining history stops that conversation’s sync. The pilot keeps the unacknowledged queue intact. Other conversations remain usable. There is no automatic retention expiry for established rooms. Start a new introduction or a fresh dedicated pilot directory after reaching a limit. Do not use this relay as a public service: there is no public authentication enrollment, rate limiting, abuse response, tenancy, backup service, health supervision, or production deployment support.

See [distribution](distribution.md) for release packaging. `make install-local` is an operator tool, not an automatic step. Linux amd64 and macOS arm64 CGO-free builds and local tests do not substitute for independent review, installation checks, or the separate two-host proof.
