package app

import (
	"errors"
	"strconv"
)

func validAgents(names []string, anchor string) bool {
	if len(names) < 1 || len(names) > 3 || names[0] != anchor {
		return false
	}
	seen := map[string]bool{}
	for _, n := range names {
		if !validName(n) || seen[n] {
			return false
		}
		seen[n] = true
	}
	return true
}
func equalAgents(a, b []string) bool {
	if len(a) != len(b) {
		return false
	}
	for i := range a {
		if a[i] != b[i] {
			return false
		}
	}
	return true
}
func extendedRoster(ms []GroupMember) bool { return len(ms) > 0 && ms[0].Agents != nil }
func rosterControl(ms []GroupMember, kind string) string {
	if extendedRoster(ms) {
		return kind + "-rosters"
	}
	return kind
}

// Every role shares its owner's installation authority and signing key.
func memberActors(m GroupMember, local bool, at int64) []ReadRecord {
	out := []ReadRecord{{Participant: participant(m, "user"), Owner: m.Person.Owner, Name: m.Person.Owner, Role: "user", Local: local, Time: at}}
	names := m.Agents
	if names == nil {
		names = []string{m.Person.Agent}
	}
	for i, n := range names {
		id := participant(m, "agent")
		if i > 0 {
			id += ":" + strconv.Itoa(i)
		}
		out = append(out, ReadRecord{Participant: id, Owner: m.Person.Owner, Name: n, Role: "agent", Local: local, Time: at})
	}
	return out
}
func (c *Conversation) selectActor(role, selected string, at int64) (ReadRecord, error) {
	if !validRole(role) {
		return ReadRecord{}, errors.New("actor must be user or agent")
	}
	if c.Group == nil {
		a := c.actor(c.Side, role, at)
		if selected != "" && selected != a.Participant {
			return ReadRecord{}, errors.New("participant is not this local actor")
		}
		return a, nil
	}
	g := c.Group
	if g.Index < 0 || g.Index >= len(g.Members) {
		return ReadRecord{}, errors.New("group roster unavailable")
	}
	if role == "agent" && selected == "" && len(g.Members[g.Index].Agents) > 1 {
		return ReadRecord{}, errors.New("choose a local agent with --participant ID")
	}
	for _, a := range memberActors(g.Members[g.Index], true, at) {
		if a.Role == role && (selected == "" || a.Participant == selected) {
			return a, nil
		}
	}
	return ReadRecord{}, errors.New("participant is not a local actor of the selected role")
}
func (c *Conversation) groupPayloadActor(p groupPayload) (ReadRecord, error) {
	if !validRole(p.Author) {
		return ReadRecord{}, errors.New("invalid group role")
	}
	for _, a := range memberActors(c.Group.Members[p.Sender], p.Sender == c.Group.Index, p.Time) {
		if a.Role == p.Author && (p.Participant == a.Participant || p.Participant == "" && !extendedRoster(c.Group.Members)) {
			return a, nil
		}
	}
	return ReadRecord{}, errors.New("invalid group participant")
}
