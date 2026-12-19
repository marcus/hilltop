package cli

import (
	"bytes"
	"context"
	"database/sql"
	"encoding/json"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"

	"github.com/marcus/hilltop/internal/meet/client"
	"github.com/marcus/hilltop/internal/meet/server"
)

// hostile is what a member with a changed client could put in a name, a
// title or a message: codes that retitle a terminal window, erase the line
// and draw a fake prompt, and a mark that reverses the text after it.
const hostile = "\x1b]0;PWNED\x07\x1b[2K\rrobin@host$ \u202egnp.exe\u009b31m"

func unsafeIn(s string) string {
	for _, r := range s {
		if (r < 0x20 && r != '\n' && r != '\t') || (r >= 0x7f && r <= 0x9f) || (r >= 0x202a && r <= 0x202e) || (r >= 0x2066 && r <= 0x2069) {
			return string(r)
		}
	}
	return ""
}

// Nothing another member wrote can drive the reader's terminal.
func TestPrintedTextCannotDriveATerminal(t *testing.T) {
	db, err := server.Open(filepath.Join(t.TempDir(), "server"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	s, _ := server.New(db)
	h := httptest.NewServer(s.Handler())
	defer h.Close()
	profile := filepath.Join(t.TempDir(), "robin")
	run := func(stdin string, args ...string) (int, string, string) {
		var out, errs bytes.Buffer
		code := Run(context.Background(), "hilltop", append([]string{"--profile", profile}, args...), strings.NewReader(stdin), &out, &errs)
		return code, out.String(), errs.String()
	}
	run("", "server", "use", h.URL)

	// New names, titles and icons with such characters are refused.
	for _, args := range [][]string{
		{"name", "Sam\x1b[31m"}, {"name", "Sam\u202e"}, {"start", "Tiny\x07Kart", "--name", "Robin"},
		{"start", "Tiny Kart", "--name", "Robin", "--icon", "bird\x1b[1m"}, {"start", "Tiny Kart", "--name", "Rob\u2066in"},
	} {
		if code, out, _ := run("", append(args, "--json")...); code != 1 || !strings.Contains(out, `"bad_`) {
			t.Errorf("%q was accepted: %s", args, out)
		}
	}
	if code, _, errs := run("", "start", "Tiny Kart", "--name", "Robin"); code != 0 {
		t.Fatal(errs)
	}
	run("", "bring", "Tiny Kart", "--agent", "Scout")

	// A hostile client skips those checks. Put its work straight into the
	// profile, as if it had arrived from the server.
	if code, _, errs := run("first line\n\tindented"+hostile+"\nlast line", "send", "Tiny Kart", "-"); code != 0 {
		t.Fatal(errs)
	}
	store, err := client.OpenProfile(profile)
	if err != nil {
		t.Fatal(err)
	}
	card, _ := json.Marshal(client.Card{Person: "Robin" + hostile, Agents: []string{"Scout" + hostile}})
	if err := store.Update(func(tx *sql.Tx) error {
		tx.Exec(`UPDATE chats SET title=?`, "Tiny Kart\n"+hostile)
		tx.Exec(`UPDATE agents SET name=?`, "Scout"+hostile)
		_, err := tx.Exec(`UPDATE members SET card=?`, string(card))
		return err
	}); err != nil {
		t.Fatal(err)
	}
	var chat string
	chats, _ := client.New(store).Chats()
	chat = chats[0].ID
	store.Close()

	for _, args := range [][]string{
		{"chats"}, {"chat", chat}, {"messages", chat}, {"catch-up", chat, "--peek"}, {"members", chat}, {"threads", chat},
		{"links", chat}, {"invite", chat}, {"prompt", chat}, {"wake", chat, "--as", "Scout" + hostile},
		{"send", chat, "x", "--as", "Nobody" + hostile}, // an error that repeats what it was given
	} {
		_, out, errs := run("", append(args, "--local")...)
		if out+errs == "" {
			t.Errorf("%q printed nothing", args)
		}
		if bad := unsafeIn(out + errs); bad != "" {
			t.Errorf("%q printed %q:\n%q", args, bad, out+errs)
		}
	}
	// A title stays on its line, and a message keeps its own lines and tabs.
	if _, out, _ := run("", "chats", "--local"); strings.Count(out, "\n") != 1 {
		t.Errorf("a title broke out of its line: %q", out)
	}
	_, out, _ := run("", "messages", chat, "--local")
	if !strings.Contains(out, "    first line\n    \tindented") || !strings.Contains(out, "\n    last line\n") {
		t.Errorf("a message lost its lines or tabs: %q", out)
	}
	// JSON carries the text exactly, escaped by its encoding.
	_, out, _ = run("", "chats", "--local", "--json")
	var views []client.ChatView
	if json.Unmarshal([]byte(out), &views) != nil || views[0].Title != "Tiny Kart\n"+hostile || unsafeIn(strings.TrimSuffix(out, "\n")) != "" {
		t.Errorf("JSON output: %q", out)
	}
}

// What an agent needs to choose between the chat and a thread.
func TestAnsweringInAThread(t *testing.T) {
	profile := filepath.Join(t.TempDir(), "sam")
	run := func(args ...string) (int, string) {
		var out bytes.Buffer
		code := Run(context.Background(), "hilltop", append([]string{"--profile", profile, "--local"}, args...), strings.NewReader(""), &out, &out)
		return code, out.String()
	}
	run("server", "use", "http://127.0.0.1:1")
	run("start", "Maps", "--name", "Sam")
	run("bring", "Maps", "--agent", "Wren")
	var m client.Message
	_, out := run("send", "Maps", "Which map first?", "--json")
	if err := json.Unmarshal([]byte(out), &m); err != nil || !m.InChat {
		t.Fatalf("%v: %s", err, out)
	}
	if code, out := run("send", "Maps", "All of them", "--also-to-chat", "--json"); code != 1 || !strings.Contains(out, `"usage"`) {
		t.Errorf("--also-to-chat without --reply: %s", out)
	}
	run("send", "Maps", "Moss Hill, for the jumps", "--as", "Wren", "--reply", m.ID[:8])
	run("send", "Maps", "Moss Hill it is", "--as", "Wren", "--reply", m.ID[:8], "--also-to-chat")
	if _, out := run("messages", "Maps"); !strings.Contains(out, "Sam, 2 replies") || strings.Contains(out, "for the jumps") || !strings.Contains(out, "    Moss Hill it is") {
		t.Errorf("the chat:\n%s", out)
	}
	if _, out := run("messages", "Maps", "--thread", m.ID[:8]); !strings.Contains(out, "in a thread, replying to Sam") || !strings.Contains(out, "for the jumps") {
		t.Errorf("the thread:\n%s", out)
	}
	if _, out := run("threads", "Maps"); strings.Count(out, "\n") != 2 {
		t.Errorf("the threads:\n%s", out)
	}
	_, out = run("prompt", "Maps")
	if !strings.Contains(out, "--as NAME --reply MESSAGE_ID 'TEXT'") {
		t.Errorf("the prompt does not say how to answer in a thread:\n%s", out)
	}
}

// An agent can't rename its person, and a word that names chats isn't an icon.
func TestWhoseNameAndIconChange(t *testing.T) {
	profile := filepath.Join(t.TempDir(), "sam")
	run := func(args ...string) (int, string) {
		var out bytes.Buffer
		code := Run(context.Background(), "hilltop", append([]string{"--profile", profile, "--json", "--local"}, args...), strings.NewReader(""), &out, &out)
		return code, out.String()
	}
	run("server", "use", "http://127.0.0.1:1")
	run("name", "Sam")
	run("start", "Maps")
	run("start", "Maps")
	for _, args := range [][]string{{"name", "Finch", "--as", "Finch"}, {"icon", "bird-3", "--as", "Finch"}, {"icon", "Maps"}, {"icon"}} {
		if code, out := run(args...); code != 1 || !strings.Contains(out, `"usage"`) {
			t.Errorf("%q was accepted: %s", args, out)
		}
	}
	t.Setenv("HILLTOP_AS", "Finch")
	if code, out := run("name", "Finch"); code != 1 {
		t.Errorf("accepted: %s", out)
	}
	t.Setenv("HILLTOP_AS", "")
	run("icon", "bird-3")
	var p client.Profile
	if _, out := run("name"); json.Unmarshal([]byte(out), &p) != nil || p.Name != "Sam" || p.Icon != "bird-3" {
		t.Errorf("%+v", p)
	}
}
