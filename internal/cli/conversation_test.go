package cli

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/marcus/hilltop/internal/app"
	"github.com/marcus/hilltop/internal/relay"
	"github.com/marcus/hilltop/internal/storage"
)

func TestGuestSetupPrivateRerunPreviewAndExplicitAccept(t *testing.T) {
	root := t.TempDir()
	service := &relay.Service{Store: storage.File{Dir: filepath.Join(root, "relay")}}
	server := httptest.NewServer(service.Handler())
	defer server.Close()
	transport := mailboxCheck{Transport: relay.NewHTTP()}
	invoke := func(ok bool, input string, args ...string) app.GuestSetupResult {
		t.Helper()
		var out, diag bytes.Buffer
		argv := append([]string{"guest-setup", "--json", "--state", filepath.Join(root, "guest")}, args...)
		code := run(t.Context(), argv, strings.NewReader(input), &out, &diag, transport)
		if (code == 0) != ok {
			t.Fatalf("unexpected guest setup outcome: %s", diag.String())
		}
		var result app.GuestSetupResult
		if ok && json.Unmarshal(out.Bytes(), &result) != nil {
			t.Fatal("guest result schema")
		}
		return result
	}
	invoke(false, "", "--file", "-")
	fresh := invoke(true, "")
	if fresh.Initialized || !fresh.MailboxOK {
		t.Fatal("fresh readiness")
	}
	created := invoke(true, "", "--owner", "Robin", "--agent", "Oak")
	if !created.Created || created.Reused {
		t.Fatal("creation not distinguished")
	}
	reused := invoke(true, "")
	if !reused.Reused || reused.Created || reused.Profile != created.Profile {
		t.Fatal("separate invocation did not reuse identity")
	}
	invoke(false, "", "--owner", "Another", "--agent", "Oak")
	host := &app.Service{Store: storage.File{Dir: filepath.Join(root, "host")}, Relay: transport}
	if e := host.Init(app.Identity{Owner: "Sam", Agent: "Pine"}); e != nil {
		t.Fatal(e)
	}
	v, inv, e := host.InviteVersion(t.Context(), server.URL, time.Minute, 2)
	if e != nil {
		t.Fatal(e)
	}
	preview := invoke(true, string(inv), "--file", "-")
	if preview.PreviewID == "" || preview.Preview["relay"] != server.URL || preview.Chat != nil {
		t.Fatal("private preview")
	}
	status, e := host.Status(v.ID)
	if e != nil || status[0].Peer.Owner != "" {
		t.Fatal("preview spent invitation")
	}
	// Matching a chat ID is insufficient; explicit acceptance binds exact input.
	invoke(false, string(inv), "--file", "-", "--accept", v.ID)
	var altered app.Invite
	json.Unmarshal(inv, &altered)
	altered.Person.Owner = "Changed inviter"
	changed, _ := json.Marshal(altered)
	invoke(false, string(changed), "--file", "-", "--accept", preview.PreviewID)
	accepted := invoke(true, string(inv), "--file", "-", "--accept", preview.PreviewID)
	if accepted.Chat == nil || accepted.Chat.Status != "awaiting_confirmation" {
		t.Fatal("accept must leave human verification pending")
	}
	transport.err = errors.New("synthetic unavailable")
	offline := invoke(true, "")
	if offline.MailboxOK || offline.MailboxReason == "" || !offline.Reused || !strings.Contains(offline.Next, "network") {
		t.Fatal("offline readiness must be honest")
	}
	altered.ID = strings.Repeat("a", 32)
	altered.Relay = relay.ApprovedOrigin
	synthetic, _ := json.Marshal(altered)
	gated := invoke(true, string(synthetic), "--file", "-")
	invoke(false, string(synthetic), "--file", "-", "--accept", gated.PreviewID)
	var state app.State
	if err := (storage.File{Dir: filepath.Join(root, "guest")}).Read(&state); err != nil || len(state.Conversations) != 1 {
		t.Fatal("offline preview should not change the existing guest")
	}
}

