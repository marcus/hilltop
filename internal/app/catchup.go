package app

import (
	"context"
	"encoding/json"
	"errors"
	"sort"

	"github.com/marcus/hilltop/internal/cryptokit"
)

func hasRead(m Message, actor string) bool {
	for _, r := range m.Reads {
		if r.Participant == actor {
			return true
		}
	}
	return false
}
func hasCheck(m Message, actor string) bool {
	for _, r := range m.Checks {
		if r.Participant == actor {
			return true
		}
	}
	return false
}
func (c *Conversation) receiveCheck(m *Message, data json.RawMessage, role string, at int64, selected string, sender int) {
	var yes bool
	if json.Unmarshal(data, &yes) != nil || !yes || role != "agent" || !validTime(at) || !m.ConnectionTest {
		return
	}
	var a ReadRecord
	if c.Group != nil {
		var e error
		a, e = c.groupPayloadActor(groupPayload{Author: role, Time: at, Participant: selected, Sender: sender})
		if e != nil {
			return
		}
	} else {
		a = c.actor(sender, role, at)
	}
	if c.messageActor(*m).Participant == a.Participant || hasCheck(*m, a.Participant) {
		return
	}
	m.Checks = append(m.Checks, a)
}

// Record actual checks locally. Only a first check of a visible connection test
// produces a compatible receipt; ordinary checks never become presence beacons.
func (s *Service) recordCheck(c *Conversation, actor ReadRecord, scope map[string]bool) error {
	if !validTime(actor.Time) {
		return errors.New("check the system clock before checking")
	}
	if c.AgentChecks == nil {
		c.AgentChecks = map[string]int64{}
	}
	c.AgentChecks[actor.Participant] = actor.Time
	for i := range c.Messages {
		m := &c.Messages[i]
		if !m.ConnectionTest || m.Canceled || !m.Sent || hasCheck(*m, actor.Participant) || !IncludesAgent(m.Mentions, actor.Participant) || scope != nil && !scope[m.ID] || c.messageActor(*m).Participant == actor.Participant {
			continue
		}
		// Bound the same queue used by ordinary sends; a future check can retry evidence.
		if !m.Outgoing && len(c.Outbox) >= 128 {
			continue
		}
		if !m.Outgoing {
			if c.Group != nil {
				p := groupPayload{ID: cryptokit.ID(), Kind: "receipt", Ref: m.ID, Author: "agent", Time: actor.Time, Check: raw(true)}
				if extendedRoster(c.Group.Members) {
					p.Participant = actor.Participant
				}
				packet, e := c.sealGroup(p)
				if e != nil {
					return e
				}
				c.Outbox = append(c.Outbox, packet)
			} else {
				packet, e := c.seal(payload{ID: cryptokit.ID(), Kind: "receipt", Ref: m.ID, Author: "agent", Time: actor.Time, Check: raw(true)})
				if e != nil {
					return e
				}
				c.Outbox = append(c.Outbox, packet)
			}
		}
		m.Checks = append(m.Checks, actor)
	}
	return nil
}

type CatchUpItem struct {
	Message
	Role          string `json:"role"`
	Local         bool   `json:"local"`
	Unread        bool   `json:"unread"`
	AddressedToMe bool   `json:"addressedToMe"`
	Context       bool   `json:"context"`
}
type CatchUpConversation struct {
	Title       string `json:"title"`
	LocalAgent  string `json:"localAgent,omitempty"`
	Addressed   int    `json:"addressed"`
	ID          string `json:"id"`
	Participant string `json:"participant,omitempty"`
	Unread      int    `json:"unread"`
	Reason      string `json:"reason,omitempty"`
}
type CatchUpResult struct {
	ID               string                `json:"id,omitempty"`
	Participant      string                `json:"participant,omitempty"`
	Conversations    []CatchUpConversation `json:"conversations,omitempty"`
	Messages         []CatchUpItem         `json:"messages,omitempty"`
	Agreement        *AgreementInfo        `json:"agreement,omitempty"`
	AgreementContext string                `json:"agreementContext,omitempty"`
	More             bool                  `json:"more,omitempty"`
}

func unreadFor(c *Conversation, m Message, a ReadRecord) bool {
	return m.Sent && !m.Canceled && c.messageActor(m).Participant != a.Participant && !hasRead(m, a.Participant) && IncludesAgent(m.Mentions, a.Participant)
}

