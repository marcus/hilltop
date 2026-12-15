package app

import (
	"encoding/hex"
	"errors"

	"github.com/marcus/hilltop/internal/cryptokit"
)

// ReadRecord identifies an endpoint and role, never a display name alone.
type ReadRecord struct {
	Participant string `json:"participant"`
	Owner       string `json:"owner"`
	Name        string `json:"name"`
	Role        string `json:"role"`
	Time        int64  `json:"time"`
	Local       bool   `json:"local"`
}

func validRole(role string) bool { return role == "user" || role == "agent" }
func validTime(t int64) bool     { return t > 0 && t <= 253402300799 }
func (c *Conversation) actor(side int, role string, at int64) ReadRecord {
	person := c.Local
	if side != c.Side {
		person = c.Peer
	}
	name := person.Owner
	if role == "agent" {
		name = person.Agent
	}
	endpoint := cryptokit.Hash("hilltop/v2/participant/" + c.ID + "/" + hex.EncodeToString(c.Public[side]))
	return ReadRecord{Participant: endpoint + ":" + role, Owner: person.Owner, Name: name, Role: role, Time: at, Local: side == c.Side}
}
func addRead(m *Message, r ReadRecord) bool {
	for _, existing := range m.Reads {
		if existing.Participant == r.Participant {
			return false
		}
	}
	m.Reads = append(m.Reads, r)
	return true
}

// Read records only an explicit actor action; fetching and sending never call it.
// The entire batch is validated before any state or encrypted outbox is committed.
func (s *Service) Read(id, role string, ids []string) (int, error) {
	return s.ReadParticipant(id, role, ids, "")
}

func (s *Service) ReadParticipant(id, role string, ids []string, selected string) (int, error) {
	marked := 0
	err := s.update(func(st *State) error {
		c, err := lookup(st, id)
		if err != nil {
			return err
		}
		if c.Group != nil {
			marked, err = s.groupRead(c, role, ids, selected)
			return err
		}
		if _, err = c.selectActor(role, selected, s.now().Unix()); err != nil {
			return err
		}
		if c.Invitation.Version != 2 {
			return errors.New("read acknowledgments require a v2 conversation")
		}
		if c.Closed || !c.Confirmed || !c.PeerConfirmed {
			return errors.New("conversation is not connected")
		}
		if !validRole(role) || len(ids) > 128 {
			return errors.New("read requires user or agent and at most 128 exact message IDs")
		}
		at := s.now().Unix()
		if !validTime(at) {
			return errors.New("check the system clock before marking reads")
		}
		refs := []string{}
		seen := map[string]bool{}
		for _, id := range ids {
			if seen[id] {
				continue
			}
			seen[id] = true
			found := false
			for j := range c.Messages {
				if c.Messages[j].ID == id {
					found = true
					if addRead(&c.Messages[j], c.actor(c.Side, role, at)) {
						refs = append(refs, id)
					}
					break
				}
			}
			if !found {
				return errors.New("read target is not in this conversation")
			}
		}
		if len(refs) == 0 {
			return nil
		}
		if len(c.Outbox) >= 128 {
			return errors.New("outbox is full; sync before marking more reads")
		}
		p, err := c.seal(payload{ID: cryptokit.ID(), Kind: "read", Author: role, Time: at, Refs: refs})
		if err != nil {
			return err
		}
		c.Outbox = append(c.Outbox, p)
		marked = len(refs)
		return nil
	})
	if err != nil {
		return 0, err
	}
	return marked, nil
}
func (s *Service) receiveReads(c *Conversation, p payload) error {
	if c.Invitation.Version != 2 || !validRole(p.Author) || !validTime(p.Time) || len(p.Refs) == 0 || len(p.Refs) > 128 {
		return errors.New("invalid peer read acknowledgment")
	}
	for _, id := range p.Refs {
		found := false
		for j := range c.Messages {
			if c.Messages[j].ID == id {
				addRead(&c.Messages[j], c.actor(1-c.Side, p.Author, p.Time))
				found = true
				break
			}
		}
		if !found {
			return errors.New("peer read target is not in this conversation")
		}
	}
	return nil
}

// Receipts shares the history message schema, including device arrival and reads.
func (s *Service) Receipts(id string) ([]Message, error) { return s.History(id) }
