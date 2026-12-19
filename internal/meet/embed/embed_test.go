package embed

import (
	"encoding/json"
	"net/http/httptest"
	"path/filepath"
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
