// Package relay is a replaceable, bounded encrypted mailbox for the private pilot.
package relay

import (
	"bytes"
	"context"
	"crypto/subtle"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"net"
	"net/http"
	"net/url"
	"strings"
	"sync"
	"time"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/storage"
)

const MaxPacket = 24 * 1024

type Packet struct {
	ID   string `json:"id"`
	Data []byte `json:"data"`
}
type Request struct {
	Op         string   `json:"op"`
	ID         string   `json:"id"`
	Auth       string   `json:"auth,omitempty"`
	Side       int      `json:"side"`
	InviteHash string   `json:"invite_hash,omitempty"`
	Public     []byte   `json:"public,omitempty"`
	Expires    int64    `json:"expires,omitempty"`
	Handshake  []byte   `json:"handshake,omitempty"`
	Packet     Packet   `json:"packet,omitempty"`
	IDs        []string `json:"ids,omitempty"`
}
type Response struct {
	Closed    bool     `json:"closed"`
	Public    []byte   `json:"public,omitempty"`
	Handshake []byte   `json:"handshake,omitempty"`
	Confirm   []byte   `json:"confirm,omitempty"`
	Packets   []Packet `json:"packets,omitempty"`
}

// Transport is the application seam for mailbox replacement.
type Transport interface {
	Call(context.Context, string, Request) (Response, error)
}

type HTTP struct{ Client *http.Client }

func NewHTTP() *HTTP {
	return &HTTP{Client: &http.Client{Timeout: 5 * time.Second, Transport: &http.Transport{Proxy: nil}, CheckRedirect: func(*http.Request, []*http.Request) error { return errors.New("redirect refused") }}}
}
func ValidateURL(raw string) error {
	u, e := url.Parse(raw)
	if e != nil || u.Scheme != "http" || u.User != nil || u.RawQuery != "" || u.Fragment != "" || (u.Path != "" && u.Path != "/") || u.Port() == "" {
		return errors.New("relay must be a plain loopback HTTP URL with an explicit port")
	}
	ip := net.ParseIP(u.Hostname())
	if ip == nil || !ip.IsLoopback() {
		return errors.New("private pilot requires a literal loopback relay address")
	}
	return nil
}
func (h *HTTP) Call(ctx context.Context, base string, r Request) (Response, error) {
	var out Response
	if err := ValidateURL(base); err != nil {
		return out, err
	}
	b, _ := json.Marshal(r)
	req, e := http.NewRequestWithContext(ctx, "POST", strings.TrimRight(base, "/")+"/v1", bytes.NewReader(b))
	if e != nil {
		return out, errors.New("cannot prepare relay request")
	}
	req.Header.Set("Content-Type", "application/json")
	res, e := h.Client.Do(req)
	if e != nil {
		return out, errors.New("relay unavailable; local state retained, retry sync")
	}
	defer res.Body.Close()
	if res.StatusCode != http.StatusOK {
		return out, errors.New("relay refused request (expired, unauthorized, full, or busy); retry sync or inspect local status")
	}
	if json.NewDecoder(io.LimitReader(res.Body, 9<<20)).Decode(&out) != nil {
		return out, errors.New("invalid relay response")
	}
	return out, nil
}

type Room struct {
	Auth       [2]string
	InviteHash string
	Public     [2][]byte
	Expires    int64
	Handshake  []byte
	Confirm    [2][]byte
	Queue      [2][]Packet
	Seen       map[string]bool
	Closed     bool
}
type State struct{ Rooms map[string]*Room }
type Service struct {
	mu    sync.Mutex // Queue concurrent requests behind the single snapshot writer.
	Store storage.Store
	Now   func() time.Time
}

var denied = errors.New("request refused")

