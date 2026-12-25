package embed

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/marcus/hilltop/internal/meet/server"
)

type answer struct {
	ID    string
	Text  string
	Error *struct{ Code, Message string }
}

func ask(t *testing.T, profile, input string, argv ...string) answer {
	t.Helper()
	var a answer
	out := Run(append([]string{"--profile", profile, "--json"}, argv...), input)
	if err := json.Unmarshal(out, &a); err != nil {
		t.Fatalf("%v printed %q: %v", argv, out, err)
	}
	return a
}

// An app holds a listener open while it runs other commands on one profile.
func TestAnAppTalksWhileItListens(t *testing.T) {
	db, err := server.Open(filepath.Join(t.TempDir(), "server"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	s, err := server.New(db)
	if err != nil {
		t.Fatal(err)
	}
	web := httptest.NewServer(s.Handler())
	defer web.Close()

	profile := filepath.Join(t.TempDir(), "profile")
	ask(t, profile, "", "server", "use", web.URL)
	chat := ask(t, profile, "", "start", "--name=Robin", "--", "Tiny Kart")
	if chat.Error != nil || chat.ID == "" {
		t.Fatalf("start: %+v", chat)
	}

	heard, ended := make(chan string, 100), make(chan struct{})
	l := Listen([]string{"--profile", profile, "--json", "listen", "--until-eof", "--wake-me"}, func(b []byte) {
		var e struct {
			Type    string
			Message *answer
		}
		if err := json.Unmarshal(b, &e); err != nil {
			t.Errorf("a line that isn't JSON: %q", b)
		}
		if e.Message != nil {
			e.Type += ": " + e.Message.Text
		}
		heard <- e.Type
	}, func() { close(ended) })

	wait := func(want string) {
		t.Helper()
		for late := time.After(20 * time.Second); ; {
			select {
			case got := <-heard:
				if got == want {
					return
				}
			case <-late:
				t.Fatalf("never heard %q", want)
			}
		}
	}
	wait("ready")
	// Text comes through standard input, newlines and all.
	if sent := ask(t, profile, "The kart slides wide.\nEvery time.", "send", chat.ID, "-"); sent.Error != nil {
		t.Fatalf("send: %+v", sent.Error)
	}
	wait("message: The kart slides wide.\nEvery time.")

	l.Stop()
	select {
	case <-ended:
	default:
		t.Fatal("Stop returned before the command was over")
	}
	if a := ask(t, profile, "", "messages", "nowhere"); a.Error == nil || a.Error.Message == "" {
		t.Fatalf("a failure should say why, got %+v", a)
	}
}

// iOS allows a little time after an app leaves the screen. A message still on
// its way then has to stay in the profile, and the profile has to be let go of.
func TestGivingUpKeepsTheMessage(t *testing.T) {
	db, err := server.Open(filepath.Join(t.TempDir(), "server"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	s, err := server.New(db)
	if err != nil {
		t.Fatal(err)
	}
	// While stuck, the server takes a request and never answers, like a network that went away.
	var stuck atomic.Bool
	asked, release := make(chan struct{}, 100), make(chan struct{})
	web := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if stuck.Load() {
			asked <- struct{}{}
			select {
			case <-release:
			case <-r.Context().Done():
			}
			return
		}
		s.Handler().ServeHTTP(w, r)
	}))
	defer web.Close()
	defer close(release)

	profile := filepath.Join(t.TempDir(), "profile")
	ask(t, profile, "", "server", "use", web.URL)
	chat := ask(t, profile, "", "start", "--name=Robin", "--", "Tiny Kart")
	stuck.Store(true)
	done := make(chan []byte)
	go func() { done <- Run([]string{"--profile", profile, "--json", "send", "--", chat.ID, "-"}, "On my way") }()
	<-asked
	start := time.Now()
	GiveUp()
	select {
	case <-done:
	case <-time.After(5 * time.Second):
		t.Fatal("the command is still waiting")
	}
	if d := time.Since(start); d > 3*time.Second {
		t.Fatalf("giving up took %v", d)
	}
	stuck.Store(false)
	ask(t, profile, "", "sync")
	var ms []struct {
		Text    string
		Pending bool
	}
	if err := json.Unmarshal(Run([]string{"--profile", profile, "--json", "messages", chat.ID}, ""), &ms); err != nil {
		t.Fatal(err)
	}
	if last := ms[len(ms)-1]; last.Text != "On my way" || last.Pending {
		t.Fatalf("the message didn't go later: %+v", ms)
	}
}

// A connection can die without a word when a phone changes networks. Commands
// in one process must not wait on each other's.
func TestCommandsDoNotShareConnections(t *testing.T) {
	db, err := server.Open(filepath.Join(t.TempDir(), "server"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	s, err := server.New(db)
	if err != nil {
		t.Fatal(err)
	}
	var mu sync.Mutex
	from := map[string]bool{}
	web := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		from[r.RemoteAddr] = true
		mu.Unlock()
		s.Handler().ServeHTTP(w, r)
	}))
	defer web.Close()
	profile := filepath.Join(t.TempDir(), "profile")
	ask(t, profile, "", "server", "use", web.URL)
	count := func() int { mu.Lock(); defer mu.Unlock(); return len(from) }
	chat := ask(t, profile, "", "start", "--name=Robin", "--", "Tiny Kart")
	before := count()
	ask(t, profile, "Hello", "send", "--", chat.ID, "-")
	if count() == before {
		t.Fatal("the second command used the first one's connection")
	}
}

