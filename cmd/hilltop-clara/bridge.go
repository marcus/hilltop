package main

import (
	"errors"
	"maps"
	"slices"

	"github.com/marcus/hilltop/internal/app"
	"github.com/marcus/hilltop/internal/storage"
)

type bridge struct {
	localOnly bool
	store     storage.Store
	profile   string
	call      command
	sender    string
}

type snapshot struct {
	Profile string         `json:"profile"`
	Links   map[string]pin `json:"links"`
}

type pin struct {
	AgentID string `json:"agentId"`
	Cursor  int    `json:"cursor"`
	LastID  string `json:"lastId,omitempty"`
	Status  string `json:"status"`
	Error   string `json:"error,omitempty"`
}

var errPending = errors.New("introduction pending, use prepare before confirmation")
var errDisconnected = errors.New("conversation is not connected")

func (b bridge) update(fn func(map[string]pin) error) (report, error) {
	var s snapshot
	err := b.store.Update(&s, func() error {
		if len(s.Links) > 0 && s.Profile != b.profile {
			return errors.New("links belong to another Hilltop profile, check --state")
		}
		s.Profile = b.profile
		if s.Links == nil {
			s.Links = make(map[string]pin)
		}
		return fn(s.Links)
	})
	if err != nil {
		return report{}, err
	}
	return report{Links: s.Links}, nil
}

func (b bridge) list() (report, error) {
	s := snapshot{Links: make(map[string]pin)}
	if err := b.store.Read(&s); err != nil {
		return report{}, err
	}
	return report{Links: s.Links}, nil
}

func (b bridge) bind(id, name string) (report, error) {
	return b.link(id, name, false)
}

func (b bridge) link(id, name string, pending bool) (report, error) {
	if !hilltopID.MatchString(id) {
		return report{}, errors.New("expected a Hilltop conversation ID")
	}
	return b.update(func(links map[string]pin) error {
		v, err := b.chat("status", id)
		status := "connected"
		if pending && err == errPending && *v.Messages == 0 {
			status = "pending"
		} else if err != nil {
			return err
		} else if pending {
			return errors.New("prepare needs a pending introduction, use bind for an existing chat")
		}
		dest, err := b.resolve(name, v.Local.Agent)
		if err != nil {
			return err
		}
		if p, exists := links[id]; exists {
			if p.AgentID != dest {
				return errors.New("already linked to another agent, unbind first")
			}
			return nil // Preserve progress, including any retry.
		}
		links[id] = pin{AgentID: dest, Cursor: *v.Messages, Status: status}
		return nil
	})
}

func (b bridge) unbind(id string) (report, error) {
	return b.update(func(links map[string]pin) error {
		if _, ok := links[id]; !ok {
			return errors.New("conversation is not linked")
		}
		delete(links, id)
		return nil
	})
}

func (b bridge) once() (report, error) {
	out, err := b.list()
	if err != nil {
		return report{}, err
	}
	out.Delivered = make(map[string]int)
	failed := false
	// Reload under the adapter lock for each chat. Unbind cannot race a send,
	// and an interruption later in the run preserves earlier successes.
	for _, id := range slices.Sorted(maps.Keys(out.Links)) {
		for {
			var count int
			result, err := b.update(func(links map[string]pin) error {
				p, ok := links[id]
				if !ok {
					return nil
				}
				var err error
				count, err = b.deliver(id, &p)
				// A single saved change may contain more than one notification
				// batch. Persist each batch before starting the next one.
				p.Error = ""
				switch err {
				case nil:
					p.Status = "connected"
				case errPending:
					p.Status = "pending"
				case errDisconnected:
					p.Status = "disconnected"
				default:
					p.Error = err.Error()
					failed = true
				}
				links[id] = p
				return nil
			})
			if err != nil {
				return out, err
			}
			out.Links = result.Links
			if count > 0 {
				out.Delivered[id] += count
			}
			if !b.localOnly || count < batchSize {
				break
			}
		}
	}
	if failed {
		return out, errors.New("some links failed, see individual errors")
	}
	return out, nil
}

const batchSize = 32

func (b bridge) deliver(id string, p *pin) (int, error) {
	if !hilltopID.MatchString(id) || !agentID.MatchString(p.AgentID) || p.Cursor < 0 {
		return 0, errors.New("invalid saved link")
	}
	if p.Status == "disconnected" {
		return 0, errDisconnected // Closing a chat is permanent.
	}
	op := "sync"
	if b.localOnly {
		op = "status"
	}
	v, err := b.chat(op, id)
	if err != nil {
		return 0, err
	}
	if *v.Messages == p.Cursor {
		return 0, nil
	}
	if *v.Messages < p.Cursor {
		return 0, errors.New("history shorter than saved progress")
	}
	var history []message
	if err := b.hilltop("history", id, &history); err != nil {
		return 0, err
	}
	if len(history) < *v.Messages ||
		(p.LastID != "" && (p.Cursor == 0 || history[p.Cursor-1].ID != p.LastID)) {
		return 0, errors.New("history no longer matches saved progress")
	}

	// Hilltop appends in arrival order. Read records change in place and do
	// not affect delivery. Never use a peer's timestamp to order messages.
	end := p.Cursor
	var ids []string
	// A local send can append a new message between sync and history.
	// Leave anything newer than the synced snapshot for the next pass.
	for end < *v.Messages && len(ids) < batchSize {
		m := history[end]
		if !hilltopID.MatchString(m.ID) || m.Outgoing == nil {
			return 0, errors.New("invalid Hilltop history entry")
		}
		// Preserve the local-agent echo guard. A different agent sharing
		// this installation can explicitly address the pinned group agent.
		participant := v.LocalAgentParticipant
		localPeer := m.Author == "agent" && len(m.Mentions) > 0 && m.Participant != "" && m.Participant != participant
		if !m.Canceled && (!*m.Outgoing || m.Author == "user" || localPeer) && app.IncludesAgent(m.Mentions, participant) {
			if *m.Outgoing && !m.Sent {
				break // Do not advance past queued work until it is sent or canceled.
			}
			ids = append(ids, m.ID)
		}
		end++
	}
	if len(ids) > 0 {
		if err := b.notify(id, p.AgentID, ids); err != nil {
			return 0, err
		}
	}
	if end > p.Cursor {
		p.Cursor, p.LastID = end, history[end-1].ID
	}
	return len(ids), nil
}
