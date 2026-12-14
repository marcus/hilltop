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
	if string(run("a", grant, "mailbox", "--file", "-")) != "{\"configured\":true,\"relay\":\""+relay.ApprovedOrigin+"\"}\n" {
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
	if json.Unmarshal(run("a", nil, "invite", "--relay", server.URL, "--protocol", "2", "--out", invPath), &view) != nil || !view.SupportsReads {
		t.Fatal("v2 capability missing")
	}
	invitation, _ := os.ReadFile(invPath)
	if bytes.Contains(invitation, []byte(g.Token)) {
		t.Fatal("grant transferred in invitation")
	}
	var preview map[string]any
	json.Unmarshal(run("b", invitation, "preview", "--file", "-"), &preview)
	if preview["relay"] != server.URL {
		t.Fatal("preview missing relay")
	}
	id := view.ID
	run("b", invitation, "accept", "--file", "-")
	run("a", nil, "sync", id)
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
	var m app.Message
	json.Unmarshal(run("a", []byte("synthetic read journey"), "send", id, "--as", "agent", "--file", "-"), &m)
	run("a", nil, "sync", id)
	run("b", nil, "sync", id)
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
	}
	for _, secret := range []string{g.Token, strings.TrimSpace(string(aWords))} {
		if bytes.Contains(captured, []byte(secret)) {
			t.Fatal("secret in output")
		}
	}
}
