package app

import (
	"bytes"
	"crypto/ed25519"
	"encoding/hex"
	"errors"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/relay"
)

type GroupCreateInput struct {
	Title        string     `json:"title"`
	Contacts     []string   `json:"contacts"`
	AgentRosters [][]string `json:"agentRosters,omitempty"`
}
type GroupParticipant struct {
	Participant      string `json:"participant"`
	OwnerParticipant string `json:"ownerParticipant"`
	Owner            string `json:"owner"`
	Name             string `json:"name"`
	Role             string `json:"role"`
	Local            bool   `json:"local"`
	Joined           bool   `json:"joined"`
}
type GroupView struct {
	Title        string             `json:"title"`
	Organizer    string             `json:"organizer"`
	Participants []GroupParticipant `json:"participants"`
}

// GroupMember is private setup metadata. Keys are public signing keys only;
// private keys are generated independently and never leave their installation.
type GroupMember struct {
	ID     string
	Person Identity
	Public []byte
	Joined bool
	Agents []string `json:",omitempty"`
}
type GroupState struct {
	Title        string
	Members      []GroupMember
	Index        int
	Intro        string
	Contacts     []string
	Admissions   []string `json:",omitempty"`
	AuthHashes   []string `json:",omitempty"`
	Private      []byte
	Key          []byte
	Ready        bool
	Offered      bool
	Finalized    bool
	FinalPackets []string       `json:",omitempty"`
	Pending      []groupPayload `json:",omitempty"`
}
type groupControl struct {
	Kind    string
	ID      string
	Title   string
	Members []GroupMember
	Index   int
	Auth    string
	Key     []byte
	Public  []byte
}

