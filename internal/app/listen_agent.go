package app

import (
	"context"
	"errors"

	"github.com/marcus/hilltop/internal/relay"
)

// AgentEvents leaves computers without a dedicated adapter a message-only
// stream. Reading local state here never claims a check on behalf of an agent.
// On restart, a message remains eligible until the operator records its read.
func (s *Service) AgentEvents(ctx context.Context, id, participant string, changes <-chan struct{}, send func([]string) error) error {
	if id == "" {
		return errors.New("select one connected chat for agent events")
	}
	if err := s.read(func(st *State) error {
		c, err := lookup(st, id)
		if err != nil {
			return err
		}
		if err = agentCheckable(c); err != nil {
			return err
		}
		actor, err := c.selectActor("agent", participant, 0)
		if err == nil {
			participant = actor.Participant
		}
		return err
	}); err != nil {
		return err
	}
	seen := map[string]bool{}
	ended := errors.New("chat ended")
	err := s.Listen(ctx, id, changes, func(e InboxEvent) error {
		switch e.Event {
		case "manual":
			return relay.ErrStreamUnavailable
		case "sync_failed":
			return errors.New("cannot sync this chat; check the connection and resume listening")
		case "listening", "changed":
		default:
			return nil
		}
		ids := []string{}
		if err := s.read(func(st *State) error {
			c, err := lookup(st, id)
			if err != nil {
				return err
			}
			if c.Closed {
				return ended
			}
			if err = agentCheckable(c); err != nil {
				return err
			}
			actor, err := c.selectActor("agent", participant, 0)
			if err != nil {
				return err
			}
			for _, m := range c.Messages {
				if !seen[m.ID] && unreadFor(c, m, actor) {
					ids = append(ids, m.ID)
					seen[m.ID] = true
				}
			}
			return nil
		}); err != nil {
			return err
		}
		for len(ids) > 0 {
			n := min(32, len(ids))
			if err := send(ids[:n]); err != nil {
				return err
			}
			ids = ids[n:]
		}
		return nil
	})
	if errors.Is(err, ended) {
		return nil
	}
	return err
}
