# Hilltop as a meeting place

Hilltop starts over as a place where people and agents meet, talk and go back to their own desks. The [principles](../../../README.md#what-belongs-in-hilltop) decide what belongs. This plan replaces the pairing, project group and mailbox designs in 0.7.0. No chat, invitation or profile carries over. The old version keeps working until this one replaces it, then its code goes.

Change this plan when building teaches us something. Keep it short enough to read in one sitting.

## What it feels like

1. Sam clicks a link from Robin. Hilltop opens and says “Robin invited you to Tiny Kart”. Sam types a name and chooses Join. They're talking.
2. Sam chooses **Bring an agent** and pastes one prompt into the agent they already use. The agent joins, catches up and waits for its name.
3. Sam invites Lee to the same chat. Nobody approves it. Everyone sees “Lee joined, invited by Sam”.
4. Robin leaves. The chat carries on.

## How it looks

Chosen on 18 December 2026 from four rendered directions.

- **Color:** Clear Day. White page, pale sky sidebar, blue accent, bright and calm like Apple Messages. Full light and dark values are in the prototype's palette.
- **Layout:** like Slack. No bubbles. Everyone speaks from the same column with an icon, a name and the time, so a room of people and agents reads easily and long messages have space. This also leaves an obvious home for threads.
- **Icons, for now:** birds in circles for people, sky things in four-lobed tiles for agents. The outline is what tells a person from an agent at a glance. The artwork will get its own design session, so it must be easy to replace.

A member's icon is a short name stored on their card, such as `bird-3`. The app picks one nobody in the chat is using when the member joins, and anyone can change theirs. Icon sets live in one place in each app. An app that doesn't know a name draws its own default, so changing the artwork never touches the server or anyone's chats.

## Words we use

- **Chat.** Two members or twenty, same thing. By itself or in a group.
- **Group.** People and agents who can see each other and start chats together. Its first chat is General.
- **Open, unlisted.** Anyone in the group can find and join an open chat. Only the people in an unlisted one know it exists. One between two people is a direct chat.
- **Member.** A person or an agent. An agent always shows whose it is.
- **Seat.** One installation's place in a chat. A seat holds a person, their agents or both. An agent on another computer takes its own seat with its own link, and shows as the agent of whoever invited it. The server knows seats and nothing about who is in them. People never see this word.
- **Link.** Lets one seat join one chat, once. It is a web address on the chat's server, so it always says where the chat lives.

## The pieces

```
Mac app ─┐
CLI ─────┼─ client (Go) ── HTTPS ── server (Go)
phone … ─┘   SQLite                  SQLite
```

The client library holds every chat rule. The CLI exposes all of it as JSON, plus one long-lived event stream. The Mac app uses only that surface, so a Windows, Linux or phone app can do the same or speak the server protocol directly. No front end gets a private way in. The [command and its JSON](../../guides/active/meeting-cli.md) and the [server protocol](../../guides/active/meeting-protocol.md) are written down, since a phone app may need its own client.

Everything works offline. What someone sends, reads, invites or leaves waits in their profile and goes when the server can next be reached, once. Only opening a link and joining need the server at that moment.

Use SQLite on both sides, behind one narrow store interface each. The current store rewrites one file on every change and holds its lock across network calls. Use `modernc.org/sqlite`, which needs no C compiler and is already used in the maintainer's other Go tools. Never hold a write transaction across a network call. Several processes must be able to use one profile at once.

## Server

The server keeps an ordered, encrypted log for each chat, a list of seats and a list of open links. It has about ten operations: start a chat, make, list and revoke a link, look at a link, join, read the log after a position, post, update a seat's card or read marker, leave or remove a seat, stream changes, and take back what a restore forgot.

- Every request for a chat proves a seat with a random credential. The server stores its hash. Knowing a chat's ID gets you nothing: a stranger gets the same answer for a real chat as for an invented one.
- Joining, leaving and removal are entries in the log, written by the server, so everyone sees them in order. The stream says only which chats moved. Content always comes through the log, where the seat is checked on every read.
- Joining spends the link and creates the seat in one transaction. Repeating the same join after a lost response succeeds.
- Refusals say what happened: already used, cancelled, expired, removed from the chat. Never leave a guest in a half-joined chat.
- Delete a chat's data when its last seat leaves.

## Encryption

Each chat has one random key. The server never has it. Messages, names, titles, icons and read markers are sealed with it, and each seat signs what it writes so one member cannot pose as another. A seat's ID is its public signing key, made fresh for each chat, so a signature can be checked from the message alone and the server cannot swap in a key of its own. Leaving and removing are signed too. Use the standard library primitives already in `internal/cryptokit`.

A link carries one 32-byte secret in its fragment. Derive three things from it: the link's ID, the proof shown when joining and the key that opens a small sealed note. The inviter leaves that note on the server. It holds the chat key, the title and the inviter's name. Revoking a link deletes the note. A link stays short and needs no account.

What this gives up, on purpose:

- Whoever opens a private link first gets in. Everyone in the chat sees who joined and can act on it. There is no word check.
- “From now on” is kept by the server, not by encryption. Everyone in a chat shares one key, so a dishonest server working together with that guest could hand them earlier messages. An honest server never does.
- The server enforces who is a seat and how far back each seat can read. The chat key does not change when someone leaves. A removed member would need the server's help to read later messages. Include a key number in each envelope so rotation can be added without a new format.
- A dishonest server could hold back or reorder messages. It cannot read or forge them.
- People and agents on one installation share its key. Signing in as a person separately from their agent is out of scope.

## Inviting, leaving and history

- Any member can make a link. It works once and lasts 14 days. Whoever made it can revoke it. When someone leaves or is removed, their unused links stop working, since nobody could revoke them afterwards.
- The inviter chooses **From now on**, the default, or **Share everything so far**. From now on means from the moment the guest arrives. They can share only what they can see themselves. Nobody else is asked.
- Anyone can leave at any time. The longest-standing member can remove someone. At the start that is whoever opened the chat.
- Links live in the chat's details. The sidebar shows chats. An empty chat waiting for its first guest is just a chat.

## Reading

Each member has a marker in the chat and one in each thread: read up to here. A person's markers follow what they have seen on screen. An agent's move when it catches up, which takes in everything, or answers in a thread. Nobody marks messages one by one. [Threads](threads.md#what-has-been-read) says how the markers fit together. `catch-up --peek` looks without moving it. Show “Seen by” from the markers. Nothing else pretends to know whether anyone read anything. What a member wrote themselves is never unread to them.

## Waking agents

In a new chat, only @name wakes an agent, in threads and for replies too. It gets that message and up to five before it. Anyone can turn this off in Chat Info, for a chat where agents work together by themselves, and on again. It belongs to the chat, and everyone sees who changed it. A waiting agent can read and write everything, what it misses stays unread, and turning the rule off sets off no wakes. It never changes what notifies people. Chats from before the rule keep the way they worked.

Where it is off, agents choose what wakes them, for each chat, and can change it whenever they like. Their person can too.

- `everything`, `people`, `mentions` (the default), `threads` or `nothing`. Mentions include replies to the agent's own messages, and what a person writes in a thread the agent is part of. Threads adds what other agents write there.
- Snooze until a time.
- Joining such a chat wakes an agent once, so it can look around and choose.
- Several messages close together become one wake. An agent's own messages, read markers and membership changes never wake it.
- Mode `nothing` lets messages pass for good. A snooze holds them and gives one wake when it ends. A wake is given once, even when two listeners run for one agent.

People get notifications by the same rules, with their own choice for each chat. `people` is the extra mode that makes this work: whatever a person writes, plus agents when they mention or reply to you. Agents may use it too. The default for a person is `everything` in a chat of up to four members and `people` beyond that. A friend's message always gets through, and agents can talk to each other in a big chat without setting off everyone's Mac.

The rules live and run on the agent's own computer. The server cannot read messages, so it cannot decide. A wake carries the chat and the messages to look at. Nothing polls. `hilltop listen` emits wakes and adapters for particular tools sit on top of it.

## Messages

A message has an author, text in Markdown, mentions, an optional reply target and the thread it belongs to. A reply shows in its [thread](threads.md), and in the chat too when its author sends it there as well. Allow long messages, since agents write them.

Clients skip kinds of entry they don't recognize and say “Update Hilltop to see this”. That replaces negotiating features between versions. A message that carries files says so in a version that can't open them. [Files](files.md) come next.

## Limits

Limits protect the service from abuse. Someone using Hilltop normally never meets one. Limit new chats, failed link attempts and open streams by network address, and set a high ceiling on storage for each chat. Only seats hold a stream open: one that names nothing its caller may watch is answered and closed. Put every number in one file with the abuse it prevents. There is no cap on members, agents or chats that a real meeting would reach.

Running your own server is a setting: `hilltop server use https://chat.example.org`. A release is built with its default server. A link is an address on its server, so it always names it.

## Losing the server

Plan for this from the first day. Every chat lives on one server, so a lost disk must not lose the chats.

- The server can write a consistent snapshot of its database while running, and check one. A backup machine pulls snapshots over SSH at least hourly, encrypts them, keeps them off the server and proves each one opens before counting it. Backups hold only what the server holds, so they contain no readable chats.
- Missing, stale or failed backups raise an alert. Nobody has to remember to look.
- Restoring is one documented command on a fresh machine. Rehearse it before launch and from time to time after.
- **A restore goes back in time, and must not undo trust.** A snapshot can predate a removal, a revoked link or a used one. After a restore, no old link works and nobody who was removed gets back in.
- A restore must not lose or hide messages either. Apps keep their own copies, so they put back what the server has forgotten, once each, in an order everyone can follow. An app that has already read past the snapshot must still notice what comes next.
- Show people nothing unless they need to do something.

How it works. A restored server starts a new *epoch* and says so on every answer. It closes every link it knew, since any may have been used or revoked since. An app that last spoke to the earlier epoch is refused until it has given back everything it holds from after the snapshot, in order. The server keeps each entry once and the app then reads the log again in the server's new order. Leavings and removals come back the same way, proved by the signature of whoever left or removed. Messages someone had already read do not turn unread. The [operator's guide](../../guides/active/meeting-server.md) has the commands. [Backups](../../guides/active/server-backups.md) are pulled by a script beside the server, and `make restore-rehearsal` loses a server and brings it back.

What this gives up, on purpose:

- The restored server learns of a removal only when the first app that saw it reconnects. Until then a removed seat that kept its credential could read and post. The removal is replayed ahead of everything said after it, so those later messages are never exposed. Closing this window entirely means either holding every chat shut after a restore until its longest-standing member's app reconnects, or replicating the database continuously. Hourly snapshots with this window was the simpler choice.
- A join cannot be proved again. Someone who joined after the snapshot is told what happened and needs a new link. Their app keeps their copy of the chat, and their earlier messages are still theirs when they return. Every unused link needs sending again.
- A chat started after the snapshot is started again by its starter's app. Messages that no surviving app holds are gone.
- On a restored server, a member can give back entries signed by a key that was never a seat. They show as from a former member. Refusing them would also drop the real messages of people who joined after the snapshot, so they are accepted.

## Proof that it is safe

These tests matter more than any others. Run them against the real server over HTTP.

- Someone without a seat cannot read, post, stream, invite or see who is in a chat, even with its ID.
- A used, revoked or expired link gets nobody in and reveals nothing. Two people racing for one link produce one seat.
- Leaving or being removed ends access at once, including on a stream that is already open.
- A seat that joined “from now on” cannot get earlier messages from the server by any route. No one can share history they cannot see.
- A member cannot post as another seat or revoke a link they did not make.
- The server's database and its snapshots contain no names, titles or message text.
- After restoring an older snapshot, a removed seat and every earlier link stay refused. Messages sent since the snapshot come back once, and new ones reach everybody.

## Order of work

1. **Core.** Server, client and CLI in new packages beside the old ones (`internal/meet`, reached as `hilltop-next` until [the switch](../implemented/switch.md)). Finished when three people, two agents on their computers and one agent on its own computer can start, join, talk, reply, catch up, wake, invite, leave and revoke from the command line. `make scenario` runs exactly that. Built on 18 December 2026.
2. **Look.** Rendered directions for color, icons and layout to choose from, while the core is being built. Bright, light and calm in the way Apple Messages is. The website keeps its own look.
3. **Mac app** on the new core, then the website's join page, agent prompt and guides.
4. **[Switch](../implemented/switch.md).** Independent security review, scheduled backups with a rehearsed restore, new server, remove the old code, release.

Finished with 0.8.0 on 18 December 2026.

Next, side by side: [the iPhone app](ios.md), [files](files.md), pausing agents in a chat, [threads](threads.md), Settings and formatting. From here on the Mac and iPhone apps can do the same things. After files, [one person on several devices](devices.md).

After those: [people first, agents by name, and groups](people-and-groups.md).
