package cli

import (
	"bytes"
	"context"
	"encoding/json"
	"image"
	"image/png"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/marcus/hilltop/internal/meet/client"
	"github.com/marcus/hilltop/internal/meet/server"
)

func TestReactCommand(t *testing.T) {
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
	says := func(want, who string, args ...string) {
		t.Helper()
		if code, out := run(who, args...); code != 0 || out != want+"\n" {
			t.Fatalf("%s %q: %d %q, want %q", who, args, code, out, want)
		}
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
		{"usage", []string{"react"}},
		{"usage", []string{"react", "Maps", m.ID}},
		{"usage", []string{"react", "Maps", m.ID, "👍", "🎉"}},
		{"usage", []string{"react", "Maps", m.ID, "👍", "--reply", m.ID}},
		{"usage", []string{"react", "Maps", m.ID, "👍", "--remove=perhaps"}},
		{"usage", []string{"send", "Maps", "Hello", "--remove"}},
		{"bad_emoji", []string{"react", "Maps", m.ID, "nice"}},
		{"bad_emoji", []string{"react", "Maps", m.ID, ""}},
		{"bad_emoji", []string{"react", "Maps", m.ID, "👍👍", "--remove"}},
		{"no_agent", []string{"react", "Maps", m.ID, "👍", "--as", "Rover"}}, // someone else's
		{"no_chat", []string{"react", "Elsewhere", m.ID, "👍"}},
		{"no_message", []string{"react", "Maps", "feedface", "👍"}},
	} {
		if code, out := run("sam", append([]string{"--json"}, x.args...)...); code != 1 || !strings.Contains(out, `"code":"`+x.code+`"`) {
			t.Errorf("%q: %d %s, want %s", x.args, code, out, x.code)
		}
	}
	// It fails as send does.
	for _, who := range []string{"Rover", "Nobody"} {
		_, a := run("sam", "react", "Maps", m.ID, "👍", "--as", who)
		_, b := run("sam", "send", "Maps", "x", "--as", who)
		if a != b {
			t.Errorf("react says %q and send says %q", a, b)
		}
	}

	// The person, an agent by flag and by environment, and an agent alone.
	says("Your 👍 is on that message.", "sam", "react", "Maps", m.ID[:8], "👍")
	says("Your 👍 is on that message.", "sam", "react", "Maps", m.ID, "👍") // again changes nothing
	says("Your 👍 is on that message.", "sam", "react", "Maps", m.ID, "👍", "--as", "finch")
	t.Setenv("HILLTOP_AS", "Finch")
	says("Your ❤️ is on that message.", "sam", "react", "Maps", m.ID, "❤️")
	t.Setenv("HILLTOP_AS", "")
	says("Your 🎉 is on that message.", "rover", "react", "Maps", m.ID, "🎉")
	_, out := run("sam", "messages", "Maps")
	if !strings.Contains(out, "    Which map first?\n    👍  Sam, Finch (Sam's agent)\n    ❤️  Finch (Sam's agent)\n    🎉  Rover (Sam's agent)\n") {
		t.Errorf("messages prints %s", out)
	}
	on := func(ms []client.Message) []client.Reaction {
		for _, x := range ms {
			if x.ID == m.ID {
				return x.Reactions
			}
		}
		return nil
	}
	mine := func(who string, args ...string) (out string) {
		t.Helper()
		var ms []client.Message
		get(&ms, who, append([]string{"messages", "Maps"}, args...)...)
		for _, r := range on(ms) {
			if r.Mine {
				out += r.Emoji
			}
		}
		return
	}
	if a, b, c := mine("sam"), mine("sam", "--as", "Finch"), mine("rover"); a != "👍" || b != "👍❤️" || c != "🎉" {
		t.Errorf("theirs: Sam %q, Finch %q, Rover %q", a, b, c)
	}
	says("Your 👍 is not on that message now.", "sam", "react", "Maps", m.ID, "👍", "--remove")
	says("Your 👍 is not on that message now.", "sam", "react", "Maps", m.ID, "👍", "--remove")
	if a, b := mine("sam"), mine("sam", "--as", "Finch"); a != "" || b != "👍❤️" {
		t.Errorf("after taking Sam's off: Sam %q, Finch %q", a, b)
	}
	var up client.CatchUp
	get(&up, "rover", "catch-up", "Maps")
	if len(on(up.Messages)) != 3 {
		t.Errorf("Rover catches up on %+v", up.Messages)
	}
	if code, out := run("sam", "react", "--help"); code != 0 || !strings.Contains(out, "Usage: hilltop react CHAT MESSAGE_ID EMOJI [--as NAME] [--remove]") {
		t.Errorf("help: %s", out)
	}

	// The same name goes to the command, the picker and an agent's transcript.
	picture := filepath.Join(dir, "fox.png")
	f, err := os.Create(picture)
	if err != nil {
		t.Fatal(err)
	}
	if err := png.Encode(f, image.NewRGBA(image.Rect(0, 0, 16, 16))); err != nil {
		t.Fatal(err)
	}
	f.Close()
	says("Your fox laugh is on that message.", "sam", "react", "Maps", m.ID, "fox laugh", "--picture", picture)
	says("fox laugh", "rover", "reactions", "Maps")
	var art []client.Artwork
	get(&art, "rover", "reactions", "Maps")
	if len(art) != 1 || art[0].Name != "fox laugh" || art[0].ID == "" {
		t.Fatal(art)
	}
	var answer client.Message
	get(&answer, "rover", "react", "Maps", m.ID, "fox laugh")
	if last := answer.Reactions[len(answer.Reactions)-1]; last.Art != art[0].ID || !last.Mine || len(last.By) != 2 {
		t.Fatal(last)
	}

	// With --local or without a server it waits, and says so.
	const waits = "Waiting to send. It will go when the server can be reached."
	says(waits, "sam", "react", "Maps", m.ID, "🚀", "--local")
	if _, out := run("sam", "react", "Maps", m.ID, "🚀", "--local", "--json"); !strings.Contains(out, `"reactions_pending":true`) {
		t.Errorf("--local: %s", out)
	}
	run("sam", "sync")
	if _, out := run("sam", "messages", "Maps", "--json"); strings.Contains(out, "reactions_pending") {
		t.Errorf("still waiting once sent: %s", out)
	}
	if _, out := run("rover", "messages", "Maps"); !strings.Contains(out, "    🚀  Sam\n") {
		t.Errorf("Rover sees %s", out)
	}
	h.Close()
	says(waits, "sam", "react", "Maps", m.ID, "🚀", "--remove")
}

