package main

import (
	"context"
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"net/http"
	"net/http/httptest"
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

func TestBridgeUpdateFlow(t *testing.T) {
	t.Setenv("HILLTOP_HOME", filepath.Join(t.TempDir(), "profile"))
	t.Setenv("XDG_CACHE_HOME", t.TempDir())
	public, private, _ := ed25519.GenerateKey(nil)
	payload := []byte("signed android apk")
	sum := sha256.Sum256(payload)
	hexSum := hex.EncodeToString(sum[:])

	var srv *httptest.Server
	srv = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/newest.json":
			signed, _ := json.Marshal(map[string]string{
				"version": "0.17.0",
				"url":     srv.URL + "/Hilltop-0.17.0.apk",
				"sha256":  hexSum,
			})
			sig := base64.StdEncoding.EncodeToString(ed25519.Sign(private, signed))
			json.NewEncoder(w).Encode(map[string]string{"signed": string(signed), "signature": sig})
		case "/Hilltop-0.17.0.apk":
			w.Write(payload)
		default:
			http.NotFound(w, r)
		}
	}))
	defer srv.Close()

	prevVersion, prevKey, prevNewest, prevUpdater := appVersion, updateKey, newest, updater
	appVersion, updateKey, newest = "0.16.3", base64.StdEncoding.EncodeToString(public), srv.URL+"/newest.json"
	updater = newUpdater()
	defer func() { appVersion, updateKey, newest, updater = prevVersion, prevKey, prevNewest, prevUpdater }()

	original := outgoing
	outgoing = make(chan []byte, 32)
	defer func() { outgoing = original }()

	exchange("start", nil)
	defer exchange("stop", nil)

	// Wait until the background check finishes and emits ready.
	for {
		var msg struct {
			Event string
			Data  json.RawMessage
		}
		if err := json.Unmarshal(<-outgoing, &msg); err != nil {
			t.Fatal(err)
		}
		if msg.Event != "update" {
			continue
		}
		var u struct {
			State   string
			Version string
		}
		if err := json.Unmarshal(msg.Data, &u); err != nil {
			t.Fatal(err)
		}
		if u.State == "ready" {
			if u.Version != "0.17.0" {
				t.Fatalf("version: %+v", u)
			}
			break
		}
	}
	path := string(exchange("update-path", nil))
	if filepath.Base(path) != "Hilltop-0.17.0.apk" {
		t.Fatalf("update-path: %q", path)
	}
}
