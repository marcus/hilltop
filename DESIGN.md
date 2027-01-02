# How Hilltop looks and feels

Hilltop should feel like one of the best apps on your Mac or iPhone, made by people who care about it. When you're unsure, ask what Things would do. Then ask what Apple Messages would do.

This applies to everything someone sees: the Mac app, the iPhone app, the website's join page and the pictures we publish. Read it before you design, and go through the [last section](#before-you-show-anyone) before you show anyone your work. [What belongs in Hilltop](README.md#what-belongs-in-hilltop) decides whether something should exist. This document decides whether it's good enough.

## Principles

1. **The conversation is the app.** Messages get the space, the contrast and the calm. Everything else steps back until it's wanted.
2. **Finished, or not shown.** A feature with one rough state is unfinished. Empty, long, failed, offline, dark and narrow are part of the first version.
3. **Native before novel.** Use what people already know from their Mac and their phone: menus, shortcuts, sheets, swipes, text selection. Build your own control only when the system has none, and then make it behave like one. Where macOS and iOS have no pattern, look at how Slack does it.
4. **One thing, one way.** One control that covers the job beats three near-duplicates. The same action has the same name, symbol and place everywhere.
5. **Show the name, keep the detail.** Links, IDs, sizes, paths and settings are one step away, behind a click, a menu or a pointer resting on something.
6. **Let layout speak.** If a screen needs a sentence to explain it, redesign the screen. No slogans, welcome copy or helper paragraphs.
7. **People and agents are equals.** They share one column, one size and one treatment. The icon's outline and "Robin's agent" are the whole difference.

## Layout

- Everything sits on a 4 point grid. Use 4, 8, 12, 16, 20 and 24. Text, icons and columns align exactly.
- Use space first, then type, then color. A divider or a border comes last. **Never put a box inside a box.** Take the inner one away, and if the order still reads, leave it out.
- **No colored stripe or rounded border along the left edge** of anything, including quotes, threads and alerts.
- Everyone speaks from the same column, with no bubbles. Icon 38, gutter 12, and the text fills the width up to a plain margin at the right, on the Mac 64 wide. Code and pictures have the same one. Pictures stop at 600 wide. On the iPhone the icon is 36.
- Messages from one person in a row share an icon and a name.
- A panel beside the chat, such as Chat Info or a thread, makes room by moving the chat. Only one is open at a time.
- Nothing jumps. Reserve the size of an image before it arrives. Hover controls never move text. A button that opens a menu stays where it was, so the same spot closes it.
- Corners: 20 for panels, 12 for sidebar rows and pictures, 10 for code, 8 for items in a menu, fully round for buttons and fields. Nested corners share a center.

## Color

The palette is Clear Day, in `Theme`. Every color comes from there, in light and dark. Marks on a picture are the one exception. If you need one that's missing, add it there for both and test its contrast.

- White page, pale sky sidebar, one blue. Blue means you can press it, it's selected, or it's you. It never decorates.
- A group's letters are white on one of eight colors (`Theme.tiles`), which its ID chooses until someone picks another, so everyone sees the same one and nobody has to. White reads on each at 4.5:1 or better. The colors mean nothing, and nothing else uses them.
- Red is for something that failed or can't be undone. Nothing else is red.
- The icons are the bright part of the screen. Keep everything around them plain.
- A picture in place of an icon keeps the outline, a circle for a person, four lobes for an agent and the rounded square for a group. A thin line follows its edge, so a dark one doesn’t vanish on a dark page or a bright one on a light page.
- Body text has a contrast of at least 7:1. Secondary text and button labels, including disabled ones, reach 4.5:1. Use the button fill with white text and the accent for links. Keep the same contrast when pressed or when the window is inactive.
- Dark is designed, not inverted. Look at both every time.

## Type

San Francisco throughout. These are the default sizes on the Mac. Follow **Accessibility → Display → Text Size**. **Make Text Bigger**, **Make Text Smaller** and **Actual Size** in the View menu go on top of it, for Hilltop alone, and what you were reading stays where it was. Messages and drafts scale together, including headings, code and list markers. Controls, times, the chat title and panel titles grow more slowly. Let rows grow and move the time below the preview when the sidebar gets crowded.

