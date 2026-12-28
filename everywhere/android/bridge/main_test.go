package main

import (
	"context"
	"encoding/json"
	"path/filepath"
	"testing"
)

func TestScreenReturns(t *testing.T) {
	t.Setenv("HILLTOP_HOME", filepath.Join(t.TempDir(), "profile"))
	t.Setenv("XDG_CACHE_HOME", t.TempDir())
	original := outgoing
	outgoing = make(chan []byte, 16)
	defer func() { outgoing = original }()
	ask := func(method string, args ...any) json.RawMessage {
		t.Helper()
		exchange("call", message(map[string]any{"id": method, "method": method, "args": args}))
		for {
			var reply struct {
				ID   string
				Data json.RawMessage
			}
			if err := json.Unmarshal(<-outgoing, &reply); err != nil {
				t.Fatal(err)
			}
			if reply.ID == method {
				return reply.Data
			}
		}
	}
	exchange("start", nil)
	defer exchange("stop", nil)
	first := active
	exchange("start", nil)
	if first != active {
		t.Fatal("started a second listener")
	}
	if got := string(ask("Run", []string{"chats", "--local"}, "")); got != "[]" {
		t.Fatalf("chats: %s", got)
	}
	exchange("stop", nil)
	if first.Err() != context.Canceled {
		t.Fatal("left the listener running")
	}
	// A final pagehide can reach Go after Android has stopped the screen.
	const draft = `{"drafts":{"kart":"Wider here? 🏁"}}`
	ask("Keep", draft)
	exchange("start", nil)
	var beginning struct {
		Kept  json.RawMessage
		Front bool
	}
	if json.Unmarshal(ask("Begin"), &beginning) != nil || !beginning.Front || string(beginning.Kept) != draft {
		t.Fatalf("back in the app: %+v", beginning)
	}
}
