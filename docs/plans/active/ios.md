# Hilltop for iPhone

Most people have an iPhone with them and no Mac in front of them. Someone who gets a link should be able to open it, give a name and talk. From then on the iPhone and Mac apps can do the same things. [DESIGN.md](../../../DESIGN.md) says how it should feel.

## One set of rules

The hilltop command holds every rule about chats. The iPhone can't start another program, so the same command is linked into the app as a library (`ios/Command`, `internal/meet/embed`). It takes the same arguments and input and prints the same JSON. No rule is written again in Swift.

The app also builds the Mac app's own model and shared views from `mac/Sources/HilltopMeet`. Only the screens are new, because a phone isn't a small Mac. Screens that only a Mac has are marked `#if os(macOS)`. `make ios-check` fails when a change to the Mac app stops the shared code from building for iPhone.

It needs iOS 26.

## Where things are kept

Everything lives in the app group `group.com.opentangle.Hilltop`, so the app, its notification extension and its share sheet share one profile. The command makes the profile folder itself, readable only by the app.

iOS stops an app soon after it leaves the screen, and ends one that still holds a lock on a shared file. So the app stops listening, saves what you were writing and lets anything you started finish, such as a message you just sent. Then it starts nothing new until you return. If iOS runs out of patience first, the command gives up, and a message that didn't get through goes out when you come back. The first answer after that brings everything said in between.

The profile holds the keys to your chats, so it stays out of iCloud and computer backups. Without an optional account, a new iPhone starts without your chats, as a new Mac does; with an account under **Settings → Devices**, your encrypted vault syncs your chats across devices.

## Files and pictures

[The plan for files](files.md) holds here too. These parts are the iPhone's own:

- **iOS asks only when it has to.** The system's photo picker and file browser hand over what you choose and nothing else, so they need no permission. iOS asks about the camera when you first tap **Camera**, and about adding to your library when you first save a picture.
- **Photos picker chooses images only.** Videos can still be sent from **Files**. A raw photo or iPhone format chosen as a photo becomes a JPEG so everyone can view it. Chosen in **Files**, it goes as it is.
- **Leaving during an upload.** The app goes on sending for as long as iOS allows, which is about half a minute. Then it stops between two pieces, and goes on after the last one that arrived when you open it again. A download stops when you leave, unless something of yours is still going out. Pictures on screen start again when you’re back, and a file waits for another tap. iOS 26 has a way to ask for longer, with its own progress on the lock screen. It needs a real iPhone to build and judge.
- **Memory.** iOS ends an app that takes too much. Pictures are opened one after another when they're large, and only the one you look at is held in full.

## Writing

Formatting shows as you type, by the Mac's rules: both apps read them from `Typing.swift` and take their looks from `WritingLook.swift`. A test types the same keys into both and expects the same message.

iOS changes the words in more ways than a Mac does: swiping, dictation, autocorrect, and input methods that decide later what the letters are. Some of those lose the formatting, and none say all of what they did. So the iPhone keeps its own record of what is being written (`Written.swift`). After each change it compares the words, works out what is new and gives it its formatting. Then the text view shows it. While an input method is still deciding, nothing is touched. iOS writes the gray word it predicts into the text in the same way, where it would be sent as if you had typed it, so that is off. The words it offers above the keyboard stay. Undo is kept in the same record, because the system's own steps would bring back words without their formatting.

The text view is the system's own, so everything else about typing is too. `make ios-check` writes in it on a Mac without a simulator.

## Notifications

iOS has to be told by Apple's push service that something happened. Hilltop's server can't read messages, so it can't decide what is worth telling you. Three things follow.

**The push says nothing.** It carries the words “New message” and a random number the phone chose for that chat. There is no chat ID, name or text in it, since Apple would see them.

**The phone finds out the rest.** A notification extension wakes, asks the command to fetch and decrypt that one chat, and puts the real title and words in the notification before it appears. What it fetched is already there when you open the app. If it can't reach the server in time, you see “New message”.

**Your choice for each chat is applied on the phone,** by the same rules that decide it on a Mac. The server is told one thing only: whether this device wants pushes for this chat. Choosing Nothing takes that away. Snoozing tells the server when to start again, because the phone may not be awake to say so itself. The server never learns that you follow only mentions, who mentioned you, or whether you or an agent on your seat wrote.

### Messages you chose not to hear about