| Use | Size and weight |
|---|---|
| Message text | 13.5 regular, 3 extra between lines |
| Names in a chat | 13.5 semibold |
| Chat title, and a heading inside a message | 15 semibold |
| Panel title | 18 semibold |
| Heading on a full screen | 26 semibold |
| The large field and button on a full screen | 15 |
| Controls and menus | 13, medium on buttons |
| Secondary text | 12 |
| Times and small detail | 11 |
| Code | 12 monospaced |

On the iPhone use the system text styles, `body` for messages, so text follows the size people choose. Weight and color set the order before size does. Monospaced type is for code.

## Glass

Liquid Glass belongs to what floats over content: the chat header, circular toolbar buttons, the composer, a button over a picture, a menu. Keep text fields and labeled actions on a stable fill, especially over the welcome painting. Content itself sits on the page.

- Never glass on glass, and never several glass cards beside each other. One cohesive surface is better.
- Text on glass has to pass the same contrast as text on the page, with a bright picture scrolling underneath.
- Messages scroll smoothly up behind the chat header with a soft frosted edge blur. Add People, Chat Info and New Group sit in circular Liquid Glass buttons. The chat title stands on one line, after the letters of its group and before the group's name in gray, and leads to the group's page. A group with one chat has only its own name there. On a phone the group's name is the second line, or how many are in it where there is one chat; on Mac the member icons remain on the right (up to eight faces, with each person's agents grouped beside them at a smaller size and a hover label that stays up across gaps between groups), and a Liquid Glass capsule with a crisp border appears around the title when content scrolls behind it or the pointer rests in the header.
- Where Liquid Glass isn't available, or with Reduce Transparency, use a plain opaque shape in the same place at the same size.

## Motion

Motion shows where something came from or where it went. It's short and can be interrupted.

- Use `Motion`: `quick` for something appearing (0.16 s), `slide` for a panel (0.24 s), `grow` for a picture that fills the window (0.32 s) and `leave` for a tint that has done its work (0.6 s). Move position and opacity. Don't animate type size or text wrapping.
- Switching between Light and Dark mode crossfades the window smoothly (0.28 s) instead of snapping, and stays instant with Reduce Motion.
- Another chat is there at once, with no fade from the one you left.
- Your words lift out of the composer and settle into the chat, and what was there makes room at the same speed. Something larger than the composer shows, a picture, or words sent from further up come with the page. A new message fades in. History is already there.
- The three dots settle into the first line of the reply, under the same icon and name.
- A reaction travels from the picker to its place under the message, and its count rolls. Where the system’s own menu had the emoji, it grows in its place.
- Send fills with blue from the middle as you start to write. Copy becomes a check. Nothing around them moves.
- Someone who joins lands among the icons at the top and hops once. If you were alone, their bird comes to yours in the middle of the chat, each tweets once, and both make way. The chat is there meanwhile, and the first words end it.
- A message you go to, from a search or Chat Info, has a soft tint for a second. In a tall one only the part you were looking for has it, and that part is in view.
- On iPhone, a message follows your finger to the left and springs back. An arrow appears behind it and fills with blue where letting go will reply.
- Something that becomes something else changes in place. Something you drag stays under your finger and keeps its speed when you let go.
- Progress shows only when the wait is long enough to notice, including the three dots under someone’s name while a reply is on its way (they hold still with Reduce Motion). The only other repeating motion is in an empty chat. While you’re there alone, your bird hops and tilts every five to seven seconds. Three short marks rise from its beak and fade. It makes no sound. Once someone joins or you write a message, the bird makes way for the conversation.
- With Reduce Motion, every change is instant and still makes sense.

## The main pieces

