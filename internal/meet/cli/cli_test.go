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
	if !strings.Contains(out, "messages ") || !strings.Contains(out, "HILLTOP_AS=NAME") {
		t.Errorf("the prompt should show messages and warn about --as / HILLTOP_AS:\n%s", out)
	}
}

// Bringing an agent into an existing chat lets its first catch-up see what was said so far.
func TestBringCatchUpShowsEarlierMessages(t *testing.T) {
	db, err := server.Open(filepath.Join(t.TempDir(), "server"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	s, _ := server.New(db)
	h := httptest.NewServer(s.Handler())
	defer h.Close()

	profile := filepath.Join(t.TempDir(), "sam")
	run := func(args ...string) (int, string) {
		var out bytes.Buffer
		code := Run(context.Background(), "hilltop", append([]string{"--profile", profile}, args...), strings.NewReader(""), &out, &out)
		return code, out.String()
	}
	run("server", "use", h.URL)
	run("start", "Maps", "--name", "Sam")
	run("send", "Maps", "Earlier note before the agent joined.")
	run("bring", "Maps", "--agent", "Wren")
	code, out := run("catch-up", "Maps", "--as", "Wren")
	if code != 0 || !strings.Contains(out, "Earlier note before the agent joined.") {
		t.Fatalf("first catch-up missed earlier messages (code %d):\n%s", code, out)
	}
	// Second catch-up has nothing new.
	code, out = run("catch-up", "Maps", "--as", "Wren")
	if code != 0 || !strings.Contains(out, "Nothing new") {
		t.Fatalf("second catch-up should be caught up (code %d):\n%s", code, out)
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

func TestFlagParserAndSubcommandHelp(t *testing.T) {
	profile := filepath.Join(t.TempDir(), "sam")
	run := func(args ...string) (int, string, string) {
		var out, errs bytes.Buffer
		code := Run(context.Background(), "hilltop", append([]string{"--profile", profile}, args...), strings.NewReader(""), &out, &errs)
		return code, out.String(), errs.String()
	}
	run("server", "use", "http://127.0.0.1:1")
	run("start", "Maps", "--name", "Sam", "--local")

	// Unknown flags are rejected, including when --json follows them or when
	// a boolean flag for another command is passed as =false.
	for _, args := range [][]string{
		{"send", "Maps", "hi", "--thread-id", "abc"},
		{"send", "Maps", "hi", "--message", "abc"},
		{"send", "Maps", "hi", "--limit", "5"},
		{"send", "Maps", "hi", "--wakes=false"},
		{"chats", "--bogus"},
		{"send", "Maps", "hi", "--thread-id", "abc", "--json"},
		{"chats", "--json=maybe"},
		{"help", "server", "bogus"},
		{"server", "bogus", "--help"},
	} {
		code, out, errs := run(args...)
		if code != 1 {
			t.Errorf("%q exited %d, want 1 (out=%q err=%q)", args, code, out, errs)
		}
		if strings.Contains(strings.Join(args, " "), "--json") && !strings.Contains(args[len(args)-1], "maybe") {
			if !strings.Contains(out, `"code":"usage"`) {
				t.Errorf("%q want JSON usage error, got out=%q err=%q", args, out, errs)
			}
		} else if !strings.Contains(out+errs, "Unknown flag") && !strings.Contains(out+errs, "takes true or false") && !strings.Contains(out+errs, "no command called") {
			t.Errorf("%q want clear usage error, got out=%q err=%q", args, out, errs)
		}
	}

	// send accepts --id (from main).
	if code, out, errs := run("send", "Maps", "with id", "--id", "0123456789abcdef0123456789abcdef", "--local"); code != 0 {
		t.Errorf("send --id failed: code=%d out=%q err=%q", code, out, errs)
	}

	// Boolean flags accept =false and =0 to turn them off, and =true/=1 to turn them on.
	for _, flag := range []string{"--json=false", "--json=0"} {
		code, out, errs := run("chats", "--local", flag)
		if code != 0 || strings.HasPrefix(strings.TrimSpace(out), "[") || !strings.Contains(out, "Maps") {
			t.Errorf("%s failed: code=%d out=%q err=%q", flag, code, out, errs)
		}
	}
	for _, flag := range []string{"--json=true", "--json=1"} {
		code, out, errs := run("chats", "--local", flag)
		var views []client.ChatView
		if code != 0 || json.Unmarshal([]byte(out), &views) != nil || len(views) != 1 {
			t.Errorf("%s failed: code=%d out=%q err=%q", flag, code, out, errs)
		}
	}
	// Turning --json off after turning it on works too.
	if code, out, _ := run("--json", "chats", "--local", "--json=false"); code != 0 || strings.HasPrefix(strings.TrimSpace(out), "[") {
		t.Errorf("--json followed by --json=false still printed JSON: %q", out)
	}

	// Per-subcommand --help prints concise help instead of full global help,
	// and preserves NAME placeholders instead of replacing them with hilltop.
	_, fullHelp, _ := run("--help")
	if !strings.Contains(fullHelp, "start [TITLE] [--name NAME]") || !strings.Contains(fullHelp, "name [NAME]") || strings.Contains(fullHelp, "--name hilltop") {
		t.Errorf("global --help corrupted NAME placeholder:\n%s", fullHelp)
	}
	for _, tc := range []struct {
		args []string
		want string
	}{
		{[]string{"send", "--help"}, "--id ID"},
		{[]string{"send", "--help"}, "--reply ID"},
		{[]string{"start", "--help"}, "--name NAME"},
		{[]string{"name", "--help"}, "name [NEW_NAME]"},
		{[]string{"listen", "--help"}, "--once"},
		{[]string{"wake", "--help"}, "--snooze"},
		{[]string{"help", "listen"}, "--timeout"},
		{[]string{"server", "run", "--help"}, "--files-space"},
	} {
		code, out, errs := run(tc.args...)
		if code != 0 || !strings.Contains(out, tc.want) || len(out) >= len(fullHelp)/2 || strings.Contains(out, "--name hilltop") || strings.Contains(out, "--agent hilltop") {
			t.Errorf("%v: code=%d len=%d (full=%d) want=%q out=%q err=%q", tc.args, code, len(out), len(fullHelp), tc.want, out, errs)
		}
	}
}

func TestPromptRemoteUsesStdin(t *testing.T) {
	db, err := server.Open(filepath.Join(t.TempDir(), "server"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	s, _ := server.New(db)
	h := httptest.NewServer(s.Handler())
	defer h.Close()

	profile := filepath.Join(t.TempDir(), "sam")
	run := func(args ...string) (int, string, string) {
		var out, errs bytes.Buffer
		code := Run(context.Background(), "hilltop", append([]string{"--profile", profile}, args...), strings.NewReader(""), &out, &errs)
		return code, out.String(), errs.String()
	}
	run("server", "use", h.URL)
	run("start", "Maps", "--name", "Sam")
	code, out, errs := run("prompt", "Maps", "--remote")
	if code != 0 {
		t.Fatalf("prompt --remote failed: %s %s", out, errs)
	}
	if !strings.Contains(out, "join - --agent NAME") {
		t.Fatalf("prompt --remote should pass invite link via stdin (join -): %s", out)
	}
	if !strings.Contains(out, "listen --as NAME --wakes --once") {
		t.Fatalf("prompt --remote should document --once: %s", out)
	}
	if strings.Contains(out, "join 'http") || strings.Contains(out, "join http") {
		t.Fatalf("prompt --remote leaked invite URL directly into join argv:\n%s", out)
	}
}

func TestListenOnceAndTimeout(t *testing.T) {
	db, err := server.Open(filepath.Join(t.TempDir(), "server"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	s, _ := server.New(db)
	h := httptest.NewServer(s.Handler())
	defer h.Close()

	profile := filepath.Join(t.TempDir(), "sam")
	run := func(args ...string) (int, string, string) {
		var out, errs bytes.Buffer
		code := Run(context.Background(), "hilltop", append([]string{"--profile", profile}, args...), strings.NewReader(""), &out, &errs)
		return code, out.String(), errs.String()
	}
	run("server", "use", h.URL)
	var chat client.ChatView
	_, out, errs := run("start", "Maps", "--name", "Sam", "--json")
	if err := json.Unmarshal([]byte(out), &chat); err != nil {
		t.Fatalf("start failed: %s %s", out, errs)
	}
	run("bring", chat.ID, "--agent", "Wren")

	// Usage validation for --once and --timeout.
	for _, args := range [][]string{
		{"listen", "--as", "Wren", "--once", "--json"},
		{"listen", "--wakes", "--once", "--json"},
		{"listen", "--as", "Wren", "--wakes", "--once", "--timeout", "bad", "--json"},
		{"listen", "--as", "Wren", "--wakes", "--wake-delay", "bad", "--json"},
	} {
		code, out, _ := run(args...)
		if code != 1 || !strings.Contains(out, `"code":"usage"`) {
			t.Errorf("%v: code=%d out=%q, want usage error", args, code, out)
		}
	}

	// --once with --wakes prints ONLY the single wake JSON object (no ready line).
	code, out, errs := run("listen", "--as", "Wren", "--wakes", "--once", "--wake-delay", "50ms", "--timeout", "2s")
	if code != 0 {
		t.Fatalf("listen --once failed: code=%d out=%q err=%q", code, out, errs)
	}
	var ev client.Event
	if err := json.Unmarshal([]byte(strings.TrimSpace(out)), &ev); err != nil || ev.Type != "wake" || ev.Wake == nil || ev.Wake.Reason != "joined" || ev.Wake.Chat != chat.ID {
		t.Fatalf("listen --once output should be a single wake JSON object, got %q (err=%v)", out, err)
	}

	// --timeout without a new wake prints JSON timeout error and exits 1 (even without --json).
	code, out, errs = run("listen", "--as", "Wren", "--wakes", "--once", "--timeout", "200ms", "--wake-delay", "50ms")
	if code != 1 {
		t.Fatalf("listen --once --timeout exited %d, want 1 (out=%q err=%q)", code, out, errs)
	}
	var errResp struct {
		Error client.Error `json:"error"`
	}
	if err := json.Unmarshal([]byte(strings.TrimSpace(out)), &errResp); err != nil || errResp.Error.Code != "timeout" {
		t.Fatalf("want timeout JSON error, got out=%q err=%q (parse=%v)", out, errs, err)
	}

	// Streaming --wakes with --timeout (without --once) still prints ready first
	// and exits 0 cleanly without emitting a timeout error.
	code, out, errs = run("listen", "--as", "Wren", "--wakes", "--timeout", "200ms", "--wake-delay", "50ms")
	if code != 0 {
		t.Fatalf("streaming listen --wakes --timeout exited %d, want 0 (out=%q err=%q)", code, out, errs)
	}
	firstLine, _, _ := strings.Cut(out, "\n")
	if firstLine != `{"type":"ready"}` || strings.Contains(out, `"timeout"`) {
		t.Fatalf("streaming listen --wakes --timeout output unexpected: %q", out)
	}
}
