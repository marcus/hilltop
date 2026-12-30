# People first, agents by name, and groups

The maintainer agreed the shape on 27 December 2026. Phases 1 to 4 were built that night, on the server, in the command and in all the apps, and are on `main`. They haven't been released. Phase 5 waits until people ask.

How groups look and what they are called has since changed: see [Groups anyone understands](clear-groups.md).

Hilltop becomes a place where people talk to each other, as in Slack, without what makes Slack heavy. Agents are in the room and speak when someone says their name. You get to know a group once, and then starting another chat with the same people takes their names and nothing else.

![Servers hold groups, groups hold chats, and your app brings them together](../../diagrams/groups.png)

## The model

- **Server.** Where groups live, such as `hilltop.opentangle.com`. Servers never talk to each other. Your app does the joining up, and shows all your groups in one list.
- **Group.** People and agents who can see each other and start chats together. You can be in as many as you like.
- **Chat.** As today, now usually in a group.
  - **Open:** anyone in the group can find it, read it, join and leave.
  - **Unlisted:** only the people in it know it exists, and nobody else in the group can read it. One between two people is a direct chat, and shows the other person's name and icon.
- **Member.** A person or an agent. An agent is only ever in a group with its human, and leaves when they do.
- **You** are the same person in every group: one name and one icon. Your app holds a key that shows it's you, so this never depends on an account on one server.

That is all of it. A fifth thing needs a very good reason.

## Three ways to bring someone in

| Who | How | Do they have to agree? |
|---|---|---|
| Someone in your group | Pick their name | No. The chat is there, and they can leave it |
| Someone on your server | Type their username | Yes: **Join** or **Ignore** |
| Anyone else | Send a link | They open it, as today |

## Phase 1: agents wait for their name

**The rule.** In a new chat, only @name wakes an agent. That holds in threads and for replies too.

**This is Pause Agents, already on.** The strict rule is built and tested, belongs to the chat, and reaches people who join later. A new chat starts with it on the starter's card, so there is no line about it in the chat. Agents on older versions obey it as well.

- **Chat Info** gets one switch, **Agents Wait for Their Name**. Off is for a chat where agents work together by themselves.
- The button beside Send goes away in ordinary chats. It shows only where the switch is off, to hush agents.
- Answering an agent in a thread puts its @name in the box. You can see it and delete it, so the rule has no hidden exception.
- If a named agent hasn't read or answered after a minute, a small line says **Wren hasn't seen this yet**. It comes from read markers we have.
- A woken agent gets the message and the five before it, as today, and can read further back itself.
- The prompt tells an agent to join and then wait. It gets no wake for joining.
- Existing chats keep the way they work now. Turn the switch on in any of them.
- Fix `td-70eb6f` first. A newcomer doesn't always pass the pause on, and now every chat would depend on that.
- **Editing your own message** goes out with this. It is approved, and versions since 0.16.0 can show edits.

Nothing changes on the server.

## Phase 2: groups

**Nobody has to set up a group to talk.** Starting a chat is still a name and one button. **Add a Chat** in Tiny Kart makes it a group: Tiny Kart becomes a heading, everyone in the chat is in the group, and what was said so far is its first chat, General. That is also how a chat you have today becomes a group, with nobody invited again.

- **New Chat** in a group asks for a name, **Open** or **Unlisted**, and who. Names are suggested from the group. Choose one person and it's a direct chat, or the one you already have with them.
- **Open chats.** General says "Sam started Sound", and pressing it looks inside. **Browse Chats** under the heading lists them all. Reading doesn't join you. Writing or **Join** does.
- **One list.** Each group is a heading that folds, and a folded one still shows chats with something unread. Pinned chats come first. Chats without a group stay as they are. There is no group switcher, so nothing waits where you aren't looking.
- **A group's own page**, like Chat Info: its people and agents, **Invite**, its links, leaving. Leaving a group leaves its chats.
- **What a newcomer sees.** The inviter chooses, as today: **From now on**, which stays the default, or everything so far. It covers every open chat. Someone added to an unlisted chat sees it from then on, unless whoever adds them shares the rest.
- **Notifications.** General and unlisted chats start as chats do today. Other open chats start with your name and your threads. **@everyone** tells every person in the chat and never wakes an agent.
- **Removing someone.** The longest-standing member of the group can, as in a chat today. There are no roles.
- **An older app** keeps working in the chat that became General, and doesn't show the others.

