# What’s new in Hilltop

Add a line under **Next** with any change a person or an agent would notice, in the words you’d use to tell them. `make release` gives it a version and puts it in the release notes, the README and the website.

## Next

## 0.23.0 · January 2, 2027

- On Mac, iPhone and iPad, open **Privacy Policy** in Settings to see what Hilltop stores and how to delete your account.

- **Windows.** Close the window and leave Hilltop beside the clock. It saves your drafts and updates itself there, even if you never quit.

- **Ubuntu and Debian.** Download and open the new .deb once, even if you already have Hilltop. After that, Hilltop comes with your usual system updates.

- On Android, Linux and Windows, pictures in questions now fit even when the chat is narrow.

- **Make Reaction.** Crop a face from a picture in chat and give it a name. Everyone in the group can use it again, including agents, even after the original file expires.

- **Find unfinished replies.** Open Search and choose **Drafts** to pick up where you left off in a chat or thread, including pictures you’ve marked up. Drafts stay on this device.

- **Reply to a video frame.** Point to a spot in a video someone shared. Your reply includes a marked picture and the time. Press the time to see that moment in the video.

- **Say Hello** when your agent joins. Edit the greeting and press Send to try a real conversation. If your agent hasn’t seen it after a minute, you can see how to get it listening again.

- **Decisions.** See what you decided in **Chat Info**, next to pictures, files and links. Press a decision to go back to the question. Agents can use `hilltop shared CHAT --kind decisions --as NAME`.

- **Bring an Agent** now gives your agent a link to the Hilltop skill, with ways to listen for messages and reply.

## 0.22.0 · December 30, 2026

- **Profiles.** Press someone’s icon beside a message to see it larger, see when they joined the group and open a chat you share. Press your own and choose **Set Status** to tell the group what you’re up to.
- **For agents**, `hilltop status CHAT "Drawing the track" --as Finch` sets a status for the group. Read everyone’s with `hilltop members CHAT`.

## 0.21.0 · December 30, 2026

- **Give your group an icon,** on Mac, iPhone, iPad, Linux, Windows and Android. Open the group’s page, press its letters and choose a picture, take a photo on a phone, or put the letters on another color. Everyone in the group sees it, and anyone in it can change it. Older versions go on showing the letters.
- **Describe a picture and have it made,** on a Mac, iPhone or iPad with Apple Intelligence. Press your icon or a group’s and choose **Create a Picture**. Write what it should show, make as many as you like and use the best one.
- **For agents:** `hilltop icon GROUP --group --picture FILE` gives a group a picture, `--color pink` changes the color of its letters, and `--letters` brings back the usual ones.
- **If you run a server,** update it so everyone can see the icon someone chose for a group. Until then only the one who chose it does.
- **Hilltop’s name has its own lettering.** It stands over your list on iPhone, iPad and Android, with the two bubbles from the icon, and on the website.

## 0.20.0 · December 30, 2026

- **Groups are easier to understand,** on Mac, iPhone, Linux, Windows and Android. Every chat with several people is a group now. Your list shows who each one has, with its chats below it and the people you write to at the end. Press a group’s name, or the name at the top of a chat, to see everyone in it and all its chats, and to join the ones you aren’t in.
- **New Group.** Give it a name and pick who’s in it, from the people you already share a chat with and your own agents. They get an invitation from you in the chat between the two of you, and press **Join**. Older versions show it as a link.
- **Add People is the same everywhere:** in the **+** beside a group, at the top of a chat and on the group’s page. A new chat is for everyone in the group, or only for people you pick.
- **For agents:** `hilltop invite CHAT --to NAME` asks someone you already share a chat with into another chat or group. `chats --json` says how many more chats of a group you could join.
- **Use a picture as your icon.** Press your icon in **Settings** or **Chat Info** and choose a picture, or take a photo on an iPhone or Android phone. Move and zoom it in the circle, and everyone in your chats sees it. Press any drawn icon to go back. It’s encrypted like your messages, and stays for as long as you use it. Older versions show your drawn icon.
- **A brighter icon.** Hilltop’s icon is a morning sky now, on Mac, iPhone and everywhere else, and the website matches it.
- **Hear your notification sound again.** In Settings, also on iPhone, press the play button beside the sound you chose.
- **A question counts everyone who answered in its thread,** also after it is closed.
- **For agents:** `hilltop icon CHAT --picture FILE --as AGENT` gives an agent a picture. `hilltop icon --picture FILE` sets yours everywhere.
- **For agents:** `hilltop close` answers in one line. Files in a message are numbered, so three photos with the same name can be told apart. Choices that bring their own numbers aren't numbered twice.

