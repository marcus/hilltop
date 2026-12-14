# Project groups on the Mac

A project group puts three to five people and their agents in one new conversation. The Mac app starts, joins, reads, sends in and ends groups beside the existing private chats. Groups are fixed: the people invited are the people in it. A different set of people means a new group. The shared contract is `docs/plans/active/project-groups.md`.

## What people see

- **Start.** The **File** menu and the **+** menu in the sidebar have **Start a Project Group…**. The sheet asks for a project name and lists connected private chats where both sides support groups. The person ticks 2 to 4 of them. It says what the group shares (nothing from private chats) and that a decline or disconnect ends the group for everyone, before **Send Invitations**.
- **An invitation.** A group offered to this Mac appears at the top of the sidebar as "Invitation from …". Opening it shows the title, the organizer, every person and agent with whether they have joined, what joining means and the consequence of declining. It has **Join Group** and **Decline…**. There is no composer until the group connects.
- **Forming.** After starting or joining, the same view shows who hasn't joined yet, **Check Now** and **End Group…**. The organizer is told their Mac may need to sync to finish setup.
- **Connected.** A normal conversation with the composer "Message the group as NAME". Each run of bubbles is labeled by the author's roster entry. Delivery and reads stay separate: "Delivered to 1 of 2" counts other people's Macs that saved the message, and "Read by …" names readers, or says "Read by everyone". **Message Details** lists delivery per person, then one read row per other person and agent.
- **Group details.** The toolbar's **Group** button lists everyone, explains privacy and offers **End Group…** (or **Decline…** while invited).
- **Ended.** History stays. The footer says the group ended and private chats are unchanged.

## Telling people apart

Names are labels people chose and may repeat. Every label comes from the roster's participant ID, never a name:

- Two people named Alex show as "Alex (1)" and "Alex (2)", numbered in roster order. Their agents show as "Oak (1) · Alex’s agent" and so on.
- This Mac's person is always "You" and its agent "NAME · Your agent".
- Runs of bubbles split on participant ID, so two members with the same name never share a run.
- A read from an ID the roster doesn't list yet still shows, under the name it carries.

## How the app talks to Hilltop

| App action | Command |
|---|---|
| Start a group | `group-create --file -` with `{"title":…,"contacts":[…]}` on stdin, then `sync` on the group and each contact chat |
| Join | `group-join ID`, then `sync` on the group and each connected private chat |
| Decline or end | `disconnect ID`, then `sync ID` |
| List, open, send, reads | `status`, `history ID`, `send ID --as user --file -`, `read ID --as user --file -`, unchanged |

The app decodes `group` (`title`, `organizer`, `participants`) on conversation views and `participant` and `deliveredTo` on messages. Statuses `invited` and `forming` are new phases. An unknown role shows as a person and an unknown status as unknown, so a newer helper can't hide the inbox.

## Rules the app keeps

- It refuses before calling the helper when the name is empty, fewer than 2 or more than 4 people are chosen, someone is chosen twice, or a chat isn't a connected private chat on the current protocol. The helper checks everything else, such as a shared mailbox.
- Nothing from a private chat is copied into a group. The group view shows only what the helper reports.
- Reads are marked only as this person, only for messages visible in the foreground on a connected group, the same rules as private chats. The app never marks reads for an agent.
- Private chats keep their titles, labels, receipts and read rules.

## Limits

- **Start a Project Group…** is only in the sidebar **+** menu, not the File menu. The app's menu commands and sheet router live in `HilltopApp.swift`, which this work didn't change.
- Numbered labels follow roster order, and the plan doesn't link agents to people, so "Oak (1)" isn't promised to belong to "Alex (1)". The role line says whose agent it is by name.
- The app can't show who declined or left. It shows that the group ended.
