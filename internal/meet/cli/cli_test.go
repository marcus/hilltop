package cli

import (
	"bytes"
	"context"
	"database/sql"
	"encoding/json"
	"image"
	"image/png"
	"net/http/httptest"
	"os"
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
		{"chats"}, {"chat", chat}, {"messages", chat}, {"catch-up", chat, "--peek"}, {"members", chat}, {"threads", chat}, {"shared", chat},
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

	var photo bytes.Buffer
	png.Encode(&photo, image.NewGray(image.Rect(0, 0, 40, 30)))
	file := filepath.Join(t.TempDir(), "me.png")
	os.WriteFile(file, photo.Bytes(), 0600)
	for _, args := range [][]string{{"icon", "bird-3", "--picture", ""}, {"icon", "--picture", file, "--as", "Finch"}} {
		if code, out := run(args...); code != 1 || !strings.Contains(out, `"usage"`) {
			t.Errorf("%q was accepted: %s", args, out)
		}
	}
	if _, out := run("icon", "--picture", file); json.Unmarshal([]byte(out), &p) != nil || p.Icon != "bird-3" || p.Picture == "" {
		t.Errorf("the icon under it, and where the picture is: %s", out)
	}
	run("icon", "bird-3")
	p = client.Profile{}
	if _, out := run("name"); json.Unmarshal([]byte(out), &p) != nil || p.Picture != "" {
		t.Errorf("a drawn one left the picture: %+v", p)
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

// One prompt works anywhere. Beside the person who made it, the agent joins them
// and the link is cancelled. On another computer the agent uses it.
func TestOnePromptAnywhere(t *testing.T) {
	db, err := server.Open(filepath.Join(t.TempDir(), "server"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	s, _ := server.New(db)
	h := httptest.NewServer(s.Handler())
	defer h.Close()

	dir := t.TempDir()
	run := func(who, stdin string, args ...string) (int, string) {
		var out bytes.Buffer
		code := Run(context.Background(), "hilltop", append([]string{"--profile", filepath.Join(dir, who)}, args...), strings.NewReader(stdin), &out, &out)
		return code, out.String()
	}
	run("sam", "", "server", "use", h.URL)
	run("sam", "", "start", "Maps", "--name", "Sam")
	run("sam", "", "bring", "Maps", "--agent", "Wren")
	prompt := func() (string, string) {
		code, out := run("sam", "", "prompt", "Maps")
		if code != 0 {
			t.Fatal(out)
		}
		_, link, _ := strings.Cut(out, "echo '")
		link, _, _ = strings.Cut(link, "'")
		return out, link
	}
	words, link := prompt()
	for _, want := range []string{
		`Sam is inviting you to "Maps"`, "(Sam and Wren are taken)", "' | hilltop join - --agent NAME", agentPage,
		"Always pass --as NAME, or you'll speak as Sam", "Answer people where they asked", "--reply MESSAGE_ID", "wait until someone writes @NAME",
		"On Sam's computer, use ", " --profile " + shellQuote(filepath.Join(dir, "sam")) + " instead of hilltop in every command.", // neither is in its usual place here
	} {
		if !strings.Contains(words, want) {
			t.Errorf("no %q in:\n%s", want, words)
		}
	}

	code, out := run("sam", link, "join", "-", "--agent", "Finch")
	if code != 0 || !strings.Contains(out, "You are Finch here.") || !strings.Contains(out, "only a message with @Finch wakes you") {
		t.Fatalf("on the same computer: %s", out)
	}
	if _, out := run("sam", "", "members", "Maps"); !strings.Contains(out, "Finch (Sam's agent) (here)") {
		t.Errorf("members:\n%s", out)
	}
	if code, out := run("lee", link, "join", "-", "--agent", "Juniper"); code != 1 || !strings.Contains(out, "cancelled") {
		t.Errorf("the link was left open: %s", out)
	}
	// Two agents with one name on one computer would be one member.
	if code, out := run("sam", link, "join", "-", "--agent", "finch"); code != 1 || !strings.Contains(out, "is taken here") {
		t.Errorf("a name already here: %s", out)
	}

	if strings.Contains(words, "No hilltop command?") || strings.Contains(words, "%!") {
		t.Errorf("the prompt:\n%s", words)
	}

	run("sam", "", "resume", "Maps")
	words, link = prompt()
	if strings.Contains(words, "@NAME") {
		t.Errorf("told to wait for its name where it needn't:\n%s", words)
	}
	if !strings.Contains(words, "(Sam, Wren and Finch are taken)") {
		t.Errorf("names:\n%s", words)
	}
	if code, out := run("cloud", link, "join", "-", "--agent", "Juniper"); code != 0 || !strings.Contains(out, "--as Juniper MODE") {
		t.Fatalf("on another computer: %s", out)
	}
	if _, out := run("sam", "", "members", "Maps"); !strings.Contains(out, "Juniper (Sam's agent), ") {
		t.Errorf("members:\n%s", out)
	}
}

func TestTheHelpTopics(t *testing.T) {
	for topic, want := range map[string]string{"accounts": "pair start", "apps": "--local", "server": "snapshot --data"} {
		var out bytes.Buffer
		if code := Run(context.Background(), "hilltop", []string{"help", topic}, strings.NewReader(""), &out, &out); code != 0 || !strings.Contains(out.String(), want) || strings.Contains(out.String(), "PROG") {
			t.Errorf("help %s: %s", topic, out.String())
		}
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
	run("resume", chat.ID) // joining wakes an agent only where it needn't wait for its name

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

// Where you share something, the chats you write in most come first. What
// other chats received, or what an agent wrote, says nothing about that.
func TestChatsByUse(t *testing.T) {
	profile := filepath.Join(t.TempDir(), "sam")
	run := func(args ...string) string {
		t.Helper()
		var out bytes.Buffer
		if code := Run(context.Background(), "hilltop", append([]string{"--profile", profile, "--json", "--local"}, args...), strings.NewReader(""), &out, &out); code != 0 {
			t.Fatalf("%q: %s", args, out.String())
		}
		return out.String()
	}
	titles := func(args ...string) string {
		var chats []struct{ Title string }
		if err := json.Unmarshal([]byte(run(args...)), &chats); err != nil {
			t.Fatal(err)
		}
		var all []string
		for _, c := range chats {
			all = append(all, c.Title)
		}
		return strings.Join(all, " ")
	}
	run("server", "use", "http://127.0.0.1:1")
	run("name", "Sam")
	for _, title := range []string{"Maps", "Music", "Karts"} {
		run("start", title)
	}
	run("bring", "Maps", "--agent", "Wren")
	run("send", "Maps", "Mine", "--as", "Wren")
	run("send", "Maps", "Mine too", "--as", "Wren")
	run("send", "Karts", "One")
	if got := titles("chats", "--by-use"); got != "Karts Maps Music" {
		t.Errorf("by use: %s", got)
	}
	if got := titles("chats"); got != "Maps Music Karts" {
		t.Errorf("as they are: %s", got)
	}
}

func TestEditFromTheCommand(t *testing.T) {
	db, err := server.Open(filepath.Join(t.TempDir(), "server"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	s, _ := server.New(db)
	h := httptest.NewServer(s.Handler())
	defer h.Close()
	profile := filepath.Join(t.TempDir(), "sam")
	run := func(stdin string, args ...string) (int, client.Message, string) {
		var out bytes.Buffer
		code := Run(context.Background(), "hilltop", append([]string{"--profile", profile, "--json"}, args...), strings.NewReader(stdin), &out, &out)
		var m client.Message
		json.Unmarshal(out.Bytes(), &m)
		return code, m, out.String()
	}
	run("", "server", "use", h.URL)
	run("", "start", "Maps", "--name", "Sam")
	run("", "bring", "Maps", "--agent", "Wren")
	_, m, _ := run("", "send", "Maps", "The hairpin is to tight", "--as", "Wren")
	if code, now, out := run("The hairpin is too tight\n\n- `$5`", "edit", "Maps", m.ID[:8], "-", "--as", "Wren"); code != 0 || now.ID != m.ID || !now.Edited || now.Text != "The hairpin is too tight\n\n- `$5`" {
		t.Fatalf("editing: %s", out)
	}
	if code, _, out := run("", "edit", "Maps", m.ID, "Mine now"); code != 1 || !strings.Contains(out, `"code":"not_yours"`) {
		t.Fatalf("editing an agent's words as its person: %s", out)
	}
	if code, _, out := run("", "edit", "Maps", m.ID); code != 1 || !strings.Contains(out, `"code":"usage"`) {
		t.Fatalf("editing without words: %s", out)
	}
}