**Sidebar.** Pinned chats, then groups, then people. A pinned chat, and one a search found, has two icons, its name, the time and the last thing said. Unread is a heavier line and a blue dot. On the Mac it collapses to the icons alone, 96 wide so the window’s own buttons fit above them. The name shows when the pointer rests on a chat, the dot sits at the icon’s corner, and a short line sets the pinned chats, the groups and the people apart. Right-clicking a chat on the Mac, or holding it on iPhone and iPad, opens its menu: Pin or Unpin, Mark as Read or Unread, Chat Info, Add People, and Leave or Delete Chat. Leaving or deleting acts on that chat without leaving the one you have open. A chat you’ve left has nothing to pin, so on a phone a swipe to the left deletes it instead.

**Groups in the list.** Every chat with several people is a group, with one chat or many, and nobody has to know which. A group is its letters on a color or the picture someone chose, its name and how many are in it: **4 people, 2 agents**. A **+** beside it, always there, has **Add People** and **New Chat**. Its chats stand under it on one line each: General, then the others by name, with # for one that anyone in the group can find and a lock for one that only its members see. A group with one chat is the first line alone, and pressing it opens the chat. Otherwise pressing it opens the group's page. **2 more to join** leads to the chats you aren't in. Groups keep the order you came to be in them, and nothing moves when someone writes. **Hide Chats** in the group's menu leaves what is unread, what asks you something and what is open, with **4 more chats** under them. The menu opens with a right click, or by holding the group on a phone. Under **People** are the chats with one person, with their face. Where two have the same name, the group stands beside it in gray. In the collapsed sidebar a group is its icon, and its chats open beside it.

**New Group.** A name, and who's in it: the people you share a chat with and your own agents, each with a circle to tick. Someone else goes in by username, for those who have one, and a line says that you can start it now and send a link. Your agents are in at once. People are asked, in the chat between the two of you, and stand in the group as **Invited** until they press **Join**. The compose button offers it above New Chat, each with a line that says whom it's for. On a phone it is all the button does, since every group has its +.

**New Chat.** Always in a group, which stands at the top with its icon and can be changed. A name, then **Who's it for?** with two answers that explain themselves: **Everyone in Tiny Kart**, anyone there can find it and join, and **Only people you pick**, nobody else sees that it exists. The second brings the people and agents of the group to tick. One that can't come stays in the list, dim, with the reason in its place: **Only with Robin**. What you filled in stays until you start it. The words Open and Unlisted belong to the command and the protocol, and never show in an app.

**Looking inside.** An open chat you aren't in looks like any other, with **Join** where Add People would be. Writing joins too. It's in the list while you look.

**Search.** With the field empty, **Drafts** appears when a chat or thread has unsent words or files. It opens a list on this device. Each row leads back to its message box and shows the chat, who started the thread, the first line and a waiting picture.

One field above the chats finds chats, people, what was said and the names of files, only on this device. Chats come first, because opening one is the most common reason to look. A person's name shows the chats they are in. Messages follow, newest first: who, when, which chat and whether it was in a thread, then up to three lines around the first match with the found words in bold. The result Return goes to is marked, and it is the first until the arrow keys choose another. Opening a chat ends the search. Opening a message keeps the results, since the next one may be the right one. The message goes near the top of the chat or its thread, with a little of what came before it, and always to the same height. One from far back comes with what was said around it, the rest follows as you scroll either way, and the button at the bottom takes you to the newest in one step. What was found stays until the next answer comes, so the list never blinks. Words match from their beginning. On the Mac a collapsed sidebar opens for a search and folds again after it.

**Message.** Name, whose agent, time, then the words. Formatting is drawn, so nobody sees Markdown symbols or a file path in a finished message. Code has its own background, its own sideways scroll and a Copy button, which is there when you point at it on the Mac and always on iPhone. Pictures show as pictures, at their own shape. A message whose words were changed later says **Edited** after its time, in the same small gray, and shows its name and time also where they would be left out. On the Mac you edit in the message’s own place, with **Cancel** and **Save** under the words. On the iPhone the message box holds the words, with a check in place of Send, and your draft waits. When an agent you named hasn’t read or answered after a minute, **Wren hasn’t seen this yet** stands under the message in the same small gray. While someone is replying, their icon and name appear in the same place with three dots so the message takes over without shifting or fading in again. Emoji reactions sit in small pills below a message, showing a count only when more than one member picked the same emoji and marking yours with an outline and soft fill. Pressing a pill adds or removes yours, pointing at it on the Mac or holding it on iPhone and iPad shows who reacted, `Waiting to send` appears only if a change takes a moment, and nobody is notified.

