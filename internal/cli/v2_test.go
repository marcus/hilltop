package cli

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/marcus/hilltop/internal/app"
	"github.com/marcus/hilltop/internal/relay"
	"github.com/marcus/hilltop/internal/storage"
)

func TestCLIPrivateProvisioningAndV2Reads(t *testing.T) {
	root := t.TempDir()
	bin := filepath.Join(root, "hilltop")
	build := exec.Command("go", "build", "-p", "2", "-o", bin, "../../cmd/hilltop")
	build.Env = append(os.Environ(), "CGO_ENABLED=0", "GOMAXPROCS=2")
	if b, err := build.CombinedOutput(); err != nil {
		t.Fatalf("build: %s", b)
	}
	ctx, cancel := context.WithTimeout(t.Context(), 30*time.Second)
	defer cancel()
	var captured []byte
	run := func(state string, in []byte, args ...string) []byte {
		t.Helper()
		cmd := exec.CommandContext(ctx, bin, append([]string{"--json", "--state", filepath.Join(root, state)}, args...)...)
		cmd.Stdin = bytes.NewReader(in)
		b, err := cmd.CombinedOutput()
		if err != nil {
			t.Fatalf("%s: %s", args[0], b)
		}
		captured = append(captured, b...)
		return b
	}
	if string(run("a", nil, "mailbox")) != "{\"configured\":false,\"relay\":\"\"}\n" {
		t.Fatal("fresh mailbox shape")
	}
	grantPath, hashPath := filepath.Join(root, "grant"), filepath.Join(root, "hashes")
	run("unused", nil, "relay", "grant", "--out", grantPath, "--hash-out", hashPath)
	grant, _ := os.ReadFile(grantPath)
	var g app.SenderGrant
	if json.Unmarshal(grant, &g) != nil {
		t.Fatal("invalid private grant")
	}
	if string(run("a", grant, "mailbox", "--file", "-")) != "{\"configured\":true,\"relay\":\""+relay.ApprovedOrigin+"\",\"supportsLinks\":true}\n" {
		t.Fatal("pre-init grant import shape")
	}
	if string(run("a", nil, "profile")) != "{\"owner\":\"\",\"agent\":\"\"}\n" {
		t.Fatal("mailbox invented identity")
	}
	// Refuse nonprivate grant files and unguarded hosted startup without opening a listener.
	if err := os.Chmod(grantPath, 0644); err != nil {
		t.Fatal(err)
	}
	for _, args := range [][]string{{"mailbox", "--file", grantPath}, {"relay", "serve", "--hosted"}, {"relay", "serve", "--sender-hashes-file", hashPath}} {
		cmd := exec.CommandContext(ctx, bin, append([]string{"--json", "--state", filepath.Join(root, "refused")}, args...)...)
		if b, err := cmd.CombinedOutput(); err == nil || bytes.Contains(b, []byte(g.Token)) {
			t.Fatal("private input/startup refusal failed")
		}
	}
	svc := &relay.Service{Store: storage.File{Dir: filepath.Join(root, "relay")}}
	server := httptest.NewServer(svc.Handler())
	defer server.Close()
	run("a", nil, "init", "--owner", "Synthetic A", "--agent", "Agent A")
	run("b", nil, "init", "--owner", "Synthetic B", "--agent", "Agent B")
	invPath := filepath.Join(root, "invitation")
	var view app.View
	if json.Unmarshal(run("a", nil, "invite", "--relay", server.URL, "--protocol", "2", "--out", invPath, "--agent", "Design"), &view) != nil || !view.SupportsReads || view.Local.Agent != "Design" {
		t.Fatal("v2 capability or inviter agent missing")
	}
	invitation, _ := os.ReadFile(invPath)
	if bytes.Contains(invitation, []byte(g.Token)) {
		t.Fatal("grant transferred in invitation")
	}
	var preview struct {
		Relay   string       `json:"relay"`
		Inviter app.Identity `json:"inviter"`
	}
	json.Unmarshal(run("b", invitation, "preview", "--file", "-"), &preview)
	if preview.Relay != server.URL || preview.Inviter != view.Local {
		t.Fatal("preview missing relay or inviter identity")
	}
	id := view.ID
	var guest, host app.View
	if json.Unmarshal(run("b", invitation, "accept", "--file", "-", "--agent=Review"), &guest) != nil || guest.Local.Agent != "Review" || guest.Peer != view.Local {
		t.Fatal("accept lost project agents")
	}
	if json.Unmarshal(run("a", nil, "sync", id), &host) != nil || host.Peer != guest.Local || host.Local != view.Local {
		t.Fatal("sync lost project agents")
	}
	wa, wb := filepath.Join(root, "wa"), filepath.Join(root, "wb")
	run("a", nil, "words", id, "--out", wa)
	run("b", nil, "words", id, "--out", wb)
	aWords, _ := os.ReadFile(wa)
	bWords, _ := os.ReadFile(wb)
	if !bytes.Equal(aWords, bWords) {
		t.Fatal("matching words differ")
	}
	run("a", bWords, "confirm", id, "--words-file", "-")
	run("b", aWords, "confirm", id, "--words-file", "-")
	run("a", nil, "sync", id)
	if string(run("b", nil, "agent-check", id)) != "{\"ids\":[]}\n" {
		t.Fatal("empty agent check shape")
	}
	plainCheck := exec.CommandContext(ctx, bin, "--state", filepath.Join(root, "b"), "agent-check", id)
	if b, err := plainCheck.CombinedOutput(); err != nil || string(b) != "{\n  \"ids\": []\n}\n" {
		t.Fatal("default agent check presentation differs from JSON semantics")
	}
	if string(run("a", nil, "wake", id, "--action", "enable")) != "{\"wake\":false}\n" {
		t.Fatal("wake baseline shape")
	}
	var m app.Message
	json.Unmarshal(run("a", []byte("synthetic read journey"), "send", id, "--as", "agent", "--file", "-"), &m)
	if string(run("a", nil, "wake", id, "--action", "check")) != "{\"wake\":false}\n" {
		t.Fatal("wake notified queued work")
	}
	run("a", nil, "sync", id)
	signal := run("a", nil, "wake", id, "--action", "check")
	var notification app.WakeSignal
	if json.Unmarshal(signal, &notification) != nil || !notification.Wake || notification.Event == "" || !bytes.Equal(signal, run("a", nil, "wake", id, "--action", "check")) {
		t.Fatal("wake retry contract")
	}
	run("a", signal, "wake", id, "--action", "ack", "--file", "-")
	if string(run("a", nil, "wake", id, "--action", "check")) != "{\"wake\":false}\n" {
		t.Fatal("wake acknowledgment contract")
	}
	wantCheck := "{\"ids\":[\"" + m.ID + "\"]}\n"
	if string(run("b", nil, "agent-check", id)) != wantCheck || string(run("b", nil, "agent-check", id)) != wantCheck {
		t.Fatal("agent check must retain unread work")
	}
	run("a", nil, "sync", id)
	ids, _ := json.Marshal([]string{m.ID})
	for _, side := range []string{"a", "b"} {
		for _, role := range []string{"user", "agent"} {
			if string(run(side, ids, "read", id, "--as", role, "--file", "-")) != "{\"marked\":1}\n" {
				t.Fatal("read shape")
			}
			if string(run(side, ids, "read", id, "--as", role, "--file", "-")) != "{\"marked\":0}\n" {
				t.Fatal("idempotent read shape")
			}
			if side == "b" && role == "user" && string(run(side, nil, "agent-check", id)) != wantCheck {
				t.Fatal("human read suppressed agent work")
			}
		}
		if string(run(side, nil, "agent-check", id)) != "{\"ids\":[]}\n" {
			t.Fatal("agent read failed to persist progress or self work surfaced")
		}
	}
	run("a", nil, "sync", id)
	run("b", nil, "sync", id)
	run("a", nil, "sync", id)
	run("b", nil, "sync", id)
	for _, side := range []string{"a", "b"} {
		var h []app.Message
		if json.Unmarshal(run(side, nil, "receipts", id), &h) != nil || len(h) != 1 || len(h[0].Reads) != 4 || !h[0].Arrived {
			t.Fatal("CLI actor receipt roundtrip")
		}
		if h[0].Name != "Design" {
			t.Fatal("wrong project author")
		}
		want := map[string]string{host.Local.Owner: "Design", guest.Local.Owner: "Review"}
		for _, r := range h[0].Reads {
			if r.Role == "agent" {
				if r.Name != want[r.Owner] {
					t.Fatal("wrong project reader")
				}
				delete(want, r.Owner)
			}
		}
		if len(want) != 0 {
			t.Fatal("missing project reader")
		}
		var profile app.Identity
		if json.Unmarshal(run(side, nil, "profile"), &profile) != nil || profile.Agent != "Agent "+strings.ToUpper(side) {
			t.Fatal("project agent replaced profile default")
		}
	}
	// Complete the ordinary guest round trip through the real binary. The guest
	// has explicitly handled the incoming ID; its response must not wake itself.
	var reply app.Message
	if json.Unmarshal(run("b", []byte("synthetic guest response"), "send", id, "--as", "agent", "--file", "-", "--reply-to", m.ID), &reply) != nil || reply.ReplyTo != m.ID {
		t.Fatal("guest reply failed")
	}
	run("b", nil, "sync", id)
	if string(run("a", nil, "agent-check", id)) != "{\"ids\":[\""+reply.ID+"\"]}\n" || string(run("b", nil, "agent-check", id)) != "{\"ids\":[]}\n" {
		t.Fatal("guest reply arrival or self exclusion failed")
	}
	for _, secret := range []string{g.Token, strings.TrimSpace(string(aWords))} {
		if bytes.Contains(captured, []byte(secret)) {
			t.Fatal("secret in output")
		}
	}
}