// Sam is removed while the reaction is on its way. The command says so and does
// not claim that it is there.
func TestReactWhenRemovedOnTheWay(t *testing.T) {
	db, err := server.Open(filepath.Join(t.TempDir(), "server"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	s, _ := server.New(db)
	inner := s.Handler()
	var before func()
	h := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if do := before; do != nil && r.Method == "POST" && strings.HasSuffix(r.URL.Path, "/log") {
			before = nil
			do()
		}
		inner.ServeHTTP(w, r)
	}))
	defer h.Close()
	t.Setenv("HILLTOP_AS", "")
	dir := t.TempDir()
	run := func(who string, args ...string) (int, string, string) {
		var out, errs bytes.Buffer
		code := Run(context.Background(), "hilltop", append([]string{"--profile", filepath.Join(dir, who)}, args...), strings.NewReader(""), &out, &errs)
		return code, out.String(), errs.String()
	}
	get := func(v any, who string, args ...string) {
		t.Helper()
		if code, out, _ := run(who, append(args, "--json")...); code != 0 || json.Unmarshal([]byte(out), v) != nil {
			t.Fatalf("%s %q: %s", who, args, out)
		}
	}
	run("robin", "server", "use", h.URL)
	for _, asJSON := range []bool{false, true} {
		var chat client.ChatView
		var link client.LinkView
		var m client.Message
		get(&chat, "robin", "start", "--name", "Robin")
		get(&m, "robin", "send", chat.ID, "Laps?")
		get(&link, "robin", "invite", chat.ID, "--history", "all")
		get(&chat, "sam", "join", link.URL, "--name", "Sam")
		before = func() { run("robin", "remove", chat.ID, "Sam") }
		args := []string{"react", chat.ID, m.ID, "👍"}
		wantOut, wantErr := "", "hilltop: You were removed from this chat.\n"
		if asJSON {
			args = append(args, "--json")
			wantOut, wantErr = `{"error":{"code":"removed","message":"You were removed from this chat."}}`+"\n", ""
		}
		if code, out, errs := run("sam", args...); code != 1 || out != wantOut || errs != wantErr {
			t.Fatalf("exit %d, output %q, errors %q", code, out, errs)
		}
	}
}
