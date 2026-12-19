# The meeting place server protocol

This is what a client says to a Hilltop meeting place server. The Go client in `internal/meet/client` speaks it, and a phone app could speak it directly. The shapes are in `internal/meet/proto`. It is protocol 1 and lives under `/v1`.

Requests and answers are JSON over HTTPS. Plain HTTP is accepted only on a loopback address.

## What the server knows

For each chat the server keeps an ordered log, a list of seats and a list of links. It never has the chat key. It sees seat IDs, which seat invited which, sizes and times, and which post a file went with. It cannot read names, titles, messages, files, icons or read positions.

- **Chat ID.** 16 random bytes in hex, chosen by the client that starts the chat. Knowing it gets you nothing.
- **Seat.** One installation's place in one chat. A seat's ID is its Ed25519 public key in hex, made fresh for each chat, so a seat cannot be linked across chats and a signature can be checked from the ID alone.
- **Set.** One person's devices. A seat belongs to a set, and any device on the set's list can use it. Everyone starts as a [set](#sets) of one.
- **Credential.** What every request about a chat carries in `Authorization: Bearer <credential>`. For a seat that belongs to a set, it is [what the device shows](#what-a-device-shows), with the seat. For a seat from before sets, it is 32 random bytes in hex, and the server stores their SHA-256.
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

## Sets

[One person on several devices](../../plans/active/devices.md) has the reasons. A server that knows sets says `"sets":1` in `health`.

### Statements

What a set's list says is a statement, signed with the set's key:

```json
{"set":"…","n":2,"prev":"…","by":"…","devices":[{"id":"…","box":"…","name":"…","docs":"…"}],"key":"…"}
```

| | |
|---|---|
| `set` | The set's ID: SHA-256 of `hilltop/m1/set`, a line break and the public half of its first key, in hex. |
| `n` | 1, 2, 3 and so on. |
| `prev` | SHA-256 of the bytes of the statement before. Left out of the first. |
| `by` | The public half of the Ed25519 key that signs this one, in hex. In the first, the set's first key. After that, the `key` of the statement before. |
| `devices` | Every device that is in, at most 64. `id` is the device's Ed25519 public key and `box` its X25519 public key, both in hex. `name` (up to 512 bytes) and `docs` (up to 256) are [sealed](#usernames-notes-and-documents), in base64, and left out when empty. |
| `key` | The public half of the key that signs the next one. |
| `into` | Only in a last statement: the ID of the set this one has become part of. `devices` is then `[]` and there is no `key`. |

It travels as `{"b":"<its bytes, base64>","s":"<signature, base64>"}`. The signature is over `hilltop/m1/statement`, a line break and the bytes.

The bytes are the statement. Keep and pass on exactly those. There is one way to write each statement: JSON with the fields in the order above, no spaces, no escapes and nothing else in it. A reader writes down what it has read and refuses a statement that doesn't come out the same. So a field that is added later needs a new format, and every server has to know it first.

Starting from the set's ID alone, anyone can check every statement in turn. A device that isn't in the newest one is out. A device that has been out is never listed again. If its person signs in on it again, it makes new keys. A set that becomes part of another takes its devices along. One that shouldn't come is taken off the list first.

### What a device shows

A set's devices share a secret of 32 random bytes. At each server they use what HKDF-SHA256 makes from it with the context `hilltop/m1/shared`, a line break and the server's address. The address is the scheme and host in lower case, without the usual port, then the path without a slash at its end. So a false server learns nothing it could use at a real one.

A device shows `<set>.<device>.<secret there>.<signature>`. The signature is the device's, in URL-safe base64, over `hilltop/m1/show`, the set, the device and the secret, each on a line of its own. With a dot and the seat's ID after it, this is the credential for that seat.

A server lets a device use a seat when the set's newest statement lists the device and the seat belongs to that set and secret. If the set has become part of another, the other one's list decides.

The server never stores the secret. These are the hashes it keeps instead, each a SHA-256 in hex of lines joined by line breaks:

| | Lines |
|---|---|
| Whose a seat is | `hilltop/m1/owner`, set, secret, chat |
| Which device made a link | `hilltop/m1/mark`, device, secret, chat |

**Seats from before sets.** `PUT …/seats/{seat}/set` gives one to the caller's set, once. The signature is the seat's, over `hilltop/m1/tie`, the chat, the seat and the hash that says whose it is. The seat's links, and whoever came in through them, then carry the mark of the device that does this. From then on the old credential gets `replaced`, and a stream opened with it ends.

Hilltop's own apps make every seat with a credential and then do this, so one path serves every server. They keep the credential beside what the device shows. On `replaced`, `statements_needed`, or `not_found` for a seat they have tied, they ask `health` again. If the server knows sets they tie the seat again, and otherwise they go back to the credential. Then they repeat the request once, and only believe a `not_found` that comes after that.

### Usernames, notes and documents

A set can have a username on one server, and then its person can use Hilltop on several devices. A server that takes usernames says `"users":1` in `health`.

**Boxes.** To seal something to an X25519 key: a fresh key pair, HKDF-SHA256 of the shared secret with the context `hilltop/m1/box`, the fresh public key and the receiver's in hex, each on a line, then AES-256-GCM. The fresh public key goes in front.

**In a statement.** `docs` is `{"k":<number>,"key":"<documents key>"}` in a box to that device, with `hilltop/m1/docs`, the set and the device as additional data. The key changes when a device is removed. `name` is `{"name":"…","kind":"mac","added":<ms>}`, sealed with the current documents key, with `hilltop/m1/name`, the set and the device.

**Username.** 3 to 30 of `a` to `z`, `0` to `9`, `.`, `_` and `-`. Capitals are made small first.

**Password.** Normalized (NFC), then Argon2id with 3 passes, 64 MiB, one lane and 32 bytes out. The salt is the first 16 bytes of the SHA-256 of `hilltop/m1/password`, the server's address as above and the username, each on a line. HKDF-SHA256 makes two things of the result: the proof shown to the server (`hilltop/m1/password/proof`, in hex) and the key to the note (`hilltop/m1/password/note`). Whether a password is good enough is for the app to say, because the server never sees it.

**Note.** What a way in opens:

```json
{"set":"…","n":4,"key":"<what makes the key that signs the next statement>",
 "sets":[{"set":"…","shared":"<its shared secret>"}],"docs":[{"k":1,"key":"<documents key>"}],
 "ways":[{"id":"…","key":"<public half>","info":{}}]}
```

`key` is the 32-byte seed of the Ed25519 key. `sets` has the set itself first and then every set that became part of it, because each one's seats need its own secret. `docs` has every documents key so far, the newest last. `ways` has the ways in besides the password. Each has a key pair, so the note can be sealed for it again without asking for it. Pass on a way you don't know as it is.

The note is sealed with the password's key (AES-256-GCM), and put in a box for each of the other ways. The additional data is `hilltop/m1/note`, the way's `id` or `password`, the set and `n`, each on a line. A reader checks that it belongs to the newest statement and that `key` is the one named there.

**Changing the list** takes the next statement and everything that belongs to the username as one request, `{"statement":…,"change":"<bytes, base64>","sig":"…","shows":[…]}`. `change` is the exact bytes of this:

```json
{"statement":"<SHA-256 of the statement's bytes, hex>","username":"robin","proof":"…","notes":[{"way":"password","note":"…"}]}
```

`sig` is made with the key that signed the statement, over `hilltop/m1/change`, a line break and those bytes. `shows` is as in [bringing statements](#operations), and has to include what the calling device shows for this set. Add one for each other set in the note's `sets`, because only with those can the server close the links that a removed device made there. The server takes all of it or nothing. The same request again gets the same answer. Anything else for a statement it already has is `stale`, also when the key is right, since someone who knew an earlier password has that key. Read the new list then, and make the change again on top of it.

The username in a change may be another one, and the old one is free from then on. With `"remove":true` instead of a proof and notes, the username is given up and its documents are deleted. The statement then lists one device, which keeps the key. The answer has a `kept` all the same, without a `username`. Keep it like any other, since after a restore it is what frees the username again.

A set that becomes part of another loses its username and documents.

**Statements alone** are always taken, because a device that is out has to be out everywhere. If they go further than the username's note does, every password for it gets `no_match` until a device brings the newer note in `kept`.

**`kept`** is `{"username":"…","n":4,"box":"…"}`: everything the server has for the username, sealed with a secret of its own that isn't in its database. Only the server can open it, and only for the very statement it came with. A device keeps the newest one beside the statements and `had`, for a [restore](#restores).

**Document.** Each device has one, at most 2 MiB. It is sealed with the current documents key and signed by the device, as in [Sealing and signing](#sealing-and-signing), with the purpose `document`, the set in place of a chat, the device in place of a seat, no entry ID, and the number of the documents key as `k`. The server numbers every write of any of the set's documents, and the numbers only go up. After a restore they go on far above where they were. A device's document goes when the device is taken off the list. If the list is empty after that, because the last device signed out, the document stays until a device that signs in has written its own.

**Email,** which no server takes yet, is a way in. The private half of its X25519 key is HKDF-SHA256 of two 32-byte halves, one after the other, with the context `hilltop/m1/email`. The server has the first. The second is in the message's link, after the `#`.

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

A refusal is a non-200 answer `{"error":"<code>"}`. Codes: `not_found`, `removed`, `left`, `link_used`, `link_revoked`, `link_expired`, `forbidden`, `conflict`, `too_large`, `chat_full`, `rate_limited`, `bad_request`, `restored`, `file_gone`, `files_full`, `chat_files_full`, `stale`, `statements_needed`, `device_removed`, `replaced`, `no_match`, `taken`, `no_usernames`.

Any request about a chat from a caller with no seat in it gets the same `not_found`, whether or not the chat exists. A seat that left or was removed gets `left` or `removed`.

What is wrong with a device is said before the server looks at any chat:

- `statements_needed`: this server has no statement that lists the device. Bring them all and ask again. If it still says so, it has another history of the set.
- `device_removed`: the device was on the list and is not now. It can still read the statements up to the one that left it out. Believe it only when they say so too.
- `replaced`, with status 503: the seat belongs to a set now. An app from before sets takes that for a server that is away, and keeps everything.

About usernames:

- `no_match`: the username and password don't go together. A username that nobody has gets the same answer.
- `taken`: someone else has this username.
- `no_usernames`, with status 503: the server's secret is missing, so its operator has to bring it back. Chats go on.

| Request | Does |
|---|---|
| `POST /v1/sets/{set}/statements` `{statements, shows?, had?, kept?}` | Takes the statements that follow the newest it has, and returns `{n, had}`. `n` is the newest it has now. `had` is the server's own word for that. Keep the latest one, for a [restore](#restores). It needs no credential, since anyone may bring them. The ones it has already must be the same, or it answers `conflict`. `shows` is what the calling device shows here, once for the set and once for each set that became part of it, at most 16. With those it closes the open links of devices that are out. A device that signs itself out shows its own. One request takes at most 1000 statements, and a longer history comes in several. Send `had` and `kept` after a restore. |
| `GET /v1/sets/{set}/statements?after=N` | Returns `{statements}`, all after number N, to a device that is or was on the list. One that is on it also gets `had`, and `kept` if the set has or had a username. |
| `POST /v1/users/open` `{username, proof}` | Returns `{set, note, statements, had, kept}` for the right proof: the note for the password, and all of the set's statements. A device of the set sends what it shows as well, and its wrong guesses then have a count of their own. |
| `POST /v1/users/change` `{statement, change, sig, shows}` | [Changes the list](#usernames-notes-and-documents) and what belongs to the username, or neither. Returns `{n, had, kept}`. The first change gives the set its username, and the server has to know the set already. |
| `GET /v1/sets/{set}/documents?after=V` | Returns `{count, documents:[{device, ver, body}], more?}` to a device on the list: the documents written after number V, the oldest first. `count` is the newest number. With `more`, ask again from the last one. |
| `PUT /v1/sets/{set}/document` `{body, on?}` | Replaces the calling device's document and returns `{ver}`. With `on`, the `ver` it is based on, it is refused with `stale` if another process has written since. |
| `POST /v1/chats` `{chat, seat, credential_hash?, card}` | Starts a chat with one seat. Repeating it is fine. The seat belongs to the set the caller shows, or has the credential. |
| `PUT /v1/chats/{chat}/seats/{seat}/set` `{sig}` | Gives a seat with a credential to the caller's set. |
| `POST /v1/chats/{chat}/links` `{id, proof_hash, note, history}` | Makes a link. `history` is `now` or `all`. Lasts 14 days. |
| `DELETE /v1/chats/{chat}/links/{id}` | Revokes a link. Only its maker may. |
| `POST /v1/links/{id}/look` `{proof}` | Returns `{chat, note, expires}` for an open link. |
| `POST /v1/links/{id}/join` `{proof, seat, credential_hash?, card}` | Spends the link and creates the seat in one transaction. Returns `{chat, from, invited_by}`. The same seat repeating the same join succeeds again. |
| `GET /v1/chats/{chat}/log?after=N` | Returns `{head, entries}`: up to 500 entries after position N, never earlier than the seat's `from`. |
| `POST /v1/chats/{chat}/log` `{id, body, files?}` | Appends a post. `id` is 16 random bytes in hex. The same ID from the same seat returns its position again. The IDs of endings are refused with `conflict`. `files` lists the files it carries, up to 30. |
| `POST /v1/chats/{chat}/files` `{id, size}` | Starts an upload and returns `{next}`, the first piece the server needs. Repeating it finds where to carry on. `files_full` and `chat_files_full` mean there is no room. Messages still go. |
| `PUT /v1/chats/{chat}/files/{file}/{n}` | Takes sealed piece `n` as raw bytes, in order. Returns `{next}`. |
| `GET /v1/chats/{chat}/files/{file}/{n}` | Returns sealed piece `n` as raw bytes to a seat that may read the post. |
| `GET /v1/health` | Returns `{hilltop, protocol, files, sets, users}`. `files` is the largest file this server takes, in bytes. Without it, the server takes none. `sets` is 1 when seats can belong to a [set](#sets), and `users` when a set can have a username. |
| `GET /v1/chats/{chat}/state` | Returns `{epoch, prev_epoch, base, head, rev, seat, from, eldest, seats, links, ver}`. `ver` counts what has been written to the caller's card and marker. A seat that the caller's links let in has `through`, and the caller's own links have `device`: the mark of the device that made the link. |
| `PUT /v1/chats/{chat}/seat` `{card?, marker?, on?}` | Replaces the caller's card or marker and returns `{ver}`. With `on`, the `ver` it is based on, it is refused with `stale` if another device has written since. |
| `POST /v1/chats/{chat}/seats/{seat}/end` `{sig}` | Leaves (own seat) or removes (another's, only by `eldest`). `sig` signs `hilltop/m1/end`, the chat, the actor and the target. The entry's ID is the first 16 bytes of the SHA-256 of `hilltop/m1/end-id`, the chat and the seat, or a random one if something has that. |
| `POST /v1/chats/{chat}/replay` `{entries}` | After a restore, gives back entries the server forgot. |
| `POST /v1/stream` `{chats:[{chat, credential}], set?}` | Streams changes. `set` is what a device shows, to follow its own set. |

An entry is `{pos, id, kind, seat, by, at, body, sig}`. The server writes `joined` (with `by`, the inviting seat), `left` and `removed` (with `by` and the signature) itself. A `post` carries a sealed `body`.

A guest invited with `now` reads from their own arrival. A guest invited with `all` reads from where their inviter could. The server enforces this on every read. Seats that ended before a reader's `from` are not listed to them.

This boundary is the server's doing, not the encryption's. Every seat in a chat holds the same key, so a dishonest server working together with a guest could hand that guest earlier messages, and the guest could read them. Rotating the key when someone joins would close this. The `k` in every sealed value leaves room for it.

Leaving or removal closes the seat's own open links. When the last seat leaves, the server deletes the chat.

## The stream

The answer to `POST /v1/stream` is newline-delimited JSON that stays open. The first line is `{"ready":true,"epoch":"…","chats":[{"chat","head","rev"} or {"chat","gone":"<code>"}]}`. After that, `{"chats":[…]}` whenever a chat's log (`head`) or its seats and links (`rev`) move, and `{"chat","gone"}` once if the seat's place ends. A stream never carries content and reports nothing further about a chat once it is gone. A blank line every 25 seconds keeps the connection alive.

With `set`, the first line also has `"set":{"n":4,"docs":17}`: the number of the newest statement, and of the newest document. The same comes again whenever either moves. `"set":{"gone":"<code>"}` comes once: in the first line when the device is out or the set has no username, and later when the username is given up. When the device is taken off the list later, the stream ends without it, and the next one says so. A stream may follow a set and no chats.

A client subscribes first and then reads the log, so nothing falls between the two. A subscriber too slow to keep up is disconnected and catches up when it reconnects.

When a device is taken off its set's list, its streams are closed before the request that did it is answered.

Only seats and sets hold a stream open. When nothing on a stream is left to report on, at the start or later, the server sends what it has to say and closes it. A client treats that as an answer, not an outage, and waits longer each time before asking again. Each network address may hold 256 streams at once. More are refused with `rate_limited`.

## Restores

A restored server has gone back in time. It starts a new epoch, closes every link it knew and records for each chat the last position of the snapshot as `base`.

A client that sends the `Hilltop-Epoch` it last saw is refused with `restored` until it has recovered. To recover, it reads `state`. If `prev_epoch` is the epoch it knew, positions up to `base` are unchanged. Otherwise it trusts nothing. It sends everything it holds after that point to `replay`, in order, and reads the log again from there.

**Sets come first.** The restored server may list a device that has been removed since. So before anything else, a device brings it all the statements it has, with the new epoch in the header or none. It also gives back the latest `had` from before. That is `<epoch>.<n>.<proof>`, and only the server can make the proof, so nobody else can say what it once knew. A device that was out by statement `n` was out before the restore. So the server also ends the seats that its links have let in since, and those they let in, even when whoever let them in has left. It ignores a `had` from the present epoch or one it didn't write, and takes the statements all the same. Nobody signs these endings, and readers show them as unverified. If the server is brought two histories that part ways, it keeps the one it heard first.

With them goes the newest `kept`. The server takes it back only for the very statement that is its newest, so an older password never returns, and neither does a username that was given up. It is left out while someone else has the username. They may have given it up before the restore, with the server still to hear of that. So while `GET …/statements` answers without the `kept` that a device has for the newest statement, the device brings it again whenever it connects.

`replay` keeps each entry once: a post by its ID, and an ending by its seat. A post needs its author's signature, and the author need not be a seat the restored server knows, since people who joined after the snapshot wrote real messages. A member could therefore add entries under a key that was never a seat. Readers show those as from a former member. A leaving needs the leaver's. A removal needs the signature of the seat that is longest-standing at that point of the replay, the same rule as when it first happened. It also ends the seats that the removed one let in since the restore, and those they let in, which nobody signs. Guests of someone who left by themselves stay. A join cannot be proved again and is skipped, so a seat created after the snapshot must join with a new link. `replay` is refused on a server that has never been restored.

## Limits

Every limit is in `internal/meet/server/limits.go` beside the abuse it prevents. New chats, new sets, new usernames, failed link attempts and open streams are counted by network address. An IPv6 network of the size one connection gets (a /64) counts as one. Statements for a set the server already has are not, and neither are changes to a username that exists, so nobody can hold up a removal.

Guesses at a password are counted for each username, whether or not it exists, and for each network address. Only wrong ones count. A device on the list has a count of its own instead, so strangers who keep guessing don't stop its person from removing a device.

A request body must arrive within 30 seconds, and a piece of a file within two minutes. A file can be up to 100 MiB. Each chat has a storage ceiling, and files have room of their own that can never crowd out messages. None is a cap on members, agents or chats.