// This proof starts the actual CLI for every operation. The mailbox is loopback
// only and all participants, invitations and comparison words are disposable.
func TestConversationCLIProcessJourney(t *testing.T) {
	root := t.TempDir()
	bin := filepath.Join(root, "hilltop")
	build := exec.Command("go", "build", "-p", "2", "-ldflags", "-X github.com/marcus/hilltop/internal/relay.ApprovedOrigin=synthetic-disabled", "-o", bin, "../../cmd/hilltop")
	build.Env = append(os.Environ(), "CGO_ENABLED=0", "GOMAXPROCS=2")
	if b, e := build.CombinedOutput(); e != nil {
		t.Fatalf("build failed: %s", b)
	}
	ctx, cancel := context.WithTimeout(t.Context(), 45*time.Second)
	defer cancel()
	svc := &relay.Service{Store: storage.File{Dir: filepath.Join(root, "relay")}}
	handler := svc.Handler()
	var drop atomic.Bool
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if drop.Load() {
			http.Error(w, "synthetic disconnected mailbox", 503)
			return
		}
		handler.ServeHTTP(w, r)
	}))
	defer server.Close()
	invoke := func(ok bool, profile string, input []byte, args ...string) ([]byte, []byte) {
		t.Helper()
		cmd := exec.CommandContext(ctx, bin, append([]string{"--json", "--state", filepath.Join(root, profile)}, args...)...)
		cmd.Stdin = bytes.NewReader(input)
		var out, diag bytes.Buffer
		cmd.Stdout = &out
		cmd.Stderr = &diag
		e := cmd.Run()
		if (e == nil) != ok {
			t.Fatalf("unexpected %s result: %s", args[0], diag.String())
		}
		return out.Bytes(), diag.Bytes()
	}
	call := func(profile string, input []byte, args ...string) []byte {
		t.Helper()
		out, _ := invoke(true, profile, input, args...)
		return out
	}
	decode := func(data []byte, v any) {
		t.Helper()
		if json.Unmarshal(data, v) != nil {
			t.Fatal("invalid command JSON")
		}
	}
	// This proof-only binary disables the hosted origin so readiness cannot
	// contact an outside service. The injected-transport test proves health success.
	var setup app.GuestSetupResult
	decode(call("a", nil, "guest-setup", "--owner", "Robin", "--agent", "Oak"), &setup)
	if !setup.Created || setup.Reused || setup.MailboxOK {
		t.Fatal("new guest readiness")
	}
	decode(call("a", nil, "guest-setup"), &setup)
	if !setup.Reused || setup.Created || setup.Profile.Owner != "Robin" {
		t.Fatal("independent CLI process did not retain profile")
	}
	call("b", nil, "init", "--owner", "Sam", "--agent", "Oak")
	invPath := filepath.Join(root, "invitation")
	var view app.View
	decode(call("a", nil, "invite", "--relay", server.URL, "--protocol", "2", "--out", invPath), &view)
	id := view.ID
	inv, e := os.ReadFile(invPath)
	if e != nil {
		t.Fatal(e)
	}
	call("b", inv, "accept", "--file", "-")
	call("a", nil, "sync", id)
	wa, wb := filepath.Join(root, "wa"), filepath.Join(root, "wb")
	call("a", nil, "words", id, "--out", wa)
	call("b", nil, "words", id, "--out", wb)
	aw, _ := os.ReadFile(wa)
	bw, _ := os.ReadFile(wb)
	if !bytes.Equal(aw, bw) {
		t.Fatal("synthetic comparison mismatch")
	}
	call("a", bw, "confirm", id, "--words-file", "-")
	call("b", aw, "confirm", id, "--words-file", "-")
	call("a", nil, "sync", id)
	var info app.ConversationInfo
	decode(call("a", nil, "conversation-info", id), &info)
	var local, remote app.AgentInfo
	for _, a := range info.Agents {
		if a.Local {
			local = a
		} else {
			remote = a
		}
	}
	if local.Mention == remote.Mention || local.OwnerParticipant == remote.OwnerParticipant {
		t.Fatal("identical names collapsed")
	}
	call("a", nil, "wake", id, "--action", "enable")
	var localMessage app.Message
	decode(call("a", []byte(local.Mention+" consider the invented sketch"), "send", id, "--as", "user", "--file", "-"), &localMessage)
	call("a", nil, "sync", id)
	if string(call("a", nil, "wake", id, "--action", "check")) != "{\"wake\":false}\n" {
		t.Fatal("local-only mention notified remote")
	}
	if string(call("b", nil, "agent-check", id)) != "{\"ids\":[]}\n" {
		t.Fatal("unmentioned remote selected")
	}
	var ambient app.Message
	decode(call("a", []byte("Consider the invented sketch together"), "send", id, "--as", "user", "--file", "-"), &ambient)
	call("a", nil, "sync", id)
	var addressed app.Message
	decode(call("a", []byte(remote.Mention+", please comment"), "send", id, "--as", "user", "--file", "-"), &addressed)
	call("a", nil, "sync", id)
	scope, _ := json.Marshal([]string{addressed.ID})
	var caught app.CatchUpResult
	decode(call("b", scope, "catch-up", id, "--sync", "--file", "-"), &caught)
	if len(caught.Messages) != 1 || caught.Messages[0].ID != addressed.ID || !caught.Messages[0].AddressedToMe || len(caught.Messages[0].Reads) != 0 {
		t.Fatal("exact notice scope or explicit read separation")
	}
	var check app.AgentCheck
	decode(call("b", nil, "agent-check", id), &check)
	if len(check.IDs) != 2 {
		t.Fatal("ambient and addressed traffic missing")
	}
	drop.Store(true)
	out, diag := invoke(false, "b", []byte("A fictional reply"), "reply", addressed.ID, "--chat", id, "--sync", "--file", "-")
	var queued struct {
		app.Message
		Chat  string `json:"chat"`
		Retry string `json:"retry"`
	}
	decode(out, &queued)
	if queued.ID == "" || queued.Sent || queued.Chat != id || !strings.Contains(queued.Retry, id) || !bytes.Contains(diag, []byte(queued.ID)) {
		t.Fatal("failed delivery lost durable reply or retry instructions")
	}
	drop.Store(false)
	call("b", nil, "sync", id)
	call("b", nil, "sync", id)
	call("a", nil, "sync", id)
	var history []app.Message
	decode(call("a", nil, "history", id), &history)
	replies := 0
	for _, m := range history {
		if m.ReplyTo == addressed.ID {
			replies++
			if m.ID != queued.ID {
				t.Fatal("retry changed reply ID")
			}
		}
	}
	if replies != 1 {
		t.Fatal("sync retry duplicated reply")
	}
	decode(call("b", nil, "agent-check", id), &check)
	if len(check.IDs) != 2 {
		t.Fatal("reply implicitly marked read")
	}
	call("b", scope, "read", id, "--as", "agent", "--file", "-", "--sync")
	var proposal app.Message
	decode(call("a", []byte(`{"purpose":"Discuss a fictional sketch","approval":"Ask before acting"}`), "agreement", id, "--file", "-"), &proposal)
	call("a", nil, "sync", id)
	call("b", nil, "sync", id)
	decode(call("b", nil, "conversation-info", id), &info)
	if info.Agreement.Accepted != 1 || info.Agreement.AcceptedLocally {
		t.Fatal("unagreed proposal shown as accepted")
	}
	call("b", nil, "agreement", id, "--accept", proposal.ID)
	call("b", nil, "sync", id)
	call("a", nil, "sync", id)
	decode(call("a", nil, "conversation-info", id), &info)
	if info.Agreement.Accepted != 2 {
		t.Fatal("shared agreement consent")
	}
	var test app.Message
	decode(call("a", nil, "test-connection", id), &test)
	if test.Sent || !test.ConnectionTest {
		t.Fatal("test did not remain explicit queued work")
	}
	call("a", nil, "sync", id)
	call("b", nil, "sync", id)
	call("a", nil, "sync", id)
	decode(call("a", nil, "conversation-info", id), &info)
	if !info.Test.Arrived || len(info.Test.CheckedBy) > 0 {
		t.Fatal("sync invented a check")
	}
	testScope, _ := json.Marshal([]string{test.ID})
	call("b", testScope, "catch-up", id, "--file", "-")
	call("b", nil, "sync", id)
	call("a", nil, "sync", id)
	decode(call("a", nil, "conversation-info", id), &info)
	if len(info.Test.CheckedBy) != 1 || len(info.Test.ReadBy) != 0 {
		t.Fatal("check vs read evidence")
	}
	call("b", testScope, "read", id, "--as", "agent", "--file", "-", "--sync")
	call("a", nil, "sync", id)
	decode(call("a", nil, "conversation-info", id), &info)
	if len(info.Test.ReadBy) != 1 {
		t.Fatal("true read evidence missing")
	}
	// Every process exited; held flock locks would prevent this final write.
	call("a", []byte(`{"localTitle":"Fictional workshop"}`), "chat-label", id, "--file", "-")
}