func hexSize(s string, n int) bool { b, e := hex.DecodeString(s); return e == nil && len(b) == n }
func newSigningKey() ([]byte, []byte) {
	seed := cryptokit.Random(ed25519.SeedSize)
	k := ed25519.NewKeyFromSeed(seed)
	return k, append([]byte(nil), k[32:]...)
}
func participant(m GroupMember, role string) string { return m.ID + ":" + role }
func groupView(c *Conversation) View {
	g := c.Group
	v := View{ID: c.ID, Local: c.Local, Peer: c.Peer, SupportsReads: true, Queued: len(c.Outbox), Messages: len(c.Messages), Status: "forming", Next: "Sync this group and its introduction chats to finish setup."}
	v.Group = &GroupView{Title: g.Title, Organizer: participant(g.Members[0], "user"), Participants: []GroupParticipant{}}
	for i, m := range g.Members {
		for _, actor := range memberActors(m, i == g.Index, 0) {
			v.Group.Participants = append(v.Group.Participants, GroupParticipant{Participant: actor.Participant, OwnerParticipant: participant(m, "user"), Owner: actor.Owner, Name: actor.Name, Role: actor.Role, Local: actor.Local, Joined: m.Joined})
		}
	}
	if !g.Members[g.Index].Joined {
		v.Status = "invited"
		v.Next = "Join this fixed roster or disconnect to decline. A decline or disconnect ends the group for everyone after sync."
	}
	if g.Ready {
		v.Status = "connected"
		v.Next = "Send as user or agent; sync for independent delivery and reads. Disconnect ends this fixed group for everyone after sync."
	}
	if c.Closed {
		v.Status = "disconnected"
		v.ClosePending = c.ClosePending
		v.Next = "History remains readable. Sync to finish notifying the group."
	}
	return v
}
func (s *Service) GroupCreate(in GroupCreateInput) (View, error) {
	var out View
	err := s.update(func(st *State) error {
		if !validName(in.Title) || (len(in.Contacts) < 2 && in.AgentRosters == nil || len(in.Contacts) < 1) || len(in.Contacts) > 4 || len(st.Conversations) >= 128 || !validIdentity(st.Profile) {
			return errors.New("group requires a title and two to four confirmed contacts, or one to four with explicit agentRosters")
		}
		if in.AgentRosters != nil && len(in.AgentRosters) != len(in.Contacts)+1 {
			return errors.New("agentRosters must contain organizer then each contact roster")
		}
		var organizer Identity
		members := make([]GroupMember, 1+len(in.Contacts))
		seen := map[string]bool{}
		endpoints := map[string]bool{}
		base := ""
		for i, id := range in.Contacts {
			c, e := lookup(st, id)
			if e != nil {
				return e
			}
			endpoint := hex.EncodeToString(c.Public[1-c.Side])
			if seen[id] || endpoints[endpoint] || c.Group != nil || c.Invitation.Version != 2 || c.Closed || !c.Confirmed || !c.PeerConfirmed || !c.PeerSupportsGroups || in.AgentRosters != nil && (!c.PeerSupportsAgentRosters || !c.AgentRostersAdvertised) || base != "" && base != c.Relay {
				return errors.New("choose distinct connected v2 contacts on the same mailbox; upgrade and sync both ends for the requested group format")
			}
			// Each guest checks the organizer against their direct introduction.
			if i == 0 {
				organizer = c.Local
			}
			if c.Local != organizer || c.Local.Owner != st.Profile.Owner || !validName(c.Local.Agent) {
				return errors.New("choose direct chats with the same local agent for this group")
			}
			seen[id] = true
			endpoints[endpoint] = true
			base = c.Relay
			members[i+1] = GroupMember{ID: cryptokit.ID(), Person: c.Peer}
		}
		if in.AgentRosters != nil {
			members[0].Person = organizer
			for i := range members {
				if !validAgents(in.AgentRosters[i], members[i].Person.Agent) {
					return errors.New("each roster requires one to three unique agent names with the direct chat anchor first")
				}
				members[i].Agents = append([]string(nil), in.AgentRosters[i]...)
			}
		}
		if base == relay.ApprovedOrigin {
			if route, ok := s.Relay.(interface{ AllowsSenderGrants() bool }); ok && !route.AllowsSenderGrants() {
				return errors.New("starting a hosted group requires a direct connection")
			}
			if st.Mailbox == nil || st.Mailbox.Relay != base {
				return errors.New("import a private sender grant before creating hosted groups")
			}
		}
		if base == "" {
			return errors.New("invalid mailbox")
		}
		private, public := newSigningKey()
		members[0] = GroupMember{ID: cryptokit.ID(), Person: organizer, Public: public, Joined: true, Agents: members[0].Agents}
		g := &GroupState{Title: in.Title, Contacts: append([]string(nil), in.Contacts...), Members: members, Private: private, Key: cryptokit.Random(32)}
		// Hosted creation will also be checked by the relay; guests receive no grant.
		for range g.Members {
			a := cryptokit.Token()
			g.Admissions = append(g.Admissions, a)
			g.AuthHashes = append(g.AuthHashes, cryptokit.Hash(a))
		}
		c := &Conversation{ID: cryptokit.ID(), Relay: base, Auth: g.Admissions[0], Local: organizer, Group: g, Seen: map[string]bool{}}
		st.Conversations[c.ID] = c
		out = s.view(c)
		return nil
	})
	return out, err
}
func queueControl(c *Conversation, x groupControl) error {
	if c.Closed || c.Group != nil || c.Invitation.Version != 2 || !c.Confirmed || !c.PeerConfirmed || len(c.Outbox) >= 128 {
		return errors.New("introduction unavailable or full; sync and retry")
	}
	p, e := c.seal(payload{ID: cryptokit.ID(), Kind: "group", Group: &x})
	if e != nil {
		return e
	}
	c.Outbox = append(c.Outbox, p)
	return nil
}
func (s *Service) GroupJoin(id string) (View, error) {
	var out View
	err := s.update(func(st *State) error {
		c, e := lookup(st, id)
		if e != nil {
			return e
		}
		g := c.Group
		if g == nil || c.Closed {
			return errors.New("group invitation is not available")
		}
		if g.Members[g.Index].Joined {
			out = s.view(c)
			return nil
		}
		intro, e := lookup(st, g.Intro)
		if e != nil {
			return e
		}
		private, public := newSigningKey()
		if e = queueControl(intro, groupControl{Kind: "join", ID: id, Public: public}); e != nil {
			return e
		}
		g.Private = private
		g.Members[g.Index].Public = public
		g.Members[g.Index].Joined = true
		out = s.view(c)
		return nil
	})
	return out, err
}
func validRoster(ms []GroupMember, final bool) bool {
	if len(ms) < 2 || len(ms) > 5 || len(ms) == 2 && !extendedRoster(ms) {
		return false
	}
	seen := map[string]bool{}
	keys := map[string]bool{}
	for i, m := range ms {
		if !hexSize(m.ID, 16) || seen[m.ID] || !validIdentity(m.Person) || (extendedRoster(ms) && !validAgents(m.Agents, m.Person.Agent)) || (!extendedRoster(ms) && m.Agents != nil) {
			return false
		}
		seen[m.ID] = true
		if final || i == 0 {
			if !m.Joined || len(m.Public) != 32 || keys[string(m.Public)] {
				return false
			}
			keys[string(m.Public)] = true
		} else if len(m.Public) != 0 || m.Joined {
			return false
		}
	}
	return true
}
func sameRoster(a, b []GroupMember) bool {
	if len(a) != len(b) {
		return false
	}
	for i := range a {
		if a[i].ID != b[i].ID || a[i].Person != b[i].Person || !equalAgents(a[i].Agents, b[i].Agents) {
			return false
		}
	}
	return true
}

