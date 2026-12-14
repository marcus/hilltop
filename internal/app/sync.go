package app

import (
	"context"
	"encoding/hex"
	"encoding/json"
	"errors"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/relay"
)

func (s *Service) call(ctx context.Context, c *Conversation, op string, custom func(*relay.Request)) (relay.Response, error) {
	r := relay.Request{Op: op, ID: c.ID, Side: c.Side, Auth: c.Auth}
	if custom != nil {
		custom(&r)
	}
	return s.Relay.Call(ctx, c.Relay, r)
}
func (s *Service) absorb(c *Conversation, r relay.Response) error {
	if r.Closed {
		closeConversation(c)
		c.ClosePending = false
		return nil
	}
	if len(r.Public) > 0 {
		if len(c.Public[1-c.Side]) > 0 && hex.EncodeToString(c.Public[1-c.Side]) != hex.EncodeToString(r.Public) {
			return errors.New("peer key changed; disconnect this conversation")
		}
		c.Public[1-c.Side] = r.Public
		if c.Side == 0 && c.Peer.Owner == "" {
			key, e := c.baseKey()
			if e != nil {
				return e
			}
			b, e := cryptokit.Open(key, r.Handshake, c.ID+"/handshake")
			if e != nil {
				return e
			}
			if json.Unmarshal(b, &c.Peer) != nil || !validIdentity(c.Peer) {
				return errors.New("invalid peer identity")
			}
		}
	}
	if len(r.Confirm) > 0 {
		p, e := c.open(r.Confirm)
		if e != nil {
			return e
		}
		if p.Kind != "confirm" {
			return errors.New("invalid peer confirmation")
		}
		c.PeerConfirmed = true
	}
	return nil
}
func (s *Service) flush(ctx context.Context, c *Conversation) error {
	for len(c.Outbox) > 0 {
		packet := c.Outbox[0]
		r, e := s.call(ctx, c, "send", func(r *relay.Request) { r.Packet = packet })
		if e != nil {
			return e
		}
		if r.Closed {
			closeConversation(c)
			c.ClosePending = false
			return nil
		}
		for j := range c.Messages {
			if c.Messages[j].ID == packet.ID {
				c.Messages[j].Sent = true
			}
		}
		c.Outbox = c.Outbox[1:]
	}
	return nil
}
func (s *Service) Sync(ctx context.Context, id string) (View, error) {
	var out View
	var ack []string
	var address string
	var auth string
	var side int
	e := s.update(func(st *State) error {
		c, e := lookup(st, id)
		if e != nil {
			return e
		}
		address = c.Relay
		auth = c.Auth
		side = c.Side
		if c.Closed {
			if c.ClosePending {
				_, e := s.call(ctx, c, "close", nil)
				if e != nil {
					return e
				}
				c.ClosePending = false
			}
			out = view(c)
			return nil
		}
		if !c.Admitted {
			op := "create"
			if c.Side == 1 {
				op = "accept"
			}
			r, e := s.call(ctx, c, op, func(r *relay.Request) {
				r.InviteHash = cryptokit.Hash(c.Invitation.Token)
				r.Public = c.Public[c.Side]
				r.Expires = c.Expires
				if c.Side == 1 {
					key, err := c.baseKey()
					if err == nil {
						b, _ := json.Marshal(c.Local)
						r.Handshake, _ = cryptokit.Seal(key, b, c.ID+"/handshake")
					}
				}
			})
			if e != nil {
				return e
			}
			c.Admitted = true
			if e = s.absorb(c, r); e != nil {
				return e
			}
		}
		if c.Closed {
			out = view(c)
			return nil
		}
		r, e := s.call(ctx, c, "poll", nil)
		if e != nil {
			return e
		}
		if e = s.absorb(c, r); e != nil {
			return e
		}
		if c.Closed {
			out = view(c)
			return nil
		}
		if c.Confirmed {
			r, e = s.call(ctx, c, "confirm", func(r *relay.Request) { r.Packet.Data = c.Confirmation })
			if e != nil {
				return e
			}
			if e = s.absorb(c, r); e != nil {
				return e
			}
		}
		if c.Closed {
			out = view(c)
			return nil
		}
		if c.Confirmed && c.PeerConfirmed {
			if e = s.flush(ctx, c); e != nil {
				return e
			}
			if c.Closed {
				out = view(c)
				return nil
			}
			r, e = s.call(ctx, c, "poll", nil)
			if e != nil {
				return e
			}
			if e = s.absorb(c, r); e != nil {
				return e
			}
			if c.Closed {
				out = view(c)
				return nil
			}
			for _, packet := range r.Packets {
				if c.Seen[packet.ID] {
					ack = append(ack, packet.ID)
					continue
				}
				p, e := c.open(packet.Data)
				if e != nil {
					return e
				}
				if p.ID != packet.ID {
					return errors.New("envelope identity mismatch")
				}
				switch p.Kind {
				case "message":
					if !validBody(p.Body) || (p.Author != "user" && p.Author != "agent") || len(c.Messages) >= 4000 {
						return errors.New("invalid peer message or pilot history limit reached")
					}
					name := c.Peer.Owner
					if p.Author == "agent" {
						name = c.Peer.Agent
					}
					c.Messages = append(c.Messages, Message{ID: p.ID, Author: p.Author, Owner: c.Peer.Owner, Name: name, Body: p.Body, ReplyTo: p.Ref, Time: p.Time, Arrived: true, Sent: true})
					receipt, e := c.seal(payload{ID: cryptokit.ID(), Kind: "receipt", Ref: p.ID})
					if e != nil {
						return e
					}
					c.Outbox = append(c.Outbox, receipt)
				case "receipt":
					for j := range c.Messages {
						if c.Messages[j].Outgoing && c.Messages[j].ID == p.Ref {
							c.Messages[j].Arrived = true
						}
					}
				default:
					return errors.New("unexpected peer payload")
				}
				c.Seen[packet.ID] = true
				ack = append(ack, packet.ID)
			}
		}
		out = view(c)
		return nil
	})
	if e != nil {
		return View{}, e
	}
	// Arrival has been committed before the relay may discard its copy.
	if len(ack) > 0 {
		r, e := s.Relay.Call(ctx, address, relay.Request{Op: "ack", ID: id, Side: side, Auth: auth, IDs: ack})
		if e != nil {
			return out, e
		}
		if r.Closed {
			return s.markRemoteClosed(id)
		}
	}
	// Newly persisted receipts can now be sent safely. A crash resends the same packet ID.
	e = s.update(func(st *State) error {
		c, e := lookup(st, id)
		if e != nil {
			return e
		}
		if !c.Closed && c.Confirmed && c.PeerConfirmed {
			if e = s.flush(ctx, c); e != nil {
				return e
			}
		}
		out = view(c)
		return nil
	})
	return out, e
}
func (s *Service) markRemoteClosed(id string) (View, error) {
	var out View
	e := s.update(func(st *State) error {
		c, e := lookup(st, id)
		if e != nil {
			return e
		}
		closeConversation(c)
		c.ClosePending = false
		out = view(c)
		return nil
	})
	return out, e
}