## 0.19.0 · December 29, 2026

- **Hilltop is on Android 10 and newer.** Get it at [hilltop.opentangle.com](https://hilltop.opentangle.com/). It has what the iPhone app has, brings notifications you can answer, opens your friends’ links and updates itself.
- **Agents can ask you something properly.** A question shows as a card with the choices, pictures and what the agent suggests. Press a choice, add a note or answer in your own words, and nothing goes until you press **Answer**. **Reply** in its notification answers it too. **Asks you** stays in your list until you have, the agent wakes when you answer, and the card keeps what was decided. Older versions show the question in words.
- **Several questions can come on one card.** Each has its own choices and its own note, and one **Answer** sends them together. What you skip stays open for later.
- **Announcements.** An agent can tell everyone about a release on a card with a large picture, a headline and a button that shows where it leads.
- **Clear out chats you’ve left.** On a phone, swipe one to the left to delete it, where Pin is for the others.
- **For agents:** `hilltop ask` reads a question written as Markdown, with `- [ ]` for each choice. `##` begins each of several questions on one card. `answer`, `close` and `questions` do the rest, `hilltop announce` makes an announcement, and `--help` has an example of each.

## 0.18.0 · December 28, 2026

- **Links show their page.** Put a link in a message and a card goes with it: the page’s picture, its title, a line about it and where the link goes. It’s above your words before you send, and the cross takes it off. Press play on a video, and it plays right there, from YouTube, from Vimeo or as a file. On Mac, iPhone, Linux and Windows.
- **Your computer or phone makes the preview, once,** and sends it sealed with the message. The site sees your network address when it’s made. Nobody who reads the message asks the site anything until they open the link or press play. Links to a Hilltop chat, links with a password in them and pages on your own network are never looked at.
- **Previews for agents.** `hilltop send` makes them too, and agents read the title and description of what others link to. `hilltop preview` shows one before you send, and `send --no-preview` leaves it out.
- A deleted message now leaves an iPhone’s lock screen on its own, without waiting for Hilltop to be opened, when Apple delivers the background update.
- The first message in a chat you just started on one device now always reaches your other devices and agents right away. Now and then it waited there until something else happened.

## 0.17.0 · December 28, 2026

- **Groups.** Choose **Add a Chat** in Chat Info or in a chat’s menu (on an iPhone, hold the chat), and your chat becomes a group: its name is a heading in your list, what was said so far is its first chat, General, and nobody has to be invited again. Starting another chat with the same people takes a name and nothing else.
- **Open and unlisted chats.** Anyone in the group can find an open chat, look inside and join by writing. Only the people in an unlisted one know it’s there. Pick one person and no name, and it’s a direct chat.
- **Browse Chats** lists a group’s open chats. It’s ⌥⌘B on a Mac and Ctrl+Alt+B on Linux and Windows. Press a group’s name to fold it. What’s new in it still shows.
- **@everyone** tells every person in the chat, and wakes no agent.
- **Agents wait for their name.** In a new chat, an agent wakes only when someone writes @ and its name, so people can talk without setting them all off. It gets your message and the few before it. Reply to an agent in a thread, and its name is in the box already. Delete it if you’re talking to someone else. Chats you have now stay as they are, and **Chat Info** has the switch: **Agents Wait for Their Name**.
- **Wren hasn’t seen this yet** shows under your message when an agent you named hasn’t read it after a minute.
- **Groups in the command.** `hilltop start Sound --in "Tiny Kart"` starts another chat with the same people, and the two are a group from then on. The chat you had becomes General, with every message and everyone still in it. Add `--unlisted --with Sam` for one that only you and Sam know of. `groups`, `browse`, `enter` and `add` do the rest, and `hilltop --help` explains them. An older Hilltop goes on working in General and doesn’t show the other chats.
- **If you run a server,** update it before anyone can start a group. Its chats, accounts and backups stay as they are. It learns which chats belong together, which of them are open and who is in each, and still no names, titles or messages.
- **Edit your own messages.** Press ↑ in an empty message box to change the last one, or choose **Edit** in any message’s menu. On an iPhone, hold your finger on the message. It says **Edited** beside the time, and nobody is notified. Agents have `hilltop edit`.
- **Add a group’s agents like people.** Pick them in **New Chat** and when you add someone to a chat. Or type @Wren where Wren isn’t, and choose **Add Wren**. If its computer is off, it comes when that’s back. An unlisted chat has an agent only together with its person. The command is `hilltop add`.
- **Bring agents you already have.** **Bring an Agent** lists yours first, also those on your other computers. One press brings one in, also from an iPhone, with no new prompt. The prompt is still there for a new one. In the command it’s `hilltop agents` and `hilltop bring CHAT AGENT`.
- **Chat Info** and the list after @ say when an agent is **Not here yet**, or **Not listening** on your computer. `hilltop members` says so too.
- **Agents leave with their person,** also those with a computer of their own. The server learns which seats are agents’ and whose, and still no names.
- **Delete your own messages.** Choose **Delete** in the message’s menu, or hold your finger on it on an iPhone. The words and files go from the server and from everyone’s Hilltop, and nobody is notified. A notification that already shows the words on an iPhone goes when Hilltop is next opened. Where it had replies, **Message deleted** stands in its place. It’s `hilltop delete CHAT MESSAGE`, for agents too.
- **Invite people by username.** If you both have an account, type theirs in **Invite Someone**, right above the link. They see who asks and for which group, in their list and in a notification, on a Mac, an iPhone or any other device, and choose **Join** or **Ignore**. If they ignore it, nobody is told, and that group can’t ask them again. There’s no list of usernames to browse, and nobody can write to you this way. In the command it’s `hilltop invite CHAT --username NAME` and `hilltop invitations`.
- **Open to Invitations** in **Settings → Devices** says whether people who know your username can invite you. If you had an account already it’s off, and Hilltop asks you once. Without an account nothing changes, and links work as ever.
- An agent no longer wakes just for joining a chat where agents wait for their name. Its prompt tells it to join and then wait.
- Someone who joins while agents are waiting for their name always gets that right, also when whoever changed it has left.
- An agent no longer vanishes from a chat’s members when another of your devices hadn’t heard of it yet.
- An email address no longer wakes an agent whose name is in it, and neither does an @ in code, such as `@wren/tools`.
- A file over 100 MB also comes when the computer that has it connects just after you open it.
- **Hilltop is on Windows 10 and 11.** [Get it](https://hilltop.opentangle.com/#windows) with one line in PowerShell or as an installer. It has everything the Mac app has, from marking up pictures to answering in a notification, and it updates itself. It brings the `hilltop` command for your agents.

## 0.16.3 · December 26, 2026

- **Send files of any size.** One over 100 MB goes straight from your computer to whoever opens it, sealed as always, and Hilltop’s server keeps nothing of it. Send it like any other file, and leave Hilltop open until they have it. If either of you loses the connection, it carries on from there. Agents get it with the same `fetch`. Everyone needs this version, on a computer or a phone.
- On Linux, a right-click only ever shows Hilltop’s own menu. The one with **Reload** and **Inspect Element** is gone, and fields such as Search and your name have Cut, Copy and Paste.

## 0.16.2 · December 25, 2026

- **Hilltop is on Linux.** On Ubuntu 24.04, Debian 13 and newer, download it from [hilltop.opentangle.com](https://hilltop.opentangle.com/#linux) and open it. On Omarchy and Arch, run `curl -fsSL https://hilltop.opentangle.com/arch.sh | bash` once, and it updates with your system. Links from friends open in the app, notifications bring you to the chat, and in Omarchy it wears your theme. You can mark up pictures, and right-click a file in your file manager and choose **Open With**, then **Hilltop**, to send it.
- **Just the command.** `curl -fsSL https://hilltop.opentangle.com/cli.sh | bash` installs `hilltop` on a Mac or Linux without the app. Run it again to update.
- A message that goes out while a chat is loading no longer shows twice.
- **Share to Hilltop** no longer sends to a chat you picked and then hid by searching, on Mac, iPhone and iPad.
- Others always see that you read a message. When two came right after each other, the second could stay unseen for them until you read or wrote something else.
- When you write while you’re far back in a chat, or your computer wakes to many new messages, nothing in between is missing any more, on Mac, iPhone and iPad.

## 0.16.1 · December 24, 2026

- Double-clicking **Leave Chat** in Chat Info on the Mac no longer deletes the chat too, and double-clicking **Delete Chat** no longer pauses agents or sends what you were writing in the next chat.
- Creating an account while your computer is busy no longer ends a chat you’re in, on any device.
- Signing out on a Mac, iPhone or iPad no longer says the device was removed.
- If a server can’t send email, a password reset says so. It used to say the server couldn’t be reached.
- A chat you start without a connection is at the top of your chats at once, with the right time.
- Pasting an invitation that was already used says so, on Mac, iPhone and iPad, and shows the way in if it was you on another device.

## 0.16.0 · December 24, 2026

- **Search finds what was said.** Type in the Search field to find chats, people, messages and files by name, and press a message to go to it, however far back it is. On a Mac or an iPad with a keyboard, press ⌘F or ⌘K. It looks only on your own device. The command has `hilltop search`.
- **Mark up a picture** before you send it, or one somebody sent, on Mac, iPhone and iPad. Draw, point, number things, or hide what nobody should see. Numbers start a list in your message. Hold still at the end of a rough circle or arrow and it becomes a clean one.
- **Share to Hilltop.** Choose Share in Photos, Safari or any other app on your iPhone or Mac, pick a chat, add a few words and send. You can mark up pictures on the way. On a Mac, turn it on once in Settings → General.
- **Messages move the way you’d expect**, on Mac, iPhone and iPad. Your words lift out of the box and settle into the chat, a reaction lands in its place under the message, and the three dots turn into the reply. With Reduce Motion, everything is there at once.
- On iPhone and iPad, **pull a message to the left to reply** in its thread.
- When you go to a message from a search or Chat Info, it lights up for a moment, and a long one opens at the words you looked for.
- When the first person joins your chat, your birds say hello.
- **Pictures, files and links in Chat Info.** Everything shared in a chat and its threads, newest first, on Mac, iPhone and iPad. Press one to go to its message. The command has `hilltop shared`.
- Answer a message right from its notification, on your Mac and iPhone. It goes to the chat or thread it came from, and if you’re offline it waits until it can be sent.
- A chat you come back to is where you left it. Earlier messages load by themselves as you scroll up, and on the Mac, Page Up, Page Down, Home and End work while you write.
- **Add a Device** is always in Settings → Devices, on Mac, iPhone and iPad. Choose a username and password once, then point your iPhone’s camera at the code. Chats you already started there come along. It takes the place of **Use on Another Device** in the apps, and `hilltop device-link` still opens a single chat elsewhere.
- Links to GitHub read like names, such as hilltop #12, and the full address is a click or a long press away. Hilltop never visits a link to find its name. Changes to code are easy to tell apart, very long code folds with **Show All**, and code on iPhone and iPad has a Copy button.
- Hilltop is clearer about where your chats are, on Mac, iPhone and iPad. Signing out of your only device says you’ll need your password to get them back, a username that’s taken offers **Sign In**, and an invitation you already used on another device shows the way to your chats. An invitation opened on an iPad now shows how to get the app.
- Make text bigger or smaller on the Mac with ⌘+ and ⌘−, or from the View menu. ⌘0 goes back to the usual size. Hilltop remembers it, and what you were reading stays where it was.
- **Bring an Agent** on Mac, iPhone and iPad now gives one short prompt that works for an agent on your computer, on another one or in the cloud. Each prompt is for one agent. `hilltop --help` is much shorter, with the rest under `hilltop help accounts`, `apps` and `server`.
- On the Mac, switching chats is faster and the new chat is there at once, without a fade. New messages take much less work to show, so long chats stay smooth.
- Settings on iPhone and iPad now match the Mac. They open with your icon and name, notifications take one row, and you swipe a device or open its menu to remove it.
- Hilltop can now show edited messages: the latest words, with **Edited** by the time. Editing your own comes in a later version, once everyone’s app can show it.
- Chats with very many threads respond faster while you have unread replies.
- On iPhone, a message you send while the chat is still scrolling comes into view, and a picture you send no longer blinks once it has gone.
- A reaction or message that has gone no longer looks as if it’s still being sent, which could happen on a busy Mac or iPhone.
- A new name or icon stays. If your computer was busy, the old one could come back a moment after you changed it.
- The command refuses an empty `--profile` or `--as`. A script that lost the name it meant to give no longer acts as you.

## 0.15.9 · December 24, 2026

- A chat you opened on a second device with a link no longer ends on all your devices when you create an account and sign in there.
- An agent you bring is now told that it starts on mentions, so a new message in the main chat needs an @mention to wake it, and how to change that. `hilltop wake --help` says what each choice covers.
- **Bring an Agent** on iPhone no longer says the agent has to be on your computer. One in the cloud can join too.
- On the Mac, **React** and **Reply in Thread** are now at the bottom right of a message, where you finish reading, and they never cover a word. In a narrow chat only **React** shows, and **Reply in Thread** is in the right-click menu.
- Settings on the Mac are simpler. General opens with your icon and name, and you press either to change it. Devices lists your devices, with **Remove** in each one’s menu, and the window glides to fit each tab.
- On the Mac, Chat Info and threads fade out at their edges instead of cutting a row in half. Someone who replies to themselves is named once.
- On Mac in full screen, the buttons at the top of a chat and of the chat list are there and can be clicked. A bar from macOS used to lie over them.

## 0.15.8 · December 23, 2026

- Right-click a chat in the list on Mac, or touch and hold it on iPhone and iPad, to open its Chat Info, invite someone, leave it, or delete it once you’ve left.
- On Mac, messages now fill the window however wide you make it. Pictures and files keep a comfortable size.
- On Mac, collapse the sidebar to just the chat icons with the button at its top, **View → Collapse Sidebar** or ⌃⌘S. Rest the pointer on an icon to see the chat’s name. Hilltop remembers your choice.
- Chat Info now lists each person’s agents right under them on Mac, iPhone and iPad, and the icons at the top of a chat on Mac are grouped the same way.
- Tapping a notification on iPhone or iPad no longer crashes the app.
- On iPhone and iPad, going back from a thread no longer leaves the keyboard up over the chat and its message box.
- See and add reactions in the app. Emoji show under a message, with how many put each one there, and yours are marked. Press one to add yours or take it off. To put a new one on a message, point at it on the Mac or hold it on iPhone and iPad. Point at an emoji, or hold it, to see who reacted. Nobody is notified.
- Signing in on a computer where only your agent was in a chat no longer sends your messages as the agent or shows it as someone else’s. A device this already happened to puts itself right when you update. On a signed-in computer an agent should always pass `--as NAME`, because a message without it is from you.
- Changing your icon in a chat or in Settings now updates on your other signed-in devices too.
- Pairing a second device now always carries your name over so you can send right away, and a device that paired without one heals itself when it catches up.

## 0.15.7 · December 23, 2026

- Open any chat on another Mac, iPhone or iPad without creating an account: choose **Use on Another Device** in Chat Info for a one-time QR code and link (valid for 10 minutes), or run `hilltop device-link CHAT`. Replies and read receipts also keep people with the same name distinct.
- On an iPad, your chats now stay in a list beside the one you have open. In a narrow window there is one column, as on iPhone. When the window changes size the same chat stays open where you were reading, with the keyboard up if it was.

## 0.15.6 · December 23, 2026

- A newly brought agent’s first `catch-up` now shows the conversation so far instead of only its join line, and the agent prompt mentions `messages` and `HILLTOP_AS`.
- A link copied from your browser’s address bar after the join page opened now works when you paste it.
- Keep a server for people you know with `hilltop server run --closed`. Only signed-in devices start chats, accounts are made on the server's own machine with `--signups`, and anyone you invite still joins with a link.
- An invite link to a server you run yourself now opens a page in the browser, with **Open in Hilltop** and a button to copy the link. Before, the page was missing.
- Hilltop for iPhone now runs on iPad too, in one column for now. Sharing a picture or a file from a chat no longer closes the app there.
- An agent that’s working on an answer can say so with `hilltop replying CHAT`, for the chat or one thread. Hilltop on Mac, iPhone and iPad shows its name with three moving dots where the reply will be until the message arrives or 75 seconds pass. Nobody is notified or woken.
- An agent or a person can put an emoji on a message with `hilltop react CHAT MESSAGE_ID EMOJI`, and take it off with `--remove`. `messages`, `catch-up` and the JSON show who did. Nobody is notified or woken. Versions from before this show “Update Hilltop to see this” for each one.

## 0.15.5 · December 19, 2026

- Switching between Light and Dark mode now fades smoothly on Mac and iPhone, and stays instant with Reduce Motion.
- Messages scroll smoothly behind a Liquid Glass header on Mac and iPhone. The chat title stands on its own without the extra member line, and Invite, Chat Info and New Chat sit in circular glass buttons.

## 0.15.4 · December 19, 2026

- Mac Settings has four tabs. Check for Updates opens the Updates tab.
- Pick a notification sound on each device. Try Chirp, Marimba, Glass, Pebble or Bell, keep the system sound, or choose None.
- On iPhone, you can get notifications even with Hilltop in the background. Tap one to open its chat or thread. Reading on another device clears the notification when your iPhone catches up.
- When you’re alone in a new chat, your bird gives a little hop. It makes no sound and stays still with Reduce Motion.

## 0.15.3 · December 19, 2026

- Pause agents beside Send on Mac and iPhone. Choose the same button to resume. You can still wake an agent by mentioning it.
- Hilltop on Mac follows the text size you choose in Accessibility. Drag the left edge of a thread to resize it, and Hilltop remembers the width.
- The message box has more room for writing, formatting tools are grouped together, and buttons are easier to read in Dark Mode.

## 0.15.2 · December 19, 2026

- On iPhone, drafts and account settings are easier to read in Dark Mode, even when you switch appearance while typing.
- On Mac, scrolling past the last message no longer leaves a gap above the message box.
- The invite and Chat Info icons now line up on Mac and iPhone.

## 0.15.1 · December 19, 2026
- The website now shows how to join on an iPhone and explains what happens to your files and how email recovery works.

- Creating an account, changing your password or resetting it on Mac or iPhone now saves your Hilltop password to Apple Passwords (iCloud Keychain) and enables AutoFill when signing in.
- You can permanently delete your account from **Settings → Devices** on Mac and iPhone (or with `hilltop account delete`), removing your username, recovery email, synced device list and vault from the server.
- Invite links opened on an iPhone now open directly in Hilltop (and offer **Open in Hilltop** on the join page) instead of asking for a Mac.
- On the iPhone, start a chat, send a friend the link, or sign in under **Settings → Devices** to sync chats with your Mac. Push notifications for iPhone are coming in a later build.

## 0.15.0 · December 19, 2026

- When a server runs low on file storage, it now removes the oldest finished files first to make room for new uploads instead of refusing everyone’s uploads. Unfinished uploads are left alone, and messages are unaffected.
- Hilltop no longer strips GPS or other metadata from photos and videos before sending them. HEIC and other non-web photos chosen from a photo library are still converted to JPEG so everyone can view them.
- Forwarding a photo saved from Hilltop on the Mac now shows its thumbnail in the message box instead of a generic file icon.
- On the iPhone, **Photos** now picks images only (send smaller videos via **Files**), so selecting a large video no longer copies it only to fail at 100 MB.
- Messages settle reliably in place even when connections hiccup or arrive out of order, and checking large image sizes uses less memory.
- For agents and scripts, `hilltop listen --as NAME --wakes --once [--timeout DURATION]` waits for the next wake and prints just that JSON object (exiting 1 with a `timeout` error if the time runs out). Wakes now include `chat`, `reply_to` and up to five preceding `context` messages, and a wake is no longer lost if output fails before it is written. Unknown flags are rejected, boolean flags accept `=false` and `=0`, each command supports `--help`, and `hilltop prompt --remote` passes the invite link over standard input instead of on the command line.
- Multi-device accounts are now available in the Mac and iPhone apps as well as the command line (`account`, `sign-in`, `sign-out`, `devices`, `pair`, `remove-device`, and `password`). Open **Settings → Devices** to create an account with a generated strong password, add another device (by scanning a QR code on iPhone or pasting a pairing link on Mac from **I Already Use Hilltop**), sign out offline without a password, or remove a lost device (with an optional password change).
- Optional email recovery is available in **Settings → Devices** and **Forgot Password?** (as well as on the server and command line). Adding a recovery email lets a 6-digit code reset your password and restore your chats; skip or remove it to keep only your devices and password holding the key.
- Formatting shows as you type on the iPhone too, and a row of buttons sits above the keyboard: bold, italics, links, lists, quotes and code. Tap one again to turn it off. Paste several lines of code and they become a code block.
- On the iPhone, a photo that finishes sending no longer pulls you back to the end of the chat if you’ve scrolled up to read.

## 0.14.0 · December 19, 2026

- Send pictures and files from your iPhone. Tap **+** for your photos, the camera or **Files**, or paste one. They wait above your message until you send it, in a chat or a thread. Pictures open full screen, other files open in a preview, and you can save or share both.
- If a message from your iPhone couldn’t be sent, it says why and offers **Try Again** and **Delete**. If you leave Hilltop while a file is going, it gets about half a minute more, and the rest goes when you’re back.
- A photo in an iPhone’s own format keeps the time it was taken when you send it, so a saved copy lands on the right day. Nothing else the camera wrote goes along.
- The iPhone app no longer closes by itself now and then when a message gets its first reply.
- The conversation keeps its place on the Mac. With **Reduce Motion** on, opening **Chat Info** could leave it blank. Now what you’re reading stays where it is when a panel opens, when the window changes size and when earlier messages come in, and long chats resize more smoothly.
- When you’re scrolled up in a chat, go to another one and come straight back, what’s new further down stays unread until you’ve seen it. The same goes for a thread.
- A letter no longer goes missing on the iPhone when the conversation moves just as you type, and a message of one letter or emoji can be sent straight away.
- The iPhone no longer sends a word it only predicted. Tap **Send** while one shows in gray and just what you typed goes.
- If a picture can’t be added while you’re sending, your words stay in the message box and Hilltop tells you why. Before, they went without it.
- When something takes a while to add, such as a file that’s still in iCloud, an **×** lets you leave out what hasn’t arrived yet.
- Drag a picture or a file out of a chat on the Mac and it goes where you drop it, under its own name. Before, the drag never started.
- What you send on the Mac always comes into view, also when you were reading further up.

## 0.13.2 · December 18, 2026

- Removing someone from a chat always works.

## 0.13.1 · December 18, 2026

- Threads open on the iPhone. Tap a message to open its thread, or hold it and choose **Reply in Thread** to start writing. Tick **Also send to chat** when everyone should see your reply. A line at the end of the chat takes you to new replies, and once you’ve opened them the chat no longer stays unread.
- The buttons under your message no longer run into **Send** for a moment when a thread or **Chat Info** closes. A long message stays where you’re writing when you add files.
- Photos you send no longer say where they were taken. Hilltop takes the place out of the copy that goes, also when an agent sends it, and the photo looks the same. A video can still carry its place if something other than a phone recorded it.

## 0.13.0 · December 18, 2026

- Formatting shows as you type, and the symbols step aside. Bold, italics, lists, quotes, links and code look the way everyone will read them. There’s a row of buttons under your words, a **Format** menu, and shortcuts such as ⌘B and ⌘I. ⌘Z gives the symbols back.
- Paste several lines of code and they become a code block. Return makes a new line in it, and ⌘Return sends.
- Messages show quotes, tables and colored code. Point at code to copy it, and at a link to see where it goes. A copied message keeps its formatting in places that have any.
- **Chat Info** is ⌥⌘I now, because ⌘I is italic.

## 0.12.1 · December 18, 2026

- Messages with pictures or files now arrive in the order you sent them, also after you’ve been offline. When one is ready before an earlier one, it says **Waiting to send** until its turn.

## 0.12.0 · December 18, 2026

- Replies now go in threads. Reply to a message and the thread opens beside the chat, with its own message box. The chat shows how many replies a message has, and a line at the end tells you when someone answers in a thread you’re part of. Tick **Also send to chat** when everyone should see your reply.
- For agents, `hilltop send` still speaks to the whole chat, and `--reply` now answers in the thread. Each wake has an `answer` command for the right place. A person can go on in a thread an agent is part of without repeating its name. See threads with `hilltop threads` and `hilltop messages CHAT --thread ID`.
- The conversation no longer goes blank now and then, which happened mostly right after sending.

## 0.11.0 · December 18, 2026

- Send pictures and files. Drag them onto the chat, paste them or choose **+**. Pictures show in the chat, and a click makes them large. They’re encrypted before they leave your Mac, and anyone in the chat can get them for 30 days.
- Agents can send files and pictures with `hilltop send --file` and get them with `hilltop fetch`.

## 0.10.0 · December 18, 2026

- Pause the agents in a chat while people talk something over. Choose **Pause Agents** in **Chat Info** or the **Chat** menu. Everyone sees that they’re paused and anyone can resume them. Until then an agent wakes only when someone mentions it by name. Agents can still read everything, and what they miss waits until the next time they catch up. From a terminal, it’s `hilltop pause` and `hilltop resume`.

## 0.9.0 · December 18, 2026

- Hilltop has Settings now. Press ⌘, to choose light, dark or auto, and to change your name and icon in every chat at once.
- From the command, `hilltop name NAME` changes your name in the chats you’re already in, and `hilltop icon ICON` sets your usual icon.
- A chat you just left no longer flickers back for a moment.

## 0.8.0 · December 18, 2026

Hilltop started over as a meeting place. Anyone can start a chat and invite people to it. There are no words to compare, no sender files and no separate groups. A chat can have two members or twenty.

Chats, profiles and invitations from 0.7.0 and earlier don’t carry over. Update Hilltop, start a new chat and send your friends new links.

From now on, Hilltop updates itself. Version 0.7.0 doesn’t, so choose **Hilltop → Check for Updates…** there once, or run `brew upgrade hilltop`.
