package cli

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"

	"github.com/marcus/hilltop/internal/meet/client"
	"github.com/marcus/hilltop/internal/meet/server"
)

// A group from the command: what each command answers, in words and in JSON.
func TestGroupsFromTheCommand(t *testing.T) {
	db, err := server.Open(filepath.Join(t.TempDir(), "server"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	s, _ := server.New(db)
	h := httptest.NewServer(s.Handler())
	defer h.Close()
	home := t.TempDir()
	run := func(who string, args ...string) string {
		var out bytes.Buffer
		Run(context.Background(), "hilltop", append([]string{"--profile", filepath.Join(home, who)}, args...), strings.NewReader(""), &out, &out)
		return out.String()
	}
	says := func(want, who string, args ...string) {
		t.Helper()
		if got := run(who, args...); !strings.Contains(got, want) {
			t.Errorf("%s %q printed %q, not %q", who, args, got, want)
		}
	}
	as := func(v any, who string, args ...string) {
		t.Helper()
		if got := run(who, append(args, "--json")...); strings.Contains(got, `{"error"`) || json.Unmarshal([]byte(got), v) != nil {
			t.Fatalf("%s %q printed %s", who, args, got)
		}
	}
	run("robin", "server", "use", h.URL)
	run("robin", "start", "Tiny Kart", "--name", "Robin")
	run("robin", "bring", "Tiny Kart", "--agent", "Wren")
	for _, who := range []string{"Sam", "Lee"} {
		var l client.LinkView
		as(&l, "robin", "invite", "Tiny Kart")
		run(strings.ToLower(who), "join", l.URL, "--name", who)
	}
	says("No groups yet", "robin", "groups")

	var sound, with, ideas, v client.ChatView
	as(&sound, "robin", "start", "Sound", "--in", "Tiny Kart", "--with", "Sam")
	as(&with, "robin", "start", "--in", sound.Group, "--with", "Sam")
	as(&ideas, "robin", "start", "Track ideas", "--in", sound.ID, "--unlisted", "--with", "Sam", "--with=Lee")
	if !sound.Listed || len(sound.Members) != 2 || !with.Direct || with.Title != "Sam" || ideas.Listed || len(ideas.Members) != 3 {
		t.Errorf("%+v\n%+v\n%+v", sound, with, ideas)
	}
	says("Tiny Kart, a group: 4 members, 4 chats  (g", "robin", "groups")
	says("  Track ideas in Tiny Kart: 3 members", "robin", "group", ideas.ID)
	says("--with goes with --in CHAT", "robin", "start", "--with", "Sam")
	says("--name doesn't go with --in", "robin", "start", "Pits", "--in", "Tiny Kart", "--name", "Rob")

	// Lee looks inside a chat without being in it, and one word brings them in.
	run("robin", "send", "Sound", "An engine hum?", "--as", "Wren")
	says("Sound: Robin, Sam  (", "lee", "browse", "Tiny Kart")
	says("Sound in Tiny Kart: 3 members, open to you", "lee", "chat", "Sound")
	says("An engine hum?", "lee", "messages", "Sound")
	says("aren't in this chat", "lee", "read", "Sound")
	says("Sent.", "lee", "send", "Sound", "Louder, @everyone")
	says("Sound, you're in it: ", "lee", "browse", "Tiny Kart")
	// Sam's profile has not heard of any of it yet, and asks before it says so.
	says("Louder, @everyone", "sam", "messages", "Sound")

	// Robin's agent goes where Robin is, and others can take it along.
	says("Wren (here), in 2 chats  ", "robin", "agents")
	says("Track ideas in Tiny Kart: 4 members", "robin", "bring", "Track ideas", "Wren")
	says("You have no agent called Pip", "robin", "bring", "Track ideas", "Pip")
	run("sam", "start", "Pits", "--in", "Tiny Kart", "--unlisted")
	says("Wren can only be here together with Robin", "sam", "add", "Pits", "Wren")
	says("Pits in Tiny Kart: 3 members", "sam", "add", "Pits", "Wren", "Robin")
	says("Wren (Robin's agent), comes when its computer is on", "sam", "members", "Pits")
	says("Trailer in Tiny Kart: 1 member", "sam", "start", "Trailer", "--in", "Tiny Kart")
	says("Trailer in Tiny Kart: 2 members", "sam", "add", "Trailer", "Lee", "--history", "all")
	says("Trailer in Tiny Kart: 3 members", "robin", "enter", "Trailer")
	says(`Robin is inviting you to "Trailer", a chat in "Tiny Kart" on Hilltop, for people and agents.`, "robin", "prompt", "Trailer")
	says("(Robin, Wren, Sam and Lee are taken)", "robin", "prompt", "Trailer")
	says("Add them from the group", "robin", "invite", "Track ideas")

	// What works on a whole group answers with the group.
	var g client.GroupView
	for _, args := range [][]string{{"rename", "Tiny Kart", "Kart Racer"}, {"icon", "Kart Racer", "bird-3"}, {"icon", "Kart Racer", "--group", "--color", "teal"}, {"pin", "Kart Racer"}, {"unpin", sound.Group}, {"remove", "Kart Racer", "Sam"}} {
		g = client.GroupView{}
		as(&g, "robin", args...)
		if g.ID != sound.Group || g.Title != "Kart Racer" || len(g.Chats) != 6 || (args[0] == "pin") != (g.PinnedAt != 0) {
			t.Errorf("%q answered %+v", args, g)
		}
	}
	if g.Icon == nil || g.Icon.Color != "teal" {
		t.Errorf("the group's icon is %+v", g.Icon)
	}
	says("Usage: icon GROUP --group", "robin", "icon", "Kart Racer", "--group")
	says("go with icon GROUP --group", "robin", "icon", "Kart Racer", "--letters")
	if as(&v, "robin", "pin", "General"); v.Title != "General" || v.PinnedAt == 0 || len(g.Members) != 3 {
		t.Errorf("%+v, and the group has %+v", v, g.Members)
	}
	says("To leave it, leave the group", "robin", "leave", "General")
	says("still in this group", "lee", "forget", "Kart Racer")
	says("Kart Racer. You left this group.", "lee", "leave", "Kart Racer")
	says("Forgotten.", "lee", "forget", "Kart Racer")
	says("No chats yet", "lee", "chats")
}

// Asking someone you know into a new group takes their name and nothing else.
func TestInviteSomeoneYouKnowFromTheCommand(t *testing.T) {
	db, err := server.Open(filepath.Join(t.TempDir(), "server"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	s, _ := server.New(db)
	h := httptest.NewServer(s.Handler())
	defer h.Close()
	home := t.TempDir()
	run := func(v any, who string, args ...string) string {
		t.Helper()
		var out bytes.Buffer
		if v != nil {
			args = append(args, "--json")
		}
		Run(context.Background(), "hilltop", append([]string{"--profile", filepath.Join(home, who)}, args...), strings.NewReader(""), &out, &out)
		if v != nil && (strings.Contains(out.String(), `{"error"`) || json.Unmarshal(out.Bytes(), v) != nil) {
			t.Fatalf("%s %q printed %s", who, args, out.String())
		}
		return out.String()
	}
	run(nil, "sam", "server", "use", h.URL)
	run(nil, "sam", "start", "Tiny Kart", "--name", "Sam")
	for _, who := range []string{"Kit", "Lee"} {
		var l client.LinkView
		run(&l, "sam", "invite", "Tiny Kart")
		run(nil, strings.ToLower(who), "join", l.URL, "--name", who)
	}
	run(nil, "sam", "start", "Comic Reader")
	var sent client.SentInvitation
	run(&sent, "sam", "invite", "Comic Reader", "--to", "Kit")
	if got := run(nil, "sam", "links", "Comic Reader"); !strings.Contains(got, "sent to Kit") {
		t.Errorf("links printed %q", got)
	}
	var ms []client.Message
	run(nil, "kit", "sync")
	run(&ms, "kit", "messages", sent.Chat)
	i := ms[len(ms)-1].Invitation
	if sent.State != "sent" || i == nil || i.Title != "Comic Reader" {
		t.Fatalf("%+v\n%+v", sent, ms)
	}
	var v client.ChatView
	run(&v, "kit", "join", i.URL)
	if len(v.Members) != 2 || v.Title != "Comic Reader" {
		t.Errorf("joined %+v", v)
	}
	if got := run(nil, "sam", "invite", "Comic Reader", "--to", "Juniper"); !strings.Contains(got, "Send them a link.") {
		t.Errorf("a stranger: %q", got)
	}
}