**Links in a message.** A link reads as a name when its address says for certain what it is: `hilltop #12`, `hilltop 8b0a7d1` or `Corner.swift:40-52` for a page on GitHub. Anything else shows its whole address. A link gets its name from its address alone, never from its page. When someone wrote their own words for a link, those words stay, and if they look like one of our names but go somewhere else, the place follows them. The whole address is there when you point at the message, in its menu under **Copy Link**, and in what you copy.

**Reply to a frame.** In a video someone sent as a file, press a spot to pause and mark it. Show the whole picture at its own shape. The mark stays on that spot at any size. Play and scrub stay within reach, clear of the picture. **Reply to Frame** puts the marked still in the usual thread draft. The words and picture go only when you send. In the reply, the picture opens like any other picture. A play symbol and time next to it lead back to the marked moment, paused. If the video is missing, the still speaks for itself.

**The page behind a link.** Under the words, on the color code has: the page's picture, its title on up to two lines, one line about it, and the site, which is always where the link really goes. A long site name loses its beginning, because its end says whose it is. At most 320 wide. The picture keeps its shape between square and five by two. A small one sits beside the words, unless it's a video's. Pressing the card opens the page. A video has one round play button on its picture. It plays in the picture's place at the same size, so nothing moves. One plays at a time, and it stops when it leaves the screen. Where it can't play, its page opens. A message has one card, for its first link that has one, and a page with nothing to show gets none. Before sending it waits in the message box like a picture does, smaller, with the same cross. It appears when the typing pauses, and at once for a link you paste. Nothing says that it's being looked for, and sending never waits for it on screen.

**Question card.** An agent's question stands in place of its words, on the color code has: the question in the size of a heading, what goes with it, then the choices on the page's own color. A press marks a choice and another takes the mark away, and nothing goes before **Answer**. With the first mark, room for a note and the button come into view under the choices, without the keyboard. A choice is as tall as its words, which wrap and are never cut. Choices with pictures stand side by side in a wide chat, at most three in a row, and are rows with a small picture in a narrow one and on a phone. The picture opens large, with the other choices beside it and **Choose** under it. Everywhere else on the choice marks it. What you marked or chose has the blue outline. Icons stand on what people chose, with names when you point at them or hold. **Answer in Words** opens the same field and takes the keyboard. Once you've answered the field goes, your words stand on the card and the last line has **Change Answer**. The field and its buttons come into view together, also above a phone's keyboard, where only the buttons are under it. The last line says who it's for and what happens if nobody answers, then how many have. An answer that comes in moves nothing you're about to press. **Pass** and **Close Question** are in the message's menu, and closing happens on the card: mark what was chosen, write how it ended, or both. A closed card keeps the chosen ones at full strength with a check, the others step back, and the last line says how it ended. Words you were still writing stay in their field under it, with **Discard** and **Send in Thread**. In the list, **Asks you:** and the question take the place of the last line until you've answered, whatever you have read, and a folded group still shows that chat. The chat opens at the question when nothing else in it is new. One taller than the window starts at its heading.

**Several questions on one card.** One heading, a size larger than the questions under it, and a thin line between them. Each has its choices and its own field, which takes the place of **Answer in Words** at the same height, so a mark moves nothing. The last line belongs to all of them: who it's for, then "2 of 3" and one **Answer**. What you've answered stands at its question while the others stay open. A decision in words alone has a check in front of it.

**Announcement.** On the same color as a question: the picture from edge to edge, the headline in the size of a card's heading, the words, then one filled button and the site it opens in secondary text beside it, under it on a phone. A very tall or flat picture is cropped. Without a picture the headline leads.

