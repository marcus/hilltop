package app

import (
	"context"
	"errors"

	"github.com/marcus/hilltop/internal/relay"
)

func (s *Service) groupCall(ctx context.Context, c *Conversation, op string, custom func(*relay.Request)) (relay.Response, error) {
	r := relay.Request{Version: 2, Op: "group-" + op, ID: c.ID, Auth: c.Auth, Side: c.Group.Index}
	if custom != nil {
		custom(&r)
	}
	return s.Relay.Call(ctx, c.Relay, r)
}
func (s *Service) syncGroup(ctx context.Context, id string) (View, error) {
	var out View
	var intros []string
	err := s.update(func(st *State) error {
		c, e := lookup(st, id)
		if e != nil {
			return e
		}
		g := c.Group
		if c.Closed {
			out = s.view(c)
			return nil
		}
		if g.Index == 0 && !c.Admitted {
			r, e := s.groupCall(ctx, c, "create", func(r *relay.Request) {
				r.Members = g.AuthHashes
				if st.Mailbox != nil && st.Mailbox.Relay == c.Relay {
					r.Grant = st.Mailbox.Token
				}
			})
			if e != nil {
				return e
			}
			c.Admitted = true
			if r.Closed {
				closeGroup(c)
				c.ClosePending = false
				out = s.view(c)
				return nil
			}
		}
		if g.Index == 0 && !g.Offered {
			for i, contact := range g.Contacts {
				dm, e := lookup(st, contact)
				if e != nil {
					return e
				}
				if extendedRoster(g.Members) && (!dm.PeerSupportsAgentRosters || !dm.AgentRostersAdvertised) {
					return errors.New("peer must upgrade and sync for agent rosters")
				}
				if e = queueControl(dm, groupControl{Kind: rosterControl(g.Members, "offer"), ID: c.ID, Title: g.Title, Members: g.Members, Index: i + 1, Auth: g.Admissions[i+1]}); e != nil {
					return e
				}
			}
			g.Offered = true
			g.Admissions = nil
		}
		if !g.Ready || g.Index == 0 && hasPendingGroupControls(st, g) {
			if g.Index == 0 {
				intros = append(intros, g.Contacts...)
			} else {
				intros = append(intros, g.Intro)
			}
		}
		out = s.view(c)
		return nil
	})
	if err != nil {
		return out, err
	}
	// Only setup uses the organizer's direct chats. A connected group does not
	// depend on those chats or the organizer process remaining available.
	for _, intro := range intros {
		if _, err = s.Sync(ctx, intro); err != nil {
			return out, err
		}
	}
	var ack []string
	err = s.update(func(st *State) error {
		c, e := lookup(st, id)
		if e != nil {
			return e
		}
		g := c.Group
		if c.Closed {
			if c.ClosePending {
				if c.Admitted {
					if _, e = s.groupCall(ctx, c, "close", nil); e != nil {
						return e
					}
				}
				c.ClosePending = false
			}
			out = s.view(c)
			return nil
		}
		r, e := s.groupCall(ctx, c, "poll", nil)
		if e != nil {
			return e
		}
		if r.Closed {
			closeGroup(c)
			c.ClosePending = false
			out = s.view(c)
			return nil
		}
		if g.Index == 0 && !g.Finalized {
			all := true
			for _, m := range g.Members {
				all = all && m.Joined
			}
			if all {
				if !validRoster(g.Members, true) {
					return errors.New("invalid final group signing roster")
				}
				for _, contact := range g.Contacts {
					dm, e := lookup(st, contact)
					if e != nil {
						return e
					}
					if e = queueControl(dm, groupControl{Kind: rosterControl(g.Members, "final"), ID: id, Title: g.Title, Members: g.Members, Key: g.Key}); e != nil {
						return e
					}
				}
				g.FinalPackets = make([]string, len(g.Contacts))
				for i, contact := range g.Contacts {
					outbox := st.Conversations[contact].Outbox
					g.FinalPackets[i] = outbox[len(outbox)-1].ID
				}
				g.Finalized = true
				g.Ready = true
			}
		}
		// Forming members leave ciphertext on their own queue until the final roster
		// arrives. Even then, polling close lets any guest decline during formation.
		if g.Ready {
			if len(r.Packets) > 256 {
				return errors.New("group inbox exceeds limit")
			}
			for _, p := range r.Packets {
				if !hexSize(p.ID, 16) || len(p.Data) == 0 || len(p.Data) > relay.MaxPacket {
					return errors.New("invalid group envelope")
				}
				if !c.Seen[p.ID] {
					// Retain a suffix at the relay when receipt production fills the
					// local outbox. Commit this prefix and flush before the next poll.
					if len(c.Outbox) >= 512 {
						break
					}
					if len(c.Seen) >= 32768 {
						return errors.New("group packet history limit reached")
					}
					if e = s.receiveGroupPacket(c, p); e != nil {
						return e
					}
					c.Seen[p.ID] = true
				}
				ack = append(ack, p.ID)
			}
		}
		out = s.view(c)
		return nil
	})
	if err != nil {
		return out, err
	}
	// Save messages, reads and receipts before acknowledging any queue entries.
	// A crash or lost response repeats exactly the same packet IDs.
	err = s.update(func(st *State) error {
		c, e := lookup(st, id)
		if e != nil {
			return e
		}
		if c.Closed {
			out = s.view(c)
			return nil
		}
		if len(ack) > 0 {
			r, e := s.groupCall(ctx, c, "ack", func(r *relay.Request) { r.IDs = ack })
			if e != nil {
				return e
			}
			if r.Closed {
				closeGroup(c)
				c.ClosePending = false
				out = s.view(c)
				return nil
			}
		}
		for len(c.Outbox) > 0 {
			packet := c.Outbox[0]
			r, e := s.groupCall(ctx, c, "send", func(r *relay.Request) { r.Packet = packet })
			if e != nil {
				return e
			}
			if r.Closed {
				closeGroup(c)
				c.ClosePending = false
				break
			}
			for j := range c.Messages {
				if c.Messages[j].ID == packet.ID {
					c.Messages[j].Sent = true
				}
			}
			c.Outbox = c.Outbox[1:]
		}
		out = s.view(c)
		return nil
	})
	if err == nil {
		// A final roster queued during this pass must leave before the organizer can
		// go offline. On retry, pending controls also keep setup introductions active.
		for _, intro := range intros {
			if _, e := s.Sync(ctx, intro); e != nil {
				return out, e
			}
		}
	}
	return out, err
}

func hasPendingGroupControls(st *State, g *GroupState) bool {
	// Only this group's final introductions may extend setup. Unrelated private
	// traffic must never become a connected group's transport dependency.
	for i, packetID := range g.FinalPackets {
		if c := st.Conversations[g.Contacts[i]]; c != nil && !c.Closed {
			for _, packet := range c.Outbox {
				if packet.ID == packetID {
					return true
				}
			}
		}
	}
	return false
}
