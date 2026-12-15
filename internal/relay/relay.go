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

// ApprovedOrigin may be set at build time for a private operator. It is never a credential.
var ApprovedOrigin = "https://relay.hilltop.opentangle.com"

const MaxPacket = 24 * 1024

const MaxInvitationLifetime = 14 * 24 * time.Hour

// InvitationTooFar checks incoming deadlines. Allow small differences between
// clocks when the sender uses the maximum. Never add time to the actual expiry.
func InvitationTooFar(expires int64, now time.Time) bool {
	const clockSkew = 5 * time.Minute
	return expires > now.Add(MaxInvitationLifetime+clockSkew).Unix()
}

type Packet struct {
	ID   string `json:"id"`
	Data []byte `json:"data"`
}
type Request struct {
	Version    int      `json:"version,omitempty"`
	Grant      string   `json:"grant,omitempty"`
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
	Members    []string `json:"members,omitempty"`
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

type HTTP struct {
	guestProxy bool
	Client     *http.Client
	once       sync.Once
	client     *http.Client
}

func NewHTTP() *HTTP {
	return &HTTP{Client: &http.Client{Timeout: 5 * time.Second, Transport: &http.Transport{Proxy: nil, ForceAttemptHTTP2: true}, CheckRedirect: func(*http.Request, []*http.Request) error { return errors.New("redirect refused") }}}
}

// NewProxiedGuestHTTP opts this client into the workspace's HTTPS proxy.
// It is intentionally unavailable to sender grants and never changes local traffic.
func NewProxiedGuestHTTP() *HTTP {
	h := NewHTTP()
	h.guestProxy = true
	return h
}

// AllowsSenderGrants lets a local group proposal check its route before it
// commits work that will require a grant at the first sync.
func (h *HTTP) AllowsSenderGrants() bool { return !h.guestProxy }

func guestProxyURL(req *http.Request) (*url.URL, error) {
	// Only literal loopback passes ValidateURL for plain HTTP.
	if req.URL.Scheme == "http" {
		return nil, nil
	}
	if req.URL.Scheme+"://"+req.URL.Host != ApprovedOrigin {
		return nil, errors.New("unapproved mailbox")
	}
	proxy, err := http.ProxyFromEnvironment(req)
	// Missing, invalid, or excluded by NO_PROXY: never fall back to direct HTTPS.
	if err != nil || proxy == nil || proxy.Hostname() == "" || (proxy.Scheme != "http" && proxy.Scheme != "https") {
		return nil, errors.New("no applicable HTTPS proxy for this mailbox")
	}
	return proxy, nil
}

func ValidateURL(raw string) error {
	u, e := url.Parse(raw)
	if e == nil && raw == ApprovedOrigin && ValidApprovedOrigin() {
		return nil
	}
	if e != nil || u.Scheme != "http" || u.User != nil || u.RawQuery != "" || u.Fragment != "" || (u.Path != "" && u.Path != "/") || u.Port() == "" {
		return errors.New("relay must be the approved HTTPS origin or a literal loopback HTTP URL with a port")
	}
	ip := net.ParseIP(u.Hostname())
	if ip == nil || !ip.IsLoopback() {
		return errors.New("private pilot requires a literal loopback relay address")
	}
	return nil
}

// ValidApprovedOrigin checks the build-time public HTTPS origin.
func ValidApprovedOrigin() bool {
	u, e := url.Parse(ApprovedOrigin)
	return e == nil && u.Scheme == "https" && u.Host == u.Hostname() && u.Hostname() != "" && net.ParseIP(u.Hostname()) == nil && u.User == nil && u.Path == "" && u.RawQuery == "" && u.Fragment == "" && u.Opaque == ""
}

func (h *HTTP) httpClient() *http.Client {
	// Keep TLS roots and dialers. Ignore inherited proxy settings unless selected here.
	h.once.Do(func() {
		client := *h.Client
		client.CheckRedirect = func(*http.Request, []*http.Request) error { return errors.New("redirect refused") }
		tr := client.Transport
		if tr == nil {
			tr = http.DefaultTransport
		}
		if standard, ok := tr.(*http.Transport); ok {
			copy := standard.Clone()
			copy.Proxy = nil
			if h.guestProxy {
				copy.Proxy = guestProxyURL
			}
			client.Transport = copy
		}
		h.client = &client
	})
	return h.client
}

// CheckMailbox uses the same network settings as sync, without reading a profile
// or sending any invitation, conversation ID or sender grant.
func (h *HTTP) CheckMailbox(ctx context.Context) error {
	if !ValidApprovedOrigin() {
		return errors.New("invalid hosted mailbox configuration")
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, ApprovedOrigin+"/health", nil)
	if err != nil {
		return errors.New("invalid hosted mailbox configuration")
	}
	res, err := h.httpClient().Do(req)
	if err != nil {
		if h.guestProxy {
			return errors.New("cannot reach the hosted mailbox through the workspace HTTPS proxy; check HTTPS_PROXY, NO_PROXY and network access")
		}
		return errors.New("cannot reach the hosted mailbox directly over HTTPS")
	}
	defer res.Body.Close()
	var result struct {
		OK bool `json:"ok"`
	}
	data, err := io.ReadAll(io.LimitReader(res.Body, 1025))
	if err != nil || len(data) > 1024 || res.StatusCode != http.StatusOK || json.Unmarshal(data, &result) != nil || !result.OK {
		return errors.New("hosted mailbox did not report a healthy status")
	}
	return nil
}

func (h *HTTP) Call(ctx context.Context, base string, r Request) (Response, error) {
	var out Response
	if err := ValidateURL(base); err != nil {
		return out, err
	}
	if r.Version != 0 && r.Version != 1 && r.Version != 2 {
		return out, errors.New("unsupported protocol")
	}
	if strings.HasPrefix(base, "https:") && r.Version != 2 {
		return out, errors.New("HTTPS requires protocol v2")
	}
	if r.Grant != "" && (!h.AllowsSenderGrants() || (r.Op != "create" && r.Op != "group-create") || r.Version != 2 || base != ApprovedOrigin || !strings.HasPrefix(base, "https://")) {
		return out, errors.New("sender grant endpoint refused")
	}
	wire := r
	if wire.Version == 1 {
		wire.Version = 0
	} // Old /v1 servers reject unknown fields.
	b, _ := json.Marshal(wire)
	path := "/v1"
	if r.Version == 2 {
		path = "/v2"
	}
	req, e := http.NewRequestWithContext(ctx, "POST", strings.TrimRight(base, "/")+path, bytes.NewReader(b))
	if e != nil {
		return out, errors.New("cannot prepare relay request")
	}
	req.Header.Set("Content-Type", "application/json")
	res, e := h.httpClient().Do(req)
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
	Version    int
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
type State struct {
	Rooms  map[string]*Room
	Groups map[string]*GroupRoom `json:",omitempty"`
}
type Service struct {
	mu           sync.Mutex // Queue concurrent requests behind the single snapshot writer.
	Store        storage.Store
	Now          func() time.Time
	Hosted       bool
	SenderHashes []string
	listeners    map[*listener]struct{}
}

var denied = errors.New("request refused")

func validHex(s string, n int) bool { b, e := hex.DecodeString(s); return e == nil && len(b) == n }
func equal(a, b string) bool        { return subtle.ConstantTimeCompare([]byte(a), []byte(b)) == 1 }
func (s *Service) Call(r Request) (Response, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if strings.HasPrefix(r.Op, "group-") {
		return s.groupCall(r)
	}
	var state State
	var out Response
	if !validHex(r.ID, 16) || !validHex(r.Auth, 32) || r.Side < 0 || r.Side > 1 || (r.Version != 0 && r.Version != 1 && r.Version != 2) {
		return out, denied
	}
	if len(r.Packet.Data) > MaxPacket || len(r.Handshake) > MaxPacket || len(r.IDs) > 256 {
		return out, denied
	}
	if s.Hosted && (r.Version != 2 || !ValidSenderHashes(s.SenderHashes)) {
		return out, denied
	}
	if s.Hosted && r.Op == "create" && !s.authorizedGrant(r.Grant) {
		return out, denied
	}
	if r.Grant != "" && (!s.Hosted || r.Op != "create") {
		return out, denied
	}
	// Polls and repeat confirmations read the committed snapshot without opening a
	// write lock or encoding/persisting an unchanged state. Expiry still commits.
	if r.Op == "poll" || r.Op == "confirm" || r.Op == "close" {
		if err := s.Store.Read(&state); err != nil {
			return out, err
		}
		room := state.Rooms[r.ID]
		if r.Op == "close" && (room == nil || room.Auth[r.Side] == "") {
			return Response{Closed: true}, nil
		}
		if room == nil || protocol(room.Version) != protocol(r.Version) || !equal(room.Auth[r.Side], cryptokit.Hash(r.Auth)) {
			return out, denied
		}
		now := time.Now()
		if s.Now != nil {
			now = s.Now()
		}
		pending := len(room.Confirm[0]) == 0 || len(room.Confirm[1]) == 0
		if room.Closed || (!pending || now.Unix() < room.Expires) {
			if room.Closed || r.Op == "poll" || r.Op == "confirm" && bytes.Equal(room.Confirm[r.Side], r.Packet.Data) && len(r.Packet.Data) > 0 {
				return roomResponse(room, r), nil
			}
		}
		state = State{}
	}
	notify := false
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
		if room != nil && protocol(room.Version) != protocol(r.Version) {
			return denied
		}
		if r.Op == "create" {
			if room != nil {
				if equal(room.Auth[0], cryptokit.Hash(r.Auth)) {
					out.Closed = room.Closed
					return nil
				}
				return denied
			}
			if now.Unix() <= 0 || now.Unix() > 253402300799 || len(state.Rooms)+len(state.Groups) >= 128 || r.Side != 0 || !validHex(r.InviteHash, 32) || len(r.Public) != 32 || r.Expires <= now.Unix() || InvitationTooFar(r.Expires, now) {
				return denied
			}
			state.Rooms[r.ID] = &Room{Version: r.Version, Auth: [2]string{cryptokit.Hash(r.Auth), ""}, InviteHash: r.InviteHash, Public: [2][]byte{r.Public, nil}, Expires: r.Expires, Seen: map[string]bool{}}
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
				notify = true
				room.Auth[1] = cryptokit.Hash(r.Auth)
				room.Public[1] = r.Public
				room.Handshake = r.Handshake
				room.InviteHash = ""
			}
		} else if !equal(room.Auth[r.Side], cryptokit.Hash(r.Auth)) {
			return denied
		}
		wasClosed := room.Closed
		if len(room.Confirm[0]) == 0 || len(room.Confirm[1]) == 0 {
			if now.Unix() >= room.Expires {
				room.Closed = true
			}
		}
		if r.Op == "close" {
			room.Closed = true
		}
		if room.Closed {
			notify = !wasClosed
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
			notify = len(room.Confirm[r.Side]) == 0
			room.Confirm[r.Side] = r.Packet.Data
		case "send":
			if len(room.Confirm[0]) == 0 || len(room.Confirm[1]) == 0 || !validHex(r.Packet.ID, 16) || len(r.Packet.Data) == 0 || len(r.Packet.Data) > MaxPacket {
				return denied
			}
			key := string(rune('0'+r.Side)) + r.Packet.ID
			if !room.Seen[key] {
				if len(room.Queue[peer]) >= 256 || len(room.Seen) >= seenLimit(room.Version) {
					return denied
				}
				notify = true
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
	if err == nil && notify {
		s.changed(r.ID, false, r.Side)
	}
	return out, err
}

func roomResponse(room *Room, r Request) Response {
	if room.Closed {
		return Response{Closed: true}
	}
	peer := 1 - r.Side
	out := Response{Public: room.Public[peer], Handshake: room.Handshake, Confirm: room.Confirm[peer]}
	if r.Op == "poll" && len(room.Confirm[0]) > 0 && len(room.Confirm[1]) > 0 {
		out.Packets = room.Queue[r.Side]
	}
	return out
}

func protocol(v int) int {
	if v == 2 {
		return 2
	}
	return 1
}
func seenLimit(v int) int {
	if v == 2 {
		return 32768
	}
	return 8192
}
func ValidSenderHashes(hashes []string) bool {
	if len(hashes) == 0 || len(hashes) > 128 {
		return false
	}
	for _, h := range hashes {
		if !validHex(h, 32) {
			return false
		}
	}
	return true
}
func (s *Service) authorizedGrant(grant string) bool {
	if !validHex(grant, 32) {
		return false
	}
	allowed := false
	for _, h := range s.SenderHashes {
		if equal(h, cryptokit.Hash(grant)) {
			allowed = true
		}
	}
	return allowed
}

// localRequest catches a reverse proxy accidentally pointed at local test mode.
// Production still requires a loopback-only listener and an explicit hosted mode.
func localRequest(r *http.Request) bool {
	host, _, err := net.SplitHostPort(r.Host)
	if err != nil {
		host = r.Host
	}
	ip := net.ParseIP(host)
	peer, _, err := net.SplitHostPort(r.RemoteAddr)
	peerIP := net.ParseIP(peer)
	if ip == nil || !ip.IsLoopback() || err != nil || peerIP == nil || !peerIP.IsLoopback() || r.TLS != nil {
		return false
	}
	for _, key := range []string{"Forwarded", "X-Forwarded-For", "X-Forwarded-Host", "X-Forwarded-Proto", "Via"} {
		if len(r.Header.Values(key)) > 0 {
			return false
		}
	}
	return true
}

func (s *Service) Handler() http.Handler {
	mux := http.NewServeMux()
	slots := make(chan struct{}, 16)
	mux.HandleFunc("GET /health", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		io.WriteString(w, "{\"ok\":true}\n")
	})
	handle := func(version int) http.HandlerFunc {
		return func(w http.ResponseWriter, r *http.Request) {
			if !s.Hosted && !localRequest(r) {
				w.Header().Set("Content-Type", "application/json")
				w.WriteHeader(http.StatusForbidden)
				json.NewEncoder(w).Encode(map[string]string{"error": "local_only"})
				return
			}
			select {
			case slots <- struct{}{}:
				defer func() { <-slots }()
			default:
				w.Header().Set("Content-Type", "application/json")
				w.WriteHeader(http.StatusTooManyRequests)
				json.NewEncoder(w).Encode(map[string]string{"error": "busy"})
				return
			}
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
			if (req.Version != 0 && req.Version != version) || (version == 1 && req.Grant != "") {
				w.Header().Set("Content-Type", "application/json")
				w.WriteHeader(http.StatusBadRequest)
				json.NewEncoder(w).Encode(map[string]string{"error": "invalid_request"})
				return
			}
			req.Version = version
			out, e := s.Call(req)
			if e != nil {
				w.Header().Set("Content-Type", "application/json")
				w.WriteHeader(http.StatusConflict)
				json.NewEncoder(w).Encode(map[string]string{"error": "request_refused"})
				return
			}
			w.Header().Set("Content-Type", "application/json")
			json.NewEncoder(w).Encode(out)
		}
	}
	if !s.Hosted {
		mux.HandleFunc("POST /v1", handle(1))
	}
	mux.HandleFunc("POST /v2", handle(2))
	mux.HandleFunc("POST /v2/events", s.events)
	return mux
}