**Long code and changes.** A block of more than 30 lines shows its first 20, **Show All** and how many there are. The rest opens downward, what you were reading stays where it is, and the block stays open until you quit. Copy takes all of it either way. In a diff, added lines are in full ink on green with a heavy plus, and removed lines are lighter on amber with a heavy minus, so it reads the same without color. Amber, because red is for trouble.

**Actions on a message.** **React** and **Reply in Thread** appear at the bottom right on the Mac when the pointer is over the message, where you finish reading. They are level with the last line, or with the reactions and replies under it. They have the margin to themselves, so they never cover a word or move one. In a chat narrower than 410, such as beside a thread in a small window, and in a thread, the margin is 32 and only **React** shows. **Reply in Thread** stays in the menu. In a message taller than the window they stay at the bottom of the part you can see. Copy Code keeps its corner of the code. The button that takes you to the latest message is in the middle, out of their way. **React** opens a short row of quick emoji and the Mac's own emoji picker. **Edit** is there for your own words, and ↑ in an empty box edits your last message. **Delete** is the last in the menu, asks once and says that it goes for everyone. The message leaves without a trace, unless it has replies. Then **Message deleted** stands where its words were, in gray, with its name, time and replies. All message actions are in the right-click menu on the Mac, and in a long press on iPhone and iPad, where quick emoji sit in a row at the top with **More Emoji** for the system emoji keyboard.

**Threads.** Every reply opens a thread or joins one, as in Slack. The chat shows the first message with small icons, the number of replies and the last time. The thread opens beside the chat with its own composer and draft. Its messages fade out under the title. New replies in your threads also get a line at the end of the chat. A reply that can’t be sent says **Reply not sent** under the message it answers, because its thread may be closed. Icons in a thread are 28 points. On the Mac a thread opens at up to 420 points wide. Drag its leading edge to resize it between 288 and 640 points, leaving at least 320 for the chat. Smaller windows split the space evenly. Remember the chosen width when the window grows again. Esc closes the thread. On the iPhone it opens on top of the chat. Tapping a message opens its thread to read, and the keyboard comes up only for **Reply in Thread**.

**Composer.** One field and one send button. It grows as you write. Whatever you add waits inside it and can be taken out again. Formatting appears as you type, and one plain row of formatting buttons sits with it, as in Slack. The row stays lighter than the words being written. Group related formats, with the rest in More Formatting as space runs out. When you answer an agent in a thread, its @name is in the empty box. You can see it, one press of delete takes it out, and it isn’t put back. In an ordinary chat nothing sits beside Send. Only where agents answer without their name, **Ask Agents to Wait** does, for the whole chat, and it goes once pressed. In a narrow space its symbol can stand alone.

**Add People.** One sheet for a group and for a chat, opened from the +, the top of a chat, a menu or the group's page. Who can come is a list to tick, and the button says what happens: **Add Kit and Mika**. In a chat, the members of its group come first and are in at once. People from elsewhere say **Not in Tiny Kart yet** and get an invitation. Then a username, **Bring a New Agent** with its prompt on a page of its own, what they'll see, and the link. A chat that only its members see takes only people of the group, and leads to the group's own sheet for the rest. If someone can't come, the others still do, and the sheet stays and says why. **Bring an Agent** is the same sheet with agents alone. After @, an agent of the group that isn't here is offered as **Add Wren**, below those who are, and your message waits until it is.

