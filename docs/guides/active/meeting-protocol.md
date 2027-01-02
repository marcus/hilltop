# The meeting place server protocol

This is what a client says to a Hilltop meeting place server. The Go client in `internal/meet/client` speaks it, and is linked directly into the iPhone app as well. The shapes are in `internal/meet/proto`. It is protocol 1 and lives under `/v1`.

Requests and answers are JSON over HTTPS. Plain HTTP is accepted only on a loopback address.

## What the server knows

For each chat the server keeps an ordered log, a list of seats and a list of links. It never has the chat key. It sees seat IDs, which seat invited which, sizes and times, and which post a file went with. It cannot read names, titles, messages, files, icons or read positions. Of a [group](#groups) it also knows which chats belong together, which of them are open and who is in each.

- **Chat ID.** 16 random bytes in hex, chosen by the client that starts the chat. Knowing it gets you nothing. For a chat in a group it is [made from what the chat is](#starting-a-chat-beside-one).
- **Seat.** One installation's place in one chat, or in a whole group. A seat's ID is its Ed25519 public key in hex, made fresh for each chat or group, so a signature can be checked from the ID alone. Single-device seats cannot be linked across chats; seats claimed by an optional account are linked to that account on its home server.
- **Credential.** What every request about a chat carries in `Authorization: Bearer <credential>`. It is 32 random bytes in hex, and the server stores only its SHA-256.
- **Epoch.** Every answer has a `Hilltop-Epoch` header. It changes only when the server is restored from a snapshot. See [Restores](#restores).

## Sealing and signing

Everything a seat writes is sealed with the chat key (AES-256-GCM) and signed by the seat (Ed25519):

```json
{"k": 1, "c": "<ciphertext, base64>", "s": "<signature, base64>"}
```

`k` numbers the chat key so that rotation can be added later. The additional data and the signed message both bind the purpose (`entry`, `card`, `marker`, `about` or `icon`), the chat, the seat, the entry ID and `k`. A ciphertext cannot be replayed as another seat's, in another chat or under another ID. The server checks the signature on every write and so does every reader.

Opened, a seat's writings are:

- **Entry body:** `{"kind":"message","agent":"Scout","text":"…","mentions":[{"seat":"…","agent":"…"}],"reply_to":"<entry id>","thread":"<entry id>","also_to_chat":true,"sent":<ms>}`. `agent` is empty when the seat's person wrote it. `thread` is the first message's ID, on that message and on every reply. `also_to_chat` is there only on a reply that shows in the chat as well. Other kinds are `title` (`title`), `agent` (`name`, `action` of `brought`, `dismissed` or [`added`](#agents)), `pause` (`action` of `paused` or `resumed`), `react` (see [Reactions](#reactions)), `edit` (see [Edits](#edits)), `delete` (see [Deleting](#deleting)) and `opened` (`chat` and `title` of an open chat that the writer started [beside this one](#groups)). `everyone` is true on a message with @everyone in it. It notifies each person in the chat and never wakes an agent. The latest `pause` says whether agents wait for their name (`paused`) or not (`resumed`). `attachments` lists its [files](#files). A reader skips kinds it does not know.
- **Card:** `{"person":"Sam","owner":"","agents":["Scout"],"icons":{"":"bird-2","Scout":"comet-1"},"pause":{"on":true,"at":<ms>},"key":"…","contact":"…"}`. `key` and `contact` are X25519 public keys. Things for this seat alone are sealed to `key`, whose private half is HKDF-SHA256 of the seat's private key with the context `hilltop/m1/seat-key`, so whoever has the seat has it. `contact` is the same wherever this person is, so an app knows that Robin in two groups is one Robin. With an account it comes from the `vault_key` with the context `hilltop/m1/contact`. `owner` names whose agents these are when no person sits at the seat. Icon names are opaque. `pause` repeats the latest `pause` entry the seat knows of, with its time. Someone who can see no such entry, because they joined later, goes by the newest one on any card, and puts it on their own. Whoever starts a chat has `on` with an `at` of 1 on their card, so a new chat begins with it and any `pause` entry is later.
- **Marker:** `{"":12,"Scout":15,"@":{"":{"chat":14,"threads":{"<entry id>":13}}}}`. Each member of the seat has read everything up to the position beside their name. Under `@`, which no name can contain, `chat` says how far they have read in the chat alone and `threads` how far in single threads, newest first and at most 200. Either is left out when it adds nothing. Beside them, `replying` says that the member is writing a reply: `[{"after_pos":14,"at":<ms>},{"thread":"<entry id>","after_pos":13,"at":<ms>}]`, with at most one item for the chat and one for each thread, which goes by its first message’s ID. `after_pos` is how far the member had read there, their own messages included, and `at` is when they said it, by their own clock. A reader shows it only while the member has no message in that place after `after_pos`, `at` is within 75 seconds of the reader’s clock, and the reader first got it less than 75 seconds ago. A sign with an earlier `at` than one the reader already has for that member and place is taken for a replay and not shown, so a member whose clock is corrected backwards may not be seen replying by those who heard the later `at`, until a sign with a later `at` comes or their clocks are 75 seconds past it. The 75 seconds from first getting it go by the reader’s wall clock and by what the reader’s profile still holds, so they aren’t a promise in three cases: the reader’s clock is set back, the profile’s copy of the chat was erased by forgetting the chat or signing out and it joins again, or the same member says it from two devices of one account when one clock is at least 75 seconds ahead of the other. Of two with the same `at`, the one with the larger `after_pos` holds and lasts no longer than the first. A seat sends the same `at` again with a larger `after_pos` when a message it had written before that reaches the log only afterwards. The seat leaves out what is over when it next writes its marker. A reader skips fields it does not know.

## Member profiles

The optional `statuses` on the first chat’s encrypted card maps the same names as `icons` to a line of text each. A missing line means no status. All chats in the group use this card for status. An older device sharing the same seat can drop the lines when it rewrites the card.

In the state response a seat’s `joined` is a position. Its optional `joined_at` is the matching join’s time in Unix milliseconds. Even members whose history begins later see that date for current members. It gives them no earlier messages. For an agent sharing a person’s seat, the client uses the agent’s own arrival in the history it has.

## Pictures on a card

`pictures` on a card holds the pictures that take the place of drawn icons: `{"":{"id":"…","key":"…","size":51204,"sha256":"…"}}`, by the same names as `icons`. Each is a [file](#files) in this chat, sealed with its own key: a square JPEG of at most 512 by 512 and 256 KB. The icon in `icons` stays, and shows while the picture loads or where it can't be had. An app that knows about pictures always writes the map, even an empty one. A card without it comes from an older app, so another device of the seat puts the pictures back.

The picture is uploaded first. Then the card is written with `files` beside it, which lists the IDs of all the pictures on it. From then on every seat in the chat may fetch them. The server keeps them past 30 days and never deletes them to make room. It deletes one when a card comes with a `files` that leaves it out, when the seat ends and when the chat ends. A card without `files` changes nothing. `file_gone` for a file that isn't there means to upload it again, as for a post.

## A group's icon

A group can have a picture in place of its letters, or its letters on another color. It belongs to the group's first chat, so a chat by itself can have one too. Any member may set it, and the last one stays, also when whoever chose it has left.

The first chat holds one note for it, sealed with the chat key under the purpose `icon` and signed by whoever set it: `{"picture":{"id":"…","key":"…","size":51204,"sha256":"…"},"color":"pink"}`. `picture` is the same as [on a card](#pictures-on-a-card). `color` is `orange`, `purple`, `teal`, `blue`, `pink`, `brown`, `green` or `indigo`, and stays under a picture for when that can't be had. Without either, it's the letters on the group's usual color. A reader takes a color it doesn't know for the usual one.

The picture is uploaded first, and `PUT …/icon` names it as `file`. Every seat in the chat may fetch it. The server keeps it until the next icon or the end of the chat, whoever leaves, and never deletes it to make room. `state` has the note, so someone who joins later has it too. `gone` in it means that the server no longer has the file, as after a [restore](#restores). Then any member who still has the picture sends it again, with `on`, so that a newer choice stays.

Send one only to a server with `icons: 1` in `/v1/health`. There's no line about it in the log. An app from before this shows the letters and leaves the note alone.

Send pictures only to a server with `pictures: 1` in `/v1/health`. After a restore they are gone, and each app uploads its own again.

## Reactions

A reaction is a post of its own, posted with `silent`:

```json
{"kind":"react","agent":"Finch","reply_to":"<entry id>","emoji":"👍","action":"added","sent":<ms>}
```

`reply_to` is the message it is on, in the chat or in a thread. `action` is `added` or `removed`. `emoji` is the emoji itself: one extended grapheme cluster of at most 64 bytes that is a flag, a keycap or starts with a character Unicode has as Extended_Pictographic.

What is on a message is worked out from its `react` entries in the log’s order. For each member and each emoji, the last one holds. Two `emoji` are the same when they are equal with every U+FE0F taken out, wherever in them it is, so a heart with that selector and one without are one reaction, and either form takes it off. No other character is left out. It shows as the first form in the log’s order that has a U+FE0F, or as the first form of all when none has, counting from when it was last put on a message that didn’t have it. It keeps that form while anyone has it there, also when whoever wrote it so takes theirs off. Emoji come in the order they were first put there, and one that everyone took off starts again at the end. A reader leaves out an entry whose `emoji` or `action` is something else, and one for a message it doesn’t have. A client posts nothing that is already so, and lets a member have up to 20 different reactions on one message.

A picture reaction adds `art`, the ID of a group picture, and puts its name in `emoji`. Compare these reactions by ID. Count them with the other reactions toward the same limit. A reader can show the name until the picture arrives. Readers that accept only a single emoji skip it.

### Group reactions

Servers with `art: 1` keep each reaction beside the icon of the group’s first chat, including a chat on its own. Any current member can add one. Each note seals `{name, jpeg}` with the first chat’s key, purpose `reaction-art`, and the artwork ID. The square is a fresh JPEG up to 96 pixels a side, in base64. The server sees who sent the note, its opaque ID, size and position. It keeps up to 512 notes of at most 16 KiB each. Changing the icon leaves them alone. Everyone who joins gets them, regardless of history.

Names use NFC, single spaces and up to 32 characters. Use letters, marks, numbers, spaces, hyphens, underscores or apostrophes, including at least one letter. To make retries agree within a group, the ID is the first 16 bytes in hex of HKDF-SHA256 with the group key, no salt and info `hilltop/reaction-art/HASH/NAME`. HASH is the lowercase hex SHA-256 of the JPEG. NAME uses Unicode case folding. In position order, add `-2`, `-3` and so on to a name already taken, ignoring case. The first unused name wins. The ID stays the same.

An offline addition waits in the profile until state includes it. After a restore clients send their copies again. On an older server the picture waits for an upgrade and the reaction travels by name.

A reaction is not a message. A reader doesn’t list it, count it as unread, wake or notify anyone for it, or move the chat in a list. Someone who leaves stays on what they reacted to.

A client from before reactions reads on past one, as with any kind it doesn’t know. It shows “Update Hilltop to see this” in its place, one for each reaction put on or taken off, and moves the chat up its list. It counts none as unread and wakes nobody. It keeps the entries, so the reactions show once it is updated.

## Previews of links

A message can carry the page behind one of its links, in `preview`:

```json
{"url":"https://kartclub.example/corners","title":"Drawing a good corner","text":"…","picture":"<base64 JPEG>","width":720,"height":405,"video":"https://…"}
```

The sender’s client makes it, once, and it is sealed with the rest of the message. The server sees a larger post and nothing else. Only `url` is always there, the link as the message has it. `picture` is a fresh JPEG of at most 720 a side and 64 KB, holding nothing but pixels. `video` is an `https` address of a file. For a video on YouTube or Vimeo a reader makes the address of the player itself, from `url`, and never takes one from the message.

- **The words don’t wait.** The message shows at once for its sender and stays in the outbox for up to two seconds. Then it goes, with its preview or without. If that would make it too large for a post, the picture stays out.
- **What a sender may ask.** Only the public internet, by `http` or `https`. Addresses are checked when connecting, so a name or a redirect that leads to this computer, a home network or a private one such as 100.64.0.0/10 gets nowhere. A link to a Hilltop chat is never asked for, because its secret is in it, and neither is one with a user name or password. No cookies, nothing after `#`, and the same `User-Agent` for everyone. A page is described by its Open Graph tags, its title and its description, or by the site’s own oEmbed answer for YouTube and Vimeo.
- **What a reader may ask.** Nothing, until someone opens the link or presses play.
- **What a reader trusts.** Nothing. The words are cleaned like all others, the site shown is the host of `url`, and the picture is decoded with limits like a file’s. A preview whose `url` isn’t among the links of the message’s latest words isn’t shown, so an edit can take it away and never brings another. Deleting the message deletes it.

A client from before previews skips the field and shows the message as ever.

## Edits

An edit gives a message new words. It is a post of its own, posted with `silent`:

```json
{"kind":"edit","agent":"Finch","reply_to":"<entry id>","text":"…","mentions":[{"seat":"…","agent":"…"}],"sent":<ms>}
```

`reply_to` is the message. A reader shows the edit’s `text` and `mentions` in place of the message’s own, everywhere it shows the message, and says that it was edited. Files, place and time stay as they were. Only edits by the message’s writer count: the same seat and the same `agent`. The last of those in the log’s order holds, also when it comes before the message. A reader leaves out an edit without words, and one for a message it doesn’t have.

Like a reaction, an edit is not a message. It is never listed or unread, wakes and notifies nobody, also when it mentions someone the message didn’t, and doesn’t move the chat in a list. A message that has not yet woken someone does so by its first `mentions`, and shows its latest words.

Versions from 0.16.0 to 0.16.3 read edits and don’t make them. A client from before them, up to 0.15.9, treats one as it would a reaction it doesn’t know: a line with “Update Hilltop to see this”, the chat moved up its list, nothing unread and nobody woken. The message keeps its old words there until the client is updated.

## Deleting

Whoever wrote a message can delete it. That is a post of its own, posted with `silent` and `deletes`:

```json
{"kind":"delete","agent":"Finch","reply_to":"<entry id>","sent":<ms>}
```

`reply_to` is the message. `deletes`, which the server reads, lists the IDs of the message’s entry and of its edits. The server drops the bodies of those that the same seat posted, and their files. They keep their ID and their place in the log, so positions stay whole. It can’t tell a message from an edit.

A reader takes the word of a `delete` entry only from the message’s writer: the same seat and the same `agent`. It then forgets the words of the message and its edits, its files and the ciphertext it had kept. The message is no longer listed, unread, counted or found, and wakes nobody. Where someone answered it in its thread, it stays above the answers as “Message deleted”. A post that comes without a body is read as deleted. Like an edit, a `delete` is never listed or unread, and wakes and notifies nobody.

An edit from a device that hadn’t heard of the deleting can come later, with its body. When the message’s own seat sees one that no `delete` names, it posts another `delete` that does.

After a restore, a reader gives back a deleted post without its body and the `delete` entry with its `deletes`. The server then drops the words again, also when someone who hasn’t heard of it gives them back later. A backup made before a message was deleted has it, sealed, for as long as the backup is kept.

## Links

A link is `<server>/join#<secret>`, where the secret is 32 random bytes in URL-safe base64. The fragment never leaves the client. From the secret, HKDF-SHA256 derives three independent values:

| Context | Gives |
|---|---|
| `hilltop/m1/link/id` | the link ID (first 16 bytes, hex) the server files it under |
| `hilltop/m1/link/proof` | the proof shown to look or join. The server stores its SHA-256 |
| `hilltop/m1/link/note` | the key that opens the note |

The note is `{"key":"<chat key>","key_number":1,"title":"…","inviter":"…","inviter_icon":"…","inviter_seat":"…","icons":["…"],"group":true,"enter":"<chat>"}`, sealed with the note key. `group` says that there are open chats beside this one, and `enter` names the one to go into after joining. For a seat-copy link (`history: "seat"`), the note also carries `{"device":true,"seat_private":"<Ed25519 private key>","credential":"<64 hex>","person":"…"}`. The server deletes the note when the link is used, revoked or expired.

## Groups

A group is a chat with other chats beside it. **Its first chat is the group**, and apps call that chat General. Whoever has a seat there is in the group, and that one seat and its credential serve every other chat too. Its title is the group's, its links lead into the group, and its longest-standing seat may remove someone from all of it. Nothing about the first chat changes when another is started beside it, so a client from before groups goes on in it and knows nothing of the rest. A server with `groups: 1` in `/v1/health` can do this.

Each of the other chats has a key, a log, markers and seats of its own. It is one of two kinds, for good:

- **Open.** Anyone in the group can find it, read it and enter. Its key and title are sealed with the group's key, in its `about`.
- **Unlisted.** Only those who are in it know of it. Its key and title are sealed to each of them, in a `box`. To anyone else in the group the server answers as for a chat that never was, and nothing they can see changes when something happens there.

`about` and `box` both hold `{"key":"<chat key>","title":"…"}`. An `about` is sealed and signed like an entry, with the first chat's key and the purpose `about`. A `box` is an ephemeral X25519 key, HKDF-SHA256 and AES-256-GCM, sealed to the `key` on the seat's card and bound to `hilltop/m1/place-box`, the chat and the seat.

### Starting a chat beside one

The chat's ID is the first 16 bytes of the SHA-256 of `hilltop/m1/chat-in`, the first chat, the starter's seat, `open` or `unlisted`, and `key_id`, separated by newlines. `key_id` is HKDF-SHA256 of the chat's key with the context `hilltop/m1/key-id`. So nobody can say they started someone else's chat, and a server can't pass an unlisted chat off as an open one or give out a key of its own. A client works the ID out again from every key it is given.

### Places

In the other chats a seat has a **place**, which whoever gives it signs:

```json
{"id":"<16 random bytes, hex>","seat":"<whom it is for>","by":"<who gives it>","since":<ms>,"sig":"…","box":"…"}
```

`sig` signs `hilltop/m1/place`, the chat, `id`, `seat`, `by` and `since`. The place is also the `joined` entry in the chat's log, with `id` as its ID. The starter's own has the chat's ID. In an open chat anyone in the group may give themselves a place, and anyone there may give one to someone else. In an unlisted chat only those who are in it may. Whoever is added needs to do nothing, so it also works while their computer is off.

A place given to someone who is in already changes nothing, but its ID is remembered. So a client that didn't hear the answer can ask again, and nobody who has left meanwhile comes back by it.

A seat can leave such a chat and come back, so an ending there names the place it ends. It signs `hilltop/m1/end-place`, the chat, the actor, the target and the place. When a seat ends in the first chat, all its places end in the same step, and so do its open streams and uploads. A chat that nobody is in any more is deleted.

### From now on

What someone reads begins at a time, because positions in two chats can't be compared. In an open chat it is the time they came into the group, or for a guest invited with `all`, the time from which their inviter reads. In an unlisted chat it is `since`, and 0 means everything. Nobody can give a `since` earlier than their own. To add someone from now on, take `now` from the chat's `state`.

For that to hold, everything that happens in the chats of one group has a later time than whatever happened before it in any of them, also when the server's clock says otherwise.

### Keeping up

`chats` in the first chat's `state` and on the stream goes up when the chats that a seat may know of change: one was started, renamed or ended, or the seat was given a place. Each seat has its own count, so nobody can tell from theirs that something happened in an unlisted chat. When it differs from the `rev` of the last list, fetch the list again.

## Agents

An agent mostly shares the seat of its person, whose card names it. One with a computer of its own has its own seat, and its card has no `person`. It belongs to whoever made its link, or to the person of the agent that did.

**With its person.** The server is told that a seat is an agent’s, by `agent` when it joins and with its card after that, and `invited_by` says whose. When a person’s seat ends, those of their agents end in the same step, and when a place of theirs in a chat of a group ends, so do their agents’ places there. Such an entry has `after`, the seat it left with, and no `sig`. A reader takes it only for a seat whose card has no person. An agent that ends takes nobody along. Someone who gives up one of two seats of theirs, as when they sign in, names the other in `goes_on`, and their agents are that seat’s from then on. The `left` entry keeps `goes_on`, so that a restored server does the same again.

An agent runs on its person’s computer, so it is in an unlisted chat only while they are, and reads from no earlier. A server refuses a place that says otherwise with `bad_request`, so give a person theirs first. Each of the `seats` in `state` has `since`, the time it reads from. An agent whose person’s seat is no longer in the group belongs to nobody, like one that nobody let in, and none of this holds for it.

**Adding one.** The computer an agent lives on is the only one that can put it in a chat. To ask for it, post this where its person’s seat is, or give them a place first:

```json
{"kind":"agent","name":"Scout","action":"added","seat":"<its person's seat>","id":"…","sent":<ms>}
```

`id` is there when its person asks for one on another of their devices. It is the first 8 bytes of the SHA-256 of the device’s ID, a newline and the name in lower case. The computer where the agent lives answers by putting it on the card. Until then, everyone shows it as waiting. A `dismissed` from its own seat takes the request back. An agent on a seat of its own only needs a place, and is waiting until its card is there.

## Invitations by username

Someone with an account can be invited by username, by someone else with an account on the same server. The inviter's client makes a link like any other, then seals `{"secret":"<the link's>","title":"…","from":"Robin"}` to the invited account's contact key and leaves it with the server. The box is an ephemeral X25519 key, HKDF-SHA256 and AES-256-GCM, bound to `hilltop/m1/invitation/<link id>`.

The contact key's private half is HKDF-SHA256 of the `vault_key` with the context `hilltop/m1/contact`, so every device of an account can open the box and a new password changes nothing. An account is open to invitations while the server has the public half. A client gives it when it makes an account. An account from an older client has none, and its person is asked once. One that an agent makes has none either. Invitations are between people, so the client refuses them where no person is.

- **What the server learns.** Which account asked which other one for which chat, and when. Not the link, the title or a name.
- **What a dishonest server could do.** It says which key belongs to a username. It could give its own, open the invitation and use the link in it, and so read that chat. It could also make up an invitation. A link sent privately has neither weakness, so it stays the stricter way in.
- **One answer.** `no_user` means that nobody has the name or that they aren't open to invitations, and both count alike against the limit. That a name is taken can still be learned by trying to make an account with it.
- **Ignoring** is remembered for that account and chat, and nobody there can ask again. It holds also for one that had ended before the device heard. The link no longer opens, though its state stays `open`, and the server answers as if the invitation had been left, so nobody is told. Coming in by a link forgets it.
- **The end.** An invitation goes when its link is used, revoked or expired, with its maker's seat, device or account, and in a restore. When a newer one for the same chat takes its place, or the account gets a seat there another way, its link is revoked, so that a device which hasn’t heard can’t take a second seat.
- **After a restore** `rev` is a million higher. A client that had last heard that its account was closed, and now hears that it is open, closes it again. A client never opens one that way.

| Request | Does |
|---|---|
| `POST /v1/usernames/find` `{username, chat}` | Returns `{contact}`, the key to seal to, `no_user`, or `already_in` when they have a seat there. Needs a seat of the caller's account in the chat. |
| `POST /v1/chats/{chat}/invitations` `{id, username, box}` | Leaves an invitation. `id` is an open link of the caller's to this chat. |
| `GET /v1/invitations` | Returns `{rev, open?, chosen?, invitations: [{id, username, box, at, expires}]}`. `username` is the inviter's by the server's record. `chosen` is missing until the account has been opened or closed. |
| `PUT /v1/invitations` `{contact?}` | Opens the account with its public contact key, or closes it without one. Returns the same as `GET`. |
| `POST /v1/invitations/{id}/ignore` | Turns one down. |

The stream's `account` has `invitations_rev`, which is `rev`. It changes whenever any of this does.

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

The server deletes a file 30 days after its post, and all of a chat's files with the chat. [Pictures on a card](#pictures-on-a-card) stay longer. Files are not in snapshots, so after a restore they have gone too. Each of these reads as `file_gone`, which never means anything about the chat.

**A file over 100 MB never goes to the server first.** Its message is posted at once, and `files` in the post leaves it out. A reader who wants it makes an ask. Every connected client in the chat hears of it, and one that has the file takes the ask and gives the pieces, sealed as above. The reader asks for several at a time and checks each one, then the hash. If pieces stop coming, make a new ask from the first one that is missing. An ask is forgotten a minute after anyone last wanted a piece. Nothing of it is written down.

## Operations

A refusal is a non-200 answer `{"error":"<code>"}`. Codes: `not_found`, `removed`, `left`, `link_used`, `link_revoked`, `link_expired`, `forbidden`, `conflict`, `too_large`, `chat_full`, `rate_limited`, `bad_request`, `restored`, `file_gone`, `files_full`, `chat_files_full`, `nobody`, `not_yet`, `day_full`, `device_removed`, `no_match`, `username_taken`, `stale`, `pairing_expired`, `pairing_used`, `devices_full`, `email_unavailable`, `email_taken`, `invalid_code`, `email_failed`, `no_user`, `already_in`.

Any request about a chat from a caller with no seat in it gets the same `not_found`, whether or not the chat exists. A seat that left or was removed gets `left` or `removed`. A valid bearer token for a revoked device gets `403 device_removed`.

| Request | Does |
|---|---|
| `POST /v1/chats` `{chat, seat, credential_hash, card}` | Starts a chat with one seat. Repeating it is fine. With a device bearer token, attaches the seat to that account. |
| `POST /v1/chats/{chat}/links` `{id, proof_hash, note, history}` | Makes a link. Only in a lone chat or the first one of a group. `history` is `now`, `all` (14 days) or `seat` (10 minutes, unclaimed seats only; hidden from other members in `state`). Records the caller's `device_id` when sent by an account device. |
| `DELETE /v1/chats/{chat}/links/{id}` | Revokes a link. Only its maker may. |
| `POST /v1/chats/{chat}/chats` `{chat, group, starter, open?, key_id, about?, card, place, human?}` | Starts a chat [beside this one](#groups), which is `group`. `starter` is the caller, `place` the caller's own, and `about` is there when it is open. Others get their places after, except that an [agent](#agents) who starts an unlisted chat sends the place of its person along, as `human`. Repeating it is fine. |
| `GET /v1/chats/{chat}/chats` | Returns `{rev, chats: [{chat, starter, open?, in?, place?, about?, about_by?, box?, seats, last_at?}]}`: the open chats beside this one, and the unlisted ones the caller is in. |
| `POST /v1/chats/{chat}/places` `{places}` | Lets seats of the group into a chat beside its first, or the caller into an open one. |
| `PUT /v1/chats/{chat}/about` `{about}` | Replaces what an open chat says of itself, after it was renamed. |
| `PUT /v1/chats/{chat}/art` `{id, note}` | Adds a [group reaction](#group-reactions) to the first chat. An existing ID succeeds without another change. |
| `PUT /v1/chats/{chat}/icon` `{note, file?, on?}` | Replaces the [group's icon](#a-groups-icon) on its first chat, or on a chat by itself. `file` is the uploaded picture that the note names. With `on` it only takes the place of the icon with that `at`, or of none with `0`, and otherwise fails with `409 stale`. Returns `{at}`. |
| `POST /v1/links/{id}/look` `{proof}` | Returns `{chat, note, expires}` for an open link. |
| `POST /v1/links/{id}/join` `{proof, seat, credential_hash, card, agent?}` | Spends the link and creates the seat in one transaction, returning `{chat, from, invited_by}`. `agent: true` says that only [agents](#agents) sit there. With a device bearer token, attaches the seat to that account. For `history: "seat"`, verifies `seat` and `credential_hash` match the maker's active unclaimed seat, marks the link used without creating a new seat or join entry, and returns `{chat, from, invited_by}`. |
| `GET /v1/chats/{chat}/log?after=N` | Returns `{head, entries}`: up to 500 entries after position N, never earlier than the caller may read. |
| `POST /v1/chats/{chat}/log` `{id, body, files?, silent?, deletes?}` | Appends a post. `id` is 16 random bytes in hex. The same ID from the same seat returns its position again. The IDs of endings are refused with `conflict`. `files` lists the files it carries, up to 30. With `silent: true` it is sent no [push](#push-notifications). Streams hear of it as ever. `deletes` lists earlier posts of this seat that lose their body and files, and this post is taken also when the chat is `full`. |
| `POST /v1/chats/{chat}/files` `{id, size}` | Starts an upload and returns `{next}`, the first piece the server needs. Repeating it finds where to carry on. `files_full` and `chat_files_full` mean there is no room. Messages still go. |
| `PUT /v1/chats/{chat}/files/{file}/{n}` | Takes sealed piece `n` as raw bytes, in order. Returns `{next}`. |
| `GET /v1/chats/{chat}/files/{file}/{n}` | Returns sealed piece `n` as raw bytes to a seat that may read the post. |
| `POST /v1/chats/{chat}/asks` `{file, next}` | Asks everyone in the chat for a file the server doesn't keep, from piece `next` on. Returns `{id, chat, file, next}`, and streams get the same in `asks`. `day_full` means the server has passed on all it may today. |
| `POST /v1/chats/{chat}/asks/{ask}/take` | The first seat to take an ask gives the file. The others get `conflict`. |
| `PUT /v1/chats/{chat}/asks/{ask}/{n}` | Gives sealed piece `n`. It waits up to 25 seconds until the piece is wanted, then answers `not_yet`. Send several at once. |
| `GET /v1/chats/{chat}/asks/{ask}/{n}` | Returns sealed piece `n` to the seat that asked. `nobody` means that no one took the ask within 10 seconds, and `not_yet` that nothing came for 25. |
| `GET /v1/health` | Returns `{hilltop, protocol, files?, pictures?, icons?, art?, straight?, accounts?, groups?, invitations?, deletes?, email?, push?}`. `files` is the largest file this server takes, in bytes. `pictures: 1` means it keeps [pictures on a card](#pictures-on-a-card), and `icons: 1` a [group's icon](#a-groups-icon). `straight: true` means it passes larger ones on. `accounts: 1` means the server supports accounts, devices, vault and QR pairing. `groups: 1` means it can keep [chats beside one another](#groups). `invitations: 1` means people can be [invited by username](#invitations-by-username). `deletes: 1` means a post can [delete](#deleting) earlier ones. `email: true` means email recovery is configured. `push` lists the [push](#push-notifications) environments this server can send to, such as `["production"]`. |
| `GET /v1/chats/{chat}/state` | Returns `{epoch, prev_epoch, base, head, rev, seat, seat_ver?, from, eldest, seats, links, chats?, agent?, icon?, art?}`. With `?art=N`, `art` lists the [group reactions](#group-reactions) after position N as `{pos, id, by, note}`. Start at zero. `icon` is the [group's](#a-groups-icon), `{note, by, at, gone?}`: which seat set it, and when by the server's clock, which goes up each time. `agent` is what the server has been told of the caller's seat. For a chat beside the first one of a group it also has `{group, starter, open?, in?, now, places}`. `places` are the caller's own and those it rests on, back to the starter's, which is what to keep for after a [restore](#restores). |
| `PUT /v1/chats/{chat}/seat` `{card?, files?, agent?, marker?, on?}` | Replaces the caller's card or marker. `files` lists the [pictures on the card](#pictures-on-a-card). `agent` says whether only [agents](#agents) sit there. When `on` is given and does not match the seat's `ver`, fails with `409 stale`. Returns `{ver}`. |
| `PUT /v1/chats/{chat}/seats/{seat}/claim` `{sig}` | Signed by the seat's Ed25519 key (`hilltop/m1/claim`, chat, seat, account ID), attaches an existing single-device seat to the caller's account. Idempotent for the same account. |
| `PUT /v1/chats/{chat}/seat-credential` `{credential_hash, sig}` | Signed by the seat's Ed25519 key (`hilltop/m1/rotate-cred`, chat, seat, new credential hash), rotates a seat's per-seat credential hash and closes streams using the old credential. |
| `POST /v1/chats/{chat}/seats/{seat}/end` `{sig, place?, goes_on?}` | Leaves (own seat) or removes (another's, only by `eldest`). Their [agents](#agents) go too. `sig` signs `hilltop/m1/end`, the chat, the actor and the target. The entry's ID is the first 16 bytes of the SHA-256 of `hilltop/m1/end-id`, the chat and the seat, or a random one if something has that. In a chat beside the first one of a group, `sig` signs the [end of `place`](#places) instead, and the entry has `place`. |
| `POST /v1/chats/{chat}/replay` `{entries, start?, places?, boxes?}` | After a restore, gives back entries the server forgot. The rest is for a chat beside the first one of a group: `start` is what started it, without `card` and `place`, `places` are as in `state`, and `boxes` has the box for each seat of an unlisted one. |
| `POST /v1/stream` `{chats:[{chat, credential}], account_device?}` | Streams chat and optional account changes (`vault_ver`, `devices_rev`, `invitations_rev`, `pairing`, `gone`). |

## Accounts, devices, vault and QR pairing

Accounts are optional. Single-device seats continue using a 32-byte hex bearer credential. Signed-in devices send `Authorization: Bearer <device_id>.<secret>` on account, device, vault and pairing endpoints, and `Authorization: Bearer <device_id>.<secret>.<seat_id>` on chat endpoints.

Usernames are 3 to 30 lowercase ASCII characters from `a-z0-9._-`. Passwords are Unicode NFC-normalized and stretched client-side with Argon2id (random 16-byte salt and stored parameters) to derive two independent 32-byte keys via HKDF-SHA256: a login `proof` and a wrapping key for `vault_key`. The server stores only `SHA-256(proof)`, the salt, the parameters, and the password-wrapped `vault_key`.

| Request | Does |
|---|---|
| `POST /v1/accounts` `{username, salt, kdf, proof, wrapped_vault_key, vault?, device_name?, device_kind?, contact?}` | Creates an account and its first device. `contact` opens it to [invitations](#invitations-by-username). Returns `{account_id, username, device_id, device_token, wrapped_vault_key, vault?, vault_ver, devices_rev}`. |
| `GET /v1/accounts/login-params?username=…` | Returns `{salt, kdf}` for stretching the password. Unknown usernames receive deterministic fake values. |
| `POST /v1/accounts/login` `{username, proof, device_name?, device_kind?}` | Registers a new device on the account and returns the same response as account creation. Unknown usernames and wrong passwords both return `401 no_match`. |
| `GET /v1/devices` | Lists active devices for the caller's account (`{devices, devices_rev}`). |
| `DELETE /v1/devices/current` | Passwordless self sign-out. Revokes the current device, closes its open links and closes its open streams immediately. |
| `DELETE /v1/devices/{id}` `{proof, new_password?}` | Removes another device (requiring the current password proof) and optionally updates the password verifier and wrapped `vault_key` in the same transaction (also clearing any pending reset codes or tokens). Closes its open links and streams immediately. |
| `PUT /v1/accounts/password` `{proof, salt, kdf, new_proof, wrapped_vault_key}` | Changes the account password after verifying the current proof. Clears any pending reset codes or tokens. |
| `DELETE /v1/accounts/current` `{proof}` | Permanently deletes the account after verifying the current password proof. Removes the account, username, recovery email, vault, devices, pairing sessions, pending email codes, and invitations to and from it; revokes open links created by the account's devices; disconnects all signed-in devices; and unlinks account seats while keeping chats intact for other members. |
| `GET /v1/accounts/email` | Returns `{email?, enabled}`: the account's verified recovery email (if set) and whether email sending is configured on the server. |
| `POST /v1/accounts/email/start` `{email}` | Emails a fresh 6-digit verification code (10-minute expiry). Returns `409 email_taken` if another account owns the email, `503 email_unavailable` if email is disabled, or `502 email_failed` if delivery fails. |
| `POST /v1/accounts/email/confirm` `{email, code, vault_key}` | Checks the 6-digit code (SHA-256 hashed, max 5 failed attempts, 10-minute expiry), saves the normalized `email` and 32-byte `recovery_vault_key`, deletes pending codes, and returns `{email}`. Returns `400 invalid_code` on wrong/expired code. |
| `DELETE /v1/accounts/email` | Removes the account's recovery email, sets `recovery_vault_key` to `NULL`, and deletes all pending email codes and reset tokens for the account. Works even when email sending is disabled. |
| `POST /v1/accounts/reset/start` `{identifier}` | Unauthenticated. `identifier` is a username or email. If it matches an account with a verified email and `recovery_vault_key`, sends a fresh 6-digit reset code asynchronously. Returns identical `200 OK {}` whether or not the identifier exists or has recovery email (unless rate-limited or `503 email_unavailable`). |
| `POST /v1/accounts/reset/verify` `{identifier, code}` | Unauthenticated. Checks the 6-digit reset code (constant-time hash, max 5 attempts, 10-minute expiry), consumes it, creates a one-time 10-minute `reset_token`, and returns `{account_id, username, reset_token, vault_key}`. Any mismatch, unknown identifier, or missing recovery email returns `401 no_match`. |
| `POST /v1/accounts/reset/finish` `{reset_token, salt, kdf, new_proof, wrapped_vault_key, device_name?, device_kind?}` | Unauthenticated. Consumes `reset_token`, validates Argon2id parameters, updates password verifier and wrapped `vault_key`, creates a new device, and returns the same response as login. Invalid or expired tokens return `401 no_match`. |
| `GET /v1/vault` | Returns `{vault?, vault_ver}`. |
| `PUT /v1/vault` `{vault, on?}` | Replaces the sealed vault (up to 2 MiB). When `on` is given and does not match `vault_ver`, returns `409 stale`. Returns `{vault_ver}`. |
| `POST /v1/pairings` `{id, code_hash}` | Opens a 2-minute QR pairing session (`{id, expires_at}`). `id` and `code` are derived from a 32-byte random secret with HKDF-SHA256 (`hilltop/m1/pair/id`, `hilltop/m1/pair/code`, `hilltop/m1/pair/note`). |
| `POST /v1/pairings/{id}/request` `{code, pub, kind?, note?}` | Called by the new device with its ephemeral X25519 public key and optional QR-key-sealed label. Wakes the approving device over `/v1/stream`. |
| `GET /v1/pairings/{id}` | Polled by the approving device for `{id, state, expires_at, pub?, kind?, note?, device_id?}`. |
| `POST /v1/pairings/{id}/approve` `{sealed_payload, device_name?, device_kind?}` | Stores the X25519-sealed `vault_key` payload, creates the new device, and returns `{device_id, devices_rev}`. |
| `POST /v1/pairings/{id}/finish` `{code}` | One-time pickup after approval. Returns `{account_id, username, device_id, device_token, sealed_payload, vault?, vault_ver, devices_rev}` and immediately deletes the pairing row. Returns `403 forbidden` before approval. |

An entry is `{pos, id, kind, seat, by, at, body, sig, since?, place?}`. The server writes `joined` (with `by`, the inviting seat, and for a place its `since` and signature), `left` and `removed` (with `by` and the signature, and the `place` that ended) itself. A `post` carries a sealed `body`.

A guest invited with `now` reads from their own arrival. A guest invited with `all` reads from where their inviter could. In a [group](#from-now-on) that holds for its open chats as well. Someone in the group who isn't in an open chat can read its log, state and files, and can't write there. The server enforces this on every read. Seats that ended before a reader's `from` are not listed to them.

This boundary is the server's doing, not the encryption's. Every seat in a chat holds the same key, so a dishonest server working together with a guest could hand that guest earlier messages, and the guest could read them. Rotating the key when someone joins would close this. The `k` in every sealed value leaves room for it.

Leaving or removal closes the seat's own open links. When the last seat leaves, the server deletes the chat, and with the first one of a group all of them.

## The stream

The answer to `POST /v1/stream` is newline-delimited JSON that stays open. The first line is `{"ready":true,"epoch":"…","chats":[{"chat","head","rev"} or {"chat","gone":"<code>"}]}`. After that, `{"chats":[…]}` whenever a chat's log (`head`) or its seats and links (`rev`) move, and `{"chat","gone"}` once if the seat's place ends. For the first chat of a group a change can have `chats`, the seat's own count of [changes to the group's chats](#keeping-up). A stream never carries content and reports nothing further about a chat once it is gone. A blank line every 25 seconds keeps the connection alive.

A client subscribes first and then reads the log, so nothing falls between the two. A subscriber too slow to keep up is disconnected and catches up when it reconnects.

Only seats hold a stream open. When no chat on a stream is left to report on, at the start or later, the server sends what it has to say and closes it. A client treats that as an answer, not an outage, and waits longer each time before asking again. Each network address may hold 256 streams at once. More are refused with `rate_limited`.

## Push notifications

A phone can't hold a stream open, so a server with a key from Apple or Google sends it a push. The push carries no chat, title, name or words.

On Apple (APNs):

```json
{"aps": {"alert": {"body": "New message"}, "mutable-content": 1}, "t": "<tag>"}
```

On Google (FCM HTTP v1), every push is data-only with no `notification` field:

```json
{"message": {"token": "<fcm token>", "data": {"t": "<tag>"}, "android": {"priority": "HIGH"}}}
```

The tag is 16 random bytes in hex. The phone chooses one for each chat and finds the chat by it. It then fetches that chat and decides by its own rules whether to notify.

| Request | Does |
|---|---|
| `PUT /v1/chats/{chat}/push` `{token, environment, tag, snooze_until?}` | Sets the calling device's push address for this chat. `environment` is `production`, `sandbox` (`development`) or `android`. Apple tokens are 16 to 512 hex digits (lowercased); Android tokens are 16 to 4096 printable ASCII characters with no spaces and keep their case. Nothing is sent before `snooze_until`, in Unix milliseconds. Returns `{push}`, which is whether this server can send there. |
| `DELETE /v1/chats/{chat}/push` | Takes it back. |
| `PUT /v1/devices/current/push` `{token, environment, tag?}` | Sets where an account's device is told that its person read something on another one, and with a `tag`, that someone invited them. Returns `{push}`. |
| `DELETE /v1/devices/current/push` | Takes it back. |
| `PUT /v1/devices/current/read-mark` `{marker, epoch}` | Replaces the calling device's sealed read mark, up to 64 KiB, and sends a background push to the account's other devices. Refused with `restored` unless `epoch` is the server's. |
| `GET /v1/accounts/read-marks` | Returns `{epoch, marks: [{device_id, marker, updated_at}]}` from the account's other devices. |

A push about an [invitation](#invitations-by-username) is the same, with the tag the phone gave for its account. Apple and Google can't tell the two apart. The phone then asks for its invitations.

A client gives its address only to a server whose `push` in `/v1/health` lists its environment (for example `["production", "android"]`). It sends it again when the address, the snooze, the seat's credential or the epoch changes. For a chat whose person chooses to be notified of nothing, it sends a `snooze_until` that never comes.

**A chat the phone doesn't know yet.** Someone can be added to a chat while their phone is asleep. Until the phone has given its address for a chat it is in, pushes about that chat go to the address and tag it gave for the group's first chat, whatever the snooze there. The phone then looks at the chats beside that one, and gives its address for each new one.

A post or a join is pushed to every address in the chat but that of the device it came from. A post with `silent` isn’t pushed, except that one with `deletes` sends a background push, so phones can take away notifications that show deleted messages and update their badge without making a sound:

- On APNs: `{"aps": {"content-available": 1}, "sync": "chat", "t": "<tag>"}` (`Apns-Push-Type: background`, `Apns-Priority: 5`).
- On FCM: `{"message": {"token": "<fcm token>", "data": {"sync": "chat", "t": "<tag>"}, "android": {"priority": "NORMAL"}}}`.

A server from before that ignores `silent` and sends the alert push, or ignores `deletes` on a silent post and sends nothing. The phone then fetches the chat and finds nothing to notify of, unless it can’t reach the server. Seats without an account have one address each. Signing out or removing a device, ending a seat, deleting the account or the chat, and an answer from Apple (`410`, or `400 BadDeviceToken`) or Google (`404 UNREGISTERED`, or `400` naming an invalid registration token) that an address is dead all delete it in the same step.

**Read marks.** A person's markers in a chat travel with their seat, but a phone that's asleep doesn't see them. So a device also seals what its person has read lately with the `vault_key`, bound to `hilltop/m1/read-mark/<account_id>/<device_id>`:

```json
{"chats": {"<chat>": {"epoch": "<the chat server's epoch>", "marker": {"": 12, "@": {"": {"threads": {"<entry id>": 13}}}}}}}
```

`marker` has the form of a seat's [marker](#sealing-and-signing) with only the person's part, and never has `replying`. The background push is `{"aps": {"content-available": 1}, "sync": "read"}` on APNs, and `{"message": {"token": "<fcm token>", "data": {"sync": "read"}, "android": {"priority": "NORMAL"}}}` on FCM. A device that gets it asks for the marks once, moves its person's markers forward where the epochs agree, and clears those notifications. It never moves an agent's markers, and it doesn't publish what it was told.

**What the Android app does.** The Go client handles registering chats, snoozes, group chats and read marks. The Kotlin shell wires FCM to the same commands:

1. **Registering.** When notification permission is on, fetch the FCM registration token (and again in `FirebaseMessagingService.onNewToken`) and run `hilltop --json push register --token <TOKEN> --env android`. When notifications are turned off, run `hilltop --json push unregister`. The client registers only with servers whose `/v1/health` lists `"android"`, so older servers are left alone.
2. **Receiving a push.** Every push arrives in `onMessageReceived(message)` with string entries in `message.data` (never a server-supplied notification). Because `onMessageReceived` gets only a few seconds for network work, hand off to Android `WorkManager`: an expedited job (`setExpedited`) for a high-priority alert push (Google grants a brief quota exemption right after a high-priority FCM wake) and a regular `WorkRequest` for a normal-priority background push.
   - `data["sync"] == "read"`: run `hilltop --json push read-marks` and cancel any posted notification for each chat in `chats_read` where `unread == 0`.
   - `data["sync"] == "chat"` with `tag = data["t"]`: run `hilltop --json push wake --tag <tag> --background`. If `offline` is true or `found` is false, do nothing. Otherwise, cancel notifications for `chat` if `already_read` is true, or cancel any notification for `chat` that displays a message ID in `deleted`. Show nothing and make no sound.
   - Otherwise, with `tag = data["t"]`: run `hilltop --json push wake --tag <tag>`. If `found` and `should_notify`, post the notification from `wake` (grouped by `chat`, recording the displayed message IDs so deletions can clear them; if `chat` is empty, show `invitations`; if `offline` is true, show a generic "New message" for `title`). If `already_read` is true, clear existing notifications for `chat`; if `deleted` is non-empty, clear notifications showing those message IDs.
3. **Priority discipline.** Under FCM HTTP v1, high-priority data pushes that repeatedly do not produce a user-visible notification over a 7-day window are deprioritized to normal priority by Google Play services. When `should_notify` is false on an alert push (for example, a message that didn't match a chat's mentions rule), either post a silent, low-importance notification or stay mindful of how often high-priority pushes are hidden. Background sync pushes (`sync: "read"` and `sync: "chat"`) are already sent at `NORMAL` priority so they never count against this.

## Restores

A restored server has gone back in time. It starts a new epoch, closes every link it knew and records for each chat the last position of the snapshot as `base`.

A client that sends the `Hilltop-Epoch` it last saw is refused with `restored` until it has recovered. To recover, it reads `state`. If `prev_epoch` is the epoch it knew, positions up to `base` are unchanged. Otherwise it trusts nothing. It sends everything it holds after that point to `replay`, in order, and reads the log again from there.

`replay` keeps each entry once: a post by its ID, and an ending by its seat. A post needs its author's signature, and the author need not be a seat the restored server knows, since people who joined after the snapshot wrote real messages. A member could therefore add entries under a key that was never a seat. Readers show those as from a former member. A leaving needs the leaver's. A removal needs the signature of the seat that is longest-standing at that point of the replay, the same rule as when it first happened. It also ends the seats that the removed one let in since the restore, and those they let in, which nobody signs. Guests of someone who left by themselves stay. A join cannot be proved again and is skipped, so a seat created after the snapshot must join with a new link.

In the other chats of a group a join can be proved, because a place is signed. A client recovers the first chat before the others. It then gives back each chat's places and their ends with its messages. A place comes back if whoever gave it has or had one there, and it lets in only a seat that is in the group. So someone who joined after the snapshot is in their chats again as soon as they have joined the group with a new link. The end of a place holds also when the place comes back after it. A chat the server has never heard of is started again by the first of its members to come back, whoever that is, with `start` and `places`. An open chat that was renamed since gets its `about` again, and a group whose icon was changed since gets that again.

`replay` is refused on a server that has never been restored.

## Limits

Every limit is in `internal/meet/server/limits.go` beside the abuse it prevents. New chats, failed link attempts and open streams are counted by network address. Usernames asked for are counted by account. An IPv6 network of the size one connection gets (a /64) counts as one. A request body must arrive within 30 seconds, and a piece of a file within two minutes. A file can be up to 100 MiB. Each chat has a storage ceiling, and files have room of their own that can never crowd out messages. None is a cap on members, agents or chats.
