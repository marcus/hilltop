# One person on several devices

Someone with two Macs and a phone is one person. Friends see one Marcus, and every device has the same chats, read up to the same place.

Nobody signs up. Hilltop starts as it does now, with a name and a link. All of this waits in Settings until there is a second device.

## What it feels like

**Adding a device.** On a device you already use, choose **Settings → Devices → Add a Device**. It shows a QR code and a short code, such as `K7QP-2MXD-94TH`. On the new one, choose **I already use Hilltop**, then scan the one or type the other. Your chats are there. The code works once, for ten minutes.

**Signing in without another device.** If you like, save a passkey or choose a username and password in the same place. Then a new device needs nothing else at hand. This is also how you get back in after losing every device.

**Losing a device.** Settings lists your devices and when each was last used. Remove one and it is out of every chat. When a device is added, the others say so.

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

It is an ordinary encrypted log that no list shows. Each device takes its own seat in it, so the devices list is its members. Its entries say what the person has: each chat with its keys, name, icon, pins, notification choices, and which device each agent runs on. The latest entry on each subject holds.

It gets everything a chat already has: working offline, streaming, sealed and signed entries, backups, and recovery after a restore. It is made when someone first adds a device or a way to sign in.

### One door, four keys

An invitation link is 32 secret bytes. From them come the link's ID, the proof shown to the server and the key that opens its note. A new device joins your devices' chat through such a link. Only the source of the 32 bytes differs:

| | Where the secret comes from | Lasts |
|---|---|---|
| QR code and typed code | 12 random characters (60 bits), stretched with Argon2id | once, ten minutes |
| Password | username and password, stretched with Argon2id | until changed |
| Passkey | the secret a passkey gives to Hilltop alone (the WebAuthn `prf` extension) | until removed |

So the server needs no accounts. It never learns a username, and can't tell a password from a passkey. Nobody is told that a username is taken, because the username and password are only ever used together.

### What the server gains

- A seat can replace its credential, by showing the current one.
- In a devices chat, any seat can remove another and revoke any link. A link there can last, and be used more than once.
- A link's maker can give it a shorter life.

### Removing a device

The remaining device ends the other's seat in the devices chat first, so it can read nothing new there. Then it replaces the credential in every chat and writes the new ones to the devices chat. A device whose credential stops working reads the devices chat before deciding that it was removed.

### Two devices writing at once

- **Card.** Each device works it out from the devices chat, and the card says up to which entry. A card never replaces one that knew more.
- **Read markers.** The further one wins, for the person and for each agent. They are sealed together, so the server can't tell whose reading moved.
- **Agents.** Only the device an agent runs on wakes it.
- **Notifications.** Each device has its own push address. Reading on one clears the others.

### A device that already has chats

They come along. If you are in the same chat twice, the seat that joined first stays, its agents included, and the other leaves.

## Passkeys on each system

- **Mac and iPhone:** built in, through Apple's own window. The website has to name the app, and the Mac app needs a Developer ID provisioning profile. A passkey is kept by whichever password manager the person uses. On Apple devices that is Apple's Passwords unless they chose another. Hilltop itself uses no iCloud.
- **Windows:** built in through Windows Hello. Reports on whether it gives the secret we need still disagree, so test on a real PC first.
- **Linux:** we found no built-in passkeys. Use a code or a password.
- **Password managers** that can't give the secret: say so when saving, and offer a password.
- **Your own server:** codes and passwords. Built-in passkeys belong to the domain an app was built for.

## What this gives up, on purpose

- Any of your devices can add or remove the others. Someone holding your unlocked phone can do what you can.
- A removed device keeps what it had already read, as a removed member does. It would need the server's help to read more.
- If a lost phone holds your passkey and someone can unlock it, they can sign in again. Removing a device offers to remove the passkey too.
- A password is as strong as you make it. Refuse short and common ones, offer to make one, and slow down guessing.
- A code goes from the device you use to the new one, never the other way. Having your phone scan a code shown by a new computer is handy for a Mac mini, but the same trick has been used to make people link a stranger's computer.
- Someone with one device and no passkey or password loses their place when they lose the device. A friend can invite them again.

## Proof that it is safe

- A removed device can't read, post, stream or invite anywhere, or read the new credentials, including on a stream that is already open.
- A used or expired code gets nobody in. Two devices racing for one code produce one device.
- The server's database holds no username, device name or list of someone's chats. Everything in a devices chat is sealed.
- After restoring a snapshot from before a removal, the removed device is shut out again by the first remaining device to return.
- Two devices changing the name, agents and read position at once end up the same, in any order, with one of them offline.
- An agent wakes once, on its own computer.

## Order of work

1. **Core.** Server, client and command: `devices`, `devices add`, `devices remove`, and signing in with a code read from standard input. Finished when `make scenario` runs one person on three devices.
2. **Apps.** Devices in Settings and **I already use Hilltop** on the welcome screen, on Mac and iPhone. Then the public TestFlight link.
3. **Passkeys, and a username and password.**

Work on the core starts after [files](files.md) lands, since both change the server's store.
