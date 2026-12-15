package app

import (
	"encoding/json"
	"reflect"
	"testing"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/storage"
)

func TestAgentCheckDurableExplicitProgressAndRetry(t *testing.T) {
	f, id := pairV2(t)
	// Unrelated local state must neither be synced nor surfaced by this check.
	if err := f.b.update(func(st *State) error {
		other := cryptokit.ID()
		st.Conversations[other] = &Conversation{ID: other, Messages: []Message{{ID: cryptokit.ID(), Body: "unrelated synthetic task"}}}
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	m, err := f.a.Send(id, "user", "synthetic task", "")
	if err != nil {
		t.Fatal(err)
	}
	syncOK(t, f.a, id)
	f.r.fail = "ack"
	if _, err = f.b.CheckAgent(t.Context(), id); err == nil {
		t.Fatal("failed sync reported success")
	}
	f.r.fail = ""
	f.b = &Service{Store: f.b.Store, Relay: f.r}
	check := func(want []string) {
		t.Helper()
		for range 2 {
			got, err := f.b.CheckAgent(t.Context(), id)
			if err != nil || !reflect.DeepEqual(got.IDs, want) {
				t.Fatal("unexpected agent progress", err)
			}
			b, _ := json.Marshal(got)
			var fields map[string]json.RawMessage
			if json.Unmarshal(b, &fields) != nil || len(fields) != 1 || fields["ids"] == nil {
				t.Fatal("check exposed more than IDs")
			}
		}
	}
	check([]string{m.ID})
	if _, err = f.b.Read(id, "user", []string{m.ID}); err != nil {
		t.Fatal(err)
	}
	// A human read does not acknowledge agent work. A local reply is ignored.
	if _, err = f.b.Send(id, "agent", "synthetic response", m.ID); err != nil {
		t.Fatal(err)
	}
	check([]string{m.ID})
	h, err := f.b.History(id)
	if err != nil || len(h) != 2 || !h[1].Sent || len(h[0].Reads) != 1 {
		t.Fatal("check must flush queued work without creating agent reads")
	}
	if n, err := f.b.Read(id, "agent", []string{m.ID, m.ID}); err != nil || n != 1 {
		t.Fatal("explicit progress failed")
	}
	f.b = &Service{Store: f.b.Store, Relay: f.r}
	check([]string{})
	if _, err = f.b.Read(id, "agent", []string{m.ID}); err != nil {
		t.Fatal(err)
	}
	f.r.offline = true
	if _, err = f.b.CheckAgent(t.Context(), id); err == nil {
		t.Fatal("offline check returned cached success")
	}
	f.r.offline = false
	if _, err = f.a.Disconnect(id); err != nil {
		t.Fatal(err)
	}
	syncOK(t, f.a, id)
	if _, err = f.b.CheckAgent(t.Context(), id); err == nil {
		t.Fatal("remote disconnect reported success")
	}
}

func TestAgentCheckRefusesMissingUnconfirmedLegacyAndGroup(t *testing.T) {
	s := &Service{Store: storage.File{Dir: t.TempDir() + "/state"}}
	if _, err := s.CheckAgent(t.Context(), "missing"); err == nil {
		t.Fatal("missing state accepted")
	}
	// No relay is configured: every refusal must happen before network activity.
	for _, c := range []*Conversation{
		{Invitation: Invite{Version: 2}},
		{Invitation: Invite{Version: 1}, Confirmed: true, PeerConfirmed: true},
		{Invitation: Invite{Version: 2}, Confirmed: true, PeerConfirmed: true, Closed: true},
		{Invitation: Invite{Version: 2}, Confirmed: true, PeerConfirmed: true, Group: &GroupState{}},
	} {
		if err := s.update(func(st *State) error { st.Conversations["selected"] = c; return nil }); err != nil {
			t.Fatal(err)
		}
		if _, err := s.CheckAgent(t.Context(), "selected"); err == nil {
			t.Fatal("unsupported chat accepted")
		}
	}
}
