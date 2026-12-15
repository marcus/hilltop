package app

import (
	"encoding/json"
	"reflect"
	"testing"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/relay"
)

func TestAgentRostersIndependentActors(t *testing.T) {
	for _, owners := range []int{2, 3} {
		t.Run(string(rune('0'+owners))+" owners", func(t *testing.T) {
			ss, _, id := groupFixtureWith(t, owners, true)
			ctx := t.Context()
			var messages []Message
			var localAgents [][]string
			for _, s := range ss {
				vs, e := s.Status(id)
				if e != nil || len(vs) != 1 || len(vs[0].Group.Participants) != owners*4 {
					t.Fatal("complete roster missing", e)
				}
				ids := []string{}
				seen := map[string]bool{}
				for _, p := range vs[0].Group.Participants {
					if seen[p.Participant] || p.OwnerParticipant == "" {
						t.Fatal("owner or actor collapsed")
					}
					seen[p.Participant] = true
					if p.Local && p.Role == "agent" {
						ids = append(ids, p.Participant)
					}
				}
				localAgents = append(localAgents, ids)
				if _, e = s.Send(id, "agent", "Synthetic ambiguous turn", ""); e == nil {
					t.Fatal("ambiguous send accepted")
				}
				if _, e = s.Read(id, "agent", nil); e == nil {
					t.Fatal("ambiguous read accepted")
				}
				if _, e = s.CheckAgent(ctx, id); e == nil {
					t.Fatal("ambiguous check accepted")
				}
				if _, e = s.Wake(id, "enable", ""); e == nil {
					t.Fatal("group wake accepted")
				}
				for _, actor := range ids {
					m, e := s.SendParticipant(id, "agent", "Synthetic role turn", "", actor)
					if e != nil || m.Participant != actor {
						t.Fatal("role attribution", e)
					}
					messages = append(messages, m)
				}
			}
			// Every owner's three roles send without the organizer performing model work.
			for range 3 {
				for _, s := range ss {
					if _, e := s.Sync(ctx, id); e != nil {
						t.Fatal(e)
					}
				}
			}
			for i, s := range ss {
				h, e := s.History(id)
				if e != nil || len(h) != owners*3 {
					t.Fatal("messages lost", e)
				}
				vs, _ := s.Status(id)
				if vs[0].UnreadCount != owners*3 {
					t.Fatal("own agents must be human unread")
				}
				for _, actor := range localAgents[i] {
					check, e := s.CheckAgentParticipant(ctx, id, actor)
					if e != nil || len(check.IDs) != owners*3-1 {
						t.Fatal("check must include local peers and exclude itself", e)
					}
					if n, e := s.ReadParticipant(id, "agent", check.IDs, actor); e != nil || n != len(check.IDs) {
						t.Fatal("independent read", e)
					}
					again, e := s.CheckAgentParticipant(ctx, id, actor)
					if e != nil || len(again.IDs) != 0 {
						t.Fatal("agent progress lost", e)
					}
				}
				vs, _ = s.Status(id)
				if vs[0].UnreadCount != owners*3 {
					t.Fatal("agent reads cleared human unread")
				}
				ids := []string{}
				for _, m := range h {
					ids = append(ids, m.ID)
				}
				if _, e := s.Read(id, "user", ids); e != nil {
					t.Fatal(e)
				}
				vs, _ = s.Status(id)
				if vs[0].UnreadCount != 0 {
					t.Fatal("human read did not clear unread")
				}
			}
			if _, e := ss[0].SendParticipant(id, "agent", "Synthetic wrong owner", "", localAgents[1][0]); e == nil {
				t.Fatal("remote role impersonated")
			}
			reply, e := ss[0].Send(id, "user", "Synthetic human reply", messages[0].ID)
			if e != nil || reply.ReplyTo != messages[0].ID {
				t.Fatal("human reply", e)
			}
			for range 3 {
				for _, s := range ss {
					if _, e := s.Sync(ctx, id); e != nil {
						t.Fatal(e)
					}
				}
			}
			for _, s := range ss {
				h, e := s.History(id)
				if e != nil {
					t.Fatal(e)
				}
				for _, m := range h {
					if m.ID == messages[0].ID && (len(m.Reads) != owners*4-1 || len(m.DeliveredTo) != owners-1) {
						t.Fatal("individual reads or installation delivery lost")
					}
				}
			}
		})
	}
}

