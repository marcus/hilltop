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

func TestReplyingCommand(t *testing.T) {
	db, err := server.Open(filepath.Join(t.TempDir(), "server"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	s, _ := server.New(db)
	h := httptest.NewServer(s.Handler())
	defer h.Close()
	t.Setenv("HILLTOP_AS", "")
	dir := t.TempDir()
	run := func(who string, args ...string) (int, string) {
		var out bytes.Buffer
		code := Run(context.Background(), "hilltop", append([]string{"--profile", filepath.Join(dir, who)}, args...), strings.NewReader(""), &out, &out)
		return code, out.String()
	}
	get := func(v any, who string, args ...string) {
		t.Helper()
		if code, out := run(who, append(args, "--json")...); code != 0 || json.Unmarshal([]byte(out), v) != nil {
			t.Fatalf("%s %q: %s", who, args, out)
		}
	}
	// where is the thread each member is replying in, or "chat".
	where := func(ms []client.Member) string {
		var out []string
		for _, m := range ms {
			for _, r := range m.Replying {
				if r.Thread == "" {
					r.Thread = "chat"
				}
				out = append(out, m.Name+":"+r.Thread)
			}
		}
		return strings.Join(out, " ")
	}
	var chat client.ChatView
	var link client.LinkView
	var m client.Message
	run("sam", "server", "use", h.URL)
	get(&chat, "sam", "start", "Maps", "--name", "Sam")
	run("sam", "bring", "Maps", "--agent", "Finch")
	get(&m, "sam", "send", "Maps", "Which map first?")
	get(&link, "sam", "invite", "Maps", "--history", "all")
	get(&chat, "rover", "join", link.URL, "--agent", "Rover")

	for _, x := range []struct {
		code string
		args []string
	}{
		{"usage", []string{"replying"}},
		{"usage", []string{"replying", "Maps", m.ID}}, // it would show in the wrong place
		{"usage", []string{"replying", "Maps", "--as", "Finch", "--thread", m.ID, "--reply", m.ID}},
		{"usage", []string{"replying", "Maps", "--as", "Finch", "--also-to-chat"}},
		{"usage", []string{"replying", "Maps", "--as"}},
		{"no_agent", []string{"replying", "Maps", "--as", "Rover"}}, // someone else's
		{"no_chat", []string{"replying", "Elsewhere", "--as", "Finch"}},
		{"no_message", []string{"replying", "Maps", "--as", "Finch", "--reply", "feedface"}},
	} {
		if code, out := run("sam", append([]string{"--json"}, x.args...)...); code != 1 || !strings.Contains(out, `"code":"`+x.code+`"`) {
			t.Errorf("%q: %d %s, want %s", x.args, code, out, x.code)
		}
	}
	// It fails as send does.
	for _, who := range []string{"Rover", "Nobody"} {
		_, a := run("sam", "replying", "Maps", "--as", who)
		_, b := run("sam", "send", "Maps", "x", "--as", who)
		if a != b {
			t.Errorf("replying says %q and send says %q", a, b)
		}
	}

	var ms []client.Member
	see := func(want string) {
		t.Helper()
		ms = nil
		if get(&ms, "rover", "members", "Maps"); where(ms) != want {
			t.Fatalf("Rover sees %q, want %q", where(ms), want)
		}
	}
	see("")
	get(&chat, "sam", "replying", "Maps", "--as", "Finch")
	if where(chat.Members) != "Finch:chat" {
		t.Fatalf("the answer: %+v", chat)
	}
	see("Finch:chat")
	if _, out := run("rover", "members", "Maps"); !strings.Contains(out, "Finch (Sam's agent), read to 0, replying  seat") {
		t.Errorf("members prints %s", out)
	}
	run("sam", "send", "Maps", "Moss Hill", "--as", "Finch")
	see("")

	// --reply and --thread both name the thread.
	t.Setenv("HILLTOP_AS", "Finch")
	for _, flag := range []string{"--reply", "--thread"} {
		if code, out := run("sam", "replying", "Maps", flag, m.ID[:8]); code != 0 || !strings.Contains(out, "a reply is coming") {
			t.Fatalf("%s: %s", flag, out)
		}
		see("Finch:" + m.ID)
		run("sam", "send", "Maps", "For the jumps", "--reply", m.ID)
		see("")
	}
	t.Setenv("HILLTOP_AS", "")

	// An agent alone in its profile need not say who it is.
	run("rover", "replying", "Maps")
	get(&ms, "sam", "members", "Maps")
	if where(ms) != "Rover:chat" {
		t.Fatalf("Sam sees %q", where(ms))
	}
	if code, out := run("sam", "replying", "--help"); code != 0 || !strings.Contains(out, "Usage: hilltop replying CHAT [--as NAME] [--thread ID | --reply MESSAGE_ID]") {
		t.Errorf("help: %s", out)
	}

	run("rover", "send", "Maps", "Agreed")
	run("sam", "sync")
	// With --local or without a server it waits, and says so.
	queued := func(how string, args ...string) {
		t.Helper()
		const says = "Waiting to send. The others will see that a reply is coming if this reaches the server within 75 seconds.\n"
		if code, out := run("sam", append([]string{"replying", "Maps", "--as", "Finch"}, args...)...); code != 0 || out != says {
			t.Errorf("%s: %d %s", how, code, out)
		}
		if _, out := run("sam", "members", "Maps", "--local"); !strings.Contains(out, ", replying (waiting to send)  seat") {
			t.Errorf("%s: members prints %s", how, out)
		}
		_, out := run("sam", append([]string{"--json", "replying", "Maps", "--as", "Finch"}, args...)...)
		var v client.ChatView
		if json.Unmarshal([]byte(out), &v) != nil || where(v.Members) != "Finch:chat" || !strings.Contains(out, `,"pending":true}]`) {
			t.Errorf("%s: %s", how, out)
		}
	}
	queued("--local", "--local")
	see("")
	run("sam", "sync")
	see("Finch:chat")
	if _, out := run("sam", "chat", "Maps", "--json"); strings.Contains(out, `"pending":true`) {
		t.Errorf("still waiting once sent: %s", out)
	}
	h.Close()
	queued("offline")
}
