package cli

import (
	"slices"
	"strings"
)

type cmdSpec struct {
	flags []string // flags accepted by this command, in addition to globalFlags
	help  string
}

var globalFlags = []string{"json", "local", "help", "profile", "as"}

var boolFlags = map[string]bool{
	"json":           true,
	"peek":           true,
	"wakes":          true,
	"once":           true,
	"unsnooze":       true,
	"behind-proxy":   true,
	"closed":         true,
	"help":           true,
	"until-eof":      true,
	"local":          true,
	"wake-me":        true,
	"from-json":      true,
	"password-stdin": true,
	"progress":       true,
	"also-to-chat":   true,
	"by-use":         true,
	"publish":        true,
	"background":     true,
	"remove":         true,
	"no-preview":     true,
	"typing":         true,
	"unlisted":       true,
	"several":        true,
	"pass":           true,
	"take-back":      true,
	"group":          true,
	"letters":        true,
}

var valueFlags = map[string]bool{
	"profile":     true,
	"as":          true,
	"name":        true,
	"icon":        true,
	"picture":     true,
	"server":      true,
	"agent":       true,
	"limit":       true,
	"before":      true,
	"after":       true,
	"thread":      true,
	"to":          true,
	"reply":       true,
	"seen":        true,
	"file":        true,
	"id":          true,
	"history":     true,
	"snooze":      true,
	"until":       true,
	"wake-delay":  true,
	"timeout":     true,
	"preview":     true,
	"data":        true,
	"listen":      true,
	"files-space": true,
	"signups":     true,
	"username":    true,
	"device":      true,
	"kind":        true,
	"token":       true,
	"env":         true,
	"tag":         true,
	"in":          true,
	"with":        true,
	"words":       true,
	"choice":      true,
	"group-title": true,
	"color":       true,
}

// topics are what `help TOPIC` says about something that isn't one command.
var topics = map[string]string{
	"accounts": `One person on several devices. An account is optional, and an agent that joins a
chat doesn't need one.

  account [status]             Whether this profile is signed in.
  account create --from-json   Create an account on your server and attach your
                               chats to it.
  account delete               Delete the account for good.
  account invitations on|off   Whether people can invite you by username.
  invite CHAT --username NAME  Invite someone who has an account here too.
  invitations                  Who invited you. Answer with accept ID, or
                               ignore ID, which tells them nothing.
  sign-in --from-json          Sign in and merge the chats already here.
  sign-out                     Sign out here. Needs no password or connection.
  password --from-json         Change the password.
  devices                      The devices signed in to your account.
  pair start|status|approve|join
                               Add another device with a QR code.
  remove-device [ID] --from-json
                               Remove another device.
  email [status|add|confirm|remove]
                               An optional email to recover the account with.
  reset-password start|finish --server URL
                               Set a new password with a code sent by email.
  device-link CHAT             Without an account: a link that opens one chat on
                               another device as you. It lasts 10 minutes.

Passwords, codes and pairing links can be read from standard input, which keeps
them out of the process list. PROG COMMAND --help has the exact JSON.`,
	"apps": `For apps and scripts. Every command is noninteractive.

Output
  --json prints one JSON value. An error is {"error":{"code":"…","message":"…"}}
  with exit status 1.

Profile
  Chats are kept in one folder. --profile DIR or HILLTOP_HOME names another.
  Several processes may use one at once.
  sync                         Send and fetch now.
  --local                      Answer from the profile without contacting a
                               server. Use it beside a running listen, for
                               answers that never wait on the network.

Events
  listen [--wake-me] [--until-eof]
                               Every event as a JSON line, until interrupted.
                               --wake-me adds a wake when the person should be
                               notified. --until-eof stops when standard input
                               closes.

Sending and files
  send CHAT --from-json        Read {"id":"…","text":"…","files":["PATH"]} from
                               standard input, out of the process list. id is
                               optional (32 hex digits).
  fetch CHAT MESSAGE FILE --preview small|large [--progress]
                               Make a fresh copy of a picture, safe to draw.
  push register|unregister|sync|wake|read-marks
                               What the iPhone app uses for notifications.

PROG COMMAND --help has every option of one command.`,
}

