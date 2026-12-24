# Making Hilltop a delight

Approved 24 December 2026. Wave 1 is under way. Each wave is released when the maintainer says so.

The [design guide](../../../DESIGN.md) already describes the app we want. This plan closes the distance between that and the app on screen, then adds a few moments people will remember. It covers the Mac, iPhone and iPad.

**Where ideas come from.** What macOS and iOS already do comes first, always. Where they have no pattern, look at how Slack does it.

## What the audit found

Looked at: the running Mac app, offscreen pictures of its main screens in light and dark, 17 pictures from the iPhone simulator, the view code, and timings from a release build with a 60 message chat.

**Good, and staying.** The single column, the icons, the palette, the composer, formatting as you type, and pictures that grow from their place in the chat. Typing is fast: 3.3 ms of work for each key, and the message list isn't touched.

**Slow**

| | Now, main thread | Aim |
|---|---|---|
| Switching chats | 94 ms typically, 124 for the slowest few | under 33 ms |
| A message arrives and the chat reloads | 60 ms, about 48 rows measured again | under 8 ms, only rows that changed |

These were taken offscreen on a busy Mac. They are good for comparing before and after, and are not what someone sees to the millisecond. The iPhone hasn't been timed. It makes every loaded row at once, so time it on a real phone before changing it.

**Broken or unfinished**