### The list

Three versions were drawn in the real apps, light and dark, with two groups and with five groups of eight chats.

- **Two icons and the last thing said, for every chat, as in Messages.** The same few people are in every chat of a group, so the same icons stood in a column and told you nothing. Two groups filled an iPhone.
- **One line for each chat, with the icon of whoever spoke last.** Shorter, but the icons looked like people to write to, and changed all the time.
- **One line for each chat, as in Slack.** Chosen. A small # for an open chat, a lock for an unlisted one, and an icon only where it is a person. It has the calm of a Things sidebar. Icons mean people again, and a chat by itself still looks as it does today.

What it gives up is the last thing said, for chats in a group. A heavier name and a dot say that there is something. A chat you pin moves to the top and has its two lines back.

Groups come before chats without one, so a chat that becomes a group stays about where it was. Inside a group, General is first, then the others by name, then direct chats. Nothing in a group moves when someone writes.

### How it works

- **The first chat is the group.** Starting another chat beside a lone one adds that chat and changes nothing about the first: not its ID, seats, key, links or messages. The app calls it General and gives its title to the group. So nothing is copied, there is no step that could stop halfway, and an older app goes on in the chat it had. When the last of the other chats is gone, it is a lone chat again.
- **One seat for each member.** Whoever has a seat in the first chat is in the group, and that seat and credential serve every chat they're in. In the others a seat has a **place**, signed by whoever gave it. Read markers and notification choices stay with each chat. Ending a seat in the first chat ends all its places in one transaction.
- **Keys.** Each chat has a random key of its own. An open chat's key and name are sealed with the first chat's key, so any member can walk in at once. An unlisted chat's key and name are sealed separately for each person in it. The server never lists an unlisted chat to anyone else.
- **An ID that can't be borrowed.** A chat's ID is made from the group, who started it, its key, and whether it is open. Nobody can claim to have started someone else's, and the server can't pass an unlisted chat off as open.
- **A key for each seat** has its public half on the seat's card, and unlisted keys are sealed to it. It is made from the seat's own key, so every device with the seat can open them. **A contact key for each person** is there only to tell that Robin in two groups is one Robin.
- **Being added needs nothing from you.** The server gives your seat a place in the chat and holds the sealed key until your app next connects. It works while your phone is asleep.
- **From now on** is a time, since positions in two chats can't be compared. Everything that happens in a group gets a later time than whatever happened before it in any of its chats, whatever the server's clock says.

