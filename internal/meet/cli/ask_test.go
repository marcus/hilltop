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
	if a := m.Question.Mine; a == nil || a.Choices[0] != 2 || a.Text != "By *night*.\n\nAnd wet." {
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
	// Several on one card, answered in one go by hand and as an app does it.
	get(&m, "sam", "# The garage\n## Doors?\n- [ ] Two\n- [ ] One\n## Wall? (several)\n- [ ] Bikes\n- [ ] Tools\n## Else?\n", "ask", "Maps", "-", "--to", "Robin", "--as", "Finch")
	id = m.ID[:8]
	get(&m, "robin", "", "answer", "Maps", id, "--choice", "1:2", "--choice", "2:bikes", "--words", "1:A wide one")
	if a := m.Question.Mine; a == nil || len(a.Each) != 2 || a.Each[0].Text != "A wide one" || !m.Question.Waiting {
		t.Fatalf("%+v", a)
	}
	get(&m, "robin", `{"each":[{"question":1,"choices":[1]},{"question":3,"text":"No"}],"text":"Thanks"}`, "answer", "Maps", id, "--from-json")
	if _, out := run("sam", "", "messages", "Maps"); !strings.Contains(out, "    1 of 1 answered\n    Robin: “Thanks”\n    Robin, question 1: 1. Two\n    Robin, question 3: “No”\n") {
		t.Fatal(out)
	}
	if code, out := run("robin", "{}", "answer", "Maps", id, "--from-json"); code == 0 || !strings.Contains(out, "Say something") {
		t.Fatal(out)
	}
	get(&m, "sam", "", "close", "Maps", id, "--choice", "1:1", "--as", "Finch")
	if _, out := run("sam", "", "messages", "Maps"); !strings.Contains(out, "    Closed by Finch (Sam's agent), question 1: 1. Two\n") {
		t.Fatal(out)
	}

	// Choices that bring their numbers, answered in the thread.
	get(&m, "sam", "# Icon?\n- [ ] 1. Painted\n- [ ] 2. Flat\n", "ask", "Maps", "-", "--to", "Robin", "--as", "Finch")
	if id = m.ID[:8]; !strings.Contains(m.Text, "\n1. Painted\n2. Flat") {
		t.Fatal(m.Text)
	}
	run("robin", "", "send", "Maps", "The second one!", "--reply", id)
	if _, out := run("sam", "", "close", "Maps", id, "--choice", "2", "--as", "Finch"); out != "Closed.\n" {
		t.Fatal(out)
	}
	if _, out := run("sam", "", "messages", "Maps"); !strings.Contains(out, "    1 of 1 answered\n    Closed by Finch (Sam's agent): 2. Flat\n") {
		t.Fatal(out)
	}

	get(&m, "sam", "# Tiny Kart 0.4\nNight races.\n[See it](https://example.org/0.4)", "announce", "Maps", "-", "--as", "Finch")
	if a := m.Announcement; a == nil || a.Button.Host != "example.org" {
		t.Fatalf("%+v", a)
	}
	if code, out := run("sam", "Hello", "announce", "Maps", "-"); code == 0 || !strings.Contains(out, "Begin with #") {
		t.Fatal(out)
	}
	if _, out := run("robin", "", "questions"); out != "No open questions.\n" {
		t.Fatal(out)
	}
}
