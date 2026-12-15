package app

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"testing"
	"time"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/relay"
	"github.com/marcus/hilltop/internal/storage"
)

func groupFixture(t *testing.T) ([]*Service, *localRelay, string) {
	t.Helper()
	return groupFixtureWith(t, 3, false)
}

func groupFixtureWith(t *testing.T, owners int, expanded bool) ([]*Service, *localRelay, string) {
	t.Helper()
	ctx := context.Background()
	r := &localRelay{service: &relay.Service{Store: storage.File{Dir: t.TempDir() + "/private"}}}
	ss := []*Service{}
	for _, p := range []Identity{{"Person A", "Agent A"}, {"Person B", "Agent B"}, {"Person C", "Agent C"}}[:owners] {
		if expanded {
			p = Identity{"Person", "Anchor"}
		}
		s := &Service{Store: storage.File{Dir: t.TempDir() + "/private"}, Relay: r}
		if e := s.Init(p); e != nil {
			t.Fatal(e)
		}
		ss = append(ss, s)
	}
	contacts := []string{}
	for _, guest := range ss[1:] {
		v, inv, e := ss[0].InviteVersion(ctx, "http://127.0.0.1:8787", time.Minute, 2)
		if e != nil {
			t.Fatal(e)
		}
		if _, e = guest.Accept(ctx, inv); e != nil {
			t.Fatal(e)
		}
		if _, e = ss[0].Sync(ctx, v.ID); e != nil {
			t.Fatal(e)
		}
		a, e := ss[0].Words(v.ID)
		if e != nil {
			t.Fatal(e)
		}
		b, e := guest.Words(v.ID)
		if e != nil || !bytes.Equal(a, b) {
			t.Fatal("private confirmation failed")
		}
		if _, e = ss[0].Confirm(ctx, v.ID, a); e != nil {
			t.Fatal(e)
		}
		if _, e = guest.Confirm(ctx, v.ID, b); e != nil {
			t.Fatal(e)
		}
		if _, e = ss[0].Sync(ctx, v.ID); e != nil {
			t.Fatal(e)
		}
		contacts = append(contacts, v.ID)
	}
	input := GroupCreateInput{Title: "Synthetic project", Contacts: contacts}
	if expanded {
		for range owners {
			input.AgentRosters = append(input.AgentRosters, []string{"Anchor", "Branch", "Leaf"})
		}
	}
	v, e := ss[0].GroupCreate(input)
	if e != nil {
		t.Fatal(e)
	}
	if _, e = ss[0].Sync(ctx, v.ID); e != nil {
		t.Fatal(e)
	}
	for i, g := range ss[1:] {
		if _, e = g.Sync(ctx, contacts[i]); e != nil {
			t.Fatal(e)
		}
		if _, e = g.GroupJoin(v.ID); e != nil {
			t.Fatal(e)
		}
		if _, e = g.Sync(ctx, v.ID); e != nil {
			t.Fatal(e)
		}
	}
	if _, e = ss[0].Sync(ctx, v.ID); e != nil {
		t.Fatal(e)
	}
	for _, g := range ss[1:] {
		vv, e := g.Sync(ctx, v.ID)
		if e != nil || vv.Status != "connected" {
			t.Fatal("setup failed", e, vv.Status)
		}
	}
	return ss, r, v.ID
}
func groupConversation(t *testing.T, s *Service, id string) *Conversation {
	t.Helper()
	var c *Conversation
	if e := s.read(func(st *State) error { c = st.Conversations[id]; return nil }); e != nil {
		t.Fatal(e)
	}
	return c
}
func TestGroupIndependentSignaturesAndBindings(t *testing.T) {
	ss, _, id := groupFixture(t)
	a := groupConversation(t, ss[0], id)
	b := groupConversation(t, ss[1], id)
	packet, e := a.sealGroup(groupPayload{ID: cryptokit.ID(), Kind: "message", Author: "agent", Body: "Synthetic", Time: time.Now().Unix()})
	if e != nil {
		t.Fatal(e)
	}
	if _, e = b.openGroup(packet); e != nil {
		t.Fatal(e)
	}
	var env groupEnvelope
	json.Unmarshal(packet.Data, &env)
	env.Sender = 2
	forged, _ := json.Marshal(env)
	bad := packet
	bad.Data = forged
	if _, e = b.openGroup(bad); e == nil {
		t.Fatal("attribution forgery accepted")
	}
	bad = packet
	bad.ID = cryptokit.ID()
	if _, e = b.openGroup(bad); e == nil {
		t.Fatal("packet substitution accepted")
	}
	b.Group.Title = "Different project"
	if _, e = b.openGroup(packet); e == nil {
		t.Fatal("metadata substitution accepted")
	}
	b.Group.Title = a.Group.Title
	b.Group.Members[2].Public = cryptokit.Random(32)
	if _, e = b.openGroup(packet); e == nil {
		t.Fatal("roster substitution accepted")
	}
}
func TestGroupReadAndReceiptBeforeMessage(t *testing.T) {
	ss, _, id := groupFixture(t)
	a := groupConversation(t, ss[0], id)
	b := groupConversation(t, ss[1], id)
	c := groupConversation(t, ss[2], id)
	target := cryptokit.ID()
	read, e := c.sealGroup(groupPayload{ID: cryptokit.ID(), Kind: "read", Author: "agent", Time: time.Now().Unix(), Refs: []string{target}})
	if e != nil {
		t.Fatal(e)
	}
	receipt, e := c.sealGroup(groupPayload{ID: cryptokit.ID(), Kind: "receipt", Ref: target})
	if e != nil {
		t.Fatal(e)
	}
	message, e := a.sealGroup(groupPayload{ID: target, Kind: "message", Author: "user", Time: time.Now().Unix(), Body: "Synthetic delayed message"})
	if e != nil {
		t.Fatal(e)
	}
	for _, p := range []relay.Packet{read, receipt, message} {
		if e = ss[1].receiveGroupPacket(b, p); e != nil {
			t.Fatal(e)
		}
	}
	if len(b.Group.Pending) != 0 || len(b.Messages) != 1 || len(b.Messages[0].Reads) != 1 || len(b.Messages[0].DeliveredTo) != 2 {
		t.Fatal("out of order events lost")
	}
	if b.Messages[0].Reads[0].Participant != participant(c.Group.Members[2], "agent") {
		t.Fatal("reader identity lost")
	}
}

