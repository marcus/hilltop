# One person on several devices

Someone with two Macs and a phone is one person. Friends see one Robin, and every device has the same chats, read up to the same place.

Nobody has to sign up to talk. Hilltop starts as it does now, with a name and a link. A username is for using Hilltop on a second device, and waits in Settings until someone wants that.

Two things matter more than the rest. A device you remove is out, whatever it tries. And for the person this is an ordinary username and password.

## What it feels like

**Choosing a username and password.** In **Settings → Devices**, one form asks for a username, a password and an email. **Make a Strong Password** fills one in, which you can change. The email can be skipped, and one sentence says what that costs: “Without an email, forgetting your password means you can't add or remove devices.” Then the list shows this Mac, and you're done. If you gave an email, a message arrives with a short code. Type it in, and keep the message.

**Signing in on the second device.** Choose **I Already Use Hilltop** on the welcome screen and type the username and password. Your chats are there, with your name, your icon and what you've read. A phone can scan a picture from your Mac's Settings to fill in the username. The picture holds nothing secret. Your other devices say that one was added.

**A second device that already has chats.** Sign in from **Settings → Devices** there. The button says what will happen: **Sign In and Add 14 Chats**. Your chats from both are then on both, under the name and icon your username already has. If you were in the same chat twice, the place you took first stays, the other's agents move to it, and the other leaves.

**Removing a device.** Choose it in the list, then **Remove**. One window asks for your password and a new one, with **Make a Strong Password** beside it. If that device let people into chats, or joined chats on a server none of your others use, the window lists them. They stay unless you say otherwise. It also shows the email that can still bring your chats back, and says so if this device was the one that set it. And it says that the chats will be deleted from that device, with any file the server no longer has. When you press the button, the device is out. Your other devices stay signed in. If a friend's server can't be reached, the device stays in the list with “Not removed yet” and the names of those chats, until any of your devices gets through.

The removed device says that it was removed, deletes its chats and goes back to the welcome screen.

**Signing out.** On the device in your hand, **Sign Out** asks for your password and nothing new. The chats go from that device and stay on your others. Sign in again whenever you like.

**Forgetting the password.** Choose **Forgot Password?**, open the message you kept and press its button. Hilltop sends a new code to the same address. Type it, choose a new password, and everything is back. This works on a new device, and on one that is still signed in.

What follows you: chats with the history you can see, name, icon, what you have read, pins and notification choices. Light or dark, window sizes and unfinished messages stay on the device. An agent runs on the computer where you brought it. It shows as yours everywhere, and you can dismiss it from anywhere.

## Chosen by the maintainer

- No iCloud, and no Google or Apple login. Windows and Linux are likely next, so every way in has to work there.
- A username and a password the person chooses, with a button that makes a strong one. Passkeys later, built into each system where possible.
- A forgotten password brings back everything, with one email the person keeps.
- Removing a device asks for the password.
- A removed device deletes its chats, and the window says so before **Remove** is pressed.
- The public TestFlight link waits until one person can use several devices.

## How it works

### The server knows your devices

Today a seat belongs to whoever holds its credential, so everyone who ever had that has to be shut out of each chat in turn. Here a seat belongs to a person, and the server keeps the list of that person's devices. Every request says which device it comes from. It is accepted if the device is on the list and the seat belongs to that list. One function on the server already decides this for posts, files and streams, and it stays the only place.

So taking a device off the list ends it everywhere at once. No chat has to change, and nothing the device wrote anywhere can get in the way.

We call the list a **set**. People never see the word.

**Everyone is a set of one from the start.** Someone with a single device uses the same path as someone with five. A seat is made with a credential, as it always was, and the app gives it to the set straight away. From then on the server takes only what the device shows. The profile keeps the credential, for a server that is put back to a version from before sets.

### One key signs the list

Each set has a signing key. Whatever the list says is a **statement** signed with it:

