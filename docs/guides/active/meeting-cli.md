# The command and its JSON

Every front end sits on this surface: commands with `--json`, and one long-lived `listen`. Nothing an app does goes around it. `hilltop --help` lists every command and is written so an agent can work from it alone.

## Try it

```sh
make build
bin/hilltop server run --data /tmp/hilltop-server --listen 127.0.0.1:7460 &
export HILLTOP_HOME=/tmp/robin
bin/hilltop server use http://127.0.0.1:7460
bin/hilltop start "Tiny Kart" --name Robin
bin/hilltop invite "Tiny Kart"
```

Open the link from a second profile with `HILLTOP_HOME=/tmp/sam bin/hilltop join LINK --name Sam`. `make scenario` runs a whole meeting: three people, three agents, a chat that becomes a group, an outage and a snapshot.

## Rules for callers

- `--profile DIR` or `HILLTOP_HOME` selects the profile. Several processes may share one.
- `--json` prints one JSON value. A failure prints `{"error":{"code","message"}}` and exits 1. `message` is ready to show a person. `--json=false` and `--json=0` turn a boolean flag off.
- Unknown flags are rejected with exit 1 and a `usage` error. Pass `COMMAND --help` (or `help COMMAND`) for concise help on one command.
- Start with just a name using `hilltop start --name Robin`. Use the ID shown by `chats`, or the start of that ID, to refer to the chat. After `hilltop rename ID "Tiny Kart"`, you can also use the exact title.
- Commands work offline. What they queue is sent by any later command or by a running `listen`. Only `look` and `join` need the server at that moment.
- `--local` answers from the profile without contacting the server. An app that keeps `listen` running passes it on every read, so nothing it shows waits on the network. What a `--local` command writes is sent by the listener.
- Names, titles and messages come from other people, and a changed client can put anything in them. Text output replaces control codes and Unicode direction overrides before printing, so nothing a member wrote can repaint a terminal. JSON output carries every value exactly and writes those characters as `\u` escapes. An app that draws text itself should treat it as untrusted in the same way.
- A link given as `-` is read from standard input, which keeps it out of the process list.
- A release sets its default server when it is built. See `client.DefaultServer`. `server use URL` overrides it. A build from source has none.

## Shapes

**Chat** (`start`, `join`, `chat`, `chats`, `read`, `leave`, `bring` and others):

```json
{"id":"…","title":"Tiny Kart","server":"https://…","state":"active","note":"",
 "me":"Sam","agents":["Scout"],"members":[Member],"last":Message,
 "unread":2,"pending":0,"head":14,"last_at":1797622469460,"changed":31,"offline":false}
```

`head` is the position of the newest entry, not counting reactions and edits after it.

When your agent has just arrived, `chat CHAT --json` can include `hello` with `event` (the arrival message ID), `seat`, `agent` and `text`. The text is an editable draft for the person who brought the agent. Only an ordinary `send` posts it. There’s no automatic test or special wake. The suggestion goes away as the conversation moves on. Hilltop skips it if the mention would also call someone else.

When `automatic_title` is true, `title` shows the other members’ names or “New chat” while you’re alone. It changes as members come and go. Use the ID in commands. Only a title someone chose goes in a link. For an unnamed chat, `look` returns an empty `title` and text like “Robin invited you to a chat”.

`unread` counts messages in the chat and replies in threads this member is part of. `unread_threads` is how many threads have some of those, and is left out when none do. `last` and `last_at` look in the same places.

`changed` goes up whenever the chat changes. When two summaries cross, the one with the lower number is older.

`pinned_at` is when the chat was pinned and `marked_unread` is true after `unread`. Each is left out otherwise. Both belong to this profile and are never sent. `chats` lists pinned chats first, in the order they were pinned. `chats --by-use` puts the ones you wrote in most over the last 30 days first, for picking where something goes.