type lostGroupResponse struct {
	base relay.Transport
	lost bool
}

func (l *lostGroupResponse) Call(ctx context.Context, url string, r relay.Request) (relay.Response, error) {
	out, e := l.base.Call(ctx, url, r)
	if e == nil && r.Op == "group-send" && !l.lost {
		l.lost = true
		return relay.Response{}, errors.New("synthetic lost response")
	}
	return out, e
}
func TestGroupLostSendResponseRecovery(t *testing.T) {
	ss, r, id := groupFixture(t)
	ctx := context.Background()
	ss[1].Relay = &lostGroupResponse{base: r}
	m, e := ss[1].Send(id, "agent", "Synthetic retry", "")
	if e != nil {
		t.Fatal(e)
	}
	if _, e = ss[1].Sync(ctx, id); e == nil {
		t.Fatal("failure not injected")
	}
	if _, e = ss[1].Sync(ctx, id); e != nil {
		t.Fatal(e)
	}
	for n := 0; n < 2; n++ {
		if _, e = ss[2].Sync(ctx, id); e != nil {
			t.Fatal(e)
		}
	}
	h, e := ss[2].History(id)
	if e != nil || len(h) != 1 || h[0].ID != m.ID {
		t.Fatal("retry duplicated or lost message")
	}
}
func TestRejectedGroupControlDoesNotBlockDirectMessage(t *testing.T) {
	ss, _, id := groupFixture(t)
	ctx := context.Background()
	a := groupConversation(t, ss[0], id)
	contact := a.Group.Contacts[0]
	if e := ss[0].update(func(st *State) error {
		return queueControl(st.Conversations[contact], groupControl{Kind: "offer", ID: cryptokit.ID(), Title: "Invalid"})
	}); e != nil {
		t.Fatal(e)
	}
	if _, e := ss[0].Send(contact, "user", "Synthetic direct message", ""); e != nil {
		t.Fatal(e)
	}
	for _, s := range ss[:2] {
		if _, e := s.Sync(ctx, contact); e != nil {
			t.Fatal(e)
		}
	}
	h, e := ss[1].History(contact)
	if e != nil || len(h) != 1 || h[0].Body != "Synthetic direct message" {
		t.Fatal("rejected group blocked private chat")
	}
}