| | |
|---|---|
| `set` | The set's ID: the hash of the public half of its first key. It never changes. |
| `n`, `prev` | The statement's number, and the hash of the one before. |
| `devices` | Every device that is in. For each one its public keys, its name sealed so only your devices can read it, and the current key to your [documents](#what-your-devices-tell-each-other), sealed to it. |
| `key` | The public half of the key that signs the next statement. |
| `into` | Only in a last statement: the set this one has become part of. |

The bytes that were signed are the statement. Everyone keeps and passes on exactly those, and reads them in one strict way that refuses anything a second reader could take differently.

- A statement always holds the whole list. A device that isn't in the newest one is out.
- Each key signs one statement and names the next key. A key someone kept from earlier signs nothing.
- Anyone can check the statements from the first to the last with nothing but the set's ID. So a server that has never heard of you can, and a restored one, and a friend's.
- Every device keeps all of them, and any device can bring them to any server. It doesn't matter who carries them.
- A server takes only a statement that follows the newest it has. If two devices change the list at once, the second is told, reads the new list and does its change again.

### Where the private half is

**Before there is a password,** it is on the one device, beside that device's other keys. It can only speak for a set that this device is all of. Losing the device loses the place in each chat, as it does today. A profile that already has chats when the new app first opens it makes its keys from those of its oldest chat. So a backup from before that, or a copy on another Mac, is the same device and keeps its chats.

**When the first password is chosen,** the device makes a new key and signs one last statement with the old one, naming the new. That statement also lists new keys for the device itself, since copies of the profile may have the first ones. The new private half is sealed with the password and left on the server. The old one is deleted. If a copy of it survived somewhere, it would be worth nothing to any server that has the new statement. Your server has it at once, and the device brings it to the others straight away.

**From then on no device keeps it.** To change the list, a device asks for the password, gets the sealed key from the server, opens it, signs the one statement and seals the next key. The private half is in the open on that device for as long as this takes.

So adding a device, removing one, signing out, a new password, another username and a changed email are the same operation. Each needs something only the person has. Someone holding your unlocked laptop can do none of them.

The note and the statement are one request, signed with the one key, and the server takes both or neither. Once it has a statement, it takes no other note for it. So someone who knew an earlier password, and with it the key that signed the newest statement, can't put a note of their own beside it.

A statement also counts without its note, since a removal has to hold wherever it is heard first. Until a device brings the newer note, no password opens that username.

**Giving a username up** is a change too. One device stays in the list and keeps the key, as before the first password. The username is free, and what it held is deleted. The server seals a note that says so, which the device keeps. After a restore that frees the username again.

### What the server keeps for a username

It keeps one **note** for each username. Inside are the signing key's private half, the secrets that say which seats are yours, and the keys to your documents. There is one such secret for your set and one for each set that became part of it. The note is sealed once for each way in:

| Way in | What opens it | What the server has |
|---|---|---|
| Password | A key made from the password | A hash of a proof made from the password |
| Email | A key made from two halves | One half. The other is in the message you kept, and nowhere else |
| Passkey, later | The secret the passkey gives to Hilltop alone | Nothing |

An email and a passkey each have a key pair, and its public half is inside the note. So whoever opens the note one way can seal it again for the others, without asking for them.

**A new password, with or without removing a device,** comes with a new signing key, and the note is sealed again for every way in that stays:

| | After a new password |
|---|---|
| The old password | Ends at once. |
| The message you kept | Goes on working. Nothing new is sent. Codes sent before end. |
| Passkeys | Go on working, except one that was saved or used on a device being removed. |
| Devices on the list | Stay signed in. |

**The password.**

- It has at least ten characters and isn't a common one. Argon2id stretches it. From the result come two separate things: the proof, and the key that opens the note. The server never receives the password or that key.
- The salt is the server's address and the username, so nothing has to be asked for first and a false server learns nothing that works at the real one. The settings, and how a username and a password are written before stretching, are fixed from the first version.
- The note is handed out only for the right proof. An unknown username and a wrong password get the same answer.
- Guesses are counted for each account and each network. A device on the list has a count of its own, so a stranger who keeps guessing can't stop you from removing a device.
- The server seals the note once more and hashes the proof with a secret kept apart from its database and hourly backups. A stolen backup can't be used to test a guess. Email addresses are covered the same way. This outer seal names the username and the very statement that the note belongs to, so an old note, someone else's or one from another history can't be put beside it. Without that secret the server goes on with chats and leaves usernames alone, and never makes another by itself.

**The email.**

- Giving one needs the password, like any change. It does nothing until the code has been typed in on that device, so a mistyped address can't become someone else's way in.
- The half in the message comes after the `#` of its link, so opening it tells the server nothing. The server passes it to the mail service once and never stores or logs it.
- The server gives out its half only for a fresh code sent to the same address. Asking for one gets the same answer whether or not the username exists.
- The message goes on working after it has been used. Asking for a new message or changing the address ends the old one.
- Because it outlives a new password, the app always shows the address that is set. The server notes which device set it.
- A server that can't send email doesn't offer it.

### How a device proves itself

Each device has a secret of its own, which never leaves it. What it shows a server is made from that secret and the server's address, so a false server learns nothing it could use elsewhere. When a device first speaks to a server, it brings the statements and signs what it will show there.

The set has a shared secret too. A seat is stored with a hash of the set, that secret and the chat. The devices show what they make from it with each request, and the server compares. A copy of the database therefore doesn't show which chats belong to one person. The shared secret comes out of the note, never from another device, so no device can give a new one a false secret.

### What your devices tell each other

Each device has one **document** on the server where the username lives. It lists the chats that device joined or started, with their keys, the agents running on it, and what the person last chose there: name, icon, pins, notifications. It is sealed for your devices. Only its own device can write it. A set without a username needs none.

When the last device signs out, its document stays on the server for the next one to sign in. It goes when that one has written its own.

How the others read it:

- A chat is its server and its ID together. A document can add a chat to a device. It can never change one the device already has.
- Two documents can give different keys for the same chat. A device takes a chat from a document only when its keys fit: the seat's ID is the public half of the seat's key, and the chat key opens what the others in the chat have written. If you're alone in it, it has to open your own card. Otherwise it tries the next document, and looks again when one changes.
- A chat leaves your devices when its server says you have left it, or when you leave. It doesn't leave because a document stopped listing it.
- Nobody repeats what another document says. When no document lists a chat that you're still in, a device that has it lists it. That is how your chats stay when the device that joined them is removed.
- For name, icon, pins and notifications, the latest choice holds, and it stays when the device it was made on goes. Latest goes by the server's count and never by a clock. The server numbers every write of a document. A choice is one later than the newest number its device had seen, and never later than the write that brought it, whatever it claims. So nothing can be dated ahead, and the next choice anyone makes is later. After a restore the count starts far above where it was.

A device with changed software can write false things in its document. They can do no more than it could do itself while it was on the list, and the document goes when the device does. The statement that removes a device takes nothing from any document, so nothing written there can stop it or steer it. The window may show what the device wrote about itself, and decides nothing by it.

When a device is removed, the documents get a new key. The remaining devices find it in the statement.

Cards and read markers live in the chats as before. A device writes its own on top of the latest. The server refuses one based on an older version, and the app combines the two and tries again. The further read position wins, for the person and for each agent.

### Removing, step by step

1. The app gets the note with the current password and opens it.
2. It signs a statement without the device, seals the next key with the new password and sends both as one request.
3. In one transaction the server takes the statement and the note, deletes the device's document and push addresses, and closes the open links that device made. Open streams and uploads of the device end. Either all of this happens or none of it, and sending it again after a lost answer is safe. Its size doesn't depend on how many chats there are.
4. Every other server where you have chats gets the statement, all at the same time. One that doesn't answer holds up nobody. Each of your devices checks this for itself and delivers what is missing. A server also needs the last statement of every set that became part of yours. Until it has them all, the device isn't out there, and the list says “Not removed yet”.

The server notes which device made a link, as a hash made for each chat. That is how it closes them, and how the window can list who came in through one. It also lists your agents that joined with a link of their own, since one may be running on the computer you are removing. Where only the longest-standing member can remove someone, the window says who that is.

Signing out is the same without the new password: the next key is sealed with the one you have.

The removed device reads the statement too. It deletes its chats only when it has checked the signature and found itself missing, so a server can't make a device forget anything by saying so.

Signing in, removing a device and changing the password or email need the server at that moment.

### A device that had chats of its own

It was a set of one, and its key is still on it. Signing in, it makes that set's last statement: this set is now part of that one. Any server that has the statement lets the devices of the one use the seats of the other. No chat is touched, so it happens for all of them at once, and any of your devices can bring the statement to a server that hasn't heard.

If the device already has a username, Hilltop says so and asks you to remove it there first. The format would allow joining two usernames later.

### Chats on other servers

A friend's server gets the statements and knows you as a set, as your own does. It has no username, no note and no documents, and what it has can't be used to test a guess.

### Agents

An agent wakes only on the device it runs on. Two devices can't each bring an agent of the same name to one chat. An agent with its own link has a seat that belongs to the set of the profile it runs in. If that profile is one of your devices, the agent is out with it, and a remaining device takes it off the members list. If it has a profile of its own, it came in as any guest does and leaves the same way.

### Older apps and older servers

- When the new app first runs, it ties each seat it has to its set, once. No message or change shows in the chat, and everyone else in it can use an older app.
- What the device shows then takes the credential's place in the profile. An older app on the same profile sends that without knowing what it is, and goes on working. This matters most for an agent whose listener was started before the update and still runs.
- A process that still holds the credential in memory gets a 503 until it reads the profile again. Apps since 0.8.0 take that for a server that is away, and keep everything.
- On a server that doesn't know sets yet, the new app uses the credential as before. Such a chat stays on the device that joined it until the server is updated, and **Settings → Devices** says so.
- If a server is put back to a version from before sets, the new app goes back to the credential there, and ties the seats again after the next update. An older app on the same profile can't do that, and takes the chats for gone. The new app takes them up again when it next runs, with the messages that were waiting.

### After a restore

A restored server has an older list. Every device keeps all statements, the note as the server sealed it, which the device can't open, and the server's own signed word for how far it had followed the list. The first device to come back gives them to the server before anything else. The server goes on from the newest statement. Whoever isn't in it is out again, the links they made since are closed, and anyone they let in since the restore leaves with them. The server goes by its own word for who was out before the restore. A member's word alone could remove people that member has no say over.

A device added after the snapshot brings the statement that added it, so nothing has to be repeated. If a server is given two histories that part ways, it keeps the one it heard first. A device that isn't in that one asks its person to sign in again.

### Notifications

A push address belongs to a device and goes with it in the same transaction. Requests name the device, so the server can leave out the one that sent a message. This replaces what the [iPhone plan](ios.md#notifications) says about shared credentials and a devices chat, and that plan follows this one before notifications are built.

### The same from the command

Everything here has a command with `--json`: list devices, choose a username, sign in, sign out, remove a device, set a new password, give an email and come back with one. Passwords, codes and email addresses are read from standard input, never taken as arguments. An agent can run any of these. Changing the list takes the password, which only the person has.

## What this gives up, on purpose

**Whoever has your password or your mail**

- A password typed on a device with changed software is known to it. Removing that device sets a new one and changes the key, so it is out, unless it was faster. Then the email is the way back.
- Someone who can read your mail can find the message you kept and get the fresh code too, as with any password reset. A lost laptop with your mail open is the likely case, so change the password of your mail as well.
- If you have neither the password nor the email, you can't add or remove devices. The devices you have go on working. If you have none, friends invite you again.
- A password is as strong as you make it. Whoever takes over the running server, and not only a backup, could test guesses. Whoever adds an email trusts the server and the mail service not to keep the half that passes through them.

**What a lost device can do**

- Until you remove it, it can do in your chats what you can. That includes leaving them, removing people where you are the longest-standing member, and joining chats your other devices don't know about.
- It can invent a chat that shows on your other devices, and read what is typed there. Leave it, or take it off the list when you remove the device.
- It keeps what it had read and the keys of those chats, as a removed member does. The server gives it nothing more. If that server has been restored and another member helps, it could still add messages in your name, have you leave that chat, or remove people from it if you are its longest-standing member.
- People it let in stay until someone removes them, with the links they made and whoever they let in. One of them may be the device itself under another name. The window lists who came in through it.

**After a restore**

- Between a restore and the first of your devices to return, a device you removed is in again, and an old password works again. Someone who knew that password could change the list first. Then the server keeps their list for good, and with it your seats. A removed member already has the window without the password. Copying the small tables of sets and notes off the server at each change would close it, and can be added without a new format.
- A restore from before you chose a password, or before a set became part of another, brings back a set whose key was on a device. The app deletes that key, but a removed device that kept it needs no password, and if it is first the server keeps its list for good. The same goes for a friend's server that hasn't heard yet. The app tells every server straight away, which keeps that time short.
- A restore from before the new app first ran brings back a seat that belongs to no set. The first device to tie it keeps it, and a removed device that knew the seat could be first.
- A username chosen after the snapshot is free until the first of its owner's devices returns. If someone else chooses it in that time, it is theirs. The owner's devices keep working with all their chats, but their list can't change any more, because the key was in the note that went with the username.
- If you gave a username up and chose another after the snapshot, your old document is on the server again until one of your devices writes its own. Only your devices can fetch it.
- When a restore has forgotten a whole chat, anyone who was in it can start it again under the same ID before you do. You then start a new chat. The others need a new link either way.

**What servers learn**

- Your server knows the username, the email address and when each device was last used. Nothing in anyone's chat mentions the username.
- A friend's server sees how many devices you have and when one comes or goes. Two servers comparing notes could tell that the same person uses both.
- The secret kept apart from the backups needs a backup of its own. Without it no note opens, and nobody on that server can add or remove a device.
- Once people use several devices, their server can't go back to a version from before sets.

## Proof that it is safe

Run against the real server over HTTP, with devices that don't follow the rules.

- A removed device can't read, post, fetch, upload, stream, invite, or read a document, on your server and on a friend's. That includes a stream or upload already open and links it made earlier.
- Nothing a device does or writes before its removal can stop it, delay it, change who else is out or make the remaining devices show their secrets anywhere.
- A device without the password can't add or remove a device, change the password or the email, or get the note. That holds on a friend's server and on a restored one.
- A removal that is interrupted, repeated or raced happens completely or not at all.
- An old key, an old password, an old statement, a used code and a note that belongs to another statement or username change nothing. A seat can't be moved to another set.
- Wrong keys for a chat in one document don't reach a device that can read the right ones in another, and no choice in a document outlasts the next one the person makes.
- A false server can't use what it was shown at another one.
- After restoring a snapshot from before a removal, the first remaining device shuts the removed one out again, along with anyone it let in since.
- A copy of the database holds no password, device name or email address. It doesn't show which chats are one person's, and can't be used to test a guess. The half that goes out by email is in no database, log or backup.
- No answer tells a stranger whether a username or email exists, except that a new username is taken. Guessing one person's password is slow from any number of networks.
- A new password leaves the kept message working and ends the old password. Coming back by email brings every chat.
- Two devices changing the name, agents and read position at once end up the same, in any order, with one of them offline. Nothing unsent is lost on a device that stays.
- An agent wakes once, on its own computer.
- Apps since 0.8.0 keep working against the new server, and keep everything when they share a profile with the new one.

## Passkeys on each system

- **Mac and iPhone:** built in, through Apple's own window. The website has to name the app, and the Mac app needs a Developer ID provisioning profile. A passkey is kept by whichever password manager the person uses. On Apple devices that is Apple's Passwords unless they chose another. Hilltop itself uses no iCloud.
- **Windows:** built in through Windows Hello. Reports on whether it gives the secret we need (the WebAuthn `prf` extension) still disagree, so test on a real PC first.
- **Linux:** we found no built-in passkeys. Use the password.
- **Password managers** that can't give the secret: say so when saving. The password is always there.
- **Your own server:** passwords. Built-in passkeys belong to the domain an app was built for.

A passkey stands in wherever the password is asked for. Its secret never changes, so it is as lasting as a password. It belongs to a hostname that serves nothing but the file naming the apps, because any page on that host could ask for it. Neither the hostname nor what we ask the passkey for may ever change. Sign in with a new one before saying it is saved. There are reports of Apple devices giving different secrets for the same passkey, so test real pairs.

## Order of work

Each part lands on `main` by itself and is finished before the next starts. Nothing half done can be reached by a person: parts 1 to 3 change nothing anyone would notice, and a device can't be added before one can be removed.

| | Part | Updates the server |
|---|---|---|
| 1 | **The server knows sets.** Statements, devices, seats that belong to a set, a set becoming part of another, what a restore gives back, and cards and markers on top of the latest. The [protocol guide](../../guides/active/meeting-protocol.md) describes the whole format, with what the later parts use. Fixed examples in a test keep it from changing by accident. | Yes |
| 2 | **Every app is a set of one.** Every seat is tied to its set, new ones straight away and existing ones once. Older servers and older apps on the same profile go on working. | No |
| 3 | **Usernames on the server.** The note, signing in, changing the list with a new note, documents, limits on guessing, and the secret kept apart with its backup. Brings in Argon2id and Unicode normalization, so `go.mod` changes. | Yes |
| 4 | **Several devices from the command.** Choose a username, sign in, sign out, list, remove, new password, documents, chats on other servers. Signing in on a device that has chats is refused until part 5. Finished when `make scenario` runs one person on three devices and removes one. | No |
| 5 | **A device that already has chats** joins the others. | No |
| 6 | **Email.** Sent through the mail service's web interface, with a setting for the operator and no new dependency. | Yes |
| 7 | **The apps.** Devices in Settings and **I Already Use Hilltop**, on Mac and iPhone. Then the public TestFlight link. | No |
| 8 | **Passkeys.** | Yes |

Part 2 is released only when the server runs part 1 and has been seen to work. Until part 4 the server could still go back to an older version, at the price described under [Older apps and older servers](#older-apps-and-older-servers).

Left for part 4, because a set of one has a single statement and has never removed anyone: bringing the statements and the server's own word before anything else after a restore, sending a long history in parts, writing the device's document again after a restore, and new keys for the device when the first password is chosen.
