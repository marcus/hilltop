package main

import (
	"bytes"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"sync"
	"testing"

	"github.com/marcus/hilltop/internal/app"
	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/storage"
)

func sender(t *testing.T) (*app.Service, string, string) {
	t.Helper()
	dir, id := filepath.Join(t.TempDir(), "state"), cryptokit.ID()
	s := &app.Service{Store: storage.File{Dir: dir}}
	var state app.State
	if err := s.Store.Update(&state, func() error {
		state.Conversations = map[string]*app.Conversation{id: {ID: id, Invitation: app.Invite{Version: 2}, Confirmed: true, PeerConfirmed: true}}
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	if _, err := s.Wake(id, "enable", ""); err != nil {
		t.Fatal(err)
	}
	var next app.State
	if err := s.Store.Update(&next, func() error {
		next.Conversations[id].Messages = []app.Message{{ID: cryptokit.ID(), Outgoing: true, Sent: true, Body: "synthetic content"}}
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	return s, dir, id
}

// A local mock accepts an event once, loses its first response, then deduplicates
// the retry. The actual command entry path must ack only after a successful POST.
func TestFiniteAdapterMockSinkRetryAndDisable(t *testing.T) {
	s, dir, id := sender(t)
	token := cryptokit.Token()
	var mu sync.Mutex
	seen := map[string]bool{}
	posts, accepted := 0, 0
	var invalid bool
	sink := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		defer mu.Unlock()
		posts++
		b, _ := io.ReadAll(io.LimitReader(r.Body, 1024))
		var signal app.WakeSignal
		var shape map[string]json.RawMessage
		if r.Method != "POST" || r.Header.Get("Authorization") != "Bearer "+token || r.Header.Get("Content-Type") != "application/json" || json.Unmarshal(b, &signal) != nil || !signal.Wake || len(signal.Event) != 32 || json.Unmarshal(b, &shape) != nil || len(shape) != 2 {
			invalid = true
			w.WriteHeader(400)
			return
		}
		if !seen[signal.Event] {
			seen[signal.Event] = true
			accepted++
		}
		if posts == 1 {
			w.WriteHeader(503) // Accepted work, ambiguous delivery to the sender.
			return
		}
		w.WriteHeader(204)
	}))
	defer sink.Close()
	cfgPath := filepath.Join(t.TempDir(), "notification.json")
	b, _ := json.Marshal(config{URL: sink.URL, BearerToken: token})
	if err := storage.WritePrivate(cfgPath, b); err != nil {
		t.Fatal(err)
	}
	invoke := func(want int) []byte {
		t.Helper()
		var out, errs bytes.Buffer
		code := run(t.Context(), []string{"--state", dir, "--chat", id, "--config", cfgPath}, &out, &errs)
		if code != want || bytes.Contains(errs.Bytes(), []byte(token)) || bytes.Contains(errs.Bytes(), []byte(sink.URL)) || bytes.Contains(out.Bytes(), []byte("synthetic content")) {
			t.Fatal("adapter result or privacy contract failed")
		}
		return out.Bytes()
	}
	invoke(1)
	if signal, err := s.Wake(id, "check", ""); err != nil || !signal.Wake {
		t.Fatal("failed delivery lost pending signal")
	}
	invoke(0)
	if string(invoke(0)) != "{\"wake\":false}\n" {
		t.Fatal("acked notification repeated")
	}
	mu.Lock()
	if invalid || posts != 2 || accepted != 1 {
		t.Fatal("mock sink did not deduplicate retry")
	}
	mu.Unlock()
	if _, err := s.Wake(id, "disable", ""); err != nil {
		t.Fatal(err)
	}
	if string(invoke(0)) != "{\"wake\":false}\n" {
		t.Fatal("disabled adapter notified")
	}
}

func TestAdapterConfigAndRedirectRefusal(t *testing.T) {
	s, _, id := sender(t)
	token := cryptokit.Token()
	var reached bool
	target := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { reached = true }))
	defer target.Close()
	redirect := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { http.Redirect(w, r, target.URL, 307) }))
	defer redirect.Close()
	if _, err := deliver(t.Context(), s, id, config{URL: redirect.URL, BearerToken: token}); err == nil {
		t.Fatal("redirect accepted")
	}
	if reached {
		t.Fatal("redirect destination reached")
	}
	for _, u := range []string{"http://example.invalid/hook", "https://user:password@example.invalid", "https://example.invalid/#fragment", "invalid"} {
		path := filepath.Join(t.TempDir(), "config.json")
		b, _ := json.Marshal(config{URL: u})
		if err := storage.WritePrivate(path, b); err != nil {
			t.Fatal(err)
		}
		if _, err := loadConfig(path); err == nil {
			t.Fatal("unsafe config accepted")
		}
	}
	path := filepath.Join(t.TempDir(), "not-private.json")
	if err := os.WriteFile(path, []byte(`{"url":"https://example.invalid/hook"}`), 0600); err != nil {
		t.Fatal(err)
	}
	// A private umask can remove the group and other read bits at creation.
	if err := os.Chmod(path, 0644); err != nil {
		t.Fatal(err)
	}
	if _, err := loadConfig(path); err == nil {
		t.Fatal("nonprivate config accepted")
	}
	var out, errs bytes.Buffer
	if run(t.Context(), []string{"--config", token}, &out, &errs) == 0 || bytes.Contains(errs.Bytes(), []byte(token)) {
		t.Fatal("argument refusal echoed input")
	}
}