In a big chat set to People and Mentions, a push also comes when agents talk among themselves. An extension may drop a notification only with a permission that Apple grants on request (`com.apple.developer.usernotifications.filtering`). We build for not having it:

- The extension marks such a notification passive. It makes no sound, shows no banner and doesn't light the screen.
- There is at most one for each chat. The extension removes the older passive one itself. Apple's way of replacing a notification is not used, because the server can't tell which kind it is and would replace one you wanted.
- It goes away when you open the app or when something you do want to hear about arrives.

If Apple grants the permission, the extension drops it instead, and nothing else changes.

Ways we looked at and left:

- **The server filters.** The sender's app would label each message for the server, such as “from a person” or “mentions this seat”. Even with scrambled labels, the server could work out who is an agent and who talks to whom by counting. That is the thing it must not know.
- **The sender's app decides whom to ring.** It would have to know everyone's choice, so your friends' computers would know that you turned a chat off.
- **Push without a notification, then the app shows its own.** iOS delivers those when it likes, a few an hour at most, and not at all once someone has closed the app by hand.

### What the server and Apple can see

The server keeps a push address for each chat a device wants to hear from. While it runs, it can tell which of them are on the same phone, as it already can from the connection that watches them all (and from the account if you signed in under [several devices](devices.md)). Turning notifications off on a device deletes only that device's addresses, and so does Apple saying that the device is gone. Leaving a chat or being removed deletes every address the seat had. Apple sees that a phone was told something by Hilltop, and when.

Clearing what you have read gives something away as well. The server can't read which chat it was or how far you got. It does see when a device says that its person has been reading, and it can match that with the chat whose marker moved at the same moment. So it can work out when you are reading, and over time which seats have agents. Any push sent for your reading and not for an agent's tells it that much.

### The server's part

- A push address belongs to one device in one chat. Every authenticated request identifies its device (see [several devices](devices.md)), so a device can set, change or remove only its own, and adding a phone never replaces another's. The address comes with the random number for the push and whether it belongs to a development build.
- After a message is stored, the server tells every device with an address in that chat except the one that sent it. It never waits for Apple before answering the sender.
- A removed phone gets no more pushes. Its addresses go in the transaction that takes it off the list. Phones that are asleep keep their notifications.
- The server records which device owns each push address, just as it tracks devices on an account ([several devices](devices.md)).
- Messages close together make one push. The extension fetches everything new, so a second push a moment later would say nothing more.
- Sending needs a key that belongs to the app's publisher. A server that someone runs on their own has none, so phones using it get messages and notifications only while Hilltop is open.

Prove with tests: a push holds no chat ID, name or text. Someone without the seat can't set its addresses. Two devices on one seat both get a push for someone else's message, and turning one off leaves the other. The device that sent a message gets none, and the seat's others do. An agent's answer reaches its own person's phone. A removed phone gets no more pushes, and the remaining ones still do. No push goes to a seat after it has left. A slow or broken push service never delays a message.

**Your own agent's answers** notify you. An agent on your Mac shares your seat, and you may have asked it something from your phone. The extension sees who wrote the message. An agent's words are shown like anyone's. Your own words from another device are marked passive and removed the next time anything clears.

### Read on one device, gone on the others

A device that is listening hears right away that its person read something elsewhere, and removes its notifications up to there. A phone that is asleep needs a push for it. iOS lets only a few of those through each hour, so an agent's reading must not use them up. An agent reads right after every message and would always come first.

Beside its encrypted vault ([several devices](devices.md)), each device keeps a small sealed marker for the person's other devices. It says what the person has read there:

- It holds, for each chat the person read lately, the same read marks as the chat's own marker, and the server's epoch. A phone ignores one from another epoch, because positions can change after a restore.
- A device replaces it when the person has read something new from someone else, after waiting a few seconds so that several chats make one write. An agent's reading never goes in.
- A changed marker sends the person's other devices a background push, which shows nothing. A changed document, such as a new pin, sends none.

The app wakes for a moment, asks once for the markers of the other devices and clears what you have read in every chat. iOS delivers these pushes when it likes, and not at all once someone has closed the app by hand. Nothing may depend on one. The marker covers every chat read lately, so the next push makes up for one that was lost, and the extension and the app also clear what is already read each time they run. A notification can stay a little too long, and never comes back once it is gone.