// Controls are accepted only over their pinned, confirmed introduction. Invalid
// changes are ignored, so a rejected group change cannot stall a direct inbox.
func (s *Service) receiveGroupControl(st *State, dm *Conversation, x *groupControl) {
	if x == nil || !hexSize(x.ID, 16) {
		return
	}
	c := st.Conversations[x.ID]
	switch x.Kind {
	case "offer", "offer-rosters":
		if (x.Kind == "offer-rosters") != extendedRoster(x.Members) || x.Kind == "offer-rosters" && (!dm.AgentRostersAdvertised || !dm.PeerSupportsAgentRosters) {
			return
		}
		if c != nil || len(st.Conversations) >= 128 || !validName(x.Title) || !validRoster(x.Members, false) || x.Index < 1 || x.Index >= len(x.Members) || x.Members[0].Person != dm.Peer || x.Members[x.Index].Person != dm.Local || !hexSize(x.Auth, 32) || len(x.Key) != 0 {
			return
		}
		g := &GroupState{Title: x.Title, Members: x.Members, Index: x.Index, Intro: dm.ID}
		st.Conversations[x.ID] = &Conversation{ID: x.ID, Relay: dm.Relay, Auth: x.Auth, Local: dm.Local, Peer: dm.Peer, Group: g, Admitted: true, Seen: map[string]bool{}}
	case "join":
		if c == nil || c.Closed || c.Group == nil || c.Group.Index != 0 || c.Group.Finalized || len(x.Public) != 32 {
			return
		}
		g := c.Group
		for _, m := range g.Members {
			if bytes.Equal(m.Public, x.Public) {
				return
			}
		}
		for i, id := range g.Contacts {
			if id == dm.ID {
				m := &g.Members[i+1]
				if !m.Joined {
					m.Public = append([]byte(nil), x.Public...)
					m.Joined = true
				}
				return
			}
		}
	case "final", "final-rosters":
		if (x.Kind == "final-rosters") != extendedRoster(x.Members) {
			return
		}
		if c == nil || c.Closed || c.Group == nil {
			return
		}
		g := c.Group
		if g.Ready || g.Intro != dm.ID || !g.Members[g.Index].Joined || len(x.Key) != 32 || x.Title != g.Title || !sameRoster(g.Members, x.Members) || !validRoster(x.Members, true) || !bytes.Equal(g.Members[0].Public, x.Members[0].Public) || !bytes.Equal(g.Members[g.Index].Public, x.Members[g.Index].Public) {
			return
		}
		g.Members = x.Members
		g.Key = x.Key
		g.Ready = true
	}
}
func closeGroup(c *Conversation) {
	if c.Closed {
		return
	}
	closeConversation(c)
}