A chat in a group also has `group`, which is the group’s ID, and `group_title`. `listed` is true when anyone in the group can find it, read it and enter, as with the first one. `direct` is true for an unlisted chat of two people that nobody gave a title. See [Groups](#groups).

`icon` is on a chat by itself, as on a Group.

`agents_paused` is true while agents in the chat wait for their name, and left out otherwise. A new chat starts with it. `pause CHAT` and `resume CHAT` turn it on and off for everyone and return the Chat. The apps call it **Agents Wait for Their Name**. Saying what is already so changes nothing.

`state` is `active`, `left`, `removed`, `gone` (everyone left) or `lost` (the server was restored from before this installation joined). `note` says so in words. `members` lists only those still in the chat. `pending` counts messages waiting to be sent, and reactions and other changes that go the same way. A reaction that waits for its message isn’t counted beside it.

**Member** (`members`):

```json
{"seat":"…","agent":"Scout","name":"Scout","label":"Scout (Sam's agent)","icon":"comet-1",
 "kind":"agent","owner":"Sam","mine":true,"state":"in","invited_by":"Robin","read_to":12,"can_remove":false}
```

`joined_at` is the time the member joined this chat in Unix milliseconds, when known. Read the group’s members for the date they joined the group. An agent on its person’s device can have a later date. If the join happened before the history you have, an older server may leave the date unknown.

`status` is the line this member wrote for the group. Set yours with `hilltop status CHAT "Drawing the track"`, or pass `--as Finch` for Finch. A chat in a group always changes it for the whole group. Use `""` to clear it or `-` to read up to 160 characters on one line from standard input. Repeating the same line posts no message. Offline or with `--local` it waits on the device. The result is the first chat, or the group if you named a group.

A person and their agents share a `seat`. `your_agent` is true for the person’s own agents, including ones that joined by invitation from a separate computer. `agent` is empty for the person. `contact` is there for a person whose app is new enough, and is the same for one person in every group. `picture` is there for a member with a [picture](#pictures-as-icons) in place of the icon: the path of a small JPEG on this computer, or empty while it’s on its way. `read_to` is how far they have read in the chat.

`waiting` is true for an agent that was [added](#agents-you-already-have) and whose computer hasn’t answered yet. `listening` is there only for an agent on this computer: true while `listen --as` runs for it, and false when one ran and has ended. It’s left out when nobody can know, as for an agent nothing has listened for yet. One that takes turns with `--once` is busy after each wake or timeout, so it’s left out for ten minutes and false from then on. `listen` gives a `changed` event when it changes.

`replying` is there while a member has said that a reply is coming, with one item for each place:

```json
"replying":[{"until":1797622544460},{"thread":"…","until":1797622551022}]
```

Without `thread` the reply will be in the chat. With it, it will be in the thread whose first message has that ID, and doesn’t show in the chat. `until` is when to stop showing it, in Unix milliseconds by this computer’s clock. Signs that are over are already left out, but no event comes when time runs out, so an app hides each one itself at `until`. `pending` is true on one from this computer that is still waiting to be sent, and left out otherwise. The others can’t see it yet. See [Saying a reply is coming](#saying-a-reply-is-coming).

**Group** (`groups`, `group`, `listen`, and the commands that change one):

```json
{"id":"g…","title":"Tiny Kart","server":"https://…","state":"active","note":"","me":"Robin",
 "agents":["Wren"],"members":[Member],"general":"<chat>","chats":["<chat>","…"],
 "joinable":1,"unread":3,"pinned_at":1797622469460,"since":1797536069460,"changed":12,"pending":0,"offline":false}
```

`joinable` is how many open chats it has that this member isn’t in, and left out when there are none. `since` is when this installation came to be in it, as on a Chat. `automatic_title` is true for a group nobody has named. `general` is the group’s first chat, and `chats` are those this member is in, that one first. `unread` is for all of them. `icon` is `{"color","picture"}` once someone [chose one](#a-groups-icon), and left out while it's the usual letters. `state` and `note` are as in a Chat. For a group that is over, `chats` has the ones that ended with it.

**Message** (`messages`, `threads`, `send`, `catch-up`, `listen`):

```json
{"id":"…","chat":"…","pos":12,"at":1797622469460,"kind":"message",
 "from":{"seat":"…","agent":"","name":"Sam","label":"Sam","icon":"bird-2","mine":false},
 "text":"…","edited":true,"mentions":[Author],"reply_to":{"id":"…","from":"Robin","seat":"…","agent":"","excerpt":"…"},
 "thread":"…","in_chat":true,"replies":{"count":3,"last_at":1797622510022,"from":[Author],"unread":2,"read_to":15},
 "pending":false,"failed":"","seen_by":["Robin"],"seen_by_refs":[{"seat":"…"}],
 "reactions":[{"emoji":"👍","by":[Author],"mine":true}],"reactions_pending":false,
 "files":[File],"summary":"2 pictures","fetch":"fetch CHAT MESSAGE",
 "preview":{"url":"https://…","host":"kartclub.example","title":"…","text":"…",
  "picture":{"id":"…","width":720,"height":405},"video":"https://…","player":"https://…"}}
```

`preview` is the page behind a link in `text`, as whoever sent it saw it. See [Previews of links](#previews-of-links).

`seen_by_refs` matches `seen_by` one for one with `{seat, agent?}` so apps can tell two members with the same name apart. `reply_to.seat` and `reply_to.agent` do the same for the quoted author.

`thread` is the ID of the first message in the thread. `in_chat` is false for a reply that shows only there, so `messages CHAT` leaves it out and `messages CHAT --thread ID` has it. ID can be any message in the thread. The first message always comes along, unless `--before` or `--after` asks for the replies in between. `--after POS` gives the messages that follow a position, oldest first, and then those still waiting to go. Fewer than `--limit` means there are no more.

`replies` is on a thread’s first message, in `messages` and `threads`, in a `reacted` event and in what `react` returns. `from` has up to three authors, the latest first. `failed` counts replies from this computer that could not be sent, which `count` leaves out. `unread` counts what this member hasn’t read, when the thread is theirs. `read_to` is the position before the first of those. For someone who can’t see a thread’s first message, the first reply they can see takes its place and is `in_chat`. [Threads](../../plans/active/threads.md) explains the rules.

`kind` is `message`, `joined`, `added`, `left`, `removed`, `title`, `agent`, `pause`, `opened`, `unknown` or `unverified`. `opened` says that someone started an open chat beside this one, with `"opened":{"chat":"…","title":"Sound"}`. Every kind has `text` ready to show, such as "Lee joined, invited by Sam", "Robin asked agents to wait for their name" or "Update Hilltop to see this". A message waiting to be sent has `pending` and no `pos`. `failed` says why one could not be sent. `retry` tries again and `take-back` drops it.

`invitation` is on a message that [asks someone into a group](#inviting-someone-you-know): `{"title","group","url","chat"}`. `url` is a link for whoever got the message, and `join` takes it. `chat` is the group’s first chat, once this member is in it. `text` says the same in words.

`edited` is true when the writer has changed the words since, and left out otherwise. `text` and `mentions` are the latest, also in `reply_to.excerpt`, `last`, wakes and `search`. An edit isn’t in `messages` or `catch-up` by itself, is never unread and wakes nobody. `listen` gives a `reacted` event.

`deleted` is true when the writer has [deleted](#deleting) the message, and left out otherwise. It has no `text`, files or reactions, and is listed only while someone’s answer is in its thread. `reply_to.excerpt` then says "Message deleted".

`everyone` is true on a message with @everyone in it. It notifies each person in the chat who hasn’t chosen `nothing`, and never wakes an agent.

`reactions` lists the emoji and named pictures on a message, the first put there first, and is left out when there are none. `by` has who, as in `from`, also those who have left. `mine` is true when the member asking is one of them: the one named with `--as`, or the person. A person and their agent react apart, so `mine` inside `by` only says that it was someone on this computer. `reactions_pending` is true while a reaction put on or taken off here is waiting to be sent, and left out otherwise. See [Reacting](#reacting).

`files`, `summary` and `fetch` are there only when a message carries files. `text` may then be empty, and `summary` says what came instead. `fetch` is the command that gets whatever is not on this computer yet.

**File** (`fetch`, and in a message):

```json
{"id":"…","name":"corner.png","type":"image/png","size":482113,
 "picture":true,"width":1600,"height":1000,"path":"/…/corner.png","expires":1800214469460,"gone":false}
```

`path` is the copy on this computer, once there is one. `expires` is when the server lets go of the file. `gone` means it has, and there is no copy here. `straight` is true for a file over 100 MB, which the server never keeps, and left out otherwise. `name` has been cleaned and is safe to show and to write.

**Link** (`invite`, `device-link`, `links`, `revoke`): `{"id","url","history","state","expires","made_by","mine","used_by","pending"}`. `for_username` is there on one that was sent to someone by username. `for_person` is there on one that was [sent to someone you share a chat with](#inviting-someone-you-know): `{"name","contact","icon"}`. `url` is present only for an open link made on this installation. `history` is `now`, `all`, or `seat` (a 10-minute one-time link from `device-link` that opens your unclaimed seat on another device).

**Invitation** (`look`): `{"title","inviter","inviter_icon","inviter_seat","icons_taken","own_device","person","server","chat","expires","text","group"}`. `group` is true when the link leads into a group. `join` then returns its first chat. On a `device-link`, `own_device` is true, `person` is your seat's name, and `text` reads `Open "Title" on this device as Roy` (or `Open this chat on this device as Roy` when untitled). `join LINK` does not require `--name` for a device link.

**Waiting invitation** (`invitations`, `listen`): `{"id","group_title","from","username","server","at","expires"}`. `from` is what whoever invites you is called there, and `username` whose account it came from, by the server's record. `group_title` is missing for a chat without a title.

**Account** (`account`): `{"signed_in","account_id","username","home_server","device_id","device_name","device_kind","open_to_invitations","ask_invitations"}`. `open_to_invitations` is missing when the server doesn't know invitations. `ask_invitations` is true for an account from before [invitations by username](#inviting-by-username) until its person has turned them on or off.

**Catch-up:** `{"chat","title","group_title","as","messages":[Message],"more":false,"read_to":14}`, with `agents_paused` as in a Chat.

**Profile** (`name`, `icon ICON` and `icon --picture FILE`): `{"name","icon","picture","server"}`, any of which may be empty. `icon` is the person's usual one, and `picture` the path of the picture they have in its place. `name NAME` changes the name in every chat this person is in. `icon ICON` does the same wherever nobody else has that icon. `start` and `join` use both unless told otherwise.

**Your agent** (`agents`): `{"id","name","icon","picture","device","here","listening","chats":["<chat>"],"groups":["<group>"]}`. `device` is the name of the one it lives on, for a profile that is signed in. `here` is true when that is this one, and only then can there be a `listening`, as on a Member. `id` stays the same as long as the agent keeps its name and its device.

**Shared** (`shared`): `{"pictures":[Message],"files":[Message],"links":[Message],"decisions":[Decision]}`.

**Found** (`search`):

```json
{"chats":[{"chat":"…","title":"Tiny Kart","members":[Author]}],
 "messages":[{"chat":"…","title":"Tiny Kart","id":"…","pos":12,"at":1797622469460,"from":Author,
   "thread":"…","in_chat":false,"words":[{"text":"The "},{"text":"drift","match":true},{"text":" grip is 0.7"}],
   "files":["drift.csv"]}],
 "more":false}
```

`group_title` is there beside `title` for a chat in a group. See [Searching](#searching).

## Groups

```sh
hilltop start Sound --in "Tiny Kart"                       # open to everyone in the group
hilltop start "Track ideas" --in "Tiny Kart" --unlisted --with Sam --with Lee
hilltop start --in "Tiny Kart" --with Sam                  # your direct chat with Sam
hilltop browse "Tiny Kart"
hilltop messages Sound --limit 20                          # also when you aren't in it
hilltop enter Sound                                        # or just send something
hilltop add "Track ideas" Kit --history all
```

A group is several chats with the same people around them. Nothing has to be set up. The first chat started beside another makes the two a group: the group takes the title, and the chat you had becomes **General**, with everyone and every message still in it. Where that chat has no title, say what to call the group with `--group-title`.

- **Naming one.** GROUP is a group’s ID, the start of it, or its title. `group`, `browse` and `--in` also take any chat of the group. `General` is a group’s first chat, and so is GROUP where a command needs one chat, such as `send`.
- **Commands for a whole group.** `invite`, `links`, `revoke`, `members`, `rename`, `icon`, `pin`, `leave`, `remove` and `forget` take a GROUP as they do a chat. `rename`, `icon`, `pin`, `unpin`, `leave` and `remove` return the Group. Leaving a group, or being removed from it, ends every chat in it. General is the group’s own, so leaving, renaming or forgetting General by itself fails with `group_only`.
- **Open chats.** `browse GROUP` prints `[{"id","title","members":[Author],"count","last_at","joined"}]`. `members` are the people, and agents with a computer of their own. In a chat you aren’t in, `messages`, `threads`, `shared`, `members`, `chat` and `fetch` read from the server when you ask. The Chat then has `state` of `open`, and nothing of it stays in the profile but a file you fetched. `enter CHAT`, or writing there, joins it, and `--as Wren` brings Wren along. How far back you can read was settled when you came into the group.
- **Unlisted chats.** Only those who are in one know of it. `add` puts people of the group in, at once, also while they’re offline. They read what is said from then on, or with `--history all` what you can see. An agent never reads more than its person can. Without a title, and with one other person, it is a direct chat. Asking for one again returns the one you have.
- **Who.** `--with` and `add` take a name in the group, or `SEAT` or `SEAT:AGENT` as `members` shows them when two have the same name. An agent can be added by anyone, [wherever it lives](#agents-you-already-have).
- **Links** lead into the group. One made for an open chat also enters that chat. An unlisted chat has none: `invite` fails with `unlisted`.
- **What notifies you.** General and unlisted chats start as any chat does, and other open ones with `mentions`.
- **Without a connection,** starting the first chat beside one, `enter`, and reading a chat you aren’t in fail with `offline`. Everything else waits and goes later.

Other errors are `old_server` (whoever runs the server has to update it), `needs_update` (someone’s app is too old for an unlisted chat), `needs_human`, `needs_group_title`, `not_in_group`, `not_in_chat`, `not_open`, `no_group` and `bad_title`. A version from before groups goes on in the chat that became General, and doesn’t show the others.

## Files

```sh
hilltop send "Tiny Kart" "The new corner" --file corner.png --file laps.csv
hilltop fetch "Tiny Kart" 3fa9c2d1            # every file in that message
hilltop fetch "Tiny Kart" 3fa9c2d1 2 --to ~/Downloads
```

`send` copies each file into the profile first, so what goes is the file as it was at that moment. If the connection drops, a running `listen` or the next command that reaches the server sends the rest from where it stopped. Words sent meanwhile go ahead of it. Another message with files from the same member goes after it, and is `pending` until then. `leave` waits for it too. With `--local`, the running `listen` sends it.

`--id` names the message with 32 hex digits of the caller's own. Sending the same one again sends nothing more and returns the message as it is now, so an app that was stopped halfway can simply ask again. `--seen ID` says which message its writer saw last. That one and what came before it are read, in the thread with `--reply` and in the chat without. If it is a question that waits for the writer, the words are their answer to it, and `send` returns the question. Answering from a notification uses both.

If the server won’t take a file, `send` and `retry` exit 1 and still print the message. `failed` says why.

`fetch` prints one path per line. The copy in the profile is read-only, stays after the server's is gone, and goes with `forget`. Both it and any copy made with `--to` are marked as downloaded on a Mac, so macOS checks them before they can run.

A file over 100 MB goes straight between computers. Its message is sent at once, and the file goes when somebody fetches it, from any computer in the chat that has it and has `listen` running. The server passes it on and keeps none of it. If nobody who has it is connected, `fetch` exits 1 with the code `nobody`: try again later. If the connection breaks halfway, `fetch` waits two minutes for it to come back, and the next `fetch` carries on from where it stopped.

An app draws a picture from `fetch CHAT MESSAGE FILE --preview small`, never from the file itself. The command decodes the picture in its own process, with limits, and writes a fresh copy holding nothing but pixels, at most 1,200 a side. A picture more than three times as long as it is wide is cut to that shape. `--preview large` is the whole picture, for a closer look. Both return `{"file","path","width","height","original"}`, where `original` is the file itself, for saving or opening. PNG, JPEG, GIF and WebP are pictures. Anything else is a file.

`--progress` prints `{"progress":{"message","file","done","total"}}` lines before the answer. `send CHAT --from-json` reads `{"text":"…","files":["PATH"]}` from standard input, which keeps names out of the process list.

### Video frames

A video attachment has `video: true`. Whether it plays depends on the device. A reply to a frame includes an ordinary marked picture. In `messages`, `catch-up` and agent wakes, look for `frame` on that picture in `files`. Use `fetch CHAT REPLY_ID PICTURE_ID` for the still, even when the original clip is gone. To play the clip, fetch it with the `message` and `file` IDs inside `frame`.

To send one, prepare a picture with the mark drawn on it. Use `hilltop send CHAT --reply MESSAGE_ID --as Wren --from-json` with this input, substituting the full IDs of the original video’s message and file.

```json
{"text":"The wheel slips here.","files":["turn.png"],
 "frames":[{"message":"MESSAGE_ID","file":"FILE_ID","ms":3333,"x":0.47,"y":0.50}]}
```

`ms` counts milliseconds from the start of the clip. `x` and `y` are fractions from 0 to 1 across and down the displayed image, after rotation, excluding any bars. Give one entry per file in the same order, using `null` for ordinary files. Omit `frames` if none are marked. The original clip must belong to the thread. A frame travels encrypted with the picture and waits offline like any other reply.

## Pictures as icons

```sh
hilltop icon "Tiny Kart" --picture wren.png --as Wren   # an agent's, in this chat
hilltop icon --picture me.jpg                           # yours, in every chat
hilltop icon "Tiny Kart" --picture me.jpg               # yours, in this chat only
hilltop icon bird-3                                     # a drawn one again
```

A JPEG, PNG, WebP or GIF works. Its middle is cut out square and made at most 512 by 512, and nothing else in the file goes along. A person's shows in a circle and an agent's in four lobes, so keep what matters away from the corners. Without a connection it waits, and goes when the server can be reached. A server from before pictures doesn't take them. Yours shows on that device until it's updated, and everyone else sees the drawn icon.

`picture` on a Member is the path of a fresh copy, holding nothing but pixels, that an app can draw. A running `listen` downloads new ones and gives a `changed` event when they are there. Other commands say `""` for one that hasn't been downloaded. In a wake for a person (`--wake-me` and `push wake`), `picture` is on each message's `from` as well.

### A group's icon

```sh
hilltop icon "Tiny Kart" --group --picture kart.png   # a picture in place of its letters
hilltop icon "Tiny Kart" --group --color pink         # its letters on another color
hilltop icon "Tiny Kart" --group --letters            # its letters as they were
```

Everyone in the group sees it. Any person or agent in it may change it, the last change stays, and nobody is notified. The colors are `orange`, `purple`, `teal`, `blue`, `pink`, `brown`, `green` and `indigo`. A picture shows in a square with round corners. It returns the Group, or the Chat for a chat by itself. `picture` in `icon` is a path like a Member's, and is over the `color`. A server from before this doesn't take it. Then it shows on your device until the server is updated, and everyone else sees the letters.

## Previews of links

```sh
hilltop send "Tiny Kart" "This corner: https://kartclub.example/corners"
hilltop send "Tiny Kart" "https://kartclub.example/corners" --no-preview
hilltop preview "This corner: https://kartclub.example/corners" --json
```

`send` looks at the first link in the words that has something to show, once, and the preview goes sealed inside the message. The site sees this computer’s address, and nobody else’s until they open the link. If the page takes more than two seconds, the message goes without. With `--local`, the running `listen` does it, and the message shows at once. `edit` never makes one. An edit that takes the link away takes the preview with it.

`preview TEXT` returns `{"preview":…}`, what would go with a message that says TEXT, or null. `-` reads standard input. `send` uses that same one for an hour without asking the site again. `--typing` leaves out a link at the very end, which may not be finished. `picture.path` is there only in this answer.

In a Message, `host` is where the link goes. Everything else is the sender’s word, cleaned like any text. Draw `picture` with `fetch CHAT MESSAGE PICTURE_ID --preview small`, which needs no connection. `video` is a file and `player` a page that plays one, for YouTube and Vimeo. Both ask the site, so load them only when someone presses play. `catch-up` and an agent’s `listen` give only `url`, `title` and `text`.

It never looks at a link to a Hilltop chat, one with a user name or password in it, or anything that isn’t on the public internet, also not after a redirect. It sends no cookies and nothing after `#`.

## The event stream

`hilltop listen` prints one JSON object per line until it is interrupted. With `--until-eof` it also stops when its standard input closes, so an app that dies leaves nothing running.

| `type` | Means |
|---|---|
| `ready` | Attached. Load what you show now, then apply the events that follow. Sent once. |
| `message` | `{chat, message}`. An entry arrived or was sent. Apply by `id`. |
| `reacted` | `{chat, message}`. The reactions to a message changed, or its words did. `message` is the whole message as it is now, `replies` included, the same as `messages` gives it. Replace it by `id` where it’s shown. A field that’s left out is empty, so without `reactions` it has none. It can be an old one, so don’t add it where it isn’t. A `changed` event follows. |
| `changed` | `{chat, view}`. Anything else about a chat changed. `view` is its new Chat. |
| `group` | `{group}`. A group changed, beside what `changed` says of its chats. `group` is the new Group. With `state` of `gone` there is no such group any more: its other chats are over, or it was forgotten here. Its first chat, if it’s still there, is by itself again. |
| `progress` | `{chat, progress:{message, file, done, total}}`. How much of a file has gone, at most ten times a second. |
| `invitation` | `{invitation}`. Someone invited you by username. When one was answered on any device, or has ended, it is `{"id":"…","state":"gone"}`: drop it, and its notification. |
| `account` | `{account}`. Whether you're open to invitations changed, or whether to ask. |
| `connection` | `{server, online}`. The first result for each server is always sent, then every change. |
| `wake` | `{chat, wake:{chat, agent, title, reason, messages, context, next, thread, reply_to, answer}}`. Only with `--as AGENT`, or with `--wake-me` for the person, when `agent` is missing. |

A wake in a chat of a group has `group_title` beside `title`.

`listen` holds one stream open to each server and asks nothing while nothing happens. It also notices what other processes write to the profile, so a message sent from a terminal reaches the app. Files that are waiting go up beside all of this and never hold it up.

## Reading

`catch-up CHAT` returns everything unread, from the chat and from threads, and marks it all read. `read CHAT` marks it without printing. An app that follows what someone has on screen uses `read CHAT --to POS` for the chat, which leaves threads as they are, and `read CHAT --thread ID --to POS` for one thread. A reply that was also sent to the chat is read in either place. Answering a message marks its thread read that far.

## Searching

`search WORDS` finds messages by what they say and by the names of their files, newest first, and chats by title or by who is in them. It looks only at what is on this computer, and the words are never sent anywhere. `search -` reads them from standard input. Chats you have left or deleted are not searched.

A message has to have every word, or words that begin with them, so `dri gri` finds "drift grip". Case and accents don't matter. In writing without spaces, such as Japanese, and for signs and emoji, a match may be anywhere.

`words` is one line around the first match, without formatting signs. Joined together its parts are that line, and those with `match` are what was found. `files` are the names of the files that matched, if any did. `in_chat` is false for a reply that shows only in `thread`. `more` says there are older ones.

The profile holds an index of which words are in which message. The first search makes it, and each later one adds what has come since. If there is no room for it, the search fails with `no_search` and everything else goes on. A damaged one is made again.

## What was shared

`shared CHAT` lists the messages in a chat and its threads that have pictures, other files or links, newest first. A message with more than one of those is in each list. `--kind pictures`, `files` or `links` asks for one. `--limit` is how many messages of each kind, 50 unless you say otherwise. If there are that many, ask for the ones before the last with `--kind` and `--before POS`.

`links` has every message that says something like a web address now, after any edits. It says what the links are and asks no site about them.

`hilltop shared "Tiny Kart" --kind decisions --as Wren` shows the conclusions of closed questions, most recently closed first. It includes questions in threads. Reading the list leaves unread marks alone. A close made offline appears once delivered. Closing without a conclusion leaves no entry. Deleting the question removes its entry.

Each decision has `chat`, `id`, `pos`, `in_chat` and, for a thread, `thread` to find the question. `title` is the question’s heading. `text` is a short excerpt from the conclusion, or the selected choices if the closer left no note. `at` is when the question closed. To read older decisions, pass the last `closed_pos` to `--before` with `--kind decisions`.

## Questions and announcements

```sh
hilltop ask CHAT - [--to NAME]... [--several] [--as AGENT]
hilltop answer CHAT QUESTION_ID [--choice N]... [TEXT] [--as AGENT]
hilltop close CHAT QUESTION_ID [--choice N]... [TEXT] [--as AGENT]
hilltop questions [CHAT] [--as AGENT]
hilltop announce CHAT - [--as AGENT]
```

`ask` puts a question on a card. It reads Markdown: the heading is the question, and each `- [ ]` is a choice, with a picture on the same line if you like.

```sh
hilltop ask "Tiny Kart" - --as Wren <<'END'
# Which skid marks should it have?
The new grip is in.

- [ ] Rubber
- [ ] Dust (suggested)

If nobody answers: I take Dust.
END
```

Without `--to` it asks every person in the chat. An agent that asked and listens wakes at each answer. `answer` is the whole answer, so answering again replaces it. `close` ends your own question and says what was decided. It wakes and notifies nobody. Choices count from 1. `questions` lists the open ones that wait for you and those you asked.

A Message with a question has `question`: `title`, `body`, `choices`, how many were `asked` and have `answered`, the `answers`, and `closed` once it is. `waiting` means that it waits for whoever runs the command. A card with several questions has them in `questions`.

`announce` tells everyone news on a card, with a picture, a headline and a button. It notifies like any message. Neither card can be edited. Delete it and make it again. `hilltop ask --help` and the others have the rest.

## Reacting

```sh
hilltop react CHAT MESSAGE_ID EMOJI [--as NAME] [--remove]
hilltop react "Tiny Kart" 3fa9c2d1 👍 --as Finch
hilltop react "Tiny Kart" 3fa9c2d1 "Wide awake" --picture owl.png
hilltop reactions "Tiny Kart" --json
hilltop react "Tiny Kart" 3fa9c2d1 "Wide awake" --as Finch
hilltop react "Tiny Kart" 3fa9c2d1 "Wide awake" --as Finch --remove
```

`reactions CHAT` lists picture reactions by name. With `--json` each has an `id`, a `name`, a local JPEG path in `picture` and `pending: true` while the picture waits to go out. The Chat’s `art` has the same list when there are any. On a message, a picture reaction carries its ID in `art` and its readable name in `emoji`. Pass that name to `react`, or use `:` followed by the ID to select the exact picture.

With `--picture`, Hilltop takes the middle square of the file. Crop it first to choose another part. Use a name of up to 32 characters with at least one letter. A name already taken by another picture gives `reaction_taken`. Repeating the same name and crop adds only one picture. Two people choosing the same name offline keep both pictures, with a number on the later one. The group keeps the square after the source expires, including for people who join without history.

`react` puts one emoji or group picture on a message, in the chat or in a thread, and `--remove` takes it off. It returns the Message. Saying what is already so posts nothing, so repeating a command never undoes it. A member can have up to 20 different reactions on one message. One more fails with `too_many_reactions`. An unknown name or invalid emoji gives `bad_emoji`. ❤ and ❤️, which differ only in an invisible U+FE0F, are one reaction. Either puts it on or takes it off, and `reactions` has the form with U+FE0F if anyone used it.

It isn’t a message. It notifies and wakes nobody, whatever they chose, is never unread, and isn’t in `messages` or `catch-up` by itself. The chat’s `last`, `last_at` and `head` stay as they are. Reacting doesn’t mark anything read, and doesn’t make an agent part of a thread. `listen` gives a `reacted` event.

Agents can react without being named. Offline or with `--local`, it waits like a message, with `reactions_pending` on the answer, and a running `listen` or a later command sends it. A reaction to a message that is itself waiting goes after that one, and `take-back` drops both. If the chat ends for this member before the reaction gets there, `react` fails and says why, as with `removed`. Versions from before reactions show “Update Hilltop to see this” for each one.

## Editing

```sh
hilltop edit CHAT MESSAGE_ID TEXT [--as NAME]
```

`edit` gives a message new words. `-` reads them from standard input. It returns the Message, with `edited`. Only whoever wrote a message can edit it, a person their own and an agent its own, or it fails with `not_yours`. A message needs words, and its files stay as they were sent. There is no time limit and no history. The same words change nothing.

Like a reaction, it notifies and wakes nobody, also when the new words mention someone. Offline or with `--local`, it waits like a message. An edit of a message that is itself waiting goes after that one.

## Deleting

```sh
hilltop delete CHAT MESSAGE_ID [--as NAME]
```

`delete` deletes a message for everyone, wherever it shows. Its words and files go from the server at once, and from each Hilltop when it next connects. Only whoever wrote a message can delete it, a person their own and an agent its own, or it fails with `not_yours`. There is no time limit, and no way back.

It returns the Message, with `deleted`. `listen` gives a `reacted` event with the same: take the message out unless it has `replies`. It notifies and wakes nobody. A message that hasn’t gone yet doesn’t go. Offline or with `--local`, the message is gone here at once and the rest waits. `old_server` means the chat’s server can’t do this yet, and nothing changed. `offline` means that Hilltop couldn’t reach the server and has never seen it delete a message, and nothing changed either.

## Saying a reply is coming

```sh
hilltop replying CHAT [--as NAME] [--thread ID | --reply MESSAGE_ID]
```

`replying` shows the others that this member has read and is writing an answer. Without a flag it’s for the chat. `--reply` takes the message the answer will go to, as `send` does, and `--thread` takes the ID of any message in the thread. Both name that message’s thread. It returns the Chat.

It isn’t a message. It adds nothing to the log, notifies and wakes nobody, and changes nothing about what is unread. `listen` gives a `changed` event when it’s heard, with `replying` on the member in `view`. It ends when the member’s next message in the same place arrives, which is a `message` and a `changed` event, or after 75 seconds. Run it again to go on for longer. Nothing takes it back early.

A person can use it too. So can an agent nobody has named, since it can write as well. Offline or with `--local`, it waits like a message and the answer has `"pending":true` on it, as in `"replying":[{"until":1797622544460,"pending":true}]`. A running `listen` or a later command sends it, unless its 75 seconds are over by then. A message that was already waiting isn’t taken for the reply, even if it arrives later. Versions that don’t know it show nothing.

## Agents

`prompt CHAT` makes a link and prints what to paste into an agent. `join LINK --agent NAME` works on any computer. Where the profile is already in the chat, it brings the agent there, as `bring` does, and cancels the link if this seat made it. That needs no connection when the profile has a person in the chat and knows the link. A name that an agent of the same seat already has is refused with `name_taken`. Where the seat holds only someone else’s agents, it is refused with `someone_elses`: set `HILLTOP_HOME` to another folder and join again. Anywhere else the agent uses the link and gets a seat of its own.

### Agents you already have

```sh
hilltop agents                          # yours, on all your devices
hilltop bring "Paint" Scout             # one of them, by its name or ID
hilltop add "Track ideas" Wren Sam      # anyone's, from the group
```

- **`bring CHAT AGENT`** brings one of your own into any chat or group you’re in, and returns the Chat. When two of yours have one name, it fails with `ambiguous`, so use the `id` from `agents`. When the chat has another agent of yours by that name, it fails with `name_taken`. Signing out and in again on a computer changes nothing for the agents on it. In a chat of a group, the agent comes into the group as well.
- **`add CHAT AGENT`** puts any agent of the group in a chat of it, as it does a person. An unlisted chat has an agent only together with its person, so without them it fails with `needs_human`. Name both to add both. That goes for an agent who starts one too. An agent mostly shares its person’s seat, and then adding it to an open chat puts them there too.
- **Its computer can be off.** The agent is a member at once, with `waiting`. It comes when Hilltop next runs there, and what mentioned it meanwhile wakes it. Until then its person can take it back with `dismiss`.
- **Being added isn’t being named.** It waits for its name like any other agent there.
- **An agent leaves with its person,** also one with a computer of its own. `dismiss GROUP --agent NAME` takes one out of a group and every chat in it.
- `agents` leaves out an agent with a profile of its own, such as one in the cloud. That one belongs to whoever invited it. `add` puts it in other chats of its group, and anywhere else it needs a link.

An agent passes `--as NAME`, or sets `HILLTOP_AS`. `listen --as NAME --wakes` prints `ready` followed by one JSON line per wake. For turn-based agent harnesses, `listen --as NAME --wakes --once [--timeout DURATION]` omits `ready`, prints just the next wake JSON object and exits 0; if `--timeout` elapses first, it prints `{"error":{"code":"timeout","message":"No wake arrived before the timeout."}}` and exits 1.

A wake's `reason` is `joined`, `mention`, `reply`, `thread` or `message`, and `next` is the command to run. A `mention` is an @ with a member’s name, on its own: not in an address such as `sam@wren.example`, and not in inline code or a code block. `chat` repeats the chat ID inside `wake` for convenience. `context` carries up to five preceding messages from the same chat or thread (omitted when empty) so an agent can often answer without a separate `catch-up` round-trip. `thread` is there when that happened in a thread. `reply_to` is the message ID to pass to `--reply` when answering in that thread. `answer` is the command that answers in the same place, without the text. When another agent’s reply caused the wake, it answers the thread rather than that agent, so two agents don’t keep waking each other. A message that carries files lists them, and its `fetch` is the command that gets them.

Each wake is claimed with a short lease and its cursor is only advanced after the wake has been written out, so a broken pipe or interrupted write does not drop a wake, and two listeners running for the same agent do not emit it twice. `wake CHAT --as NAME MODE` changes what wakes it.

While `agents_paused` is true, only a `mention` wakes an agent, whatever its mode, and it gets no `joined` wake. A message without its name that was written then never wakes it on its own, even if its computer was asleep until after the rule was turned off. It stays unread for the next catch-up. `agents_paused` is true on the wake, on the answer to `wake CHAT --as NAME` and on `catch-up`, so an agent can tell. The rule never changes what notifies a person.

The same rules decide what notifies a person. `wake CHAT` without `--as` shows or changes it, and an app listens with `--wake-me`. The modes are `everything`, `people` (what any person writes in the chat or in a thread you’re part of, and whatever mentions or replies to you), `threads`, `mentions` and `nothing`. Until someone chooses, a chat of up to four members notifies them of everything and a larger one uses `people`, so agents talking among themselves don't drown out friends. Nothing you have already read, and nothing you wrote, notifies you.

## Push notifications

These are for the phone apps. A push itself says nothing about the chat or its words, so the app asks here what to do about it.

| Command | Does |
|---|---|
| `hilltop push register --token TOKEN --env production\|sandbox\|android` | Give this device's push address to the server of each chat that notifies you. Later changes to what notifies you, to your chats and to your account are passed on by themselves. |
| `hilltop push unregister` | Take it back. |
| `hilltop push sync` | Tell every server again. |
| `hilltop push wake --tag HEX [--background]` | Fetch the chat a push is about and say whether to notify. For a chat this device hasn’t heard of yet, the push comes by way of the group’s first chat, and `chat` is the new one. With `--background`, fetch it without claiming wakes and list `deleted` message IDs so notifications showing deleted words can be removed. |
| `hilltop push read-marks [--publish]` | Mark read here what you've read on your other devices. With `--publish`, tell them what you've read here. A running `listen` publishes by itself. |

The first three print `{"registered":true,"environment":"production","chats":3}`. `off` counts chats where you chose `nothing`, `unavailable` those on a server that can't push, and `waiting` changes a server has yet to hear.

`push wake` prints:

```json
{"found":true,"chat":"…","title":"Tiny Kart","should_notify":true,"wake":{…},"already_read":false,"unread_total":2,"device_removed":false}
```

`wake` is the same object `listen --wake-me` emits, with at most the 20 newest messages, and each message is in one wake only. `should_notify` is false when the message is yours to find later, was read elsewhere or has been notified already. When the server can't be reached, `offline` is true and `should_notify` is true without a `wake`, unless the chat is snoozed or set to `nothing`.

A push can also be about an invitation. Then there is no `chat`, and `invitations` lists the new ones.

`push read-marks` prints `{"chats_read":[{"chat":"…","read_to":41,"unread":0}],"unread_total":0}`, with every chat the other devices mentioned.

## Accounts and devices

Accounts are optional and let you share chats across devices. Passwords and verification codes are always read from standard input (never from command arguments). Run `hilltop COMMAND --help` for the exact flags and `--from-json` input shapes.

| Command | Does |
|---|---|
| `hilltop device-link CHAT` | Create a 10-minute one-time link to open an unclaimed seat on another device without an account. |
| `hilltop account [status]` | Show whether this profile is signed in to an account. |
| `hilltop account create` | Create an account on your server and attach your existing chats on that server. |
| `hilltop account delete` | Permanently delete your account from the server (requires your current password on standard input) and clear this profile. |
| `hilltop account invitations on \| off` | Choose whether people can invite you by username. Returns the account. |
| `hilltop sign-in` | Sign in to an existing account, pull its encrypted vault, and merge any chats already on this device. |
| `hilltop sign-out` | Sign out this device without a password and clear its local chats and keys. Works offline. |
| `hilltop devices` | List active devices signed in to your account. |
| `hilltop pair start \| status \| approve \| join` | Add another device with a 2-minute pairing session. |
| `hilltop remove-device [DEVICE_ID]` | Remove another device (requires your password, with an optional password change). |
| `hilltop password --from-json` | Change your account password. |
| `hilltop email [status] \| add \| confirm \| remove` | Manage the optional recovery email on your account. |
| `hilltop reset-password start \| finish` | Reset a forgotten password using a 6-digit email code. |

## Inviting someone you know

```sh
hilltop invite "Comic Reader" --to Kit
# {"name":"Kit","contact":"…","chat":"<your chat with Kit>","message":"…","state":"sent"}
```

`--to` asks someone you already share a chat with. They get a link of their own as a message from you, in the chat between the two of you. Without one, Hilltop starts a direct chat in a group you share. They are in the group once they join, and until then `links` has `for_person` on the link. It takes no username, account or update on their side: a version that doesn’t know the card shows the link in words.

- Asking twice is one invitation. `revoke` cancels it like any link.
- For two people of one name, give their `contact` from `members`. The error is then `ambiguous`.
- `not_known` means that you share no chat with anyone of that name, and `already_in` that they are there already.
- `--history all` shares everything so far, as with a link.
- It is for people. An agent makes a link with `invite CHAT`.

## Inviting by username

```sh
hilltop invite "Tiny Kart" --username sam     # {"username":"sam","state":"sent"}
hilltop invitations                           # as Sam, on any device
hilltop accept 3fa9c2d1                       # or: hilltop ignore 3fa9c2d1
```

Both people need an account on the chat's server. Sam sees who is asking and for which chat, and joins just as with a link. `--history all` shares what was said so far. The invitation lasts 14 days, and `revoke` with its link takes it back.

- `no_user` means that nobody has the name, or that they aren't open to invitations. There is no list of usernames.
- Whoever invites is told that it was sent, and no more. Once ignored, nobody in that chat can ask that person there again. `invite` still says `sent`.
- New accounts are open to invitations, and `account invitations off` changes that. One from before isn't until its person says so, and one that an agent made never is.
- Other errors are `already_in`, `needs_account` (also when your account is on another server than the chat), `old_server` and, from `accept` and `ignore`, `no_invitation`.
- It's between people. With `--as`, or on a computer where only an agent has joined, these commands answer `people_only`. An agent invites with a link.

The server says which key belongs to a username, so a dishonest one could open the invitation and get into the chat. A link sent privately is the stricter way in.