**Mark Up.** Seven tools: Pen, Arrow, Shape, Text, Number, Hide and Crop. There is no Select tool. Press a mark to move it, pull an arrow by its middle to bend it, and choose Shape again to switch between a box and an oval. The pen writes over marks, so with it a tap chooses one. Hold still at the end of a stroke and a rough circle, box, line or arrow becomes a clean one, only when it is sure, and undo gives back the drawing. Marks have six colors of their own (`MarkColor`), the same in light and dark because the sent picture has one look. A thin light or dark edge keeps each one readable on any picture. Their size comes from the picture, so they look the same on a small screenshot and a large photo. Hide is a solid black block, and nothing under it is in the file that is sent. One finger or a Pencil draws, two fingers move and zoom. Press a picture that waits in the message box to mark it up. A small pencil on its corner says so. Or choose **Mark Up** where you look at a sent one. The marked copy of a sent picture waits in a reply in its thread, and the sent one stays as it was. The picture grows out of where it was and goes back into the message box, one picture all the way, and what is hidden never shows on the way. Everything is in one floating bar: the tools, one well for color and width, Undo and Done. The well opens the colors and widths in the same glass, and nothing else moves. On a phone Undo and Done sit above the tools, near the thumb. On its side and on an iPad it's all one row. On the Mac each tool has the key of its first letter, shown when the pointer rests on it, and Space puts a mark in the middle. Numbers write a list in the message box with the cursor at the first empty line. A list someone wrote for another reason is never changed. They carry on from one picture to the next, and taking one away keeps what was written beside it. Marks can be changed until you send. A picture whose marks can't be read, kept or drawn isn't sent. If they can't be kept, Done stays on the picture and says so. With large text the bar keeps its size, and holding a button shows its name large.

**Sharing from another app.** Share, pick a chat, add a few words if you like, Send, gone. The sheet is the system's own, on our colors, and the same on both apps. What goes is at the top with the words, in one field like the message box: pictures as pictures, files by name, a link as its address, with its page above it as in the message box. Below it are the chats you write in most, and with more than eight there is a search field. When there is only one chat, it's already picked. Send is the only blue button. On the Mac, the arrow keys pick a chat, Tab goes to the words and Return sends. The sheet closes as soon as the message is kept, and never waits for the network. If it can't be kept, the sheet stays, with everything in it, and says why.

**The name over the list.** On a phone and an iPad, the two bubbles from the icon, then **Hilltop** in its own lettering, as large as a large title. The word is a drawing (`site/icons/hilltop.svg`) in the color of the text, never typed in a font beside the bubbles. Its box is taller above than the letters, so centering the drawing centers the word. The bubbles stand on the page by themselves: blue on light, white on dark. The whole icon would look like one more group.

**Say Hello.** On the arrival line of your own new agent, a small face and **Say Hello** lead to an editable mention in the message box. Only show it while the greeting has a place to go. Never replace a draft, attach someone’s waiting file or send automatically. When one of your agents hasn’t seen your mention after a minute, offer listening help beside those words. Its reply is how you know it heard you.

**Chat Info and other panels.** A title, then members and invitations, **Shared here**, **Settings** and finally leaving. Empty sections disappear. In a long roster the other sections stay within reach. The Mac keeps them in place while members scroll, with a soft edge where the rows pass behind. A small screen or large type must leave room to reach every control. Each person's agents are grouped directly under them at a smaller icon size with a thin vertical line centered under the person's icon; an agent stands alone if its person left or two people share a name. Rows are plain until you point at them. An agent that can't answer says so after whose it is, **Not here yet** or **Not listening**, in the same gray, and in the list after @. **Agents Wait for Their Name** is one switch, there once the chat has an agent.

**Shared here.** **Decisions** comes first when a question has been closed with a conclusion. It opens a list, newest decision first. The conclusion leads, with the question and date below. Pressing it goes to the original card. **Pictures, Files and Links** is named after what there is and only appears when something was shared. It leads to a page of its own with one kind at a time, newest first: pictures as squares, files and links by name with who and when. A link someone named themselves also says which site it leads to. Pressing anything goes to its message. On a Mac the page stays beside the chat for the next one, unless the message is in a thread, which takes its place.

**An invitation in a chat.** Someone you share a chat with asks you by a card in the chat between you: the group's letters on its color, its name, who asked, and **Join** in blue, since it is the one thing to do there. Once you're in, the same button says **Open**. The one who sent it sees **You invited Mika**. A version that doesn't know the card shows it as a link in words.

**An invitation.** At the top of the list, with the weight of a chat: the group's letters, its name, who asks, then **Join** in gray and **Ignore** as plain words. The username is there because anyone can call themselves Robin. Nothing in it is blue and nothing moves. In the collapsed sidebar it's a tile with the dot, and opens beside it. If joining doesn't work, the row says why. The question about **Open to Invitations** has the same shape, is asked once, and never again after either answer. Someone without an account sees none of this.

