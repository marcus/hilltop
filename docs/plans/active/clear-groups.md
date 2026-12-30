# Groups anyone understands

The maintainer chose this design on 29 December 2026, from a drawing with three directions, on a computer and on a phone. It is built in every app, and comes with the version after 0.19.0. It changes what people see. The model in [People first, agents by name, and groups](people-and-groups.md#the-model) stays as it is.

## What was unclear

- Nothing said **New Group**. A group only appeared once someone added a second chat.
- A group's name in the list folded it, and didn't look like something with people in it.
- **With New People**, in the list of groups in New Chat, looked like a group. It started a chat outside all of them.
- **Open** and **Unlisted** needed explaining.
- **Browse Chats** was blank in a group with nothing but General.
- One chat with four people was called a group and the next one wasn't.

## What people see

**One kind of thing.** Every chat with several people is a group, with one chat or many. A chat between two people that nobody named stays under **People**. Whether a group has other chats yet is our business: nothing on the server changes, and a lone chat is still only a chat until a second one is added.

**The list.** Each group is its letters on a color, its name, and how many are in it: **3 people, 2 agents**. A **+** beside it has **Add People** and **New Chat**. Its chats are below, one line each, as now. A group with one chat is only the first line, and pressing it opens the chat. **1 more to join** stands under a group with open chats you aren't in. Direct chats stand under **People** at the end.

**Pressing a group's name** opens the group: beside the chat on a computer, as a sheet on a phone. It has everything in one place: Add People, everyone with their agents below them, each chat with who is in it and **Open** or **Join**, **New Chat**, and **Leave Group** at the end. The name at the top of a chat opens it too. Folding moves to the group's menu, with Pin and the rest.

**New Group** asks for a name and who's in it. The people you share a group with are there to pick, with your own agents. Someone else goes in by username, or you start it and send a link.

**New Chat** is always in a group, which it names at the top. **Who's it for?** has two answers:

- **Everyone in Tiny Kart.** Anyone there can find it and join.
- **Only people you pick.** Nobody else sees that it exists.

These are today's Open and Unlisted. The words go from the apps. The command and the protocol keep theirs.

**Add People** to a group and to a chat are the same list. Whoever isn't in the group yet comes into the group.

**Removing someone** is in the menu beside their name, for whoever can do it today, and says from where.

## What is behind it

- **Someone you share a group with, picked for a new one**, gets the invitation as a message from you in your direct chat, and presses Join. That needs no username, account or server update, works in older apps, and leaves the choice with them. Until they join, they are in the group's list as invited.
- **The letters' color** comes from the group's ID, so it's the same for everyone and nobody has to choose it. Since [icons for groups](group-icons.md), anyone in it can.
- **Counting** is of the group's members, never of who is around.

## Left out

- A bar of groups with one shown at a time, as in Slack. What waits in the others would be out of sight.
- Descriptions, topics, roles, group settings, and a picture for a group.
- A tour or a page that explains groups. If a screen needs one, fix the screen.

## Done when

- Someone new does these without help, on a computer and on a phone: start a group with a friend, see who is in a group, add someone, take someone out, find a chat and join it.
- The Mac, iPhone, Linux, Windows and Android apps match, in light and dark, at 360 wide and with large type.
- [The design guide](../../../DESIGN.md), the guides and the example on the website use the same words as the apps.
- An older app keeps working in the same groups.
