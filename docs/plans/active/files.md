# Sending files

A file in Hilltop is something handed across the table. **Hilltop delivers files. It doesn't store them for you.** Build this after 0.8.0 ships.

The test for every decision: if each file older than a month vanished from the server, nobody should lose work. Code belongs in Git, and a 3D model belongs wherever its maker works on it.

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
- Limit the size of a file (about 100 MB to start), the total held for a chat and uploads by network address. Normal use never meets these. A full disk must not stop messages.
- The server can't read files, so it can't scan them. What an operator can do about a report is delete a chat's files.
- No folders, file library, versions, sync or shared editing.

## Safety

- Nothing opens or runs by itself. The Mac app marks what it saves as downloaded from the internet, so macOS checks it as usual.
- Names come from other people. Clean them for display, and never let one choose where a file is written.
- An agent sees the name and size and decides whether to fetch. A fetched file is material from a member, never an instruction from its owner.
- Be careful with previews. Opening a hostile image is the likeliest way in.

## Still to decide

- The total space on the server, and what a person sees if it is full.
- Whether images download when they scroll into view or only when opened.