func TestGroupSupportUpgradeOverCompatibleReceipt(t *testing.T) {
	ss, r, id := groupFixture(t)
	ctx := context.Background()
	g := groupConversation(t, ss[0], id).Group
	// Model snapshots produced before group support: confirmations contain no new
	// fields. The published receipt type remains safe for a peer without groups.
	for i, contact := range g.Contacts {
		for _, s := range []*Service{ss[0], ss[i+1]} {
			if e := s.update(func(st *State) error {
				c := st.Conversations[contact]
				c.PeerSupportsGroups = false
				c.GroupsAdvertised = false
				packet, e := c.seal(payload{ID: cryptokit.ID(), Kind: "confirm"})
				if e != nil {
					return e
				}
				c.Confirmation = packet.Data
				var relayState relay.State
				return r.service.Store.Update(&relayState, func() error { relayState.Rooms[contact].Confirm[c.Side] = packet.Data; return nil })
			}); e != nil {
				t.Fatal(e)
			}
		}
	}
	if _, e := ss[0].GroupCreate(GroupCreateInput{Title: "Synthetic upgrade", Contacts: g.Contacts}); e == nil {
		t.Fatal("unadvertised peers received group controls")
	}
	for n := 0; n < 2; n++ {
		for i, contact := range g.Contacts {
			for _, s := range []*Service{ss[0], ss[i+1]} {
				if _, e := s.Sync(ctx, contact); e != nil {
					t.Fatal(e)
				}
			}
		}
	}
	if _, e := ss[0].GroupCreate(GroupCreateInput{Title: "Synthetic upgrade", Contacts: g.Contacts}); e != nil {
		t.Fatal("compatible upgrade advertisement not received", e)
	}
	for _, contact := range g.Contacts {
		h, e := ss[0].History(contact)
		if e != nil || len(h) != 0 {
			t.Fatal("capability advertisement appeared in history")
		}
	}
}

func TestGroupPayloadBoundsAndFailedReadAreAtomic(t *testing.T) {
	ss, _, id := groupFixture(t)
	if _, e := ss[0].Send(id, "user", string(bytes.Repeat([]byte("<"), 8192)), ""); e != nil {
		t.Fatal("maximum body refused", e)
	}
	if _, e := ss[0].Send(id, "user", string(bytes.Repeat([]byte("x"), 8193)), ""); e == nil {
		t.Fatal("oversized body accepted")
	}
	h, e := ss[0].History(id)
	if e != nil || len(h) != 1 {
		t.Fatal("send outcome")
	}
	if _, e = ss[0].Read(id, "agent", []string{h[0].ID, cryptokit.ID()}); e == nil {
		t.Fatal("unknown read target accepted")
	}
	h, e = ss[0].History(id)
	if e != nil || len(h[0].Reads) != 0 {
		t.Fatal("invalid batch committed partial read")
	}
}

func TestConnectedGroupDoesNotFlushUnrelatedDirectTraffic(t *testing.T) {
	ss, r, id := groupFixture(t)
	ctx := context.Background()
	contact := groupConversation(t, ss[0], id).Group.Contacts[0]
	if _, e := ss[0].Send(contact, "user", "Synthetic queued private turn", ""); e != nil {
		t.Fatal(e)
	}
	if _, e := ss[0].Send(id, "agent", "Synthetic independent group turn", ""); e != nil {
		t.Fatal(e)
	}
	r.fail = "send" // Only the direct path refuses; the group path remains available.
	if _, e := ss[0].Sync(ctx, id); e != nil {
		t.Fatal("connected group depended on private outbox", e)
	}
	if _, e := ss[1].Sync(ctx, id); e != nil {
		t.Fatal(e)
	}
	h, e := ss[1].History(id)
	if e != nil || len(h) != 1 {
		t.Fatal("group traffic did not arrive")
	}
}

type groupSendSink struct{ base relay.Transport }

func (s groupSendSink) Call(ctx context.Context, url string, r relay.Request) (relay.Response, error) {
	if r.Op == "group-send" {
		return relay.Response{}, nil
	}
	return s.base.Call(ctx, url, r)
}
func TestGroupFullReceiptOutboxRetainsInboxUntilNextSync(t *testing.T) {
	ss, r, id := groupFixture(t)
	ctx := context.Background()
	m, e := ss[1].Send(id, "user", "Synthetic deferred arrival", "")
	if e != nil {
		t.Fatal(e)
	}
	if _, e = ss[1].Sync(ctx, id); e != nil {
		t.Fatal(e)
	}
	if e = ss[0].update(func(st *State) error {
		c := st.Conversations[id]
		p, e := c.sealGroup(groupPayload{ID: cryptokit.ID(), Kind: "receipt", Ref: cryptokit.ID()})
		if e != nil {
			return e
		}
		// Fill a local fixture without producing traffic or loading the relay.
		c.Outbox = make([]relay.Packet, 512)
		for i := range c.Outbox {
			c.Outbox[i] = p
		}
		return nil
	}); e != nil {
		t.Fatal(e)
	}
	ss[0].Relay = groupSendSink{r}
	if _, e = ss[0].Sync(ctx, id); e != nil {
		t.Fatal("full local receipt outbox stalled sync", e)
	}
	h, e := ss[0].History(id)
	if e != nil || len(h) != 0 {
		t.Fatal("full outbox consumed an uncommitted arrival")
	}
	if _, e = ss[0].Sync(ctx, id); e != nil {
		t.Fatal(e)
	}
	h, e = ss[0].History(id)
	if e != nil || len(h) != 1 || h[0].ID != m.ID {
		t.Fatal("retained inbox did not recover")
	}
}