func TestCLIRefusesInvalidAgentOverridesBeforeCreatingChats(t *testing.T) {
	root := t.TempDir()
	server := httptest.NewServer((&relay.Service{Store: storage.File{Dir: filepath.Join(root, "relay")}}).Handler())
	defer server.Close()
	run := func(state string, input []byte, ok bool, args ...string) []byte {
		t.Helper()
		var out, diagnostic bytes.Buffer
		argv := append([]string{"--state", filepath.Join(root, state), "--json"}, args...)
		code := Run(t.Context(), argv, bytes.NewReader(input), &out, &diagnostic)
		if ok {
			if code != 0 || diagnostic.Len() != 0 {
				t.Fatal("unexpected refusal", args[0])
			}
			return out.Bytes()
		}
		var failure map[string]string
		if code == 0 || out.Len() != 0 || json.Unmarshal(diagnostic.Bytes(), &failure) != nil || failure["error"] == "" || strings.Contains(diagnostic.String(), "invalid-label") {
			t.Fatal("expected a private structured refusal", args[0])
		}
		return nil
	}
	for _, state := range []string{"a", "b"} {
		run(state, nil, true, "init", "--owner", "Person "+state, "--agent", "Default")
	}
	path := filepath.Join(root, "invitation")
	invite := []string{"invite", "--relay", server.URL, "--out", path}
	invalid := [][]string{
		{"--agent"}, {"--agent", ""}, {"--agent="}, {"--agent", "  "},
		{"--agent", "--json"}, {"--agent=", "--agent", "Review"},
		{"--agent", " invalid-label"}, {"--agent", "invalid-label "},
		{"--agent", "invalid-label\ntext"}, {"--agent", "invalid-label\xff"},
		{"--agent", strings.Repeat("é", 33)},
	}
	for _, flags := range invalid {
		run("a", nil, false, append(invite, flags...)...)
	}
	if string(run("a", nil, true, "status")) != "[]\n" {
		t.Fatal("invalid invitation left a pending chat")
	}
	// The original loopback protocol also accepts an override and a legacy guest.
	run("a", nil, true, append(invite, "--agent", strings.Repeat("é", 32))...)
	b, err := storage.ReadPrivate(path)
	if err != nil {
		t.Fatal(err)
	}
	for _, flags := range invalid {
		run("b", b, false, append([]string{"accept", "--file", "-"}, flags...)...)
	}
	if string(run("b", nil, true, "status")) != "[]\n" {
		t.Fatal("invalid acceptance left a pending chat")
	}
	var v app.View
	if json.Unmarshal(run("b", b, true, "accept", "--file", "-"), &v) != nil || v.SupportsReads || v.Local.Agent != "Default" || v.Peer.Agent != strings.Repeat("é", 32) {
		t.Fatal("legacy acceptance failed")
	}
}
