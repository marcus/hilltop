# The meeting place server protocol

This is what a client says to a Hilltop meeting place server. The Go client in `internal/meet/client` speaks it, and a phone app could speak it directly. The shapes are in `internal/meet/proto`. It is protocol 1 and lives under `/v1`.

Requests and answers are JSON over HTTPS. Plain HTTP is accepted only on a loopback address.

## What the server knows

For each chat the server keeps an ordered log, a list of seats and a list of links. It never has the chat key. It sees seat IDs, which seat invited which, sizes and times, and which post a file went with. It cannot read names, titles, messages, files, icons or read positions.

- **Chat ID.** 16 random bytes in hex, chosen by the client that starts the chat. Knowing it gets you nothing.
- **Seat.** One installation's place in one chat. A seat's ID is its Ed25519 public key in hex, made fresh for each chat, so a seat cannot be linked across chats and a signature can be checked from the ID alone.
- **Credential.** What every request about a chat carries in `Authorization: Bearer <credential>`. It is 32 random bytes in hex, and the server stores only its SHA-256.
- **Epoch.** Every answer has a `Hilltop-Epoch` header. It changes only when the server is restored from a snapshot. See [Restores](#restores).

## Sealing and signing

Everything a seat writes is sealed with the chat key (AES-256-GCM) and signed by the seat (Ed25519):

```json
{"k": 1, "c": "<ciphertext, base64>", "s": "<signature, base64>"}
```

`k` numbers the chat key so that rotation can be added later. The additional data and the signed message both bind the purpose (`entry`, `card` or `marker`), the chat, the seat, the entry ID and `k`. A ciphertext cannot be replayed as another seat's, in another chat or under another ID. The server checks the signature on every write and so does every reader.

Opened, a seat's writings are:

- **Entry body:** `{"kind":"message","agent":"Scout","text":"…","mentions":[{"seat":"…","agent":"…"}],"reply_to":"<entry id>","thread":"<entry id>","also_to_chat":true,"sent":<ms>}`. `agent` is empty when the seat's person wrote it. `thread` is the first message's ID, on that message and on every reply. `also_to_chat` is there only on a reply that shows in the chat as well. Other kinds are `title` (`title`), `agent` (`name`, `action` of `brought` or `dismissed`) and `pause` (`action` of `paused` or `resumed`). The latest `pause` says whether agents are paused. `attachments` lists its [files](#files). A reader skips kinds it does not know.
- **Card:** `{"person":"Sam","owner":"","agents":["Scout"],"icons":{"":"bird-2","Scout":"comet-1"},"pause":{"on":true,"at":<ms>}}`. `owner` names whose agents these are when no person sits at the seat. Icon names are opaque. `pause` repeats the latest `pause` entry the seat knows of, with its time. Someone who can see no such entry, because they joined later, goes by the newest one on any card.
- **Marker:** `{"":12,"Scout":15,"@":{"":{"chat":14,"threads":{"<entry id>":13}}}}`. Each member of the seat has read everything up to the position beside their name. Under `@`, which no name can contain, `chat` says how far they have read in the chat alone and `threads` how far in single threads, newest first and at most 200. Either is left out when it adds nothing.

## Links

A link is `<server>/join#<secret>`, where the secret is 32 random bytes in URL-safe base64. The fragment never leaves the client. From the secret, HKDF-SHA256 derives three independent values:

| Context | Gives |
|---|---|
| `hilltop/m1/link/id` | the link ID (first 16 bytes, hex) the server files it under |
| `hilltop/m1/link/proof` | the proof shown to look or join. The server stores its SHA-256 |
| `hilltop/m1/link/note` | the key that opens the note |

The note is `{"key":"<chat key>","key_number":1,"title":"…","inviter":"…","inviter_icon":"…","inviter_seat":"…","icons":["…"]}`, sealed with the note key. The server deletes it when the link is used, revoked or expired.

## Files

A message names its files in `attachments`:

```json
{"id":"<16 random bytes, hex>","key":"<32 random bytes, base64>","name":"corner.png","type":"image/png",
 "size":482113,"sha256":"<base64>","width":1600,"height":1000}
```

`width` and `height` are there for a picture a reader can show, the right way up, so it can leave room for it. The message is sealed and signed like any other, so the server sees none of this, and the hash makes the bytes as much the sender's word as the text is.

The sender cuts the file into pieces of 1 MiB, the last one shorter. An empty file is one empty piece. Each piece is sealed with the file's own key (AES-256-GCM, with the nonce in front), which makes it 28 bytes longer. The additional data is `hilltop/m1/file`, the chat, the file ID, the number of the piece and the size of the whole file, so a piece opens only in its own place.

Files go to the server first and the post after them. `files` in the post lists their IDs, which is how the server knows who may fetch each one: whoever may read the post. A post that lists a file the server does not have is refused with `file_gone`, and the sender uploads it again. Until then only the seat that uploaded it can touch it, and after a day it is deleted.

A reader checks every piece, the size and the hash before it keeps anything, and treats the rest as a stranger's claim. Clean the name before showing it, never build a path from it, and recognize a picture by its contents instead of its `type`. Keep copies by the ID and the hash together, because any member can put another file behind an ID that has run out. Before decoding a picture, limit its size in pixels and how many passes a progressive JPEG takes, since a few kilobytes can ask for thousands. A version that cannot open files says that the message has one.

The server deletes a file 30 days after its post, and all of a chat's files with the chat. Files are not in snapshots, so after a restore they have gone too. Each of these reads as `file_gone`, which never means anything about the chat.

## Operations

A refusal is a non-200 answer `{"error":"<code>"}`. Codes: `not_found`, `removed`, `left`, `link_used`, `link_revoked`, `link_expired`, `forbidden`, `conflict`, `too_large`, `chat_full`, `rate_limited`, `bad_request`, `restored`, `file_gone`, `files_full`, `chat_files_full`.

Any request about a chat from a caller with no seat in it gets the same `not_found`, whether or not the chat exists. A seat that left or was removed gets `left` or `removed`.

| Request | Does |
|---|---|
| `POST /v1/chats` `{chat, seat, credential_hash, card}` | Starts a chat with one seat. Repeating it is fine. |
| `POST /v1/chats/{chat}/links` `{id, proof_hash, note, history}` | Makes a link. `history` is `now` or `all`. Lasts 14 days. |
| `DELETE /v1/chats/{chat}/links/{id}` | Revokes a link. Only its maker may. |
| `POST /v1/links/{id}/look` `{proof}` | Returns `{chat, note, expires}` for an open link. |
| `POST /v1/links/{id}/join` `{proof, seat, credential_hash, card}` | Spends the link and creates the seat in one transaction. Returns `{chat, from, invited_by}`. The same seat repeating the same join succeeds again. |
| `GET /v1/chats/{chat}/log?after=N` | Returns `{head, entries}`: up to 500 entries after position N, never earlier than the seat's `from`. |
| `POST /v1/chats/{chat}/log` `{id, body, files?}` | Appends a post. `id` is 16 random bytes in hex. The same ID from the same seat returns its position again. The IDs of endings are refused with `conflict`. `files` lists the files it carries, up to 30. |
| `POST /v1/chats/{chat}/files` `{id, size}` | Starts an upload and returns `{next}`, the first piece the server needs. Repeating it finds where to carry on. `files_full` and `chat_files_full` mean there is no room. Messages still go. |
| `PUT /v1/chats/{chat}/files/{file}/{n}` | Takes sealed piece `n` as raw bytes, in order. Returns `{next}`. |
| `GET /v1/chats/{chat}/files/{file}/{n}` | Returns sealed piece `n` as raw bytes to a seat that may read the post. |
| `GET /v1/health` | Returns `{hilltop, protocol, files}`. `files` is the largest file this server takes, in bytes. Without it, the server takes none. |
| `GET /v1/chats/{chat}/state` | Returns `{epoch, prev_epoch, base, head, rev, seat, from, eldest, seats, links}`. |
| `PUT /v1/chats/{chat}/seat` `{card?, marker?}` | Replaces the caller's card or marker. |
| `POST /v1/chats/{chat}/seats/{seat}/end` `{sig}` | Leaves (own seat) or removes (another's, only by `eldest`). `sig` signs `hilltop/m1/end`, the chat, the actor and the target. The entry's ID is the first 16 bytes of the SHA-256 of `hilltop/m1/end-id`, the chat and the seat, or a random one if something has that. |
| `POST /v1/chats/{chat}/replay` `{entries}` | After a restore, gives back entries the server forgot. |
| `POST /v1/stream` `{chats:[{chat, credential}]}` | Streams changes. |

An entry is `{pos, id, kind, seat, by, at, body, sig}`. The server writes `joined` (with `by`, the inviting seat), `left` and `removed` (with `by` and the signature) itself. A `post` carries a sealed `body`.

A guest invited with `now` reads from their own arrival. A guest invited with `all` reads from where their inviter could. The server enforces this on every read. Seats that ended before a reader's `from` are not listed to them.

This boundary is the server's doing, not the encryption's. Every seat in a chat holds the same key, so a dishonest server working together with a guest could hand that guest earlier messages, and the guest could read them. Rotating the key when someone joins would close this. The `k` in every sealed value leaves room for it.

Leaving or removal closes the seat's own open links. When the last seat leaves, the server deletes the chat.

## The stream

The answer to `POST /v1/stream` is newline-delimited JSON that stays open. The first line is `{"ready":true,"epoch":"…","chats":[{"chat","head","rev"} or {"chat","gone":"<code>"}]}`. After that, `{"chats":[…]}` whenever a chat's log (`head`) or its seats and links (`rev`) move, and `{"chat","gone"}` once if the seat's place ends. A stream never carries content and reports nothing further about a chat once it is gone. A blank line every 25 seconds keeps the connection alive.

A client subscribes first and then reads the log, so nothing falls between the two. A subscriber too slow to keep up is disconnected and catches up when it reconnects.

Only seats hold a stream open. When no chat on a stream is left to report on, at the start or later, the server sends what it has to say and closes it. A client treats that as an answer, not an outage, and waits longer each time before asking again. Each network address may hold 256 streams at once. More are refused with `rate_limited`.

## Restores

A restored server has gone back in time. It starts a new epoch, closes every link it knew and records for each chat the last position of the snapshot as `base`.

A client that sends the `Hilltop-Epoch` it last saw is refused with `restored` until it has recovered. To recover, it reads `state`. If `prev_epoch` is the epoch it knew, positions up to `base` are unchanged. Otherwise it trusts nothing. It sends everything it holds after that point to `replay`, in order, and reads the log again from there.

`replay` keeps each entry once: a post by its ID, and an ending by its seat. A post needs its author's signature, and the author need not be a seat the restored server knows, since people who joined after the snapshot wrote real messages. A member could therefore add entries under a key that was never a seat. Readers show those as from a former member. A leaving needs the leaver's. A removal needs the signature of the seat that is longest-standing at that point of the replay, the same rule as when it first happened. It also ends the seats that the removed one let in since the restore, and those they let in, which nobody signs. Guests of someone who left by themselves stay. A join cannot be proved again and is skipped, so a seat created after the snapshot must join with a new link. `replay` is refused on a server that has never been restored.

## Limits

Every limit is in `internal/meet/server/limits.go` beside the abuse it prevents. New chats, failed link attempts and open streams are counted by network address. An IPv6 network of the size one connection gets (a /64) counts as one. A request body must arrive within 30 seconds, and a piece of a file within two minutes. A file can be up to 100 MiB. Each chat has a storage ceiling, and files have room of their own that can never crowd out messages. None is a cap on members, agents or chats.
