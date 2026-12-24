package cli

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"

	"github.com/marcus/hilltop/internal/meet/client"
	"github.com/marcus/hilltop/internal/meet/server"
)

func TestDeviceLinkCLIAndDuplicateNameViews(t *testing.T) {
	db, err := server.Open(filepath.Join(t.TempDir(), "server"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	s, err := server.New(db)
	if err != nil {
		t.Fatal(err)
	}
	h := httptest.NewServer(s.Handler())
	defer h.Close()

	run := func(profile string, args ...string) (int, string, string) {
		t.Helper()
		var out, errs bytes.Buffer
		code := Run(context.Background(), "hilltop", append([]string{"--profile", profile}, args...), strings.NewReader(""), &out, &errs)
		return code, out.String(), errs.String()
	}

	mac := filepath.Join(t.TempDir(), "mac")
	phone := filepath.Join(t.TempDir(), "phone")
	twin := filepath.Join(t.TempDir(), "twin")

	// Help includes device-link.
	if code, out, _ := run(mac, "help", "accounts"); code != 0 || !strings.Contains(out, "device-link CHAT") {
		t.Fatalf("help accounts missing device-link: code=%d", code)
	}
	if code, out, _ := run(mac, "device-link", "--help"); code != 0 || !strings.Contains(out, "10 minutes") {
		t.Fatalf("device-link --help: code=%d out=%s", code, out)
	}

	run(mac, "server", "use", h.URL)
	if code, _, errs := run(mac, "start", "Studio", "--name", "Roy"); code != 0 {
		t.Fatalf("start: %s", errs)
	}
	if code, _, errs := run(mac, "send", "Studio", "Hello from Mac"); code != 0 {
		t.Fatalf("send: %s", errs)
	}

	// Human output of device-link mentions 10 minutes and prints the URL.
	code, humanOut, errs := run(mac, "device-link", "Studio")
	if code != 0 || !strings.Contains(humanOut, "/join#") || !strings.Contains(humanOut, "10 minutes") {
		t.Fatalf("device-link human: code=%d out=%q err=%q", code, humanOut, errs)
	}

	// JSON output of device-link returns LinkView with history="seat".
	code, jsonOut, errs := run(mac, "device-link", "Studio", "--json")
	if code != 0 {
		t.Fatalf("device-link json: %s", errs)
	}
	var link client.LinkView
	if err := json.Unmarshal([]byte(jsonOut), &link); err != nil || link.History != "seat" || link.URL == "" {
		t.Fatalf("device-link json = %s (%v)", jsonOut, err)
	}

	// Look on phone prints the own-device text and JSON flags.
	code, lookText, errs := run(phone, "look", link.URL)
	if code != 0 || strings.TrimSpace(lookText) != `Open "Studio" on this device as Roy.` {
		t.Fatalf("look text: code=%d out=%q err=%q", code, lookText, errs)
	}
	code, lookJSON, errs := run(phone, "look", link.URL, "--json")
	if code != 0 {
		t.Fatalf("look json: %s", errs)
	}
	var inv client.Invitation
	if err := json.Unmarshal([]byte(lookJSON), &inv); err != nil || !inv.OwnDevice || inv.Person != "Roy" {
		t.Fatalf("look json = %s (%v)", lookJSON, err)
	}

	// Join on phone without --name opens the same seat.
	code, joinJSON, errs := run(phone, "join", link.URL, "--json")
	if code != 0 {
		t.Fatalf("join: %s", errs)
	}
	var view client.ChatView
	if err := json.Unmarshal([]byte(joinJSON), &view); err != nil || view.Me != "Roy" || len(view.Members) != 1 {
		t.Fatalf("join view = %s (%v)", joinJSON, err)
	}

	// Invite a second person also named "Roy" and verify messages --json carries seen_by_refs and reply_to.seat.
	code, invJSON, errs := run(mac, "invite", "Studio", "--history", "all", "--json")
	if code != 0 {
		t.Fatalf("invite: %s", errs)
	}
	var normalLink client.LinkView
	json.Unmarshal([]byte(invJSON), &normalLink)
	if code, _, errs := run(twin, "join", normalLink.URL, "--name", "Roy"); code != 0 {
		t.Fatalf("twin join: %s", errs)
	}
	if code, _, errs := run(twin, "read", "Studio"); code != 0 {
		t.Fatalf("twin read: %s", errs)
	}
	code, msgsJSON, errs := run(mac, "messages", "Studio", "--json")
	if code != 0 {
		t.Fatalf("messages: %s", errs)
	}
	var msgs []client.Message
	json.Unmarshal([]byte(msgsJSON), &msgs)
	var firstMsg *client.Message
	for i := range msgs {
		if msgs[i].Kind == "message" {
			firstMsg = &msgs[i]
			break
		}
	}
	if firstMsg == nil || len(firstMsg.SeenBy) != 1 || len(firstMsg.SeenByRefs) != 1 || firstMsg.SeenByRefs[0].Seat == firstMsg.From.Seat {
		t.Fatalf("expected distinct seen_by_refs for second Roy, got %+v", firstMsg)
	}

	// Reply from twin to Mac's message and check reply_to.seat.
	if code, _, errs := run(twin, "send", "Studio", "Got it", "--reply", firstMsg.ID); code != 0 {
		t.Fatalf("twin reply: %s", errs)
	}
	code, threadJSON, errs := run(mac, "messages", "Studio", "--thread", firstMsg.ID, "--json")
	if code != 0 {
		t.Fatalf("thread messages: %s", errs)
	}
	var threadMsgs []client.Message
	json.Unmarshal([]byte(threadJSON), &threadMsgs)
	last := threadMsgs[len(threadMsgs)-1]
	if last.ReplyTo == nil || last.ReplyTo.From != "Roy" || last.ReplyTo.Seat != firstMsg.From.Seat {
		t.Fatalf("expected reply_to.seat=%s, got %+v", firstMsg.From.Seat, last.ReplyTo)
	}
}
