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
	"json":         true,
	"peek":         true,
	"wakes":        true,
	"once":         true,
	"remote":       true,
	"unsnooze":     true,
	"behind-proxy": true,
	"help":         true,
	"until-eof":    true,
	"local":        true,
	"wake-me":      true,
	"from-json":    true,
	"progress":     true,
	"also-to-chat": true,
}

var valueFlags = map[string]bool{
	"profile":     true,
	"as":          true,
	"name":        true,
	"icon":        true,
	"server":      true,
	"agent":       true,
	"limit":       true,
	"before":      true,
	"thread":      true,
	"to":          true,
	"reply":       true,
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
}

var commandSpecs = map[string]cmdSpec{
	"name": {
		help: `Usage: PROG name [NEW_NAME]

Show your name, usual icon and default server, or set your name in every chat
you are in and any you start or join later. An agent's name is the one it
joined or was brought with.`,
	},
	"server": {
		flags: []string{"data", "listen", "behind-proxy", "files-space"},
		help: `Usage:
  PROG server use URL
  PROG server run --data DIR [--listen 127.0.0.1:7460] [--behind-proxy] [--files-space 5GB]
  PROG server snapshot --data DIR
  PROG server check FILE
  PROG server restore --data DIR
  PROG server delete-files CHAT --data DIR

Choose the server for new chats, or run and maintain a server.
See PROG server SUBCOMMAND --help for one subcommand.`,
	},
	"server use": {
		help: `Usage: PROG server use URL

Choose the server where your new chats start.`,
	},
	"server run": {
		flags: []string{"data", "listen", "behind-proxy", "files-space"},
		help: `Usage: PROG server run --data DIR [--listen 127.0.0.1:7460] [--behind-proxy] [--files-space 5GB]

Run a Hilltop server storing encrypted data in DIR. --files-space limits total
file storage (0 disables files). Files are kept for 30 days.`,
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
		flags: []string{"name", "icon", "server"},
		help: `Usage: PROG start [TITLE] [--name NAME] [--icon ICON] [--server URL]

Open a new chat. You can name it later with rename.`,
	},
	"look": {
		help: `Usage: PROG look LINK

See who is inviting you, and to what. A LINK of - reads from standard input,
which keeps it out of the process list.`,
	},
	"join": {
		flags: []string{"name", "agent", "icon"},
		help: `Usage:
  PROG join LINK [--name NAME] [--icon ICON]
  PROG join LINK --agent NAME [--icon ICON]

Join a chat as a person, or as an agent on its own computer. A LINK of - reads
from standard input, which keeps it out of the process list.`,
	},
	"icon": {
		help: `Usage:
  PROG icon ICON
  PROG icon CHAT ICON [--as AGENT]

Set your usual icon across chats, or set the icon for one chat or agent.`,
	},
	"chats": {
		help: `Usage: PROG chats [--local] [--json]

List your chats with unread counts.`,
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
		flags: []string{"limit", "before", "thread"},
		help: `Usage: PROG messages CHAT [--limit N] [--before POS] [--thread ID] [--as AGENT]

Read messages in a chat, with thread reply counts. With --thread and the ID of
any message in it, read that whole thread.`,
	},
	"threads": {
		flags: []string{"limit"},
		help: `Usage: PROG threads CHAT [--limit N] [--as AGENT]

List threads in a chat, with unread threads first.`,
	},
	"send": {
		flags: []string{"file", "id", "reply", "also-to-chat", "from-json"},
		help: `Usage:
  PROG send CHAT TEXT [--file PATH]... [--as AGENT] [--id ID] [--reply ID [--also-to-chat]]
  PROG send CHAT --from-json [--as AGENT] [--reply ID [--also-to-chat]]

Send Markdown to a chat or thread. TEXT of - reads standard input.
  --file PATH     Attach a file or picture (up to 100 MB; repeatable).
  --id ID         Optional client-chosen message ID (32 hex digits).
  --reply ID      Answer a message in its thread.
  --also-to-chat  With --reply, show the reply in the chat too.
  --from-json     Read {"id":"…","text":"…","files":["PATH"]} from standard input.`,
	},
	"fetch": {
		flags: []string{"to", "preview", "progress"},
		help: `Usage: PROG fetch CHAT MESSAGE [FILE] [--to DIR] [--preview small|large] [--progress]

Download files carried by a message and print their paths. FILE is a file
number or name. --to saves a copy in DIR without overwriting existing files.
--preview writes a fresh copy of a picture safe to draw.`,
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

Keep a chat at the top of your list.`,
	},
	"unpin": {
		help: `Usage: PROG unpin CHAT

Stop pinning a chat.`,
	},
	"pause": {
		help: `Usage: PROG pause CHAT [--as AGENT]

Pause agents in the chat for everyone. Until resumed, only a mention by name
wakes an agent.`,
	},
	"resume": {
		help: `Usage: PROG resume CHAT [--as AGENT]

Resume agents in the chat.`,
	},
	"members": {
		help: `Usage: PROG members CHAT

List members, whose agent each agent is, and how far each has read.`,
	},
	"invite": {
		flags: []string{"history"},
		help: `Usage: PROG invite CHAT [--history now|all]

Create a one-use link (valid for 14 days) for one person or one agent on its
own computer. now shares messages from when they join; all shares history.`,
	},
	"links": {
		help: `Usage: PROG links CHAT

Show open invite links and finished links you made.`,
	},
	"revoke": {
		help: `Usage: PROG revoke CHAT LINK

Cancel an open invite link you made.`,
	},
	"rename": {
		help: `Usage: PROG rename CHAT TITLE

Change a chat's title.`,
	},
	"leave": {
		help: `Usage: PROG leave CHAT

Leave a chat. The conversation carries on without you.`,
	},
	"remove": {
		help: `Usage: PROG remove CHAT MEMBER

Remove a member from a chat. Only the longest-standing member can.`,
	},
	"forget": {
		help: `Usage: PROG forget CHAT

Delete your local copy of a chat you are no longer in.`,
	},
	"bring": {
		flags: []string{"agent", "icon"},
		help: `Usage: PROG bring CHAT --agent NAME [--icon ICON]

Add an agent on this computer to a chat.`,
	},
	"dismiss": {
		flags: []string{"agent"},
		help: `Usage: PROG dismiss CHAT --agent NAME

Remove an agent on this computer from a chat.`,
	},
	"prompt": {
		flags: []string{"remote"},
		help: `Usage: PROG prompt CHAT [--remote]

Print text to paste into an agent so it can join. --remote creates a one-use
link for an agent on another computer.`,
	},
	"wake": {
		flags: []string{"snooze", "until", "unsnooze"},
		help: `Usage: PROG wake CHAT [--as AGENT] [MODE] [--snooze DUR | --until RFC3339 | --unsnooze]

Show or change what wakes an agent (or notifies you without --as).
Modes: everything, people, threads, mentions, nothing.
  --snooze 30m              Hold wakes for a duration such as 30m or 2h.
  --until 2026-01-31T09:00:00Z  Hold wakes until a specific RFC3339 time.
  --unsnooze                End a snooze now.`,
	},
	"listen": {
		flags: []string{"wake-me", "wakes", "once", "timeout", "wake-delay", "until-eof"},
		help: `Usage:
  PROG listen --as AGENT --wakes [--once [--timeout DURATION]] [--wake-delay DURATION]
  PROG listen [--wake-me] [--until-eof]

Stream events as JSON lines, keeping the profile in sync with servers and
sending waiting files.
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
	if pos[0] == "server" && len(pos) > 1 {
		key = "server " + pos[1]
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
