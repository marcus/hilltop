package relay

import (
	"strconv"

	"github.com/marcus/hilltop/internal/cryptokit"
)

// GroupRoom contains only opaque admission hashes and encrypted packets. Each
// member owns a queue; a single atomic fanout avoids partial-send recovery state.
type GroupRoom struct {
	Members []string
	Queues  [][]Packet
	Seen    map[string]bool
	Closed  bool
}

// groupCall runs under the same service mutex and snapshot transaction as DMs.
func (s *Service) groupCall(r Request) (Response, error) {
	var st State
	var out Response
	if r.Version != 2 || !validHex(r.ID, 16) || !validHex(r.Auth, 32) || len(r.Packet.Data) > MaxPacket || len(r.IDs) > 256 {
		return out, denied
	}
	if s.Hosted && (!ValidSenderHashes(s.SenderHashes) || r.Op == "group-create" && !s.authorizedGrant(r.Grant)) {
		return out, denied
	}
	if r.Grant != "" && (!s.Hosted || r.Op != "group-create") {
		return out, denied
	}
	notify := false
	err := s.Store.Update(&st, func() error {
		if st.Groups == nil {
			st.Groups = map[string]*GroupRoom{}
		}
		g := st.Groups[r.ID]
		if r.Op == "group-create" {
			if g != nil {
				if equal(g.Members[0], cryptokit.Hash(r.Auth)) {
					out.Closed = g.Closed
					return nil
				}
				return denied
			}
			if len(st.Groups)+len(st.Rooms) >= 128 || r.Side != 0 || len(r.Members) < 2 || len(r.Members) > 5 || !equal(r.Members[0], cryptokit.Hash(r.Auth)) {
				return denied
			}
			seen := map[string]bool{}
			for _, h := range r.Members {
				if !validHex(h, 32) || seen[h] {
					return denied
				}
				seen[h] = true
			}
			st.Groups[r.ID] = &GroupRoom{Members: r.Members, Queues: make([][]Packet, len(r.Members)), Seen: map[string]bool{}}
			return nil
		}
		if g == nil || r.Side < 0 || r.Side >= len(g.Members) || !equal(g.Members[r.Side], cryptokit.Hash(r.Auth)) {
			return denied
		}
		if r.Op == "group-close" {
			notify = !g.Closed
			g.Closed = true
			g.Queues = make([][]Packet, len(g.Members))
		}
		if g.Closed {
			out.Closed = true
			return nil
		}
		switch r.Op {
		case "group-poll":
			out.Packets = g.Queues[r.Side]
		case "group-send":
			if !validHex(r.Packet.ID, 16) || len(r.Packet.Data) == 0 {
				return denied
			}
			key := strconv.Itoa(r.Side) + "/" + r.Packet.ID
			if g.Seen[key] {
				return nil
			}
			if len(g.Seen) >= 32768 {
				return denied
			}
			for i := range g.Queues {
				if i != r.Side && len(g.Queues[i]) >= 256 {
					return denied
				}
			}
			notify = true
			g.Seen[key] = true
			for i := range g.Queues {
				if i != r.Side {
					g.Queues[i] = append(g.Queues[i], r.Packet)
				}
			}
		case "group-ack":
			ids := map[string]bool{}
			for _, id := range r.IDs {
				if !validHex(id, 16) {
					return denied
				}
				ids[id] = true
			}
			kept := []Packet{}
			for _, p := range g.Queues[r.Side] {
				if !ids[p.ID] {
					kept = append(kept, p)
				}
			}
			g.Queues[r.Side] = kept
		default:
			return denied
		}
		return nil
	})
	if err == nil && notify {
		s.changed(r.ID, true, r.Side)
	}
	return out, err
}
