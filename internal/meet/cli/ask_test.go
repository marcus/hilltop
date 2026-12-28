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

func TestQuestionCommands(t *testing.T) {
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
	run := func(who, in string, args ...string) (int, string) {
		var out bytes.Buffer
		code := Run(context.Background(), "hilltop", append([]string{"--profile", filepath.Join(dir, who)}, args...), strings.NewReader(in), &out, &out)
		return code, out.String()
	}
	get := func(v any, who, in string, args ...string) {
		t.Helper()
		if code, out := run(who, in, append(args, "--json")...); code != 0 || json.Unmarshal([]byte(out), v) != nil {
			t.Fatalf("%s %q: %s", who, args, out)
		}
	}
	var chat client.ChatView
	var link client.LinkView
	var m client.Message
	run("sam", "", "server", "use", h.URL)
	get(&chat, "sam", "", "start", "Maps", "--name", "Sam")
	run("sam", "", "bring", "Maps", "--agent", "Finch")
	get(&link, "sam", "", "invite", "Maps")
	get(&chat, "robin", "", "join", link.URL, "--name", "Robin")

	get(&m, "sam", "", "ask", "Maps", "Which map first?", "--choice", "Harbor", "--choice", "Old Town", "--to", "Robin", "--as", "Finch")
	if q := m.Question; q == nil || len(q.Choices) != 2 || len(q.For) != 1 || q.For[0].Name != "Robin" {
		t.Fatalf("%+v", q)
	}
	id := m.ID[:8]
	get(&m, "robin", "By *night*.\n\nAnd wet.", "answer", "Maps", id, "--choice", "old", "-")
	if a := m.Question.Mine; a == nil || a.Choices[0] != 1 || a.Text != "By *night*.\n\nAnd wet." {
		t.Fatalf("%+v", a)
	}
	if _, out := run("sam", "", "messages", "Maps"); !strings.Contains(out, "    1 of 1 answered\n    Robin: 2. Old Town  “By *night*.\n      \n      And wet.”") {
		t.Fatal(out)
	}
	get(&m, "sam", "", "close", "Maps", id, "--choice", "2", "Night it is.", "--as", "Finch")
	if m.Question.Closed == nil {
		t.Fatal("still open")
	}
	get(&m, "sam", "# Which roads?\n- [ ] A\n- [ ] B\n", "ask", "Maps", "-", "--several", "--as", "Finch")
	if !m.Question.Several || m.Question.Asked != 2 {
		t.Fatalf("%+v", m.Question)
	}
	id = m.ID[:8]
	for _, x := range []struct{ in, args, says string }{
		{"", "answer Maps " + id, "Say something"},
		{"", "answer Maps " + id + " --pass --choice 1", "go alone"},
		{"", "answer Maps " + id + " --choice 3", "no choice “3”"},
		{"", "close Maps " + id + " --choice 1 --as Sam", ""},
		{"", "answer Maps " + id + " --choice 1", "closed"},
		{"- [ ] A\n", "ask Maps - --as Finch", "Begin with #"},
		{"# Which?\n- [ ] A\n", "ask Maps - --choice B --as Finch", "choices already"},
	} {
		if code, out := run("sam", x.in, strings.Fields(x.args)...); (code == 0) != (x.says == "") || !strings.Contains(out, x.says) {
			t.Errorf("%s: %d %s", x.args, code, out)
		}
	}
	if _, out := run("robin", "", "questions"); out != "No open questions.\n" {
		t.Fatal(out)
	}
}