// On Linux the app is hilltop-desktop, which an agent can't use. The command is installed beside it.
func TestTheAgentPromptNamesTheCommandAndNotTheApp(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("the command isn't beside the app there yet")
	}
	db, err := server.Open(filepath.Join(t.TempDir(), "server"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	s, err := server.New(db)
	if err != nil {
		t.Fatal(err)
	}
	web := httptest.NewServer(s.Handler())
	defer web.Close()
	profile := filepath.Join(t.TempDir(), "profile")
	ask(t, profile, "", "server", "use", web.URL)
	ask(t, profile, "", "start", "--name=Robin", "--", "Tiny Kart")
	prompt := func() string {
		var out struct{ Prompt string }
		if err := json.Unmarshal(Run([]string{"--profile", profile, "--json", "prompt", "Tiny Kart"}, ""), &out); err != nil || out.Prompt == "" {
			t.Fatalf("no prompt: %v", err)
		}
		return out.Prompt
	}

	exe, err := os.Executable()
	if err != nil {
		t.Fatal(err)
	}
	if exe, err = filepath.EvalSymlinks(exe); err != nil {
		t.Fatal(err)
	}
	if p := prompt(); strings.Contains(p, filepath.Base(exe)) || strings.Contains(p, "computer, use") {
		t.Fatalf("the app offers itself as the command:\n%s", p)
	}
	beside := filepath.Join(filepath.Dir(exe), "hilltop")
	if err := os.WriteFile(beside, nil, 0755); err != nil {
		t.Fatal(err)
	}
	defer os.Remove(beside)
	if p := prompt(); !strings.Contains(p, "On Robin's computer, use "+beside) {
		t.Fatalf("the prompt doesn't name %s:\n%s", beside, p)
	}
}

// Someone who stops waiting for their other device isn't signed in later, when
// the approval comes after all.
func TestGivingUpOnOneCommand(t *testing.T) {
	db, err := server.Open(filepath.Join(t.TempDir(), "server"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	s, err := server.New(db)
	if err != nil {
		t.Fatal(err)
	}
	web := httptest.NewServer(s.Handler())
	defer web.Close()

	desk, laptop := filepath.Join(t.TempDir(), "desk"), filepath.Join(t.TempDir(), "laptop")
	ask(t, desk, "", "server", "use", web.URL)
	if a := ask(t, desk, `{"username":"robin","password":"four small karts"}`, "account", "create", "--from-json"); a.Error != nil {
		t.Fatalf("create: %+v", a.Error)
	}
	var pairing struct{ ID, URL string }
	if err := json.Unmarshal(Run([]string{"--profile", desk, "--json", "pair", "start"}, ""), &pairing); err != nil || pairing.URL == "" {
		t.Fatalf("pair start: %+v %v", pairing, err)
	}
	stop, giveUp := context.WithCancel(context.Background())
	ended := make(chan []byte)
	go func() {
		ended <- RunUntil(stop, []string{"--profile", laptop, "--json", "pair", "join", "-"}, pairing.URL)
	}()
	var status struct{ State string }
	for late := time.Now().Add(20 * time.Second); status.State != "requested"; time.Sleep(20 * time.Millisecond) {
		if time.Now().After(late) {
			t.Fatal("never asked for approval")
		}
		_ = json.Unmarshal(Run([]string{"--profile", desk, "--json", "pair", "status", "-"}, pairing.ID), &status)
	}
	giveUp()
	select {
	case <-ended:
	case <-time.After(5 * time.Second):
		t.Fatal("still waiting")
	}
	ask(t, desk, pairing.ID, "pair", "approve", "-")
	var account struct {
		SignedIn bool `json:"signed_in"`
	}
	if err := json.Unmarshal(Run([]string{"--profile", laptop, "--json", "account"}, ""), &account); err != nil || account.SignedIn {
		t.Fatalf("signed in after giving up: %+v %v", account, err)
	}
}
