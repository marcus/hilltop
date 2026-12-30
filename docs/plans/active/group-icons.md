# Icons for groups, and icons made from words

A group can have a picture where its letters are now, and anyone in the group can change it. On Apple devices with Apple Intelligence, people can also describe a picture and have it made, for a group or for themselves. The maintainer asked for this on 30 December 2026.

## What it feels like

**A group.** On the group's page, press its tile. The same choices come up as for your own icon: **Choose Picture**, on a phone also **Take Photo**, and with Apple Intelligence **Create a Picture**. Below are the group's letters on each of the tile colors, which are the ones to go back to. Move and zoom, press **Use Picture**, and everyone in the group sees it wherever the tile is drawn. Nobody has to be asked. The last change holds.

**Yourself.** **Create a Picture** stands with **Choose Picture** and **Take Photo**, above the drawn icons.

**Create a Picture.** Write what it should show and press **Create**. Apple's Image Playground sheet opens with those words, makes a few and lets you change them. The one you pick comes back in its real shape, the circle for a person and the rounded square for a group. Use it, or make another. Each made in this visit stays there to choose from.

- **Your words go to Apple's sheet as you wrote them.** Hilltop doesn't check, change or refuse any. Apple decides what it makes, and says so in its own words.
- Hilltop adds one short hint of its own as a separate concept, so the result reads as an icon: one clear subject, so that it works small. Newer systems show it right after your words, so it reads on from them. It names no style, material or color. People can pick any style that Apple's sheet offers.
- Where Apple Intelligence isn't there or is off, the choice isn't either, and nothing explains why. That goes for older iPhones and Macs, and for Linux, Windows and Android.

Wordy does this already in `AvatarMakerView.swift` and `AvatarMaking.swift`. Take its flow and the stand-in it has for the simulator. Leave its house style, the lifting of the figure and the starter ideas.

## How a group's icon travels

A person's picture is on their seat's card, and goes when they leave. A group's icon belongs to the group, so it needs a place of its own.

- The group's first chat gets an **icon** on the server, beside `about`: a sealed note, signed by whoever set it, and the file it names. Any member may replace it. A chat by itself is a group too, so this covers both.
- The note says the picture's ID, key, size and fingerprint, as a card does, or which color the letters are on, or nothing for the usual color.
- The server keeps the file as long as the note names it, like those on cards, whoever leaves. It deletes it when the next note leaves it out and when the chat ends. Everyone who can read the chat can fetch it.
- It is read with the chat's other details, so someone who joins later has it too.
- Chat keys don't change yet. When they do, someone who has the icon seals it again.
- After a restore the files are gone. Whoever has the picture sends it again, and a newer choice stays.
- The file goes through the same code as profile pictures: `picture.Square`, `Blobs`, one copy per fingerprint, no expiry.
- `Health` says that the server keeps icons for groups. Without that, the one who chose it sees it, and it goes once the server can take it.

The letters stay the fallback: while it loads, in an invitation before someone has joined, and in versions from before this. A chosen color stays under a picture for that. Older versions ignore the icon, and must not be able to remove it.

The command has the same: `hilltop icon GROUP --group --picture FILE`, with a color, and with the letters to go back. Agents may use it, as they may rename a group.

## What we leave out

Icons for the single chats in a group, a line in the chat about who changed it, a history, permissions, limits on words, and making pictures anywhere but on the Apple device itself.

## Order of work

1. Server, client and command, tested with a real server, an older app and an older server.
2. Mac, iPhone and iPad, with **Create a Picture** for groups and people.
3. Linux, Windows and Android: choose a picture or a color.
4. The guides, **Next** in `CHANGES.md`, and pictures of all of it.

The server goes out before the apps.