func validHex(s string, n int) bool { b, e := hex.DecodeString(s); return e == nil && len(b) == n }
func equal(a, b string) bool        { return subtle.ConstantTimeCompare([]byte(a), []byte(b)) == 1 }
func (s *Service) Call(r Request) (Response, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	var state State
	var out Response
	err := s.Store.Update(&state, func() error {
		if state.Rooms == nil {
			state.Rooms = map[string]*Room{}
		}
		if !validHex(r.ID, 16) || !validHex(r.Auth, 32) || r.Side < 0 || r.Side > 1 {
			return denied
		}
		now := time.Now()
		if s.Now != nil {
			now = s.Now()
		}
		room := state.Rooms[r.ID]
		if r.Op == "create" {
			if room != nil {
				if equal(room.Auth[0], cryptokit.Hash(r.Auth)) {
					out.Closed = room.Closed
					return nil
				}
				return denied
			}
			if len(state.Rooms) >= 128 || r.Side != 0 || !validHex(r.InviteHash, 32) || len(r.Public) != 32 || r.Expires <= now.Unix() || r.Expires > now.Add(24*time.Hour).Unix() {
				return denied
			}
			state.Rooms[r.ID] = &Room{Auth: [2]string{cryptokit.Hash(r.Auth), ""}, InviteHash: r.InviteHash, Public: [2][]byte{r.Public, nil}, Expires: r.Expires, Seen: map[string]bool{}}
			return nil
		}
		// Canceling an introduction that never reached the relay is already complete.
		// Never close a real room on behalf of an unadmitted participant.
		if r.Op == "close" && (room == nil || room.Auth[r.Side] == "") {
			out.Closed = true
			return nil
		}
		if room == nil {
			return denied
		}
		if r.Op == "accept" {
			if r.Side != 1 {
				return denied
			}
			if room.Auth[1] != "" {
				if !equal(room.Auth[1], cryptokit.Hash(r.Auth)) || !bytes.Equal(room.Public[1], r.Public) {
					return denied
				}
			} else {
				if room.Closed || now.Unix() >= room.Expires || !equal(room.InviteHash, r.InviteHash) || len(r.Public) != 32 || len(r.Handshake) == 0 || len(r.Handshake) > MaxPacket {
					return denied
				}
				room.Auth[1] = cryptokit.Hash(r.Auth)
				room.Public[1] = r.Public
				room.Handshake = r.Handshake
				room.InviteHash = ""
			}
		} else if !equal(room.Auth[r.Side], cryptokit.Hash(r.Auth)) {
			return denied
		}
		if len(room.Confirm[0]) == 0 || len(room.Confirm[1]) == 0 {
			if now.Unix() >= room.Expires {
				room.Closed = true
			}
		}
		if r.Op == "close" {
			room.Closed = true
		}
		if room.Closed {
			room.Queue = [2][]Packet{}
			out.Closed = true
			return nil
		}
		peer := 1 - r.Side
		switch r.Op {
		case "accept", "poll":
		case "confirm":
			if len(room.Public[peer]) == 0 || len(r.Packet.Data) == 0 || len(r.Packet.Data) > MaxPacket {
				return denied
			}
			if len(room.Confirm[r.Side]) > 0 && !bytes.Equal(room.Confirm[r.Side], r.Packet.Data) {
				return denied
			}
			room.Confirm[r.Side] = r.Packet.Data
		case "send":
			if len(room.Confirm[0]) == 0 || len(room.Confirm[1]) == 0 || !validHex(r.Packet.ID, 16) || len(r.Packet.Data) == 0 || len(r.Packet.Data) > MaxPacket {
				return denied
			}
			key := string(rune('0'+r.Side)) + r.Packet.ID
			if !room.Seen[key] {
				if len(room.Queue[peer]) >= 256 || len(room.Seen) >= 8192 {
					return denied
				}
				room.Seen[key] = true
				room.Queue[peer] = append(room.Queue[peer], r.Packet)
			}
		case "ack":
			if len(r.IDs) > 256 {
				return denied
			}
			ids := map[string]bool{}
			for _, id := range r.IDs {
				ids[id] = true
			}
			kept := make([]Packet, 0, len(room.Queue[r.Side]))
			for _, p := range room.Queue[r.Side] {
				if !ids[p.ID] {
					kept = append(kept, p)
				}
			}
			room.Queue[r.Side] = kept
		default:
			return denied
		}
		out.Public = room.Public[peer]
		out.Handshake = room.Handshake
		out.Confirm = room.Confirm[peer]
		if r.Op == "poll" && len(room.Confirm[0]) > 0 && len(room.Confirm[1]) > 0 {
			out.Packets = room.Queue[r.Side]
		}
		return nil
	})
	return out, err
}

func (s *Service) Handler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /health", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		io.WriteString(w, "{\"ok\":true}\n")
	})
	mux.HandleFunc("POST /v1", func(w http.ResponseWriter, r *http.Request) {
		r.Body = http.MaxBytesReader(w, r.Body, 128<<10)
		defer r.Body.Close()
		var req Request
		dec := json.NewDecoder(r.Body)
		dec.DisallowUnknownFields()
		if dec.Decode(&req) != nil || dec.Decode(new(any)) != io.EOF {
			w.Header().Set("Content-Type", "application/json")
			w.WriteHeader(http.StatusBadRequest)
			json.NewEncoder(w).Encode(map[string]string{"error": "invalid_request"})
			return
		}
		out, e := s.Call(req)
		if e != nil {
			w.Header().Set("Content-Type", "application/json")
			w.WriteHeader(http.StatusConflict)
			json.NewEncoder(w).Encode(map[string]string{"error": "request_refused"})
			return
		}
		w.Header().Set("Content-Type", "application/json")
		json.NewEncoder(w).Encode(out)
	})
	return mux
}
