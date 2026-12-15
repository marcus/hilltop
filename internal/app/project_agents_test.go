package app

import (
	"bytes"
	"strings"
	"testing"
	"time"

	"github.com/marcus/hilltop/internal/relay"
)

const projectRelay = "http://127.0.0.1:1" // intercepted by localRelay

func confirmProjectChat(t *testing.T, host, guest *Service, id string) {
	t.Helper()
	syncOK(t, host, id)
	a, err := host.Words(id)
	if err != nil {
		t.Fatal(err)
	}
	b, err := guest.Words(id)
	if err != nil || !bytes.Equal(a, b) {
		t.Fatal("comparison failed")
	}
	if _, err := host.Confirm(t.Context(), id, b); err != nil {
		t.Fatal(err)
	}
	if _, err := guest.Confirm(t.Context(), id, a); err != nil {
		t.Fatal(err)
	}
	syncOK(t, host, id)
}

// Check both projections after delivery, including the actor who read the message.
func projectTurn(t *testing.T, sender, reader *Service, id string, author, actor Identity) {
	t.Helper()
	m, err := sender.Send(id, "agent", "Synthetic project update", "")
	if err != nil || m.Owner != author.Owner || m.Name != author.Agent {
		t.Fatal("wrong outgoing agent", err)
	}
	syncOK(t, sender, id)
	syncOK(t, reader, id)
	if n, err := reader.Read(id, "agent", []string{m.ID}); err != nil || n != 1 {
		t.Fatal("read failed", err)
	}
	syncOK(t, reader, id)
	syncOK(t, sender, id)
	for _, s := range []*Service{sender, reader} {
		h, err := s.Receipts(id)
		if err != nil || len(h) == 0 {
			t.Fatal("missing message", err)
		}
		got := h[len(h)-1]
		if got.ID != m.ID || got.Author != "agent" || got.Owner != author.Owner || got.Name != author.Agent || got.Outgoing != (s == sender) || len(got.Reads) != 1 {
			t.Fatal("wrong message or author")
		}
		r := got.Reads[0]
		if r.Role != "agent" || r.Owner != actor.Owner || r.Name != actor.Agent || r.Local != (s == reader) {
			t.Fatal("wrong reader")
		}
	}
}