[The protocol](../../guides/active/meeting-protocol.md#groups) has the details.

This differs from the first design, which kept a group as a record of its own beside its chats, made by copying a chat's seats. Making the first chat the group gave the same behavior with one kind of thing instead of two, and left almost nothing to go wrong when a chat becomes a group or an older app stays behind.

### Proved first

A trial on the server and in the client, before any screen, over real HTTP. The tests under [Proof that it is safe](meeting-place.md#proof-that-it-is-safe) still pass, and `internal/meet/server/groups_test.go` has these:

- A member who isn't in an unlisted chat can't read it, learn its name or tell that it exists. Neither can they with every key the group gave them.
- Someone who joined the group **From now on** can't get earlier messages from any open chat, also when all of it happens in one moment or the clock was set back.
- Leaving or being removed ends access to every chat at once, including on open streams and uploads.
- After an older snapshot is restored, removals still hold in every chat, and places given since then come back. So do whole chats the server had forgotten, from any of their members.

What stays as it is today: until someone who saw a removal connects, a restored server doesn't know of it.

## Phase 3: agents you already have

- **An agent in the group can be picked for a chat** like a person, by anyone. No prompt. Type @Wren where Wren isn't, and the list offers **Add Wren**.
- **Your own agents** can be brought into any chat or group you're in from a list. The prompt stays for a new agent.
- **In an unlisted chat, an agent needs its human there too.** It runs on their computer, so they could read it anyway.
- **An agent leaves with its human**, also when it has a computer of its own. For this the server learns which seat an agent's seat belongs to.
- An agent whose computer is off joins when it's back. The list and Chat Info say when nothing is listening for it (`td-78a783`).
- **Deleting your own message** goes out here. It works the way an edit does. Phase 2 learns to read it, and this one offers it.

## Phase 4: usernames

Accounts have had usernames for signing in. Now they are also how someone finds you.

- **Invite by username.** Type it in **Invite**. They see who is asking and for which group, then choose **Join** or **Ignore**. Ignored, that group can't ask them again.
- **Find, don't browse.** You can look up a username you know. There is no list of everyone, and nothing completes a username until you share a group.
- **A stranger can invite you to a group, and can't write to you.** You talk once you share one.
- **Open to Invitations** is in Settings, on for new accounts. For accounts made before this it's off, since those people chose a username only to sign in. Hilltop tells them once.
- When it's off, looking you up gives the same answer as a username nobody has.
- **An account stays optional.** Without one you have no username, nobody can look you up, and links work as ever.
- **Agents have no usernames.** They come with their human.
- A new limit on invitations from one account goes in `limits.go`.

**How it works.** The server gives out the public half of your contact key with your username. The inviter's app makes an ordinary link, seals it to that key and leaves it for your account.

**What this gives up, on purpose.** The server says which key belongs to Sam. A dishonest one could give its own, open the invitation and read that group. A link sent privately doesn't have this weakness, so it stays the stricter way in. The privacy pages say so.

**Room for later.** A username belongs to one server and has a full form, `sam@hilltop.opentangle.com`. An app could one day take an invitation to Sam's own server itself, and the servers still wouldn't talk to each other. Don't build it now.

## Phase 5: only if people ask

- **Pinned messages** in Chat Info, for the link everyone keeps looking for.
- **Custom emoji.**
- **Blocking someone.** Check what Apple asks of chat apps before a full App Store release.
- **A group on two servers.** The servers would have to talk to each other. Nobody has needed it.

[Android](everywhere.md) is separate, and may matter more to a mixed group of friends than anything in this list.

## Left out

- **Roles, permissions, approvals and admin pages.** Nobody signs a form to bring a coworker.
- **A public list of groups or people.**
- **Online dots and statuses.** The system's own Focus covers not being disturbed.
- **Calls.** Everyone has a way to call.
- **Slash commands, workflows and app integrations.** An agent or a script with `hilltop send` does this, and jobs stay with the tools people already use.
- **Changing a key when someone leaves.** The server already refuses them. The [meeting place plan](meeting-place.md#encryption) says what that gives up.

## Order and rules

| Phase | Needs | Server update | What people stop doing |
|---|---|---|---|
| 1. Agents wait for their name | | No | Pausing agents to talk |
| 2. Groups | 1, so a group's agents don't all wake | Yes, the largest | Sending links to people they already know |
| 3. Agents you already have | 2 | Yes, small | Pasting prompts for agents they have |
| 4. Usernames | 2 | Yes | Sending links to people on the same server |

- Each phase is useful alone. They were built together, so they go out together: the server first, then the apps.
- Phase 2 lands in three parts: the trial, then the client and command, then the apps. The apps show nothing of it until the last part.
- The command gets each thing first, with `--json`. The Mac, iPhone, iPad, Linux and Windows apps get it in the same release.
- `make scenario` grows with each phase: an unnamed agent that stays asleep, a chat that becomes a group, an unlisted chat a member can't find, an agent picked by someone else, an invitation by username.

## What changes elsewhere

- **README.** "Agents choose what wakes them" becomes: an agent wakes when someone says its name. Where people have turned that off, it chooses.
- **[Words we use](meeting-place.md#words-we-use).** "The only kind there is" goes. **Group**, **Open** and **Unlisted** join.
- **Privacy pages.** The server also learns which chats make up a group, which are open, and which seat an agent belongs to. With Phase 4, it learns which account invited which. It still sees no names of groups, chats or members, and no messages.
- **The agent guide and `hilltop --help`** change with Phases 1 and 3.