func TestAgentRosterWireAndConsent(t *testing.T) {
	ss, r, classic := groupFixture(t)
	g := groupConversation(t, ss[0], classic).Group
	rosters := [][]string{{"Agent A", "Extra"}, {"Agent B", "Extra"}, {"Agent C", "Extra"}}
	input := GroupCreateInput{Title: "Synthetic extension", Contacts: g.Contacts, AgentRosters: rosters}
	for _, bad := range [][][]string{
		{{"Agent A"}},
		{{"Agent A", "Agent A"}, {"Agent B"}, {"Agent C"}},
		{{"Wrong anchor"}, {"Agent B"}, {"Agent C"}},
		{{"Agent A", "One", "Two", "Three"}, {"Agent B"}, {"Agent C"}},
		{{"Agent A"}, {}, {"Agent C"}},
	} {
		if _, e := ss[0].GroupCreate(GroupCreateInput{Title: input.Title, Contacts: input.Contacts, AgentRosters: bad}); e == nil {
			t.Fatal("invalid agent roster accepted")
		}
	}
	if _, e := ss[0].GroupCreate(GroupCreateInput{Title: input.Title, Contacts: g.Contacts[:1]}); e == nil {
		t.Fatal("classic two-owner format accepted")
	}
	if e := ss[0].update(func(st *State) error { st.Conversations[g.Contacts[0]].AgentRostersAdvertised = false; return nil }); e != nil {
		t.Fatal(e)
	}
	if _, e := ss[0].GroupCreate(input); e == nil {
		t.Fatal("extension created before mutual advertisement")
	}
	if e := ss[0].update(func(st *State) error { st.Conversations[g.Contacts[0]].AgentRostersAdvertised = true; return nil }); e != nil {
		t.Fatal(e)
	}
	// A peer which only supports classic groups must not receive an extension.
	if e := ss[0].update(func(st *State) error { st.Conversations[g.Contacts[1]].PeerSupportsAgentRosters = false; return nil }); e != nil {
		t.Fatal(e)
	}
	if _, e := ss[0].GroupCreate(input); e == nil {
		t.Fatal("missing capability accepted")
	}
	// Reproduce an already-confirmed chat upgraded from a pre-roster helper.
	for i, contact := range g.Contacts {
		for _, s := range []*Service{ss[0], ss[i+1]} {
			if e := s.update(func(st *State) error {
				c := st.Conversations[contact]
				c.PeerSupportsAgentRosters = false
				c.AgentRostersAdvertised = false
				packet, e := c.seal(payload{ID: cryptokit.ID(), Kind: "confirm", SupportsGroups: true})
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
	for range 2 {
		for i, contact := range g.Contacts {
			for _, s := range []*Service{ss[0], ss[i+1]} {
				if _, e := s.Sync(t.Context(), contact); e != nil {
					t.Fatal(e)
				}
			}
		}
	}
	v, e := ss[0].GroupCreate(input)
	if e != nil {
		t.Fatal("upgrade negotiation failed", e)
	}
	if _, e = ss[0].Sync(t.Context(), v.ID); e != nil {
		t.Fatal(e)
	}
	for i, s := range ss[1:] {
		if _, e = s.Sync(t.Context(), g.Contacts[i]); e != nil {
			t.Fatal(e)
		}
		vs, e := s.Status(v.ID)
		if e != nil || vs[0].Status != "invited" || len(vs[0].Group.Participants) != 9 {
			t.Fatal("fixed consent roster missing", e)
		}
		if _, e = s.SendParticipant(v.ID, "agent", "Synthetic premature send", "", vs[0].Group.Participants[(i+1)*3+1].Participant); e == nil {
			t.Fatal("send before consent")
		}
	}
	// Decline remains explicit and closes this room, preserving the introductions.
	if _, e = ss[1].Disconnect(v.ID); e != nil {
		t.Fatal(e)
	}
	if _, e = ss[1].Sync(t.Context(), v.ID); e != nil {
		t.Fatal(e)
	}
	closed, e := ss[0].Sync(t.Context(), v.ID)
	if e != nil || closed.Status != "disconnected" {
		t.Fatal("decline lost", e)
	}
	if _, e = ss[0].Send(g.Contacts[0], "user", "Synthetic direct remains usable", ""); e != nil {
		t.Fatal(e)
	}
	// Legacy control kinds cannot silently drop additional identities.
	dm := groupConversation(t, ss[1], g.Contacts[0])
	ext := groupConversation(t, ss[0], v.ID)
	if e = ss[1].update(func(st *State) error {
		s := ext.Group
		id := cryptokit.ID()
		ss[1].receiveGroupControl(st, dm, &groupControl{Kind: "offer", ID: id, Title: s.Title, Members: s.Members, Index: 1, Auth: cryptokit.Token()})
		if st.Conversations[id] != nil {
			t.Fatal("extended roster accepted with classic kind")
		}
		return nil
	}); e != nil {
		t.Fatal(e)
	}
}

func TestClassicGroupBindingUnchanged(t *testing.T) {
	ss, _, id := groupFixture(t)
	c := groupConversation(t, ss[0], id)
	type oldMember struct {
		ID     string
		Person Identity
		Public []byte
		Joined bool
	}
	old := struct {
		ID, Title string
		Members   []oldMember
	}{ID: c.ID, Title: c.Group.Title}
	for _, m := range c.Group.Members {
		old.Members = append(old.Members, oldMember{m.ID, m.Person, m.Public, m.Joined})
	}
	b, _ := json.Marshal(old)
	if c.groupBinding() != "hilltop/v2/group/"+cryptokit.Hash(string(b)) {
		t.Fatal("classic binding changed")
	}
	// Extended authors are checked against the signing installation, not names.
	es, _, eid := groupFixtureWith(t, 2, true)
	a, bob := groupConversation(t, es[0], eid), groupConversation(t, es[1], eid)
	packet, e := a.sealGroup(groupPayload{ID: cryptokit.ID(), Kind: "message", Author: "agent", Participant: participant(a.Group.Members[1], "agent"), Body: "Synthetic", Time: es[0].now().Unix()})
	if e != nil {
		t.Fatal(e)
	}
	if e = es[1].receiveGroupPacket(bob, packet); e == nil {
		t.Fatal("another owner's participant accepted")
	}
	// Keep classic actor wire output unchanged too.
	p := groupPayload{ID: cryptokit.ID(), Kind: "read", Author: "agent"}
	raw, _ := json.Marshal(p)
	var fields map[string]json.RawMessage
	json.Unmarshal(raw, &fields)
	if _, ok := fields["Participant"]; ok {
		t.Fatal("classic payload changed")
	}
	if !reflect.DeepEqual(memberActors(c.Group.Members[0], true, 1)[1], ReadRecord{Participant: participant(c.Group.Members[0], "agent"), Owner: c.Local.Owner, Name: c.Local.Agent, Role: "agent", Time: 1, Local: true}) {
		t.Fatal("classic actor changed")
	}
}