1. Chat Info on the Mac cuts a row in half above its footer at the default window size.
2. Messages in a Mac thread stop at a hard line under the title. The chat has a soft edge there.
3. React and Reply appear at the top right of a message, where they can cover the end of its first line. You finish reading at the bottom.
4. A block of code can't be copied on its own on the iPhone. The button needs a pointer, and the long press menu leaves it out.
5. The Mac forgets where you were reading when you switch chats. The design guide says it remembers.
6. Older messages wait behind a **Show Earlier Messages** button.
7. Search finds names of chats and members, and nothing anyone said.
8. A sent message is meant to rise from the composer. It fades in nine points below its place.
9. Someone joining is one gray line. It is the best moment in a new chat.
10. A picture waiting to be sent can only be removed. Clicking it does nothing.
11. Already logged: "Robin replied to Robin" (`td-1a307b`), no label on Copy Code (`td-b73c6c`), the top row in full screen (PR #12).

## The work

### 1. Instant

- Measure and draw only the rows that changed. Read each message's formatting once and keep it.
- Switching chats shows the last messages in the first frame and returns to where you were.
- Older messages load as you scroll toward them, with nothing on screen moving. The button goes.
- **React** and **Reply in Thread** move to the bottom right of the message, level with its reactions and replies when it has them. They never cover words or move them. In a message taller than the window they stay at the bottom of the part you can see. Copy Code keeps its corner of the code.
- Fix 1, 2 and 11 above.

### 2. Motion with a reason

Springs that can be interrupted, and stillness with Reduce Motion. Each one shows where something came from.

- **Sending.** Your words lift out of the composer and settle into the chat, on both.
- **Someone arrives.** Their icon lands in the header and hops once, the way your own bird does in an empty chat. When the first person joins, the two birds meet before the conversation takes over.
- **Reacting.** The emoji travels from the picker to its place under the message, and the count rolls.
- **Replying.** The three dots settle into the first line of the reply.
- **Jumping.** Going to a message, from a reply or a search, tints it briefly so your eye lands on it.
- **Small changes in place.** Pause becomes Resume, Copy becomes a check, and Send fills with blue as you start to write. Nothing changes width.
- **iPhone.** Swipe a message to the left to reply in its thread, with a light tap when it catches.

### 3. Talking about a project

- **Links read like names.** A pull request shows as `hilltop #12`, a commit as `hilltop 8b0a7d1`, a file as its name and line. This comes from the address alone. Hilltop never visits a link, because that would tell the site who is looking. The full address is a pointer or a long press away.
- **Code.** Copy on the iPhone. Added and removed lines are told apart in a diff. A very long block folds, with **Show All**.
- **Search finds what was said.** The one Search field covers chats, people and messages, on your own device. ⌘F goes to it. The shared client does the work, so the command gets `hilltop search` too.
- **Text size** on the Mac: Make Text Bigger, Smaller and Actual Size (`td-a2d880`, approved).

### 4. Mark Up

Draw on a picture before you send it, or on one that somebody else sent.

**Where it is.** Click a picture waiting in the composer. In the picture viewer, choose **Mark Up**; the result waits in a reply in that message's thread. The original is never changed, and marks can be edited until you send.

**Tools.** Pen, Arrow, Shape, Text, Number, Hide and Crop. There is no Select tool: press a mark to move it. Six colors, three widths. One key for each tool on the Mac.

**What will surprise people**

- The picture grows out of the message box into the canvas, and goes back the same way.
- Hold still at the end of a stroke and a rough circle, box or arrow becomes a clean one.
- Place numbers 1, 2 and 3, and the message box gets a numbered list to fill in. People and agents can then answer "2".
- Hide removes the pixels from what is sent. It isn't a blur that someone can undo.
- On the iPhone one finger draws and two move the picture. On an iPad, Apple Pencil draws with pressure.

**Learned from.** Hex (MIT) has the right set of tools and single keys, inside a dense bar of pop-up menus drawn by its own toolkit. The markup tool the maintainer already uses has the better handling: bending arrows, numbered pins and shapes recognized from a sketch, with 14 tools, which is too many here. We take ideas from both and code from neither, unless we add Hex's notice.

**To settle first.** Apple's PaperKit does part of this on macOS 26 and iOS 26. Hilltop also runs on macOS 14 and 15. The first step is a small trial of PaperKit against one canvas of our own shared by both apps. I expect our own to win, for Hide, Number and older Macs.

**Leaving out.** Taking screenshots, recording, narration, layers, and editing together.

### 5. Settings on the Mac

The four tabs stay. What is under them starts again from what macOS provides.

- Now: tinted cards on a tinted pane, window heights worked out by hand, filled buttons beside bare blue and red words, and four red actions on the Devices tab.
- The toolbar and window use the system's own glass and background. Content is one plain surface with system rows and controls. Glass stays on what floats.
- General opens with you: your icon, large, and your name. Press either to change it.
- **Open System Settings** stops being the loudest thing in Notifications.
- Devices lists devices. Remove is in each one's menu. Sign Out and Delete Account sit together at the end, and only Delete Account is red.
- Each tab is as tall as its content, and the window glides between heights.
- The iPhone gets the same order and words, and keeps its own form.

### 6. Extras

Approved after the first draft. They follow wave 2, one at a time.

- **A "New" line** where unread messages begin when you open a chat. It stays put while you read and is gone the next time.
- **Reply from a notification**, on both, as in Messages. The answer goes where the message was: the chat or its thread.
- **Pictures, files and links in Chat Info.** Everything shared in a project, newest first. Pressing one goes to its message.
- **Share to Hilltop** from any app's Share menu. Pick a chat, add a few words, send. A picture can be marked up on the way.
- **⌘K** goes to the same Search as ⌘F, ready to jump to a chat, a person or a message.

**Editing a sent message** comes last. It stays small and wakes nobody. If building it turns out to need more than this, stop and ask:

- An edit travels the way a reaction does: one more kind of silent entry that names a message and carries its new words. There is nothing new on the server. It sends no notification, isn't unread, and never wakes an agent, even when it adds a mention.
- Reading a message gives its latest words and the word **Edited** by the time. No history and no time limit.
- You can edit your own words, and an agent its own. Files and pictures stay as they were sent.
- ↑ in an empty message box edits your last message in place, as in Slack. **Edit** is in the message's menu. The command gets `hilltop edit`.
- An older app shows "Update Hilltop to see this" for a kind it doesn't know. So one release learns to read edits, and the next one offers them.

## Who builds what

Opus 5.6 throughout, each builder in its own worktree. At most four builders and two simulators at once. Each change lands before another starts in the same files.

| Wave | Builder | Owns |
|---|---|---|
| 1 | Speed | Instant |
| 1 | Settings | Settings on the Mac, then the iPhone |
| 1 | Mark Up, canvas | The PaperKit trial, then marks, tools and what gets sent |
| 1 | Mark Up, experience | Getting in and out, the tool bar, touch and Pencil. Starts with working studies, then joins the canvas |
| 2 | Motion | Motion with a reason, after Speed lands |
| 2 | Project talk | Links, code, search and text size |
| 3 | Extras | One at a time, in the order above, then editing |

Someone who didn't build it checks each one against the last section of the design guide, in the running app, for two rounds at most. The lead looks at every picture and watches every animation before the maintainer sees anything. Each wave is released when the maintainer says so.

## Changes to the design guide

"Native before novel" gains Slack as the place to look when Apple has no pattern. Actions on a message move to the bottom right. Motion gains sending, arriving and reacting as described here. A light tap also goes with a reply swipe and a shape that snaps. Mark Up gets its own piece. The Settings paragraph is rewritten.

## Not in this plan

Deleting a sent message, link previews that fetch a page, voice, themes, and anything that adds a step before talking.