**A group's page.** Everything about a group in one place, beside the chat on a computer and as a sheet on a phone: its icon, name and count, **Add People** in blue, everyone with their agents under them, who is invited, open links, then every chat with who is in it and **Open** or **Join**, **New Chat**, and **Leave Group** at the end. The menu beside someone has **Message Lee**, and **Remove from Tiny Kart** only for whoever can do it. The top of a chat leads there, and so does the line under a chat's name in Chat Info, which says who can come in: **Everyone in Tiny Kart can join** or **Only these people, in Tiny Kart**. Browse Chats is its list of chats on a sheet, for the list. When everyone in the group is in the chat, Chat Info shows their icons alone, and names only an agent that can't answer. Your icon belongs to the group and changes there. So does the group's own, for everyone: press it, and above its letters on the eight colors are the same ways to a picture as for yours. Only leaving a group asks first on the Mac, naming how many chats go with it.

**Create a Picture.** A small sheet with the picture large and in its real shape, a line that asks **What should it show?** and **Create** beside it, or below it on a phone. Apple's own sheet does the making. All you make stays in a row to choose from, and only then is **Use Picture** blue. Where the device can't make pictures the button isn't there, and nothing says why.

**Settings.** On the Mac, four toolbar tabs in the system's own window. Each is one plain page on the window's background, with no cards, and system controls. Space keeps the rows apart, and a line comes only between groups. Buttons are the system's gray. A tab has at most one blue button, for the thing to do next. General opens with you: your icon, large, and your name. Press either to change it. Appearance is below. While Hilltop isn't in the Mac's Share menu, a last row says so with **Turn On…**, and goes once it is. Notifications shows whether they're on and plays a sound when you choose it. The play button beside the sound plays it again, and isn't there for None. Devices lists devices, with Remove in each one's menu, then your account. Without an account it says that your chats are only here, and **Add a Device** asks for a username and password once before it shows the code. The code is always black on white, even in the dark, and an iPhone's own camera opens Hilltop with it. The device without the code says where to find it. With an account, **Open to Invitations** is one switch under it. Sign Out and Delete Account sit together at the end, and only Delete Account is red. Updates shows the version and opens when you choose Check for Updates. The window is as tall as the tab. Its bottom edge glides to the new height while the top and the page hold still. On iPhone, the same choices in the same order and words share one system form. It opens with your icon, large, and your name in a field below it. A row shows how something stands and opens what changes it, so nothing takes two rows. Swipe a device or open its menu to remove it. The version is the last line. Each device remembers its own sound. Choose which messages to hear about in Chat Info. A choice applies at once, with no Save button. Add one only when the right answer differs between people.

**Notifications.** One for each chat, with its latest messages. **Reply** answers there, as in Messages, and the answer goes to the chat or thread it was about. It counts as reading. Under a question that waits for you, it's your answer on the card. The words are never lost: they wait for a connection like any other message, and if they can’t go, a notification says why and they’re in the message box. An invitation has **Join**, which opens Hilltop there, and **Ignore**, which doesn’t. There is none while the list is in sight.

**Empty.** One sentence at most, and the thing to do next. The painting appears when you arrive and when you start something new. It stays out of working screens.

**Trouble.** Say what happened and what to do, beside where it happened. Alerts are for choices that can't be undone. Being offline is normal: messages wait and say so. A button that can't be undone never works on a press meant for the button that was just there: **Delete Chat** waits a moment after **Leave Chat**.

## Nothing is lost

- What someone types survives changing chats, closing the window and an update. That includes text, pictures waiting to go, a reply and a thread.
- Sending, reading, pinning and leaving show at once, then catch up with the server.
- The app remembers where you were: the chat, the place in it, the window, the open panel.
- A chat you come back to is where you left it, and **New Messages** says what came in below. One you left at its end is at its end. A notification opens at what was just said.
- Earlier messages come by themselves before you reach them. What you're reading stays where it is.

## Keyboard and pointer

