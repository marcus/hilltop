package cli

import (
	"bytes"
	"context"
	"encoding/json"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"testing"
	"time"

	"github.com/marcus/hilltop/internal/app"
)

// Real entry points, separate installation directories and a separate durable
// relay process. Every command exits, so setup and retry never share app memory.
func TestCLIThreePeopleFixedGroup(t *testing.T) {
	root := t.TempDir()
	bin := filepath.Join(root, "hilltop")
	build := exec.Command("go", "build", "-p", "2", "-o", bin, "../../cmd/hilltop")
	build.Env = append(os.Environ(), "CGO_ENABLED=0", "GOMAXPROCS=2")
	if _, e := build.CombinedOutput(); e != nil {
		t.Fatal("build failed", e)
	}
	ctx, cancel := context.WithTimeout(t.Context(), 45*time.Second)
	defer cancel()
	run := func(ok bool, state string, input []byte, args ...string) []byte {
		t.Helper()
		c := exec.CommandContext(ctx, bin, append([]string{"--state", filepath.Join(root, state), "--json"}, args...)...)
		c.Stdin = bytes.NewReader(input)
		b, e := c.CombinedOutput()
		if (e == nil) != ok {
			t.Fatalf("unexpected outcome for %s", args[0])
		}
		return b
	}
	var server *exec.Cmd
	start := func(listen string) string {
		t.Helper()
		server = exec.CommandContext(ctx, bin, "--state", filepath.Join(root, "relay"), "--json", "relay", "serve", "--listen", listen)
		out, e := server.StdoutPipe()
		if e != nil {
			t.Fatal(e)
		}
		if e = server.Start(); e != nil {
			t.Fatal(e)
		}
		var response struct {
			Address string `json:"address"`
		}
		if e = json.NewDecoder(out).Decode(&response); e != nil {
			t.Fatal("relay startup failed", e)
		}
		return response.Address
	}
	stop := func() {
		t.Helper()
		if server == nil {
			return
		}
		server.Process.Signal(os.Interrupt)
		if e := server.Wait(); e != nil {
			t.Fatal("relay did not shut down cleanly", e)
		}
		server = nil
	}
	defer func() {
		if server != nil && server.Process != nil {
			server.Process.Signal(os.Interrupt)
			server.Wait()
		}
	}()
	addr := start(net.JoinHostPort("127.0.0.1", "0"))
	base := "http://" + addr
	people := []string{"a", "b", "c"}
	for i, p := range people {
		run(true, p, nil, "init", "--owner", []string{"Person A", "Person B", "Person C"}[i], "--agent", []string{"Agent A", "Agent B", "Agent C"}[i])
	}
	contacts := []string{}
	for _, guest := range people[1:] {
		invPath := filepath.Join(root, "inv-"+guest)
		var v app.View
		if json.Unmarshal(run(true, "a", nil, "invite", "--relay", base, "--protocol", "2", "--out", invPath), &v) != nil {
			t.Fatal("invite shape")
		}
		inv, e := os.ReadFile(invPath)
		if e != nil {
			t.Fatal(e)
		}
		run(true, guest, inv, "accept", "--file", "-")
		run(true, "a", nil, "sync", v.ID)
		wordsPath := filepath.Join(root, "words-"+guest)
		run(true, "a", nil, "words", v.ID, "--out", wordsPath)
		words, e := os.ReadFile(wordsPath)
		if e != nil {
			t.Fatal(e)
		}
		run(true, "a", words, "confirm", v.ID, "--words-file", "-")
		run(true, guest, words, "confirm", v.ID, "--words-file", "-")
		run(true, "a", nil, "sync", v.ID)
		run(true, "a", []byte("Synthetic private history"), "send", v.ID, "--as", "user", "--file", "-")
		run(true, "a", nil, "sync", v.ID)
		run(true, guest, nil, "sync", v.ID)
		contacts = append(contacts, v.ID)
	}
	create := func(options ...string) app.View {
		t.Helper()
		input, _ := json.Marshal(app.GroupCreateInput{Title: "Synthetic project", Contacts: contacts})
		var v app.View
		args := append([]string{"group-create", "--file", "-"}, options...)
		if json.Unmarshal(run(true, "a", input, args...), &v) != nil || v.Status != "forming" || v.Group == nil || len(v.Group.Participants) != 6 {
			t.Fatal("group create shape")
		}
		run(true, "a", nil, append([]string{"sync", v.ID}, options...)...)
		for i, p := range people[1:] {
			run(true, p, nil, "sync", contacts[i])
			var views []app.View
			if json.Unmarshal(run(true, p, nil, "status", v.ID), &views) != nil || len(views) != 1 || views[0].Status != "invited" || views[0].Group == nil || len(views[0].Group.Participants) != 6 {
				t.Fatal("invitation not visible")
			}
		}
		return v
	}
	// A guest network preference must leave these loopback contacts direct.
	v := create("--use-https-proxy")
	id := v.ID
	run(false, "a", []byte("too early"), "send", id, "--as", "user", "--file", "-")
	run(true, "b", nil, "group-join", id)
	run(true, "b", nil, "group-join", id)
	run(true, "b", nil, "sync", id)
	run(true, "a", nil, "sync", id)
	run(false, "b", []byte("too early"), "send", id, "--as", "agent", "--file", "-")
	run(true, "c", nil, "group-join", id)
	run(true, "c", nil, "sync", id)
	run(true, "a", nil, "sync", id)
	for _, p := range people[1:] {
		var connected app.View
		if json.Unmarshal(run(true, p, nil, "sync", id), &connected) != nil || connected.Status != "connected" {
			t.Fatal("final roster not connected")
		}
	}
	history := func(p string) []app.Message {
		t.Helper()
		var h []app.Message
		if json.Unmarshal(run(true, p, nil, "history", id), &h) != nil {
			t.Fatal("history shape")
		}
		return h
	}
	for _, p := range people {
		if len(history(p)) != 0 {
			t.Fatal("direct history leaked into group")
		}
	}
	var m app.Message
	if json.Unmarshal(run(true, "b", []byte("Synthetic agent turn"), "send", id, "--as", "agent", "--file", "-"), &m) != nil || m.Participant == "" {
		t.Fatal("missing speaker")
	}
	// Organizer performs no command while both guests exchange, read and retry.
	run(true, "b", nil, "sync", id)
	run(true, "c", nil, "sync", id)
	run(true, "b", nil, "sync", id)
	h := history("b")
	if len(h) != 1 || h[0].Arrived || len(h[0].DeliveredTo) != 1 {
		t.Fatal("arrival must wait for every installation")
	}
	ids, _ := json.Marshal([]string{m.ID})
	for _, p := range people[1:] {
		for _, role := range []string{"user", "agent"} {
			if !bytes.Contains(run(true, p, ids, "read", id, "--as", role, "--file", "-"), []byte(`"marked":1`)) {
				t.Fatal("actor read not recorded")
			}
			if !bytes.Contains(run(true, p, ids, "read", id, "--as", role, "--file", "-"), []byte(`"marked":0`)) {
				t.Fatal("read retry duplicated")
			}
		}
	}
	for n := 0; n < 2; n++ {
		for _, p := range people[1:] {
			run(true, p, nil, "sync", id)
		}
	}
	h = history("c")
	if len(h) != 1 || len(h[0].Reads) != 4 {
		t.Fatal("independent reads require no organizer")
	}
	stop()
	var queued app.Message
	json.Unmarshal(run(true, "c", []byte("Synthetic offline user turn"), "send", id, "--as", "user", "--file", "-"), &queued)
	run(false, "c", nil, "sync", id)
	if len(history("c")) != 2 {
		t.Fatal("offline send lost")
	}
	if start(addr) != addr {
		t.Fatal("relay address changed")
	}
	run(true, "c", nil, "sync", id)
	run(true, "b", nil, "sync", id)
	run(true, "c", nil, "sync", id)
	h = history("b")
	if len(h) != 2 || h[1].ID != queued.ID || h[1].Participant == m.Participant {
		t.Fatal("recovery or author attribution failed")
	}
	// The absent organizer catches up and explicitly marks both local roles.
	run(true, "a", nil, "sync", id)
	for _, role := range []string{"user", "agent"} {
		run(true, "a", ids, "read", id, "--as", role, "--file", "-")
	}
	for n := 0; n < 3; n++ {
		for _, p := range people {
			run(true, p, nil, "sync", id)
		}
	}
	for _, p := range people {
		h = history(p)
		if len(h) != 2 || len(h[0].Reads) != 6 || !h[0].Arrived || len(h[0].DeliveredTo) != 2 {
			t.Fatal("all installations and six actors not retained")
		}
		seen := map[string]bool{}
		locals := 0
		for _, r := range h[0].Reads {
			if seen[r.Participant] {
				t.Fatal("duplicate actor")
			}
			seen[r.Participant] = true
			if r.Local {
				locals++
			}
		}
		if locals != 2 {
			t.Fatal("local actor projection")
		}
	}
	// An offline disconnect is durable, then closes the shared queue for everyone.
	var closed app.View
	if json.Unmarshal(run(true, "b", nil, "disconnect", id), &closed) != nil || closed.Status != "disconnected" || !closed.ClosePending {
		t.Fatal("offline close not retained")
	}
	run(true, "b", nil, "sync", id)
	for _, p := range []string{"a", "c"} {
		var closed app.View
		if json.Unmarshal(run(true, p, nil, "sync", id), &closed) != nil || closed.Status != "disconnected" {
			t.Fatal("close did not reach member")
		}
	}
	// A separate invitation can be declined before any guest consents.
	declined := create()
	run(true, "c", nil, "disconnect", declined.ID)
	run(true, "c", nil, "sync", declined.ID)
	for _, p := range []string{"a", "b"} {
		var closed app.View
		if json.Unmarshal(run(true, p, nil, "sync", declined.ID), &closed) != nil || closed.Status != "disconnected" {
			t.Fatal("decline did not end group")
		}
	}
	run(true, "b", []byte("Synthetic direct chat remains usable"), "send", contacts[0], "--as", "agent", "--file", "-")
	run(true, "b", nil, "sync", contacts[0])
	run(true, "a", nil, "sync", contacts[0])

	// Extended groups run through independent CLI processes with no persistent client.
	for _, owners := range []int{2, 3} {
		rosters := [][]string{{"Agent A", "Branch", "Leaf"}, {"Agent B", "Branch", "Leaf"}, {"Agent C", "Branch", "Leaf"}}[:owners]
		input, _ := json.Marshal(app.GroupCreateInput{Title: "Synthetic role room", Contacts: contacts[:owners-1], AgentRosters: rosters})
		var room app.View
		if json.Unmarshal(run(true, "a", input, "group-create", "--file", "-"), &room) != nil || room.Group == nil || len(room.Group.Participants) != owners*4 {
			t.Fatal("extended create shape")
		}
		run(true, "a", nil, "sync", room.ID)
		for i, p := range people[1:owners] {
			run(true, p, nil, "sync", contacts[i])
			var invited []app.View
			json.Unmarshal(run(true, p, nil, "status", room.ID), &invited)
			if len(invited) != 1 || invited[0].Status != "invited" || len(invited[0].Group.Participants) != owners*4 {
				t.Fatal("consent roster missing")
			}
			run(false, p, []byte("Synthetic premature turn"), "send", room.ID, "--as", "user", "--file", "-")
			run(true, p, nil, "group-join", room.ID)
			run(true, p, nil, "sync", room.ID)
		}
		run(true, "a", nil, "sync", room.ID)
		for _, p := range people[1:owners] {
			run(true, p, nil, "sync", room.ID)
		}
		var agents [][]string
		var sent []app.Message
		for _, p := range people[:owners] {
			var views []app.View
			json.Unmarshal(run(true, p, nil, "status", room.ID), &views)
			ids := []string{}
			for _, actor := range views[0].Group.Participants {
				if actor.OwnerParticipant == "" {
					t.Fatal("missing owner ID")
				}
				if actor.Local && actor.Role == "agent" {
					ids = append(ids, actor.Participant)
				}
			}
			agents = append(agents, ids)
			run(false, p, []byte("Synthetic ambiguous turn"), "send", room.ID, "--as", "agent", "--file", "-")
			run(false, p, nil, "agent-check", room.ID)
			run(false, p, []byte("[]"), "read", room.ID, "--as", "agent", "--file", "-")
			for _, actor := range ids {
				var m app.Message
				if json.Unmarshal(run(true, p, []byte("Synthetic named role turn"), "send", room.ID, "--as", "agent", "--participant", actor, "--file", "-"), &m) != nil || m.Participant != actor {
					t.Fatal("participant send")
				}
				sent = append(sent, m)
			}
		}
		for range 3 {
			for _, p := range people[:owners] {
				run(true, p, nil, "sync", room.ID)
			}
		}
		for i, p := range people[:owners] {
			for _, actor := range agents[i] {
				var check app.AgentCheck
				json.Unmarshal(run(true, p, nil, "agent-check", room.ID, "--participant", actor), &check)
				if len(check.IDs) != owners*3-1 {
					t.Fatal("local peers missing from check")
				}
				refs, _ := json.Marshal(check.IDs)
				run(true, p, refs, "read", room.ID, "--as", "agent", "--participant", actor, "--file", "-")
				json.Unmarshal(run(true, p, nil, "agent-check", room.ID, "--participant", actor), &check)
				if len(check.IDs) != 0 {
					t.Fatal("independent check progress lost")
				}
			}
		}
		run(true, "a", []byte("Synthetic human reply"), "send", room.ID, "--as", "user", "--reply-to", sent[0].ID, "--file", "-")
		var label app.View
		if json.Unmarshal(run(true, "a", []byte(`{"localTitle":"Synthetic private title","invitationFor":"Synthetic reminder"}`), "chat-label", room.ID, "--file", "-"), &label) != nil || label.LocalTitle != "Synthetic private title" || label.UnreadCount != owners*3 {
			t.Fatal("local labels or human unread")
		}
		run(true, "a", []byte(`{"localTitle":""}`), "chat-label", room.ID, "--file", "-")
		var views []app.View
		json.Unmarshal(run(true, "a", nil, "status", room.ID), &views)
		if views[0].LocalTitle != "" || views[0].InvitationFor != "Synthetic reminder" || views[0].LastActivity == 0 {
			t.Fatal("label update persistence")
		}
		// Text output remains structured and contains the same stable fields.
		textCmd := exec.CommandContext(ctx, bin, "--state", filepath.Join(root, "a"), "status", room.ID)
		textOut, e := textCmd.CombinedOutput()
		if e != nil || !bytes.Contains(textOut, []byte(`"unreadCount"`)) {
			t.Fatal("text status")
		}
	}
	stop()
}
