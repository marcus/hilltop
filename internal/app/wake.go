package app

import (
	"errors"

	"github.com/marcus/hilltop/internal/cryptokit"
)

// WakeState is local bookkeeping, never sent to the relay or selected by a peer.
// History is bounded by the existing 4000-message pilot limit.
type WakeState struct {
	Seen     []string
	Pending  []string
	Event    string
	Accepted int64 `json:",omitempty"`
	Acked    string
}

// WakeSignal is safe for a trusted operator's notification route. Event is a
// random retry key, unrelated to message or conversation IDs. It is not a grant.
type WakeSignal struct {
	Wake  bool   `json:"wake"`
	Event string `json:"event,omitempty"`
}

// Wake manages an optional finite sender signal without network activity.
// Enable baselines already-sent history. Check retries one stable signal until
// ack, coalescing newly sent work on the following check. Disable forgets it.
func (s *Service) Wake(id, action, event string) (WakeSignal, error) {
	out := WakeSignal{}
	if action != "enable" && action != "check" && action != "ack" && action != "disable" {
		return out, errors.New("wake action must be enable, check, ack, or disable")
	}
	if (action == "ack" && event == "") || (action != "ack" && event != "") {
		return out, errors.New("only wake ack requires a signal event")
	}
	err := s.update(func(st *State) error {
		c, err := lookup(st, id)
		if err != nil {
			return err
		}
		if action == "disable" {
			c.Wake = nil
			return nil
		}
		// A stopped adapter stays inert even after its chat disconnects.
		if action == "check" && c.Wake == nil {
			return nil
		}
		if err = checkable(c); err != nil {
			return err
		}
		if action == "enable" {
			if c.Wake == nil {
				c.Wake = &WakeState{}
				for _, m := range c.Messages {
					if m.Outgoing && m.Sent {
						c.Wake.Seen = append(c.Wake.Seen, m.ID)
					}
				}
			}
			return nil
		}
		w := c.Wake
		if w == nil {
			if action == "ack" {
				return errors.New("wake is disabled")
			}
			return nil
		}
		if action == "ack" {
			if event == w.Acked {
				return nil
			}
			if event != w.Event {
				return errors.New("wake event is not pending")
			}
			w.Seen = append(w.Seen, w.Pending...)
			w.Pending = nil
			w.Accepted = s.now().Unix()
			w.Acked = w.Event
			w.Event = ""
			return nil
		}
		if w.Event == "" {
			w.Pending = c.pendingWakeIDs()
			if len(w.Pending) != 0 {
				w.Event = cryptokit.ID()
			}
		}
		out = WakeSignal{Wake: w.Event != "", Event: w.Event}
		return nil
	})
	if err != nil {
		return WakeSignal{}, err
	}
	return out, nil
}

// A status check can report unsignaled work before the notification adapter
// next runs. Only the adapter check creates an event and saves its retry ID.
func (c *Conversation) pendingWakeIDs() []string {
	if c.Wake == nil {
		return nil
	}
	seen := make(map[string]bool, len(c.Wake.Seen))
	for _, id := range c.Wake.Seen {
		seen[id] = true
	}
	peer := c.actor(1-c.Side, "agent", 0).Participant
	var ids []string
	for _, m := range c.Messages {
		if m.Outgoing && m.Sent && !m.Canceled && !seen[m.ID] && IncludesAgent(m.Mentions, peer) {
			ids = append(ids, m.ID)
		}
	}
	return ids
}