func TestProjectAgentsShareOneProfilePerPerson(t *testing.T) {
	r := &localRelay{service: &relay.Service{Store: &demoStore{}}}
	client := func(profile Identity) *Service {
		t.Helper()
		s := &Service{Store: &demoStore{}, Relay: r}
		if err := s.Init(profile); err != nil {
			t.Fatal(err)
		}
		return s
	}
	a, b, third := Identity{"Person A", "Default A"}, Identity{"Person B", "Default B"}, Identity{"Person C", "Default C"}
	f := fixture{client(a), client(b), r, t.Context()}
	c := client(third)
	legacy := f.pair(t)
	connect := func(host, guest *Service, inviter, accepter *string) string {
		t.Helper()
		v, inv, err := host.InviteWithAgent(t.Context(), projectRelay, time.Minute, 2, inviter)
		if err != nil {
			t.Fatal(err)
		}
		if _, err := guest.AcceptWithAgent(t.Context(), inv, accepter); err != nil {
			t.Fatal(err)
		}
		confirmProjectChat(t, host, guest, v.ID)
		return v.ID
	}
	// The same people collaborate on several projects, sometimes reusing one agent.
	design := connect(f.a, f.b, new("Design"), new("Review"))
	editing := connect(f.a, f.b, new("Edit"), new("Review"))
	layout := connect(f.a, f.b, new("Design"), nil)
	research := connect(f.a, f.b, nil, new("Research"))
	other := connect(c, f.a, nil, new("Design"))
	defaults := connect(f.a, f.b, nil, nil)
	designer, reviewer := Identity{a.Owner, "Design"}, Identity{b.Owner, "Review"}
	projectTurn(t, f.a, c, other, designer, third)
	for _, chat := range []struct {
		id          string
		local, peer Identity
	}{
		{design, designer, reviewer},
		{editing, Identity{a.Owner, "Edit"}, reviewer},
		{layout, designer, b},
		{research, a, Identity{b.Owner, "Research"}},
		{defaults, a, b},
	} {
		projectTurn(t, f.a, f.b, chat.id, chat.local, chat.peer)
		projectTurn(t, f.b, f.a, chat.id, chat.peer, chat.local)
		for _, s := range []*Service{f.a, f.b} {
			h, err := s.History(chat.id)
			if err != nil || len(h) != 2 {
				t.Fatal("direct histories crossed", err)
			}
		}
	}
	// A v1 conversation opened before the other introductions still works.
	if m, err := f.a.Send(legacy, "agent", "Synthetic legacy update", ""); err != nil || m.Name != a.Agent {
		t.Fatal("legacy author changed", err)
	}
	syncOK(t, f.a, legacy)
	syncOK(t, f.b, legacy)
	if h, err := f.b.History(legacy); err != nil || len(h) != 1 || h[0].Name != a.Agent {
		t.Fatal("legacy delivery changed", err)
	}

	if _, err := f.a.GroupCreate(GroupCreateInput{Title: "Mixed", Contacts: []string{editing, other}}); err == nil || !strings.Contains(err.Error(), "same local agent") {
		t.Fatal("mixed group must explain which chats to choose")
	}
	views, err := f.a.Status("")
	if err != nil {
		t.Fatal(err)
	}
	for _, v := range views {
		if v.Group != nil || v.Queued != 0 {
			t.Fatal("mixed group left a conversation or queued work")
		}
	}
	// The organizer invited one guest and accepted the other guest's invitation.
	g, err := f.a.GroupCreate(GroupCreateInput{Title: "Shared", Contacts: []string{design, other}})
	if err != nil || g.Local != designer {
		t.Fatal("wrong organizer", err)
	}
	syncOK(t, f.a, g.ID)
	for _, guest := range []struct {
		s     *Service
		intro string
		local Identity
	}{{f.b, design, reviewer}, {c, other, third}} {
		syncOK(t, guest.s, guest.intro)
		if joined, err := guest.s.GroupJoin(g.ID); err != nil || joined.Local != guest.local || joined.Peer != designer {
			t.Fatal("guest did not inherit the direct chat identities", err)
		}
		syncOK(t, guest.s, g.ID)
	}
	for _, s := range []*Service{f.a, f.b, c} {
		connected, err := s.Sync(t.Context(), g.ID)
		if err != nil || connected.Status != "connected" || connected.Group == nil {
			t.Fatal("group did not connect", err)
		}
		want := map[string]string{a.Owner: designer.Agent, b.Owner: reviewer.Agent, third.Owner: third.Agent}
		for _, p := range connected.Group.Participants {
			if p.Role == "agent" {
				if p.Name != want[p.Owner] || p.Local != (p.Owner == connected.Local.Owner) {
					t.Fatal("wrong agent in group roster")
				}
				delete(want, p.Owner)
			}
		}
		if len(want) != 0 {
			t.Fatal("missing group agent")
		}
	}
	projectTurn(t, f.a, f.b, g.ID, designer, reviewer)
	projectTurn(t, f.b, f.a, g.ID, reviewer, designer)
	for s, want := range map[*Service]Identity{f.a: a, f.b: b, c: third} {
		if got, err := s.Profile(); err != nil || got != want {
			t.Fatal("profile changed", err)
		}
	}
}

func TestProjectAgentsPinnedAcrossRetries(t *testing.T) {
	f := newFixture(t)
	// Fail after admission but before the client can commit the successful sync.
	f.r.fail = "poll"
	v, _, err := f.a.InviteWithAgent(f.ctx, projectRelay, time.Minute, 2, new("Design"))
	if err == nil || v.Local.Agent != "Design" {
		t.Fatal("pending invitation lost its agent")
	}
	f.r.fail = ""
	syncOK(t, f.a, v.ID)
	inv, err := f.a.ExportInvite(v.ID)
	if err != nil {
		t.Fatal(err)
	}
	f.r.fail = "poll"
	if _, err := f.b.AcceptWithAgent(f.ctx, inv, new("Review")); err == nil {
		t.Fatal("expected interrupted acceptance")
	}
	f.r.fail = ""
	f.b = &Service{Store: f.b.Store, Relay: f.r}
	for _, status := range []string{"awaiting_confirmation", "connected"} {
		if _, err := f.b.AcceptWithAgent(f.ctx, inv, new("Another")); err == nil {
			t.Fatal("accepted a conflicting retry", status)
		}
		got, err := f.b.Accept(f.ctx, inv)
		if err != nil || got.Status != status || got.Local.Agent != "Review" || got.Peer != v.Local {
			t.Fatal("default retry lost saved identities", status, err)
		}
		if again, err := f.b.AcceptWithAgent(f.ctx, inv, new("Review")); err != nil || again.ID != v.ID || again.Local != got.Local {
			t.Fatal("same-agent retry failed", status, err)
		}
		if status == "awaiting_confirmation" {
			confirmProjectChat(t, f.a, f.b, v.ID)
		}
	}
}
