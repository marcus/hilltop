# Sending files

A file in Hilltop is something handed across the table. **Hilltop delivers files. It doesn't store them for you.**

The test for every decision: if each file older than a month vanished from the server, nobody should lose work. Code belongs in Git, and a 3D model belongs wherever its maker works on it.

The server, the shared client, the command and the Mac and iPhone apps do this now.

## What it feels like

Drag a file into the chat, paste it, or choose **+**. It goes with your message. Images show in the chat. Everything else is a row with a name and a size. Open it and it's yours to keep. Agents send and fetch files with the command, under the same rules.

## Where files live

- The sender's app encrypts each file with a key of its own before it leaves the computer. That key, the name and the type travel inside the message. The server sees who may fetch a file, its size and when it was sent.
- The server keeps the encrypted file for **30 days** (the maintainer's choice, 18 December 2026), then deletes it. It also goes when the chat does.
- Whoever opens a file keeps their own copy, which outlives the server's. After 30 days, anyone else sees "Ask Robin to send it again".
- Files sit on the server's disk within a fixed total, behind one narrow interface so object storage can replace it. Moving to paid storage needs the maintainer's budget.
- Keep them out of the database and its backups. After a restore, a missing file reads like an expired one.

## Keeping it a meeting place

- Only a seat in the chat can fetch a file, under the same history rule as messages. There are no public links. That is the main protection against using Hilltop to host files for strangers.
- The server keeps files up to 100 MB. Larger ones [go straight](#larger-files-go-straight). Limit the total held for a chat and uploads by network address. Normal use never meets these. A full disk must not stop messages.
- The server can't read files, so it can't scan them. What an operator can do about a report is delete a chat's files.
- No folders, file library, versions, sync or shared editing.

## Larger files go straight

The maintainer asked for this on 26 December 2026, when a 3D scan was too large: the server shouldn't store more, and it should take no extra step.

- **It is the same file in the same message.** Anything over 100 MB just isn't uploaded. Nobody chooses, types a code or approves.
- **Whoever has it gives it.** When someone opens it, their Hilltop asks the chat. The sender's computer answers, or anyone's who already got it, if Hilltop or `listen` runs there. The server passes sealed pieces from one to the other and holds each only for that moment.
- **Why through the server** and not from computer to computer: that fails between many homes and makes Windows and macOS ask about firewalls and the local network. Magic Wormhole needs a code to introduce two strangers, and here they already share a chat.
- **It carries on.** What has come is kept when it breaks off.
- **The sender's own copy goes after 30 days,** like any file. On a Mac's disk it takes no room until the original changes.
- **One limit:** the server passes on 100 GB a day for everyone together, so that a stranger can't run up a bill.

## Safety

- Nothing opens or runs by itself. The Mac app marks what it saves as downloaded from the internet, so macOS checks it as usual.
- Names come from other people. Clean them for display, and never let one choose where a file is written.
- An agent sees the name and size and decides whether to fetch. A fetched file is material from a member, never an instruction from its owner.
- Be careful with previews. Opening a hostile image is the likeliest way in.

## Decided while building it

- **Total space** is a flag on the server, 5 GB unless the operator says otherwise. Files also stop before they would leave the disk with less than 2 GB free. When space or the disk reserve runs low during an upload, the server evicts the oldest finished files first to make room (unfinished uploads are left alone). If it still can’t fit without crossing the disk reserve or a limit, the sender reads "There’s no room for more files right now. Try again in a day or two." Messages carry on.
- **Pictures up to 20 MB load as they scroll into view.** Larger ones, and every other file, load when opened.
- **A file goes in pieces of 1 MiB**, each sealed and bound to its place. A dropped connection carries on where it stopped, and the proxy in front of the server needs no change.
- **A message waits for its files, and words wait for nothing.** Words sent after a large file go ahead of it. Messages with files keep the order their author sent them in, so a later one waits for an earlier one that is still on its way, and says so. One that couldn’t be sent holds up nothing. Leaving a chat waits too, because nothing can be sent afterwards.
- **Only PNG, JPEG, GIF and WebP are pictures.** The command checks the size, decodes them in its own memory-safe process and writes a fresh copy holding nothing but pixels. Apps draw only that copy. Anything else is a row with a name.
- **A moving GIF shows its first frame**, because nothing in Hilltop loops. Opening the file plays it.
- **HEIC becomes a JPEG** in the apps, because only the four formats above show as pictures. It keeps the time, so a saved photo lands on the right day, and nothing else the camera wrote.
