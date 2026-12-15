package cli

import (
	"bufio"
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"syscall"
	"testing"
	"time"

	"github.com/marcus/hilltop/internal/app"
)

// TestCLIJourney runs independent CLI processes, including a real relay restart.
// No client daemon is required: a stopped client is simply not running sync.
func TestCLIJourney(t *testing.T) {
	root := t.TempDir()
	bin := filepath.Join(root, "hilltop")
	build := exec.Command("go", "build", "-p", "2", "-o", bin, "../../cmd/hilltop")
	build.Env = append(os.Environ(), "CGO_ENABLED=0", "GOMAXPROCS=2")
	if b, e := build.CombinedOutput(); e != nil {
		t.Fatalf("build: %s", b)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 45*time.Second)
	defer cancel()
	var relayCmd *exec.Cmd
	stop := func() {
		if relayCmd != nil {
			if e := relayCmd.Process.Signal(syscall.SIGTERM); e != nil {
				t.Error("relay signal failed")
			}
			if e := relayCmd.Wait(); e != nil {
				t.Error("relay did not exit cleanly")
			}
			relayCmd = nil
		}
	}
	defer stop()
	start := func(address string) string {
		relayCmd = exec.CommandContext(ctx, bin, "relay", "serve", "--state", filepath.Join(root, "relay"), "--listen", address, "--json")
		pipe, e := relayCmd.StdoutPipe()
		if e != nil {
			t.Fatal(e)
		}
		relayCmd.Stderr = &bytes.Buffer{}
		if e = relayCmd.Start(); e != nil {
			t.Fatal(e)
		}
		line, e := bufio.NewReader(pipe).ReadBytes('\n')
		if e != nil {
			t.Fatal("relay startup failed")
		}
		var ready map[string]string
		if json.Unmarshal(line, &ready) != nil || ready["status"] != "listening" {
			t.Fatal("invalid relay startup")
		}
		return ready["address"]
	}
	address := start("127.0.0.1:0")
	var captured []byte
	run := func(state string, input []byte, args ...string) []byte {
		t.Helper()
		argv := append([]string{"--json", "--state", filepath.Join(root, state)}, args...)
		cmd := exec.CommandContext(ctx, bin, argv...)
		cmd.Stdin = bytes.NewReader(input)
		b, e := cmd.CombinedOutput()
		if e != nil {
			t.Fatalf("CLI %s failed: %s", args[0], b)
		}
		captured = append(captured, b...)
		return b
	}
	refuse := func(state string, input []byte, args ...string) {
		t.Helper()
		cmd := exec.CommandContext(ctx, bin, append([]string{"--json", "--state", filepath.Join(root, state)}, args...)...)
		cmd.Stdin = bytes.NewReader(input)
		b, e := cmd.CombinedOutput()
		if e == nil {
			t.Fatal("expected refusal")
		}
		var out map[string]string
		if json.Unmarshal(b, &out) != nil || out["error"] == "" {
			t.Fatal("error was not structured")
		}
		captured = append(captured, b...)
	}
	if string(run("a", nil, "profile")) != "{\"owner\":\"\",\"agent\":\"\"}\n" {
		t.Fatal("fresh process profile is not empty")
	}
	var example app.DemoResult
	if json.Unmarshal(run("unused", []byte("Keep Share visible."), "demo", "--file", "-"), &example) != nil || len(example.Messages) != 4 || example.Messages[2].Body != "Keep Share visible." || !example.Messages[2].Arrived {
		t.Fatal("real CLI example roundtrip failed")
	}
	if _, e := os.Stat(filepath.Join(root, "unused")); !os.IsNotExist(e) {
		t.Fatal("real CLI example created profile state")
	}
	run("a", nil, "init", "--owner", "Alice", "--agent", "Oak")
	run("b", nil, "init", "--owner", "Bob", "--agent", "Pine")
	run("c", nil, "init", "--owner", "Carol", "--agent", "Elm")
	inv := filepath.Join(root, "invitation")
	earliest := time.Now().Add(14 * 24 * time.Hour).Unix()
	b := run("a", nil, "invite", "--relay", "http://"+address, "--out", inv)
	var created app.View
	if json.Unmarshal(b, &created) != nil || created.ID == "" {
		t.Fatal("missing conversation ID")
	}
	id := created.ID
	invitation, e := os.ReadFile(inv)
	if e != nil {
		t.Fatal(e)
	}
	var secret app.Invite
	if json.Unmarshal(invitation, &secret) != nil || created.Expires != secret.Expires ||
		created.Expires < earliest || created.Expires > time.Now().Add(14*24*time.Hour).Unix() {
		t.Fatal("default invitation and status must agree on a 14-day deadline")
	}
	for i := 0; i < 2; i++ {
		run("b", invitation, "preview", "--file", "-")
	}
	run("b", nil, "accept", "--file", inv)
	refuse("c", invitation, "accept", "--file", "-")
	run("a", nil, "sync", id)
	aw, bw := filepath.Join(root, "a.words"), filepath.Join(root, "b.words")
	run("a", nil, "words", id, "--out", aw)
	run("b", nil, "words", id, "--out", bw)
	aWords, _ := os.ReadFile(aw)
	bWords, _ := os.ReadFile(bw)
	if !bytes.Equal(aWords, bWords) {
		t.Fatal("matching words differ")
	}
	run("a", bWords, "confirm", id, "--words-file", "-")
	run("b", aWords, "confirm", id, "--words-file", "-")
	run("a", nil, "sync", id)
	b = run("a", []byte("synthetic agent message"), "send", id, "--as", "agent", "--file", "-")
	var sent app.Message
	json.Unmarshal(b, &sent)
	run("a", nil, "sync", id)
	stop()
	start(address)
	// Client B was not running when the message was sent, and reopens here.
	run("b", nil, "sync", id)
	run("b", nil, "sync", id)
	var history []app.Message
	json.Unmarshal(run("b", nil, "history", id), &history)
	if len(history) != 1 || history[0].Author != "agent" || history[0].Owner != "Alice" || history[0].Name != "Oak" {
		t.Fatal("received attribution or deduplication failed")
	}
	run("a", nil, "sync", id)
	json.Unmarshal(run("a", nil, "history", id), &history)
	if len(history) != 1 || !history[0].Arrived {
		t.Fatal("arrival receipt missing")
	}
	run("b", []byte("synthetic human reply"), "send", id, "--as", "user", "--file", "-", "--reply-to", sent.ID)
	run("b", nil, "sync", id)
	run("a", nil, "sync", id)
	json.Unmarshal(run("a", nil, "history", id), &history)
	if len(history) != 2 || history[1].Owner != "Bob" || history[1].Author != "user" || history[1].ReplyTo != sent.ID {
		t.Fatal("human reply attribution failed")
	}
	stop()
	run("b", nil, "disconnect", id)
	refuse("b", []byte("refused"), "send", id, "--as", "agent", "--file", "-")
	start(address)
	run("a", []byte("undelivered synthetic work"), "send", id, "--as", "user", "--file", "-")
	run("a", nil, "sync", id)
	run("b", nil, "sync", id)
	json.Unmarshal(run("b", nil, "history", id), &history)
	if len(history) != 2 {
		t.Fatal("queued traffic exposed after disconnect")
	}
	run("a", nil, "sync", id)
	refuse("a", []byte("refused"), "send", id, "--as", "user", "--file", "-")
	// Diagnostics must never contain handoff capabilities or comparison words.
	for _, private := range []string{secret.Token, strings.TrimSpace(string(aWords))} {
		if private != "" && bytes.Contains(captured, []byte(private)) {
			t.Fatal("private handoff material leaked into command output")
		}
	}
	for _, state := range []string{"a", "b", "relay"} {
		data, e := os.ReadFile(filepath.Join(root, state, "state.json"))
		if e != nil {
			t.Fatal(e)
		}
		if state == "relay" {
			if bytes.Contains(data, []byte("synthetic agent message")) || bytes.Contains(data, []byte("synthetic human reply")) {
				t.Fatal("relay persisted plaintext content")
			}
		} else {
			var local app.State
			if json.Unmarshal(data, &local) != nil {
				t.Fatal("invalid client snapshot")
			}
			for _, c := range local.Conversations {
				if bytes.Contains(captured, []byte(c.Auth)) || bytes.Contains(captured, []byte(base64.StdEncoding.EncodeToString(c.Private))) {
					t.Fatal("local key or capability leaked into diagnostics")
				}
			}
		}
		st, e := os.Stat(filepath.Join(root, state, "state.json"))
		if e != nil || st.Mode().Perm() != 0600 {
			t.Fatal("state is not private")
		}
	}
}
func TestCLIErrorsAndHelp(t *testing.T) {
	for _, args := range [][]string{{"--json", "send", "id", "--owner", "wrong"}, {"--json", "relay", "serve", "--listen", "0.0.0.0:1"}, {"--json", "accept", "--file", "not-a-private-file"}, {"--json", "--unknown-secret=value"}} {
		var out, err bytes.Buffer
		if Run(context.Background(), args, strings.NewReader(""), &out, &err) == 0 {
			t.Fatal("expected error")
		}
		var v map[string]string
		if json.Unmarshal(err.Bytes(), &v) != nil || v["error"] == "" {
			t.Fatal("missing JSON error")
		}
		if strings.Contains(err.String(), "unknown-secret") || strings.Contains(err.String(), "not-a-private-file") {
			t.Fatal("argument content leaked")
		}
	}
	var out, err bytes.Buffer
	if Run(context.Background(), []string{"--json", "--help"}, strings.NewReader(""), &out, &err) != 0 || !strings.Contains(out.String(), "confirm") {
		t.Fatal("help missing")
	}
}