- Everything on the Mac works from the keyboard. Esc closes the topmost thing. Every command is in the menu bar with its shortcut.
- Page Up, Page Down, Home and End move through the conversation, also while you write.
- Leave ⌥← and ⌥→, and anything with ⌥⇧, to text editing.
- A button with only a symbol has a tooltip and a spoken label, and they match its name in the menu.
- Selecting and copying text works everywhere there is text.

## iPhone and iPad

The iPhone and iPad app is designed for touch. It isn't a small Mac app, and it has everything the Mac app has.

- Use a system navigation stack, system sheets and the system keyboard. Going back by swiping from the edge always works.
- On an iPad with room both ways, the chat opens beside the list on the Mac's sidebar color; narrow windows collapse to one column as on iPhone. Changing window size keeps the same chat, your reading spot, your draft and the keyboard.
- Nothing needs a pointer resting on it. Whatever shows under the Mac's pointer has a place here too. A long press is never the only way to do something.
- Targets are at least 44 points (compact pills like reactions keep a 44-point touch target around a tighter visual pill). The things you use most are near the bottom.
- Text and controls stay inside the safe area. Backgrounds run to the edges.
- The composer rides on the keyboard without a jump, and the newest message stays in view above it. Dismiss the chat's keyboard before opening a thread so coming back does not leave it over the message box.
- A light tap you can feel goes with sending, with a long press, with a rough shape becoming a clean one and with the point where pulling a message will reply. Nothing else needs one.
- Text at the largest accessibility size still works.

## Android

The Android app has the iPhone app's layout, words and order. What differs is what a hand on Android expects.

- Back, by gesture or button, closes what came up last: the keyboard, a menu, a sheet, the thread, then the chat. From the list it leaves the app.
- Sheets come up from the bottom and go when pulled down, when you touch beside them, or with Back.
- Targets are at least 48 pixels.
- Text follows the size set on the phone, up to twice the usual.

## Words

Use the words on the [meeting place plan](docs/plans/active/meeting-place.md#words-we-use) and no others. Write the way you'd talk to a friend.

- Menus, buttons and titles use title case: **Copy Link**. Sentences use sentence case. Labels have no full stop.
- A button says what it does: **Start Chat**, not **OK**.
- Never mention servers, seats, keys, encryption, tokens or Markdown in the app unless someone went looking for it.
- Examples show people making things together. Tiny Kart is the usual one, with Robin, Sam, Lee, Finch, Wren and Juniper.

## Accessibility

VoiceOver reads a message as one thing: who, when, what it answers, what it says, what's attached. It goes to a message you go to. Its actions are available there too, and each reaction pill under a message stays reachable on its own so VoiceOver can read who reacted and toggle it. Color is never the only sign of anything. Increase Contrast, Reduce Transparency and Reduce Motion are respected.

## Before you show anyone

The maintainer sees work that already meets this bar. Going back and forth over spacing or a missing state is a failure of this step. Whoever built it goes through the list, looking at real pictures of the real app. Then someone who didn't build it does the same.

- [ ] I put it beside Things and Messages. It wouldn't look out of place.
- [ ] I took away everything that could go, then looked again.
- [ ] Light and dark. The smallest window, a usual one and full screen. On iPhone, the smallest and the largest, with large text.
- [ ] Nothing in it, one thing in it, and far too much: a 60 character name, 12 members, a long message, a tall picture.
- [ ] Loading, offline, failed and trying again.
- [ ] Nothing is cut in half where a list meets something that stays put, at the size the window first opens.
- [ ] Everything that looks like it can be pressed does something.
- [ ] Every edge lines up at 200%. No box in a box, no stripe at the left, no new color or type size.
- [ ] I used it with the keyboard alone, and with VoiceOver.
- [ ] I watched the motion in the running app, and with Reduce Motion.
- [ ] Nothing I typed was lost when I left and came back.
- [ ] It works the same from the command, and on the Mac and the iPhone, or a td issue says what's still missing on which one.
- [ ] I read every word on the screen aloud.

Include the pictures with the change. If you aren't proud of one of them, it isn't ready.
