package client

import (
	"encoding/json"
	"errors"
	"net/http"
	"strings"
	"testing"

	"github.com/marcus/hilltop/internal/meet/proto"
)

// On a closed server, someone who isn't signed in is told why, and keeps no chat that never was.
func TestAClosedServerSaysSo(t *testing.T) {
	p := newPlace(t)
	p.s.Closed = true
	robin := p.person("Robin")

	_, err := robin.Start(ctx, "Kart", "", "", "")
	var ce *Error
	if !errors.As(err, &ce) || ce.Code != proto.ErrForbidden || !strings.Contains(ce.Message, "signed-in people") {
		t.Fatalf("starting a chat: %v", err)
	}
	if chats := must(robin.Chats()); len(chats) != 0 {
		t.Fatalf("a chat the server refused was kept: %+v", chats)
	}

	_, err = robin.CreateAccount(ctx, CreateAccountOptions{Username: "robin", Password: "correct-horse", KDF: &fastKDF})
	if !errors.As(err, &ce) || ce.Code != proto.ErrForbidden || !strings.Contains(ce.Message, "whoever runs it") {
		t.Fatalf("creating an account: %v", err)
	}

	// Nothing changes on a server that isn't closed.
	p.s.Closed = false
	if v := must(robin.Start(ctx, "Kart", "", "", "")); v.State != Active {
		t.Fatalf("an open server: %+v", v)
	}
}

// The reason comes from the server's answer to the chat itself, not from what the chat looks like afterwards.
func TestOnlyARefusedChatIsCalledRefused(t *testing.T) {
	// answers every later read of a chat the way given, and lets the rest through.
	reads := func(p *place, answer func(http.ResponseWriter)) {
		inner := *p.handler.Load()
		var h http.Handler = http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			if r.Method == "GET" && strings.HasPrefix(r.URL.Path, "/v1/chats/") {
				answer(w)
				return
			}
			inner.ServeHTTP(w, r)
		})
		p.handler.Store(&h)
	}
	var ce *Error

	// Closed, and nothing after the refusal gets through: still a refusal, still no chat kept.
	p := newPlace(t)
	p.s.Closed = true
	reads(p, func(w http.ResponseWriter) { http.Error(w, "unavailable", http.StatusServiceUnavailable) })
	robin := p.person("Robin")
	if _, err := robin.Start(ctx, "Kart", "", "", ""); !errors.As(err, &ce) || ce.Code != proto.ErrForbidden {
		t.Fatalf("refused, then unreachable: %v", err)
	}
	if chats := must(robin.Chats()); len(chats) != 0 {
		t.Fatalf("a chat the server refused was kept: %+v", chats)
	}

	// Open, the chat was taken, and it is gone by the first read. That is a chat that ended, as before.
	p = newPlace(t)
	reads(p, func(w http.ResponseWriter) {
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(http.StatusNotFound)
		json.NewEncoder(w).Encode(&proto.Error{Code: proto.ErrNotFound})
	})
	sam := p.person("Sam")
	v, err := sam.Start(ctx, "Kart", "", "", "")
	if err != nil || v.State != Gone {
		t.Fatalf("taken, then gone: %+v %v", v, err)
	}
	if chats := must(sam.Chats()); len(chats) != 1 {
		t.Fatalf("an ended chat was dropped: %+v", chats)
	}
}
