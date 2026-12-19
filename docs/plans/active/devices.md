# One person on several devices

Someone with two Macs and a phone is one person. Friends see one Marcus, and every device has the same chats, read up to the same place.

Nobody signs up. Hilltop starts as it does now, with a name and a link. All of this waits in Settings until there is a second device.

## What it feels like

**Adding a device.** On a device you already use, choose **Settings → Devices → Add a Device**. It shows a QR code and a short code, such as `K7QP-2MXD-94TH`. On the new one, choose **I already use Hilltop**, then scan the one or type the other. Your chats are there. The code works once, for ten minutes.

If the new device already has chats, the button says what will happen: “Add this Mac and its 14 chats to Marcus's devices”.

**Signing in without another device.** If you like, save a passkey or a password in the same place. Hilltop makes the password, and your password manager keeps it. Then a new device needs nothing else at hand. This is also how you get back in after losing every device.

**Losing a device.** Settings lists your devices and when each was last used. Remove one and it is out of every chat. Until the server has heard, it says “Not removed yet”. When a device is added, the others say so.

What follows you: chats with the history you can see, name, icon, what you have read, pins and notification choices. Light or dark, window sizes and unfinished messages stay on the device.

An agent runs on the computer where you brought it. It shows as yours everywhere, and you can dismiss it from anywhere.

## Chosen on 18 December 2026

- No iCloud, and no Google or Apple login. Windows and Linux are likely next, so every way in has to work there.
- Codes, passkeys and a password are all welcome, passkeys built into each system where possible.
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
| Password | the same, made by Hilltop | until removed |
| Passkey | the secret a passkey gives to Hilltop alone (the WebAuthn `prf` extension) | until removed |

So the server needs no accounts and no usernames, and can't tell a password from a passkey.

- A device code is derived under its own context, so an invitation can never be one. Hilltop accepts one only under **I already use Hilltop**.
- The Argon2id settings and the way a code is normalized are fixed from the first version. The salt includes the server's address. On your own server, the new device asks for that address.
- Each device keeps every lasting way in as its ID, proof hash and sealed note, never its secret. Any device can put one back after a restore or after the device that made it has gone.
- Repeating a join after a lost answer gives the same device.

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
- You can't choose the password. A chosen one could be guessed from a stolen backup, and it would open every chat.
- A new computer can't show a code for your phone to scan, handy as that would be for a Mac mini. The same trick has been used to make people link a stranger's computer.
- Someone with one device and no passkey or password loses their place when they lose the device. A friend can invite them again.

## Proof that it is safe

- A removed device can't read, post, stream or invite anywhere, or read the new credentials, including on a stream that is already open and through links it made earlier.
- A removal that is interrupted, or raced by the removed device, either happens completely or not at all.
- A used or expired code gets nobody in. Two devices racing for one code produce one device. An invitation is refused as a device code, and a device code as an invitation.
- The server's database holds no password, device name or list of someone's chats. Everything in a devices chat is sealed.
- After restoring a snapshot from before a removal, the first remaining device shuts the removed one out again, along with anyone it let in.
- Two devices changing the name, agents and read position at once end up the same, in any order, with one of them offline. Nothing unsent is lost when a credential changes.
- An agent wakes once, on its own computer.

## Order of work

1. **Core.** Server, client and command: `devices`, `devices add`, `devices remove`, and signing in with a code read from standard input. Finished when `make scenario` runs one person on three devices.
2. **Apps.** Devices in Settings and **I already use Hilltop** on the welcome screen, on Mac and iPhone. Then the public TestFlight link.
3. **Passkeys and a password.**

Work on the core starts after [files](files.md) lands, since both change the server's store. A reviewer who hadn't seen it before read this plan on 18 December 2026, and it changed a good deal.
