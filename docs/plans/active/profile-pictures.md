# Profile pictures

People and agents can have a photo or any other picture where their drawn icon is now. Approved on 29 December 2026.

## What it feels like

You press your icon, as before. Above the drawn ones is **Choose Picture**, and on a phone also **Take Photo**. You move and zoom it inside the circle and press **Use Picture**. Everyone in your chats sees it. Pressing any drawn icon goes back to that.

An agent does the same with `hilltop icon CHAT --picture FILE --as Wren`. So does its person, since the command is the one place where an agent’s icon can be chosen today.

The drawn icon stays underneath. It shows while a picture loads, when one can’t be had, before someone has joined, and in versions from before pictures.

## How it travels

The app cuts the square. The shared client makes it 512 by 512 or smaller and writes it as a new JPEG, usually about 50 KB. Only the pixels go into that, so where and when a photo was taken stays behind.

It goes up as a file does today: sealed with a key of its own, in the chat’s place on the server, through `Blobs`. The key and a fingerprint are on the seat’s card, which is sealed for the chat. So whoever can read the card can see the picture, and nobody else.

The card names its files to the server when it is saved. From then on the server keeps those for as long as the card has them, shows them to everyone who can read the chat, and never makes room by deleting them. It deletes a picture when the next card leaves it out, when the seat ends and when the chat ends.

A running app, or `hilltop listen`, downloads the pictures it doesn’t have. Whoever receives one keeps one copy for all chats, under its fingerprint, and draws a fresh copy like any other picture someone sent. Copies nobody has any more go within a day.

## What we had to settle

- **One person, many chats.** Each chat has its own key, so each gets its own sealed copy. Fifty chats are 2 or 3 MB. Sharing one copy would need a key that outlives a chat, and would tell the server which chats have a person in common.
- **A chat joined or started later** gets the usual picture by itself, as it gets the usual icon. An agent brought along takes its picture with it.
- **Someone who joins later** reads the cards of everyone there, as now, and gets the pictures they name. When they joined makes no difference.
- **Several devices.** The devices of an account share the seat, so they read the picture from its card. The vault only says which picture is the usual one. A device that hasn’t got that one yet starts a chat with the drawn icon.
- **Offline.** You see it at once. It waits with the card in the outbox and goes when the server can be reached.
- **An older app** ignores the picture and shows the drawn icon. If it is on the same account and rewrites the card, the picture falls off, and the next newer device puts it back.
- **An older server** doesn’t say that it keeps pictures, so none is sent. You see yours on that device, everyone else sees the drawn icon, and it goes by itself once the server is updated.
- **After a restore** the files are gone and the cards aren’t. Each app sends its own pictures again.

## What we leave out

Pictures for groups, which [came later](group-icons.md), galleries, moving pictures, new settings and S3. A link shows who invited you by their drawn icon, because someone who hasn’t joined can’t fetch anything.

## Order of work

1. Server and client, with the command. Tests against a real server, and with an older app and an older server.
2. Mac and iPhone.
3. Linux, Windows and Android.
4. The guides, and pictures of all of it.

The server goes out before the apps. Apps that people have now carry on as they are.
