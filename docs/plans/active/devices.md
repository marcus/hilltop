# One person on several devices

Someone with two Macs and a phone is one person. Friends see one Marcus, and every device has the same chats, read up to the same place.

Nobody has to sign up to talk. Hilltop starts as it does now, with a name and a link. All of this waits in Settings until someone wants it.

## What it feels like

**Adding a device.** On a device you already use, choose **Settings → Devices → Add a Device**. It shows a QR code and a short code, such as `K7QP-2MXD-94TH`. On the new one, choose **I already use Hilltop**, then scan the one or type the other. Your chats are there. The code works once, for ten minutes.

If the new device already has chats, the button says what will happen: “Add this Mac and its 14 chats to Marcus's devices”.

**Signing in without another device.** Choose a username and password in the same place, as anywhere else. A button makes a strong password, which you can change. Add an email if you want a way back in when you forget it. A passkey comes later. Then a new device needs nothing else at hand. This is also how you get back in after losing every device.

**Losing a device.** Settings lists your devices and when each was last used. Remove one and it is out of every chat. Until the server has heard, it says “Not removed yet”. When a device is added, the others say so.

What follows you: chats with the history you can see, name, icon, what you have read, pins and notification choices. Light or dark, window sizes and unfinished messages stay on the device.

An agent runs on the computer where you brought it. It shows as yours everywhere, and you can dismiss it from anywhere.

## Chosen on 18 December 2026

- No iCloud, and no Google or Apple login. Windows and Linux are likely next, so every way in has to work there.
- A username and a password the person chooses, with a button that makes a strong one, and email for a forgotten password. Codes and passkeys too, passkeys built into each system where possible.
- The public TestFlight link waits until one person can use several devices.

## How it works

### Devices share a seat

A seat becomes one person's place in a chat, on all their devices. They share its signing key, its credential and the chat key. The server already keeps each chat's log, so a device with those three can read everything the person can see. Others in the chat see nothing new.

### Your devices have a chat of their own

It is an ordinary encrypted log, kept apart from your chats so nothing can list it or invite anyone to it. Each device takes its own seat in it, so the devices list is its members. Its entries say what the person has: each chat with its keys, name, icon, pins, notification choices, and which device each agent runs on. The latest entry on each subject holds.

It gets everything a chat already has: working offline, streaming, sealed and signed entries, and backups. It is made when someone first adds a device or a way to sign in.

### One door, three keys

An invitation link is 32 secret bytes. From them come the link's ID, the proof shown to the server and the key that opens its note. A new device joins your devices' chat through a link of the same kind. Only the source of the 32 bytes differs:

| | Where the secret comes from | Lasts |
|---|---|---|
| QR code and typed code | 12 random characters (60 bits), stretched with Argon2id | once, ten minutes |
| Username and password | the password, stretched with Argon2id | until changed |
| Passkey | the secret a passkey gives to Hilltop alone (the WebAuthn `prf` extension) | until removed |

A code or a passkey needs no account. A username and password make a small one, described below.

- A device code is derived under its own context, so an invitation can never be one. Hilltop accepts one only under **I already use Hilltop**.
- The Argon2id settings and the way a code is normalized are fixed from the first version. The salt includes the server's address. On your own server, the new device asks for that address.
- Each device keeps every lasting way in as its ID, proof hash and sealed note, never its secret. Any device can put one back after a restore or after the device that made it has gone.
- Repeating a join after a lost answer gives the same device.

### Username, password and email

The server keeps the username, the email if there is one, a random salt, a hash of the proof and the sealed note. It never receives the password. It can't open the note, and nothing in anyone else's chat mentions the account.

- A password has at least ten characters and isn't a common one. Any signed-in device can set a new one without the old.
- Guesses are counted for each account and each network. An unknown username and a wrong password get the same answer.
- The server seals each note once more with a secret kept apart from the database and its hourly backups, so a stolen backup can't be used to guess passwords. That secret has its own backup. If it were lost, people would set their password again from a device.
- Email goes out the way Wordy sends it, as a code and a link that each work once and soon expire. An address does nothing until it is confirmed. Asking for a code gives the same answer whether or not the address is known. A new code never brings new guesses, and a new password ends every code sent before it.

**Forgetting the password.** The server can't read anyone's chats, so proving an email address can't bring them back by itself. If a device is still signed in, it lets the new one in. If there is none, the person uses an email they kept (the maintainer's choice, 18 December 2026):

- Adding an email sends one message. It confirms the address, and it says to keep it, because it is the way back in.
- The device makes a recovery key, seals a note with it and splits it in two. The server keeps one half with the note. The other half goes out in the email and is never stored or logged. Neither half says anything about the key alone.
- Pressing the button in the email opens Hilltop. The server sends a fresh code to the same address, to check that the mailbox is still theirs. With the code and both halves, the new device opens the note, joins the others and asks for a new password. Every chat is back, and any other device is told.
- The half in the email comes after the `#` of its link, so opening it tells the server nothing.
- The email keeps working after it is used. Any signed-in device can send a new one, which ends the old. Changing the address does the same.
- Someone who has lost the email, the password and every device keeps the username. Friends invite them again.

### What the server gains

