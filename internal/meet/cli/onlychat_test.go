package cli

import (
	"encoding/json"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"

	"github.com/marcus/hilltop/internal/meet/client"
	"github.com/marcus/hilltop/internal/meet/server"
)

// Someone who can only chat, from the command: in words and in JSON.
func TestOnlyChatFromTheCommand(t *testing.T) {
	db, err := server.Open(filepath.Join(t.TempDir(), "server"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	s, _ := server.New(db)
	h := httptest.NewServer(s.Handler())
	defer h.Close()
	home := t.TempDir()
	says := func(want, who string, args ...string) {
		t.Helper()
		if _, out, errOut := runCLI(t, filepath.Join(home, who), "", args...); !strings.Contains(out+errOut, want) {
			t.Errorf("%s %q printed %q, not %q", who, args, out+errOut, want)
		}
	}
	as := func(v any, who string, args ...string) {
		t.Helper()
		if code, out, errOut := runCLI(t, filepath.Join(home, who), "", append(args, "--json")...); code != 0 || json.Unmarshal([]byte(out), v) != nil {
			t.Fatalf("%s %q printed %s%s", who, args, out, errOut)
		}
	}
	refused := func(who string, args ...string) {
		t.Helper()
		var v struct{ Error client.Error }
		if code, out, _ := runCLI(t, filepath.Join(home, who), "", append(args, "--json")...); code != 1 || json.Unmarshal([]byte(out), &v) != nil || v.Error.Code != "only_chat" {
			t.Errorf("%s %q printed %d %s", who, args, code, out)
		}
	}
	says("", "robin", "server", "use", h.URL)
	says("Tiny Kart: 1 member", "robin", "start", "Tiny Kart", "--name", "Robin")
	says("Shares from now on, and whoever comes can only chat.", "robin", "invite", "Tiny Kart", "--only-chat")
	var l client.LinkView
	var v client.ChatView
	as(&l, "robin", "invite", "Tiny Kart", "--only-chat", "--history", "all")
	if !l.OnlyChat || l.History != "all" {
		t.Errorf("%+v", l)
	}
	as(&v, "sam", "join", l.URL, "--name", "Sam")
	if !v.OnlyChat {
		t.Errorf("Sam joined and sees %+v", v)
	}
	says("2 members, you can only chat", "sam", "chat", "Tiny Kart")
	says("Sam, can only chat, read to", "robin", "members", "Tiny Kart")
	says("You can only chat here.", "sam", "invite", "Tiny Kart")
	for _, args := range [][]string{{"invite", "Tiny Kart"}, {"prompt", "Tiny Kart"}, {"device-link", "Tiny Kart"}, {"start", "Pits", "--in", "Tiny Kart"},
		{"bring", "Tiny Kart", "--agent", "Wren"}, {"pause", "Tiny Kart"}, {"resume", "Tiny Kart"}, {"only-chat", "Tiny Kart", "Sam", "--off"}} {
		refused("sam", args...)
	}
	says("Sent.", "sam", "send", "Tiny Kart", "hi")

	// Lee is here already.
	as(&l, "robin", "invite", "Tiny Kart")
	as(&v, "lee", "join", l.URL, "--name", "Lee")
	says("Only the longest-standing member", "lee", "only-chat", "Tiny Kart", "Sam", "--off")
	says("/join#", "robin", "invite", "Tiny Kart")
	says("Lee can only chat here now. Links they made are closed.\nYou have 1 open link here", "robin", "only-chat", "Tiny Kart", "Lee")
	refused("lee", "invite", "Tiny Kart")
	says("Lee can do everything here again.", "robin", "only-chat", "Tiny Kart", "Lee", "--off")
	says("/join#", "lee", "invite", "Tiny Kart")
	says("Usage: only-chat CHAT NAME [--off].", "robin", "only-chat", "Tiny Kart")
	says("Nobody in this chat matches", "robin", "only-chat", "Tiny Kart", "Kit")
	as(&v, "robin", "only-chat", "Tiny Kart", "Lee")
	for _, m := range v.Members {
		if m.OnlyChat != (m.Name != "Robin") || m.CanLimit != m.OnlyChat {
			t.Errorf("%+v", m)
		}
	}
	says("the agent brings nobody in", "robin", "prompt", "--help")
	says("[--only-chat]", "robin", "invite", "--help")
	// In a group it answers with the group.
	says("Pits in Tiny Kart", "robin", "start", "Pits", "--in", "Tiny Kart")
	var g client.GroupView
	as(&g, "robin", "only-chat", "Tiny Kart", "Lee", "--off")
	if g.Title != "Tiny Kart" || len(g.Chats) != 2 {
		t.Errorf("%+v", g)
	}
	says("| hilltop join - --agent NAME", "robin", "prompt", "Pits", "--only-chat")
}
