package app

import (
	"context"
	"errors"
	"time"
)

// AgentCheck contains only incoming IDs still unread by this chat's local agent.
type AgentCheck struct {
	IDs []string `json:"ids"`
}

func checkable(c *Conversation) error {
	if c.Group != nil || c.Invitation.Version != 2 {
		return errors.New("agent checks and wakes require a direct v2 conversation")
	}
	if c.Closed || !c.Confirmed || !c.PeerConfirmed {
		return errors.New("conversation is not connected; confirm and sync first")
	}
	return nil
}

// CheckAgent syncs only the explicitly selected confirmed chat. Sync flushes
// previously queued work, but checking never invents a read or a reply.
func (s *Service) CheckAgent(ctx context.Context, id string) (AgentCheck, error) {
	return s.CheckAgentParticipant(ctx, id, "")
}

func (s *Service) CheckAgentParticipant(ctx context.Context, id, selected string) (AgentCheck, error) {
	out := AgentCheck{IDs: []string{}}
	if err := s.read(func(st *State) error {
		c, err := lookup(st, id)
		if err != nil {
			return err
		}
		if err = agentCheckable(c); err != nil {
			return err
		}
		_, err = c.selectActor("agent", selected, 0)
		return err
	}); err != nil {
		return AgentCheck{}, err
	}
	ctx, cancel := context.WithTimeout(ctx, 30*time.Second)
	defer cancel()
	if _, err := s.Sync(ctx, id); err != nil {
		return AgentCheck{}, err
	}
	err := s.update(func(st *State) error {
		c, err := lookup(st, id)
		if err != nil {
			return err
		}
		if err = agentCheckable(c); err != nil {
			return err
		}
		actor, err := c.selectActor("agent", selected, s.now().Unix())
		if err != nil {
			return err
		}
		for _, m := range c.Messages {
			if !m.Sent || !IncludesAgent(m.Mentions, actor.Participant) || m.Canceled || c.Group == nil && m.Outgoing || c.Group != nil && m.Participant == actor.Participant {
				continue
			}
			read := false
			for _, r := range m.Reads {
				if r.Participant == actor.Participant {
					read = true
					break
				}
			}
			if !read {
				out.IDs = append(out.IDs, m.ID)
			}
		}
		scope := map[string]bool{}
		for _, id := range out.IDs {
			scope[id] = true
		}
		return s.recordCheck(c, actor, scope)
	})
	if err != nil {
		return AgentCheck{}, err
	}
	return out, nil
}

func agentCheckable(c *Conversation) error {
	if c.Group == nil {
		return checkable(c)
	}
	if c.Closed || !c.Group.Ready {
		return errors.New("group is not connected; all owners must consent and sync")
	}
	return nil
}