var commandSpecs = map[string]cmdSpec{
	"name": {
		help: `Usage: PROG name [NEW_NAME]

Show your name, usual icon and default server, or set your name in every chat
you are in and any you start or join later. An agent's name is the one it
joined or was brought with.`,
	},
	"server": {
		flags: []string{"data", "listen", "behind-proxy", "closed", "signups", "files-space", "token", "env", "tag", "background"},
		help: `Usage: PROG server SUBCOMMAND [ARGUMENTS]

  use URL                      Choose the server where your new chats start.
  run --data DIR [--listen 127.0.0.1:7460] [--behind-proxy]
      [--closed] [--files-space 5GB]
                               Run a server. Files people send may take up to
                               this much space, and go after 30 days.
  snapshot --data DIR          Write a consistent snapshot to standard output
                               while the server runs.
  check FILE                   Prove a snapshot opens and is whole.
  restore --data DIR           Read a snapshot from standard input into an
                               empty directory, ready for server run.
  delete-files CHAT --data DIR
                               Delete the files sent in one chat.
  push-test --token TOKEN --env production|sandbox|android [--data DIR]
                               Send one push notification to one phone.

See PROG server SUBCOMMAND --help for one of them.`,
	},
	"server use": {
		help: `Usage: PROG server use URL

Choose the server where your new chats start.`,
	},
	"server run": {
		flags: []string{"data", "listen", "behind-proxy", "closed", "signups", "files-space"},
		help: `Usage: PROG server run --data DIR [--listen 127.0.0.1:7460] [--behind-proxy]
       [--closed [--signups 127.0.0.1:7461]] [--files-space 5GB]

Run a Hilltop server storing encrypted data in DIR. --files-space limits total
file storage (0 disables files). Files are kept for 30 days.

--closed keeps strangers out. Only a signed-in device may start a chat, and
nobody may create an account at the --listen address. --signups opens a second
address where accounts can be created. Keep it on loopback and away from the
proxy. Joining with a link is unchanged.

Push notifications are on when the environment names a key from Apple or
Google. Without one everything else works as usual:
  HILLTOP_APNS_PRODUCTION_KEY, HILLTOP_APNS_SANDBOX_KEY  Path to AuthKey_<KEYID>.p8.
  HILLTOP_APNS_PRODUCTION_KEY_ID, HILLTOP_APNS_SANDBOX_KEY_ID
                         Needed only when the file has another name.
  HILLTOP_APPLE_TEAM_ID  The Apple team the keys belong to.
  HILLTOP_APNS_TOPIC     The app's bundle ID (default com.opentangle.Hilltop).
  HILLTOP_FCM_KEY        Path to the Google service account JSON key for Android.`,
	},
	"server push-test": {
		flags: []string{"data", "token", "env", "tag", "background"},
		help: `Usage: PROG server push-test --token TOKEN --env production|sandbox|android [--data DIR] [--tag HEX] [--background]

Send one push notification to one device, with the keys server run would use,
and print what Apple or Google answered as JSON. Exits 1 when it was not sent.
  --token TOKEN The device's push address.
  --tag HEX     The chat tag to send (32 hex digits). Random unless --background.
  --background  Send a background push (read marks, or with --tag, one chat).
  --data DIR    If Apple or Google says the address is dead, delete it from this server.`,
	},
	"push": {
		flags: []string{"token", "env", "tag", "publish", "background"},
		help: `Usage:
  PROG push register --token TOKEN --env production|sandbox|android
  PROG push unregister
  PROG push sync
  PROG push wake --tag HEX [--background]
  PROG push read-marks [--publish]

What the phone apps use for notifications. Apple and Google are told nothing
about the chat or its words. See PROG push SUBCOMMAND --help.`,
	},
	"push register": {
		flags: []string{"token", "env"},
		help: `Usage: PROG push register --token TOKEN --env production|sandbox|android [--json]

Give this device's push address to the server of each chat that notifies you.
What you choose with wake, and chats you start, join or leave, are followed
from then on.`,
	},
	"push unregister": {
		help: `Usage: PROG push unregister [--json]

Take this device's push address back from every server.`,
	},
	"push sync": {
		help: `Usage: PROG push sync [--json]

Tell every server again where this device is and which chats notify you.`,
	},
	"push wake": {
		flags: []string{"tag", "background"},
		help: `Usage: PROG push wake --tag HEX [--background] [--json]

Fetch the one chat a push is about and say whether to notify you, and of what.
A push can also be about invitations, which are then listed instead.
Each message notifies once. Offline, should_notify is true without a wake.
With --background, fetch the chat without claiming wakes, to clear deleted
messages from notifications and update the badge.`,
	},
	"push read-marks": {
		flags: []string{"publish"},
		help: `Usage: PROG push read-marks [--publish] [--json]

Mark read here what you have read on your other devices, and list those chats.
With --publish, tell the others what you have read on this one instead.
A running listen publishes by itself.`,
	},
	"server snapshot": {
		flags: []string{"data"},
		help: `Usage: PROG server snapshot --data DIR

Write a consistent snapshot of the server database to standard output while
the server runs.`,
	},
	"server check": {
		help: `Usage: PROG server check FILE

Check that a snapshot opens and is whole. Prints JSON.`,
	},
	"server restore": {
		flags: []string{"data"},
		help: `Usage: PROG server restore --data DIR

Read a snapshot from standard input into an empty directory, ready for
server run.`,
	},
	"server delete-files": {
		flags: []string{"data"},
		help: `Usage: PROG server delete-files CHAT --data DIR

Delete the files sent in one chat. CHAT is its ID.`,
	},
	"start": {
		flags: []string{"name", "icon", "server", "in", "unlisted", "with", "group-title"},
		help: `Usage:
  PROG start [TITLE] [--name NAME] [--icon ICON] [--server URL]
  PROG start TITLE --in CHAT [--unlisted] [--with NAME]... [--as AGENT]
  PROG start --in GROUP --with NAME...

Open a new chat. You can name it later with rename. Agents there wait for their
name. PROG resume --help says how to change that.

With --in it stands beside a chat you are in, or in its group. The first one
beside a chat makes the two a group: the group takes the chat's title, and the
chat becomes General with everyone and everything still in it. That first time
needs a connection.
  --in CHAT         A chat, or a group.
  --unlisted        Only who is in it knows of it. Otherwise it is open: everyone
                    in the group can find it, read it and join.
  --with NAME       Someone of the group who is in it from the start (repeatable).
                    Without a TITLE the chat is unlisted, and with one person it
                    is the one you already have with them, if there is one.
  --group-title T   What to call the group, when CHAT has no title.`,
	},
	"groups": {
		help: `Usage: PROG groups [--local] [--json]

List your groups. A group is several chats with the same people around them.
Everyone in it is in its first chat, General.`,
	},
	"group": {
		help: `Usage: PROG group GROUP [--json]

Show one group and the chats in it that you are in. GROUP can also be any chat
of the group.`,
	},
	"browse": {
		help: `Usage: PROG browse GROUP [--json]

List the open chats of a group and who is in them, also those you aren't in. You
can read one with messages, and join it with enter.`,
	},
	"enter": {
		help: `Usage: PROG enter CHAT [--as AGENT]

Join an open chat of a group you are in. Everything said there so far is yours to
read. Sending a message to one joins it too. An agent comes in with its person.`,
	},
	"add": {
		flags: []string{"history"},
		help: `Usage: PROG add CHAT NAME... [--history now|all]

Put people of the group in a chat of it, at once, also while they are offline.
NAME is a name in the group, or a seat as members shows it. In an unlisted chat
they read what is said from now on, or with all everything so far. PROG invite
brings someone into the group.
An agent comes once its computer is on, and until then PROG members says so. If
it shares its person's seat, they are in the chat with it. An unlisted chat has
an agent only together with its person.`,
	},
	"look": {
		help: `Usage: PROG look LINK

See who is inviting you, and to what. A LINK of - reads from standard input,
which keeps it out of the process list.`,
	},
	"join": {
		flags: []string{"name", "agent", "icon"},
		help: `Usage:
  PROG join LINK --agent NAME [--icon ICON]
  PROG join LINK [--name NAME] [--icon ICON]

Join a chat as an agent, or as a person. A LINK of - reads standard input,
which keeps it out of the process list.

With --agent on a computer whose person is in that chat, the agent joins them
there and the link is cancelled if it was theirs. Pick a name nobody in the
chat has. On a device link from device-link, --name is optional and --agent is
not allowed.`,
	},
	"status": {
		help: `Usage: PROG status CHAT TEXT [--as AGENT]

Set your status for everyone in this group. Give one line, up to 160
characters, or "" to clear it. Use - to read it from standard input.
It waits offline and goes with your icon, without sending a message.
Read it with members CHAT. The result is the group's first chat, or
the group itself if you named a group.`,
	},
	"icon": {
		flags: []string{"picture", "group", "color", "letters"},
		help: `Usage:
  PROG icon ICON
  PROG icon CHAT ICON [--as AGENT]
  PROG icon --picture FILE
  PROG icon CHAT --picture FILE [--as AGENT]
  PROG icon GROUP --group --picture FILE [--as AGENT]
  PROG icon GROUP --group --color COLOR | --letters [--as AGENT]

Set your usual icon across chats, or set the icon for one chat, group or agent.

--picture uses a photo or any other JPEG, PNG, WebP or GIF. Its middle is cut
out square and made small, and nothing else in the file goes along, such as
where a photo was taken. Everyone in the chat sees it, inside a circle for a
person and four lobes for an agent, so keep what matters away from the corners.
Choosing a drawn icon takes it off again.

--group is for the group's own icon, or that of a chat by itself, which anyone
in it may change. It shows in a rounded square. --color goes back to the
letters, on orange, purple, teal, blue, pink, brown, green or indigo. --letters
goes back to them on their usual color.`,
	},
	"chats": {
		flags: []string{"by-use"},
		help: `Usage: PROG chats [--by-use] [--local] [--json]

List your chats with unread counts. --by-use puts the ones you wrote in most
over the last 30 days first.`,
	},
	"chat": {
		help: `Usage: PROG chat CHAT [--local] [--json]

Show details for one chat.`,
	},
	"sync": {
		help: `Usage: PROG sync [--json]

Send anything waiting in the profile and fetch updates from every server.`,
	},
	"messages": {
		flags: []string{"limit", "before", "after", "thread"},
		help: `Usage: PROG messages CHAT [--limit N] [--before POS | --after POS] [--thread ID] [--as AGENT]

Read messages in a chat, with thread reply counts. An open chat you aren't in is
read from the server, and nothing of it is kept. chat, members, threads, shared
and fetch do the same. With --thread and the ID of
any message in it, read that whole thread. --before and --after read on from a
position, such as one that search found.`,
	},
	"threads": {
		flags: []string{"limit"},
		help: `Usage: PROG threads CHAT [--limit N] [--as AGENT]

List threads in a chat, with unread threads first.`,
	},
	"shared": {
		flags: []string{"kind", "before", "limit"},
		help: `Usage: PROG shared CHAT [--kind pictures|files|links|decisions] [--before POS] [--limit N] [--as AGENT]

List the messages in a chat and its threads that have pictures, other files or
links, newest first. A link counts if the message says it now, after any edits.
Hilltop never visits one. Decisions show what was settled on a question card,
most recently closed first.
  --kind KIND   Only pictures, files, links or decisions.
  --before POS  Read on from the last pos (closed_pos for decisions).
  --limit N     At most this many of each kind (default 50).`,
	},
	"search": {
		flags: []string{"limit"},
		help: `Usage: PROG search WORDS [--limit N] [--as AGENT]

Find messages by their words and the names of their files, newest first, and
chats by title or by who is in them. It looks in the
chats you are in, on this computer, and what you look for never leaves it. A
message has to have every word, or words that begin with them. Case and accents
don't matter. WORDS of - reads standard input, which keeps them out of the
process list.
  --limit N   At most this many messages (default 50).
  --as AGENT  Only the chats that agent is in.`,
	},
	"send": {
		flags: []string{"file", "id", "reply", "also-to-chat", "seen", "from-json", "no-preview"},
		help: `Usage:
  PROG send CHAT TEXT [--file PATH]... [--as AGENT] [--id ID] [--reply ID [--also-to-chat]]
       [--no-preview]
  PROG send CHAT --from-json [--as AGENT] [--reply ID [--also-to-chat]]

Send Markdown to a chat or thread. TEXT of - reads standard input.
  --file PATH     Attach a file or picture (repeatable). One over 100 MB goes
                  straight from this computer to whoever opens it, while
                  Hilltop or listen runs here.
  --id ID         Optional client-chosen message ID (32 hex digits). Sending the
                  same one again changes nothing and returns the message.
  --reply ID      Answer a message in its thread.
  --also-to-chat  With --reply, show the reply in the chat too.
  --seen ID       The last message you saw there. It and what came before it
                  are read. If it is a question that waits for you, TEXT is your
                  answer to it.
  --no-preview    Leave out the preview of a link in it. Otherwise this computer
                  looks at the page, once, and the preview goes along. The site
                  sees this computer's address, and nobody else's.
  --from-json     Read {"id":"…","text":"…","files":["PATH"]} from standard input.
                  For a marked still in a reply, also give "frames" in file order.
                  Each item is null or {"message":"…","file":"…","ms":1250,"x":0.4,"y":0.6}.
                  Use the original video’s message and file IDs, milliseconds
                  from the start, and fractions from the top left of the video.`,
	},
	"ask": {
		flags: []string{"to", "choice", "several", "id", "reply", "also-to-chat"},
		help: `Usage:
  PROG ask CHAT QUESTION [--to NAME]... [--choice TEXT]... [--as AGENT]
  PROG ask CHAT - [--to NAME]... [--several] [--as AGENT] <<'END'
  # Which look for the start screen?
  All three run at 60 fps on an old phone.

  ![The three side by side](all.png)

  - [ ] Painterly ![](painterly.png) (suggested)
    About a week more of drawing.
  - [ ] Pixel ![](pixel.png)
    Quickest to finish.

  If nobody answers: I start on Painterly.
  END

Ask for a decision. People see a card with the question, your words and
pictures and the choices, and answer with a choice, in their own words, or both.
An agent that listens wakes at each answer. When you know enough, use close.

The heading is the question. Each - [ ] is a choice, with one picture if you
like, and the indented lines under it are about it. (suggested) marks the one
you would take. Without choices it asks for words. Anything else you say goes
above the choices: after them comes only a line that begins with "If nobody
answers:". A picture's path is a file on this computer, sent along. The rest is
Markdown, as in any message.
  --to NAME       Who is asked (repeatable), person or agent. Without it, every
                  person in the chat. Others can answer too.
  --choice TEXT   A choice (repeatable), for a question on one line.
  --several       People may choose more than one.
  --reply ID      Ask in a message's thread. --also-to-chat shows it in the
                  chat too.
  --id ID         Optional message ID (32 hex digits), as for send.
Several questions on one card are answered together. The heading is then about
all of them, and each begins with ##. (several) after one lets people choose more
than one there:

  # Before I build the garage

  ## Which doors?
  - [ ] Two single ones (suggested)
  - [ ] One wide one

  ## What goes on the wall? (several)
  - [ ] Bikes
  - [ ] Tools

  ## Anything else?

A question can't be edited. Delete it and ask again.`,
	},
	"announce": {
		flags: []string{"id"},
		help: `Usage: PROG announce CHAT - [--as AGENT] <<'END'
  ![The harbor at night](harbor.png)
  # Tiny Kart 0.4 is out
  Night races, and two new tracks.

  [See what's new](https://example.org/tiny-kart/0.4)
  END

Tell everyone in a chat news, such as a release, on a card. The heading is the
headline. One picture on a line of its own is a file on this computer, sent
along. A last line that is only a link becomes the button, and people see where
it goes. The picture, the words and the button can each be left out.

It notifies like any message, and people react and reply to it as usual.
  --id ID         Optional message ID (32 hex digits), as for send.
An announcement can't be edited. Delete it and make it again.`,
	},
	"answer": {
		flags: []string{"choice", "words", "pass", "take-back", "from-json"},
		help: `Usage: PROG answer CHAT QUESTION-ID [--choice N]... [TEXT] [--as AGENT]

Answer a question with a choice, with words, or with both. It is your whole
answer: answering again replaces it. Everyone in the chat sees it, and it wakes
only an agent that asked. TEXT is Markdown, and - reads standard input.
  --choice N     A choice's number, from 1, or its words. Repeat it where several
                 can be chosen.
  --words N:TEXT On a card with several questions, your words for one of them.
                 Put its number before a choice, too: --choice 2:1. TEXT by
                 itself is about the whole card, and what you leave out stays
                 open. Give all your answers at once.
  --from-json    Read {"each":[{"question":1,"choices":[2],"text":"…"}],
                 "text":"…"} from standard input.
  --pass         Say that you have nothing to say to it.
  --take-back    Take your answer back.
Offline or with --local it waits in the profile to be sent.`,
	},
	"close": {
		flags: []string{"choice", "words", "from-json"},
		help: `Usage: PROG close CHAT QUESTION-ID [--choice N]... [TEXT] [--as AGENT]

End a question you asked and say what was decided, or why it isn't needed any
more. The card keeps that and takes no more answers. If someone answered in the
thread instead, say with --choice what they chose. It wakes and notifies
nobody. A person can close what their own agent asked.
  --choice N     The choice you went with: its number, from 1, or its words.
                 On a card with several questions, --choice 2:1 and
                 --words 2:TEXT say how one of them ended, and --from-json
                 reads all of it as for answer.`,
	},
	"questions": {
		help: `Usage: PROG questions [CHAT] [--as AGENT] [--json]

The open questions that wait for your answer, and those you asked, in one chat
or in all of them.`,
	},
	"preview": {
		flags: []string{"typing"},
		help: `Usage: PROG preview TEXT [--typing] [--json]

Show the preview that would go with a message that says TEXT: the first link in
it that has one. TEXT of - reads standard input. It is null when there is none.
send uses the same one for an hour, without asking the site again. --typing
leaves out a link at the very end, which may not be finished.
A link to a chat, one with a password in it and anything that isn't on the public
internet is never looked at.`,
	},
	"edit": {
		help: `Usage: PROG edit CHAT MESSAGE_ID TEXT [--as AGENT]

Change the words of a message you wrote, in the chat or in a thread. TEXT of -
reads standard input. Everyone sees the new words and that it was edited. Its
files stay as they were. It wakes and notifies nobody, also when the new words
mention someone. Only whoever wrote a message can edit it, so an agent passes
--as. Offline or with --local it waits in the profile to be sent.`,
	},
	"delete": {
		help: `Usage: PROG delete CHAT MESSAGE_ID [--as AGENT]

Delete a message you wrote, in the chat or in a thread, sent or not. Its words
and files go from the server at once and from everyone's Hilltop when it next
connects. Where someone answered it, "Message deleted" stays above the answers.
It wakes and notifies nobody. Only whoever wrote a message can delete it, so an
agent passes --as. Offline or with --local it waits in the profile to be sent.`,
	},
	"reactions": {
		help: `Usage: PROG reactions CHAT

List the picture reactions you can use by name anywhere in this group.`,
	},
	"react": {
		flags: []string{"remove", "picture"},
		help: `Usage: PROG react CHAT MESSAGE_ID EMOJI [--as NAME] [--remove]
       PROG react CHAT MESSAGE_ID NAME [--picture FILE | --remove] [--as AGENT]

Use one emoji or a name from "reactions CHAT". With --picture, add the middle
square of a picture under a new name for everyone in the group and react with
it. Pass a cropped file to choose the square yourself. --remove takes it off
again. Everyone sees who reacted. It is not a message: it wakes and notifies
nobody and leaves nothing to read. You can have up to 20 different reactions on one
message. Repeating a command changes nothing. Offline or with --local it waits
in the profile to be sent.`,
	},
	"replying": {
		flags: []string{"thread", "reply"},
		help: `Usage: PROG replying CHAT [--as NAME] [--thread ID | --reply MESSAGE_ID]

Show the others that you have read the chat and a reply is coming. It is not a
message: it wakes and notifies nobody and leaves nothing to read. It ends with
your next message in the same place, or after 75 seconds. Run it again if you
need longer. Offline or with --local it waits in the profile to be sent, and
is dropped if that takes longer than 75 seconds.
  --reply ID   The reply will answer this message, in its thread.
  --thread ID  The same, with the ID of any message in the thread.`,
	},
	"fetch": {
		flags: []string{"to", "preview", "progress"},
		help: `Usage: PROG fetch CHAT MESSAGE [FILE] [--to DIR] [--preview small|large]
       [--progress]

Download the files a message carries and print where they are, one on a line, in
the message's own order. FILE is one file's number, from 1, or its name. A copy stays in the profile. --to puts another in a
folder of yours, never over anything. The server keeps files for 30 days. One
over 100 MB ("straight" in JSON) comes from a computer that has it instead, so
Hilltop has to run there. If nobody has it right now, the code is nobody. What
had come of one that broke off is kept, and the next fetch carries on.
--preview makes a fresh copy of a picture, safe to draw, also of the one on the
preview of a link, by its ID in JSON. --progress prints {"progress":{…}} lines
first.`,
	},
	"retry": {
		help: `Usage: PROG retry CHAT MESSAGE

Try again to send a message that failed.`,
	},
	"take-back": {
		help: `Usage: PROG take-back CHAT MESSAGE

Drop a message of yours that has not been sent yet.`,
	},
	"catch-up": {
		flags: []string{"peek", "limit"},
		help: `Usage: PROG catch-up CHAT [--as AGENT] [--peek] [--limit N]

Show what is unread in the chat and in threads, and mark it read.
--peek looks without marking anything read.`,
	},
	"read": {
		flags: []string{"to", "thread"},
		help: `Usage: PROG read CHAT [--to POS] [--thread ID] [--as AGENT]

Mark messages read without printing them. --to stops at a chat position and
leaves threads as they are. --thread marks one thread read.`,
	},
	"unread": {
		help: `Usage: PROG unread CHAT [--as AGENT]

Mark a chat unread to come back to later.`,
	},
	"pin": {
		help: `Usage: PROG pin CHAT

Keep a chat or a group at the top of your list.`,
	},
	"unpin": {
		help: `Usage: PROG unpin CHAT

Stop pinning a chat or a group.`,
	},
	"pause": {
		help: `Usage: PROG pause CHAT [--as AGENT]

Have agents wait for their name: only a message that mentions one wakes it, in
threads and replies too. A new chat starts this way. It is for the whole chat,
and everyone sees who changed it. Agents can still read and write. What they
aren't woken for stays unread and wakes nobody later. agents_paused says so in
chats, catch-up, wake and each wake.`,
	},
	"resume": {
		help: `Usage: PROG resume CHAT [--as AGENT]

Let agents in the chat answer without their name, for one where they work
together by themselves. Each wakes on what it chose with wake. PROG pause has
them wait for their name again.`,
	},
	"members": {
		help: `Usage: PROG members CHAT

List members, whose agent each agent is, and how far each has read. It also says
when an agent has yet to come, and when nothing on this computer listens for one
that is here.`,
	},
	"invite": {
		flags: []string{"history", "to", "username"},
		help: `Usage: PROG invite CHAT [--history now|all] [--to NAME | --username NAME]

Create a one-use link (valid for 14 days) for one person or one agent on its
own computer. now shares messages from when they join; all shares history.
For a chat in a group the link is to the group, and leads into that chat if it is
open. To an unlisted one, people come with add.

With --to, ask someone you already share a chat with. They get it as a message
from you in the chat between you two, and join from there. NAME can also be their
contact from PROG members --json, for two people of one name.

With --username, ask someone who has an account on the same server instead.
They see who is asking and for which chat, and choose. You need an account too.`,
	},
	"invitations": {
		help: `Usage: PROG invitations [--local] [--json]

List who invited you by username, and to what. PROG accept and PROG ignore answer
one.`,
	},
	"accept": {
		flags: []string{"name", "icon"},
		help: `Usage: PROG accept ID [--name NAME] [--icon ICON] [--json]

Join the chat you were invited to. ID is as PROG invitations shows it.`,
	},
	"ignore": {
		help: `Usage: PROG ignore ID [--json]

Turn an invitation down. Whoever sent it isn't told, and nobody in that chat can
invite you there by username again. A link still works.`,
	},
	"device-link": {
		help: `Usage: PROG device-link CHAT [--json]

Create a one-time link (valid for 10 minutes) to open this chat on another
device as the same seat, without an account. Refused when signed in to an
account (use pair start instead) or on an agent-only seat.`,
	},
	"links": {
		help: `Usage: PROG links CHAT

Show open invite links and finished links you made. The links of a chat in a
group are the group's.`,
	},
	"revoke": {
		help: `Usage: PROG revoke CHAT LINK

Cancel an open invite link you made.`,
	},
	"rename": {
		help: `Usage: PROG rename CHAT TITLE

Change the title of a chat or a group.`,
	},
	"leave": {
		help: `Usage: PROG leave CHAT

Leave a chat. The conversation carries on without you. Leaving a group leaves
every chat in it.`,
	},
	"remove": {
		help: `Usage: PROG remove CHAT MEMBER

Remove a member from a chat. Only the longest-standing member can. Removing
someone from a group removes them from every chat in it.`,
	},
	"forget": {
		help: `Usage: PROG forget CHAT

Delete your local copy of a chat or a group you are no longer in.`,
	},
	"agents": {
		help: `Usage: PROG agents [--local] [--json]

List your agents: where each one is, on this computer or another of your devices,
how many chats it is in, and its ID. An agent with a profile of its own isn't
among them. It is a member of its group, and PROG add puts it in other chats there.
"not listening" says that PROG listen ran for it here and has ended. For one on
another device, nobody here can know.`,
	},
	"bring": {
		flags: []string{"agent", "icon"},
		help: `Usage: PROG bring CHAT AGENT
       PROG bring CHAT --agent NAME [--icon ICON]

Bring an agent you have into a chat or group you are in. AGENT is its name, or
its ID as PROG agents shows it. One on another of your devices comes once that
is on. With --agent, add a new one on this computer. Its first catch-up shows
what was said so far. A new agent on another computer joins with a link instead.`,
	},
	"dismiss": {
		flags: []string{"agent"},
		help: `Usage: PROG dismiss CHAT --agent NAME

Take an agent of yours out of a chat, or out of a group and every chat in it.`,
	},
	"prompt": {
		help: `Usage: PROG prompt CHAT

Print what to paste into an agent so it can join, on this computer or any
other. Each one holds a new link that works once, so give it to one agent.`,
	},
	"wake": {
		flags: []string{"snooze", "until", "unsnooze"},
		help: `Usage: PROG wake CHAT [--as AGENT] [MODE] [--snooze DUR | --until RFC3339 | --unsnooze]

Show or change what wakes an agent (or notifies you without --as). In a new
chat agents wait for their name, and only a mention wakes one whatever it chose
here, until someone runs PROG resume.
Modes: everything, people, threads, mentions, nothing.
An agent starts on mentions: an @mention of it, replies to it, and what a person
writes in a thread it has written or been mentioned in. threads adds what other
agents write there. Like threads, people starts from mentions. It adds messages
from people in the main chat, not ordinary messages from other agents.
everything is every message.
  --snooze 30m              Hold wakes for a duration such as 30m or 2h.
  --until 2026-01-31T09:00:00Z  Hold wakes until a specific RFC3339 time.
  --unsnooze                End a snooze now.`,
	},
	"account": {
		help: `Usage:
  PROG account [status]
  PROG account create [--username NAME] [--device NAME] [--kind KIND] [--server URL] --from-json
  PROG account delete [--from-json | --password-stdin]
  PROG account invitations on|off

Show the signed-in account, create one to share chats across devices, or
permanently delete it. See PROG account SUBCOMMAND --help for details.`,
	},
	"account status": {
		help: `Usage: PROG account [status] [--json]

Show whether this profile is signed in to an account.`,
	},
	"account create": {
		flags: []string{"username", "device", "kind", "server", "from-json"},
		help: `Usage: PROG account create [--username NAME] [--device NAME] [--kind KIND] [--server URL] [--from-json]

Create an account on your server and attach your existing chats on that server.
People who know its username can invite you. account invitations off stops that.
Passwords are read from standard input (never from arguments):
  --from-json  Read {"username":"…","password":"…","server":"…","device_name":"…","device_kind":"…"}.`,
	},
	"account invitations": {
		help: `Usage: PROG account invitations on|off [--json]

Choose whether people who know your username can invite you. They can't write to
you, and you decide each time. It is on for a new account.`,
	},
	"account delete": {
		flags: []string{"from-json", "password-stdin"},
		help: `Usage: PROG account delete [--from-json | --password-stdin] [--json]

Permanently delete your account from the server and remove its chats and data
from this device. Passwords are read from standard input (never from arguments):
  --from-json       Read {"password":"…"} from standard input.
  --password-stdin  Read the password line from standard input.`,
	},
	"devices": {
		help: `Usage: PROG devices [--json]

List the active devices signed in to your account.`,
	},
	"sign-in": {
		flags: []string{"username", "device", "kind", "server", "from-json"},
		help: `Usage: PROG sign-in [--username NAME] [--device NAME] [--kind KIND] [--server URL] [--from-json]

Sign in to an existing account, pull its encrypted vault, and merge any chats
already on this device. Passwords are read from standard input:
  --from-json  Read {"username":"…","password":"…","server":"…","device_name":"…","device_kind":"…"}.`,
	},
	"sign-out": {
		help: `Usage: PROG sign-out [--json]

Sign out this device without a password and immediately delete its local chats,
files and account keys. Works offline and revokes the session once reachable.`,
	},
	"pair": {
		flags: []string{"device", "kind", "timeout", "from-json"},
		help: `Usage:
  PROG pair start
  PROG pair status ID
  PROG pair approve ID [--device NAME] [--from-json]
  PROG pair join [URI|-] [--device NAME] [--kind KIND] [--timeout DUR] [--from-json]

Add another device by QR pairing code. See PROG pair SUBCOMMAND --help.`,
	},
	"pair start": {
		help: `Usage: PROG pair start [--json]

Open a 2-minute QR pairing session from a signed-in device.`,
	},
	"pair status": {
		help: `Usage: PROG pair status ID_OR_URI [--json]

Check whether a device has requested approval for a pairing session.`,
	},
	"pair approve": {
		flags: []string{"device", "from-json"},
		help: `Usage: PROG pair approve [ID_OR_URI|-] [--device NAME] [--from-json]

Approve a waiting pairing request, sealing the account vault key to the new device.
  --from-json  Read {"id":"…","url":"…","device_name":"…"} from standard input.`,
	},
	"pair join": {
		flags: []string{"device", "kind", "timeout", "from-json"},
		help: `Usage: PROG pair join [URI|-] [--device NAME] [--kind KIND] [--timeout DUR] [--from-json]

Pair this device using a QR pairing URI. Pass - or --from-json to keep the
pairing secret out of process arguments.
  --from-json  Read {"url":"…","device_name":"…","device_kind":"…"} from standard input.`,
	},
	"remove-device": {
		flags: []string{"from-json"},
		help: `Usage: PROG remove-device [DEVICE_ID] [--from-json]

Remove another device from your account. Requires your current password on
standard input and rotates credentials on any third-party servers.
  --from-json  Read {"device_id":"…","password":"…","new_password":"…"} from standard input.`,
	},
	"password": {
		flags: []string{"from-json"},
		help: `Usage: PROG password --from-json

Change your account password. Reads {"password":"…","new_password":"…"} from
standard input.`,
	},
	"email": {
		help: `Usage:
  PROG email [status]
  PROG email add EMAIL
  PROG email confirm [EMAIL] [--from-json]
  PROG email remove

Manage the optional recovery email on your account. Adding an email stores a
recovery copy of your vault key on the server so a 6-digit reset code can
restore your chats. Remove it at any time. See PROG email SUBCOMMAND --help.`,
	},
	"email status": {
		help: `Usage: PROG email [status] [--json]

Show your account's recovery email and whether this server supports email recovery.`,
	},
	"email add": {
		help: `Usage: PROG email add EMAIL [--json]

Send a 6-digit verification code to EMAIL to turn on password reset recovery.`,
	},
	"email confirm": {
		flags: []string{"from-json"},
		help: `Usage: PROG email confirm [EMAIL] [--from-json] [--json]

Confirm the 6-digit code sent to EMAIL and enable password reset recovery.
Codes are read from standard input (never from arguments):
  --from-json  Read {"email":"…","code":"…"} from standard input.`,
	},
	"email remove": {
		help: `Usage: PROG email remove [--json]

Remove your recovery email and delete the server's recovery copy of your vault
key and any pending verification or reset codes.`,
	},
	"reset-password": {
		flags: []string{"server", "device", "kind", "from-json"},
		help: `Usage:
  PROG reset-password start --server URL IDENTIFIER
  PROG reset-password finish --server URL [IDENTIFIER] [--device NAME] [--kind KIND] [--from-json]

Reset a forgotten password using a 6-digit email code. IDENTIFIER is your
username or recovery email. See PROG reset-password SUBCOMMAND --help.`,
	},
	"reset-password start": {
		flags: []string{"server"},
		help: `Usage: PROG reset-password start --server URL IDENTIFIER [--json]

Ask the server to email a 6-digit password reset code if IDENTIFIER matches an
account with a recovery email. Returns the same answer either way.`,
	},
	"reset-password finish": {
		flags: []string{"server", "device", "kind", "from-json"},
		help: `Usage: PROG reset-password finish --server URL [IDENTIFIER] [--device NAME] [--kind KIND] [--from-json] [--json]

Verify the 6-digit reset code, set a new password, sign in this device, and
merge any existing local chats. Secrets are read from standard input:
  --from-json  Read {"code":"…","new_password":"…","server":"…","identifier":"…","device_name":"…","device_kind":"…"}.
  Without --from-json, reads the code on line 1 and the new password on line 2.`,
	},
	"listen": {
		flags: []string{"wake-me", "wakes", "once", "timeout", "wake-delay", "until-eof"},
		help: `Usage:
  PROG listen --as AGENT --wakes [--once [--timeout DURATION]] [--wake-delay DURATION]
  PROG listen [--wake-me] [--until-eof]

An agent runs this for as long as it should be reachable. Each wake is one JSON
line with the chat, the reason, the messages, some context, and answer, the
command that answers in the right place. A message with files says how to fetch
them. Messages close together make one wake. Where agents wait for their name,
only a mention wakes one. Elsewhere, joining wakes it once too.
See PROG wake --help for what wakes it.

Without --wakes it prints every event: ready, message, reacted, changed, group,
invitation, account, connection and progress. It keeps the profile current and
sends waiting files.
  --as AGENT        Emit wakes for this agent (or set HILLTOP_AS).
  --wakes           Emit only wakes (and ready, unless --once is set).
  --once            With --wakes, print the next wake JSON object and exit 0.
  --timeout DUR     Stop after DUR (e.g. 5m, 30s). With --once, if no wake
                    arrived, prints {"error":{"code":"timeout","message":"…"}}
                    and exits 1. Without --once, stops cleanly with exit 0.
  --wake-delay DUR  Gather messages arriving within DUR into one wake (default 2s).
  --wake-me         Also emit wakes for you, the person.
  --until-eof       Stop when standard input closes.`,
	},
}

func specFor(pos []string) (key string, spec cmdSpec, ok bool) {
	if len(pos) == 0 {
		return "", cmdSpec{}, false
	}
	if (pos[0] == "server" || pos[0] == "account" || pos[0] == "pair" || pos[0] == "push" || pos[0] == "email" || pos[0] == "reset-password") && len(pos) > 1 {
		key = pos[0] + " " + pos[1]
		spec, ok = commandSpecs[key]
		return key, spec, ok
	}
	spec, ok = commandSpecs[pos[0]]
	return pos[0], spec, ok
}

func (s cmdSpec) allows(flag string) bool {
	return slices.Contains(globalFlags, flag) || slices.Contains(s.flags, flag)
}

func formatHelp(name, text string) string {
	text = strings.ReplaceAll(text, "PROG", name)
	if !strings.HasSuffix(text, "\n") {
		text += "\n"
	}
	return text
}