- **Removing a device is one request and one transaction.** It ends the device's seat in the devices chat, closes the ways in that it made or used, replaces the credential in each chat named, closes the open links made with the old ones, and adds the new ones to the devices chat. It is refused if the devices chat has moved since the remover read it. A chat on another server is done first, with its new credential written down before it is used.
- **A receipt for each new credential,** made with a key in the server's database. A restored server accepts its own receipts, and the newest wins. Using one also closes the links and ends the seats that the old credential made since the restore.
- **Cards and read markers are written on top of the latest.** The server refuses a write based on an older one, and the app combines the two and tries again. The further read position wins, for the person and for each agent.
- In a devices chat, any seat can remove another and close any way in.
- An open stream closes when its credential is replaced.

The removal request shows the server which chats belong to one person. The connection that watches them all already does.

### What the app has to get right

- **A credential that stops working** may have been replaced. Read the devices chat before saying that a chat has ended, and never drop unsent messages over it.
- **Agents.** One wakes only on the device it runs on. Two devices can't each bring an agent of the same name to one chat. Removing a computer dismisses its agents, and ends the seat of any that joined with their own link.
- **Notifications.** Each device has its own push address. Reading on one clears the others.
- **After a restore,** a device added since the snapshot may be missing from the server's list. The others still know it, show it and can remove it.

### A device that already has chats

They come along, once the person has seen what will happen. If you are in the same chat twice, the seat that joined first stays, the other's agents move to it, and the other leaves. If the device had a devices chat of its own, that ends, with its ways in. If other devices are still in that one, say so and stop.

## Passkeys on each system

- **Mac and iPhone:** built in, through Apple's own window. The website has to name the app, and the Mac app needs a Developer ID provisioning profile. A passkey is kept by whichever password manager the person uses. On Apple devices that is Apple's Passwords unless they chose another. Hilltop itself uses no iCloud.
- **Windows:** built in through Windows Hello. Reports on whether it gives the secret we need still disagree, so test on a real PC first.
- **Linux:** we found no built-in passkeys. Use a code or a password.
- **Password managers** that can't give the secret: say so when saving, and offer a password.
- **Your own server:** codes and passwords. Built-in passkeys belong to the domain an app was built for.

A passkey's secret never changes, so it is as lasting as a password. It belongs to a hostname that serves nothing but the file naming the apps, because any page on that host could ask for it. Neither the hostname nor what we ask the passkey for may ever change. Sign in with a new one before saying it is saved. There are reports of Apple devices giving different secrets for the same passkey, so test real pairs, and offer a password beside it.

## What this gives up, on purpose

- Any of your devices can add or remove the others. Someone holding your unlocked phone can do what you can, until you remove it.
- A removed device keeps what it had already read, as a removed member does. With a later copy of the server's database, it could also read the devices chat, because that key doesn't change yet. Every device's card carries a public key from the start, and lasting notes are sealed to one, so a new key after each removal can be added without a new format.
- After a restore from before a removal, the removed device is back until the first of your other devices returns. A removed member already has the same window.
- If a lost phone holds your passkey and someone can unlock it, they could sign in again. So removing a device closes the passkeys and passwords it made or used, and offers to close the rest.
- The server knows the username and email of anyone who makes an account. It still can't see their name in a chat, or what anyone says.
- Whoever adds an email trusts the server and the mail service not to keep the half of the recovery key that passes through them. Someone who has the mailbox can get in, as with any password reset.
- A password is as strong as you make it. Someone who takes over the running server, and not only a backup, could try to guess a weak one.
- A new computer can't show a code for your phone to scan, handy as that would be for a Mac mini. The same trick has been used to make people link a stranger's computer.
- Someone with one device and no passkey or password loses their place when they lose the device. A friend can invite them again.

## Proof that it is safe

- A removed device can't read, post, stream or invite anywhere, or read the new credentials, including on a stream that is already open and through links it made earlier.
- A removal that is interrupted, or raced by the removed device, either happens completely or not at all.
- A used or expired code gets nobody in. Two devices racing for one code produce one device. An invitation is refused as a device code, and a device code as an invitation.
- The server's database holds no password, device name or list of someone's chats. Everything in a devices chat is sealed. A copy of the database alone can't be used to test a guess.
- Guessing one person's password is slowed down from any number of networks. No answer tells a stranger whether an account or email exists, except that a new username is taken.
- The half of a recovery key that goes out by email is in no database, log or backup. The server's half with the note, or the email alone, opens nothing.
- After restoring a snapshot from before a removal, the first remaining device shuts the removed one out again, along with anyone it let in.
- Two devices changing the name, agents and read position at once end up the same, in any order, with one of them offline. Nothing unsent is lost when a credential changes.
- An agent wakes once, on its own computer.

## Order of work

1. **Core.** Server, client and command: `devices`, `devices add`, `devices remove`, and signing in with a code read from standard input. Finished when `make scenario` runs one person on three devices.
2. **Apps.** Devices in Settings and **I already use Hilltop** on the welcome screen, on Mac and iPhone. Then the public TestFlight link.
3. **Username, password and email.**
4. **Passkeys.**

Work on the core starts after [files](files.md) lands, since both change the server's store. A reviewer who hadn't seen it before read this plan on 18 December 2026, and it changed a good deal.
