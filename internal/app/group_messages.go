package app

import (
	"bytes"
	"crypto/ed25519"
	"encoding/json"
	"errors"
	"fmt"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/relay"
)

type groupPayload struct {
	ID          string
	Kind        string
	Author      string
	Body        string
	Ref         string
	Refs        []string
	Time        int64
	Sender      int
	Participant string `json:",omitempty"`
}
type groupEnvelope struct {
	Sender    int
	Data      []byte
	Signature []byte
}

func (c *Conversation) groupBinding() string {
	b, _ := json.Marshal(struct {
		ID, Title string
		Members   []GroupMember
	}{c.ID, c.Group.Title, c.Group.Members})
	return "hilltop/v2/group/" + cryptokit.Hash(string(b))
}
func (c *Conversation) sealGroup(p groupPayload) (relay.Packet, error) {
	g := c.Group
	p.Sender = g.Index
	var plain bytes.Buffer
	enc := json.NewEncoder(&plain)
	enc.SetEscapeHTML(false)
	e := enc.Encode(p)
	b := plain.Bytes()
	if e != nil {
		return relay.Packet{}, e
	}
	binding := fmt.Sprintf("%s/%d/%s", c.groupBinding(), g.Index, p.ID)
	data, e := cryptokit.Seal(g.Key, b, binding)
	if e != nil {
		return relay.Packet{}, e
	}
	sig := ed25519.Sign(ed25519.PrivateKey(g.Private), append([]byte(binding), data...))
	b, e = json.Marshal(groupEnvelope{g.Index, data, sig})
	if len(b) > relay.MaxPacket {
		return relay.Packet{}, errors.New("group packet exceeds limit")
	}
	return relay.Packet{ID: p.ID, Data: b}, e
}
func (c *Conversation) openGroup(packet relay.Packet) (groupPayload, error) {
	var env groupEnvelope
	var p groupPayload
	g := c.Group
	if !hexSize(packet.ID, 16) || len(packet.Data) > relay.MaxPacket || json.Unmarshal(packet.Data, &env) != nil || env.Sender < 0 || env.Sender >= len(g.Members) || env.Sender == g.Index {
		return p, errors.New("invalid group envelope")
	}
	binding := fmt.Sprintf("%s/%d/%s", c.groupBinding(), env.Sender, packet.ID)
	if !ed25519.Verify(ed25519.PublicKey(g.Members[env.Sender].Public), append([]byte(binding), env.Data...), env.Signature) {
		return p, errors.New("invalid group signature")
	}
	b, e := cryptokit.Open(g.Key, env.Data, binding)
	if e != nil {
		return p, e
	}
	if json.Unmarshal(b, &p) != nil || p.ID != packet.ID || p.Sender != env.Sender {
		return p, errors.New("invalid group payload")
	}
	return p, nil
}
func (s *Service) groupSend(c *Conversation, role, body, reply, selected string) (Message, error) {
	if c.Closed || !c.Group.Ready {
		return Message{}, errors.New("group is not connected; all owners must consent and sync")
	}
	if !validRole(role) || !validBody(body) || !validTime(s.now().Unix()) || len(c.Messages) >= 4000 || len(c.Outbox) >= 128 {
		return Message{}, errors.New("invalid message or group history/outbox limit reached")
	}
	if reply != "" {
		found := false
		for _, m := range c.Messages {
			if m.ID == reply {
				found = true
			}
		}
		if !found {
			return Message{}, errors.New("reply target is not in this conversation")
		}
	}
	actor, e := c.selectActor(role, selected, s.now().Unix())
	if e != nil {
		return Message{}, e
	}
	p := groupPayload{ID: cryptokit.ID(), Kind: "message", Author: role, Body: body, Ref: reply, Time: s.now().Unix()}
	if extendedRoster(c.Group.Members) {
		p.Participant = actor.Participant
	}
	packet, e := c.sealGroup(p)
	if e != nil {
		return Message{}, e
	}
	m := Message{ID: p.ID, Participant: actor.Participant, Author: role, Owner: actor.Owner, Name: actor.Name, Body: body, ReplyTo: reply, Time: p.Time, Outgoing: true}
	c.Messages = append(c.Messages, m)
	c.Outbox = append(c.Outbox, packet)
	return m, nil
}
func (s *Service) groupRead(c *Conversation, role string, ids []string, selected string) (int, error) {
	if c.Closed || !c.Group.Ready || !validRole(role) || len(ids) > 128 || !validTime(s.now().Unix()) {
		return 0, errors.New("read requires a connected group, an actor and at most 128 exact message IDs")
	}
	refs := []string{}
	seen := map[string]bool{}
	actor, e := c.selectActor(role, selected, s.now().Unix())
	if e != nil {
		return 0, e
	}
	for _, id := range ids {
		if seen[id] {
			continue
		}
		seen[id] = true
		found := false
		for j := range c.Messages {
			if c.Messages[j].ID == id {
				found = true
				if addRead(&c.Messages[j], actor) {
					refs = append(refs, id)
				}
				break
			}
		}
		if !found {
			return 0, errors.New("read target is not in this conversation")
		}
	}
	if len(refs) == 0 {
		return 0, nil
	}
	if len(c.Outbox) >= 128 {
		return 0, errors.New("outbox is full; sync before marking more reads")
	}
	p := groupPayload{ID: cryptokit.ID(), Kind: "read", Author: role, Time: actor.Time, Refs: refs}
	if extendedRoster(c.Group.Members) {
		p.Participant = actor.Participant
	}
	packet, e := c.sealGroup(p)
	if e != nil {
		return 0, e
	}
	c.Outbox = append(c.Outbox, packet)
	return len(refs), nil
}
func appendUnique(ids []string, id string) []string {
	for _, x := range ids {
		if x == id {
			return ids
		}
	}
	return append(ids, id)
}
func (c *Conversation) applyGroupEvent(p groupPayload, ref string) bool {
	g := c.Group
	for j := range c.Messages {
		m := &c.Messages[j]
		if m.ID != ref {
			continue
		}
		if p.Kind == "read" {
			actor, _ := c.groupPayloadActor(p)
			addRead(m, actor)
		} else if !memberAuthored(g.Members[p.Sender], m.Participant) {
			m.DeliveredTo = appendUnique(m.DeliveredTo, participant(g.Members[p.Sender], "user"))
			if m.Outgoing {
				m.Arrived = len(m.DeliveredTo) == len(g.Members)-1
			}
		}
		return true
	}
	return false
}
func (s *Service) receiveGroupPacket(c *Conversation, packet relay.Packet) error {
	p, e := c.openGroup(packet)
	if e != nil {
		return e
	}
	g := c.Group
	switch p.Kind {
	case "message":
		if !validRole(p.Author) || !validBody(p.Body) || !validTime(p.Time) || (p.Ref != "" && !hexSize(p.Ref, 16)) || len(c.Messages) >= 4000 || len(c.Outbox) >= 512 {
			return errors.New("invalid group message or history/outbox limit reached")
		}
		for _, m := range c.Messages {
			if m.ID == p.ID {
				return errors.New("group message identity collision")
			}
		}
		a, e := c.groupPayloadActor(p)
		if e != nil {
			return e
		}
		c.Messages = append(c.Messages, Message{ID: p.ID, Participant: a.Participant, Author: p.Author, Owner: a.Owner, Name: a.Name, Body: p.Body, ReplyTo: p.Ref, Time: p.Time, Sent: true, Arrived: true, DeliveredTo: []string{participant(g.Members[g.Index], "user")}})
		receipt, e := c.sealGroup(groupPayload{ID: cryptokit.ID(), Kind: "receipt", Ref: p.ID})
		if e != nil {
			return e
		}
		c.Outbox = append(c.Outbox, receipt)
		kept := []groupPayload{}
		for _, event := range g.Pending {
			refs := []string{}
			for _, ref := range event.Refs {
				if !c.applyGroupEvent(event, ref) {
					refs = append(refs, ref)
				}
			}
			if len(refs) > 0 {
				event.Refs = refs
				kept = append(kept, event)
			}
		}
		g.Pending = kept
	case "read", "receipt":
		refs := p.Refs
		if p.Kind == "receipt" {
			refs = []string{p.Ref}
		} else if !validRole(p.Author) || !validTime(p.Time) || len(refs) == 0 || len(refs) > 128 {
			return errors.New("invalid group read")
		}
		if p.Kind == "read" {
			if _, e := c.groupPayloadActor(p); e != nil {
				return e
			}
		}
		pending := []string{}
		for _, ref := range refs {
			if !hexSize(ref, 16) {
				return errors.New("invalid group event target")
			}
			if !c.applyGroupEvent(p, ref) {
				pending = append(pending, ref)
			}
		}
		if len(pending) > 0 {
			if len(g.Pending) >= 4096 {
				return errors.New("pending group event limit reached")
			}
			p.Refs = pending
			g.Pending = append(g.Pending, p)
		}
	default:
		return errors.New("unexpected group payload")
	}
	return nil
}

func memberAuthored(m GroupMember, id string) bool {
	for _, a := range memberActors(m, false, 0) {
		if a.Participant == id {
			return true
		}
	}
	return false
}