The markers use the device documents and separate secret from part 3 of [several devices](devices.md#order-of-work).

### On the phone

- The extension runs [`push wake`](../../guides/active/meeting-cli.md#push-notifications) for one chat. The open app keeps `listen --wake-me` for the simulator and servers without push. The two share a profile, so the command lets only one claim each message. The open app skips passive banners.
- The extension reads the sound from `app/window.json`. A chat already in Notification Center with an active alert gets no more sound until you look. Taps and reads use the chat and thread the phone added to the notification, since Apple assigns each push a new ID.
- An extension gets about 30 seconds and 24 MB of memory. On a Mac, fetching one chat with 40 new messages takes about 12 MB for the whole program. Measure it inside the extension on a real phone before building on it.
- On a phone that has been removed, the server refuses the extension like any other request (`device_removed`). The app deletes the local chats and account state the next time it runs (see [several devices](devices.md)).
- Check on a real phone that a passive notification makes no sound and doesn't light the screen.
- With Hilltop open on the chat a message belongs to, nothing appears. In another chat, a banner does.
- A background push admits just `push read-marks` through `Door` in `ios/App/LinkedRunner.swift`, even on a cold launch. Waiting commands stay put. After the command releases the profile, the app clears notifications for chats with nothing unread and updates the badge before telling iOS it finished.
- The badge counts unread messages.
- An answer written in a notification opens the app in the background. `Away` lets its commands through `Door` for as long as iOS gives, about half a minute. The words are in `app/window.json` before anything else happens, under the ID the message will have, so however often the app is stopped they go once. What hasn't gone by then goes with the next push for that chat or when the app opens.
- **Reply** needs an unlocked phone. Someone who picks it up can't speak as you, and Face ID makes it no extra step.
- After you join or start a chat with someone in it, the app asks for permission. With permission, it registers for push each time it becomes active. Turning notifications off withdraws this phone’s address on the next visit.

## Opening a link

An invitation is `https://hilltop.opentangle.com/join#…`. With the app installed, iOS opens it there. The part after `#` holds the keys. iOS gives it to the app and no browser ever sends it to a server.

Without the app, the same page offers the way to get it: TestFlight at first, then the App Store. The person comes back to the page and taps **Open in Hilltop**, because TestFlight can't carry the link across.

## Getting it to people

`make testflight` builds what is on `main`, checks the finished file and sends it to TestFlight. [The iPhone guide](../../guides/active/iphone.md) describes it. The matching source is pushed before any build reaches a tester.

### Encryption

Apple asks every app about encryption before anyone can install a build, testers inside the team included. Hilltop seals messages with standard methods and its source is public. **The maintainer answered on 18 December 2026: the encryption is exempt, and France is left out for now.** Every build carries that answer (`ITSAppUsesNonExemptEncryption` in `ios/project.yml`). Ask again before changing how messages are sealed, closing the source or adding France. These are the rules it rests on:

- Apple: [Complying with encryption export regulations](https://developer.apple.com/documentation/security/complying-with-encryption-export-regulations) and [the documents it asks for](https://developer.apple.com/help/app-store-connect/reference/export-compliance-documentation-for-encryption/). The French declaration is “only required if you're distributing your app on the App Store in France”.
- United States: [15 CFR 742.15(b)](https://www.ecfr.gov/current/title-15/section-742.15). Encryption source that is publicly available is not subject to the export rules. Notice is needed only for non-standard cryptography. The notes to [15 CFR 734.3(b)](https://www.ecfr.gov/current/title-15/section-734.3) say the same of the program made from it, as long as the source of each build is public.

**Leave France out when the App Store availability is first chosen.** None is set yet, and the App Store would otherwise offer every country.

## Order of work

1. Shared code builds for iPhone. Done on 18 December 2026.
2. The first build: start, join, talk, invite, leave, Settings. Done on 18 December 2026.
3. TestFlight for the team. Done on 18 December 2026.
4. Pausing agents and threads. Done on 18 December 2026.
5. Files and pictures from the photo picker, the camera, Files and paste. Done on 19 December 2026.
6. Notifications. The app and extension are built. Check live delivery, passive alerts, memory use and background clearing on a real iPhone.
7. Links that open the app, and the join page's way to TestFlight.
8. Formatting as you type, with a row of buttons above the keyboard. Done on 19 December 2026.
9. Each thing the Mac app gains, as it lands.
10. Apple's beta review for a public link, once [one person can use several devices](devices.md).