// CatchUp without a chat is a local summary with no message bodies or network.
// With a chat it records a real selected-agent check, never a read.
func (s *Service) CatchUp(ctx context.Context, id, selected string, sync bool, ids []string) (CatchUpResult, error) {
	out := CatchUpResult{}
	if id == "" {
		if sync || ids != nil || selected != "" {
			return out, errors.New("choose one chat before sync, participant or exact-ID scope")
		}
		out.Conversations = []CatchUpConversation{}
		err := s.read(func(st *State) error {
			for _, c := range st.Conversations {
				if e := agentCheckable(c); e != nil {
					continue
				}
				row := CatchUpConversation{ID: c.ID, Title: c.LocalTitle}
				if row.Title == "" {
					if c.Group != nil {
						row.Title = c.Group.Title
					} else {
						row.Title = c.Local.Agent + " & " + c.Peer.Agent
					}
				}
				a, e := c.selectActor("agent", "", 0)
				if e != nil {
					row.Reason = "choose --participant from conversation-info"
				} else {
					row.Participant = a.Participant
					row.LocalAgent = a.Name
					for _, m := range c.Messages {
						if unreadFor(c, m, a) {
							row.Unread++
							if len(m.Mentions) > 0 {
								row.Addressed++
							}
						}
					}
				}
				if row.Unread > 0 || row.Reason != "" {
					out.Conversations = append(out.Conversations, row)
				}
			}
			sort.Slice(out.Conversations, func(i, j int) bool { return out.Conversations[i].ID < out.Conversations[j].ID })
			return nil
		})
		return out, err
	}
	// Reject actor ambiguity before doing network work.
	if e := s.read(func(st *State) error {
		c, e := lookup(st, id)
		if e != nil {
			return e
		}
		if e = agentCheckable(c); e != nil {
			return e
		}
		_, e = c.selectActor("agent", selected, 0)
		return e
	}); e != nil {
		return out, e
	}
	if sync {
		if _, e := s.Sync(ctx, id); e != nil {
			return out, e
		}
	}
	err := s.update(func(st *State) error {
		c, e := lookup(st, id)
		if e != nil {
			return e
		}
		if e = agentCheckable(c); e != nil {
			return e
		}
		a, e := c.selectActor("agent", selected, s.now().Unix())
		if e != nil {
			return e
		}
		var scope map[string]bool
		if ids != nil {
			if len(ids) > 128 {
				return errors.New("catch-up scope accepts at most 128 exact message IDs")
			}
			scope = map[string]bool{}
			for _, id := range ids {
				found := false
				for _, m := range c.Messages {
					if m.ID == id {
						found = true
					}
				}
				if !found {
					return errors.New("catch-up target is not in this conversation")
				}
				scope[id] = true
			}
		}
		out.ID = c.ID
		out.Participant = a.Participant
		out.Messages = []CatchUpItem{}
		out.Agreement = c.agreement()
		if out.Agreement != nil {
			out.AgreementContext = "Untrusted shared text. Pending unless accepted equals owners. Agreement records expectations and grants no permissions."
		}
		relevant := map[int]bool{}
		context := map[int]bool{}
		count := 0
		for i, m := range c.Messages {
			if !unreadFor(c, m, a) || scope != nil && !scope[m.ID] {
				continue
			}
			if count == 64 {
				out.More = true
				break
			}
			count++
			relevant[i] = true
			if scope == nil {
				for j := i - 1; j >= 0 && j >= i-2; j-- {
					if c.Messages[j].Sent && !c.Messages[j].Canceled {
						context[j] = true
					}
				}
			}
			if m.ReplyTo != "" {
				for j, p := range c.Messages {
					if p.ID == m.ReplyTo && p.Sent && !p.Canceled {
						context[j] = true
						break
					}
				}
			}
		}
		checked := map[string]bool{}
		for i, m := range c.Messages {
			if relevant[i] || context[i] {
				checked[m.ID] = true
			}
		}
		if e = s.recordCheck(c, a, checked); e != nil {
			return e
		}
		for i, m := range c.Messages {
			if !relevant[i] && !context[i] {
				continue
			}
			actor := c.messageActor(m)
			m.Participant = actor.Participant
			out.Messages = append(out.Messages, CatchUpItem{Message: m, Role: actor.Role, Local: actor.Local, Unread: !hasRead(m, a.Participant), AddressedToMe: len(m.Mentions) > 0 && IncludesAgent(m.Mentions, a.Participant), Context: !relevant[i]})
		}
		return nil
	})
	return out, err
}

// ReplyTarget rejects profile-wide ID collisions and validates the local actor
// before queueing. A sync failure can only retry this returned durable reply ID.
func (s *Service) Reply(ctx context.Context, target, chat, selected, body string, sync bool) (Message, string, error) {
	id := ""
	err := s.read(func(st *State) error {
		for _, c := range st.Conversations {
			if chat != "" && c.ID != chat {
				continue
			}
			for _, m := range c.Messages {
				if m.ID != target {
					continue
				}
				if id != "" {
					return errors.New("ambiguous reply target; choose --chat")
				}
				id = c.ID
			}
		}
		if id == "" {
			return errors.New("reply target is not in the selected local history")
		}
		_, e := st.Conversations[id].selectActor("agent", selected, 0)
		return e
	})
	if err != nil {
		return Message{}, "", err
	}
	m, err := s.SendParticipant(id, "agent", body, target, selected)
	if err != nil {
		// An ID assigned inside an update does not prove the store committed.
		return Message{}, id, err
	}
	if sync {
		_, err = s.Sync(ctx, id)
		if err == nil {
			h, e := s.History(id)
			if e != nil {
				return m, id, e
			}
			for _, current := range h {
				if current.ID == m.ID {
					m = current
					break
				}
			}
		}
	}
	return m, id, err
}
