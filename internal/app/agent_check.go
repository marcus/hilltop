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
	out := AgentCheck{IDs: []string{}}
	if err := s.read(func(st *State) error {
		c, err := lookup(st, id)
		if err != nil {
			return err
		}
		return checkable(c)
	}); err != nil {
		return AgentCheck{}, err
	}
	ctx, cancel := context.WithTimeout(ctx, 30*time.Second)
	defer cancel()
	if _, err := s.Sync(ctx, id); err != nil {
		return AgentCheck{}, err
	}
	err := s.read(func(st *State) error {
		c, err := lookup(st, id)
		if err != nil {
			return err
		}
		if err = checkable(c); err != nil {
			return err
		}
		for _, m := range c.Messages {
			if m.Outgoing || m.Canceled {
				continue
			}
			read := false
			for _, r := range m.Reads {
				if r.Local && r.Role == "agent" {
					read = true
					break
				}
			}
			if !read {
				out.IDs = append(out.IDs, m.ID)
			}
		}
		return nil
	})
	if err != nil {
		return AgentCheck{}, err
	}
	return out, nil
}
