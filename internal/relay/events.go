package relay

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"strings"
	"time"

	"github.com/marcus/hilltop/internal/cryptokit"
)

// A subscription uses the same endpoint credential as sync. Neither sender
// grants nor invitations are accepted. Only positions in this request travel
// back down the stream. The durable queues remain the source of truth.
type Subscription struct {
	ID      string `json:"id"`
	Version int    `json:"version"`
	Group   bool   `json:"group,omitempty"`
	Side    int    `json:"side"`
	Auth    string `json:"auth"`
}
type StreamEvent struct {
	Ready bool  `json:"ready,omitempty"`
	Slots []int `json:"slots"`
}
type EventTransport interface {
	Subscribe(context.Context, string, []Subscription, func(StreamEvent) error) error
}
type endpoint struct {
	id    string
	group bool
	side  int
}
type listener struct {
	slots   map[endpoint]int
	changes chan int
}

// Called under the service lock, only after a successful commit. Slow
// subscribers catch up on reconnect instead of blocking a mailbox write.
func (s *Service) changed(id string, group bool, author int) {
	for l := range s.listeners {
		for addr, slot := range l.slots {
			if addr.id != id || addr.group != group || addr.side == author {
				continue
			}
			select {
			case l.changes <- slot:
			default:
				close(l.changes)
				delete(s.listeners, l)
			}
		}
	}
}
func (s *Service) register(subs []Subscription) (*listener, StreamEvent, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	var st State
	ready := StreamEvent{Ready: true, Slots: []int{}}
	if len(subs) < 1 || len(subs) > 128 || len(s.listeners) >= 256 || s.Store.Read(&st) != nil {
		return nil, ready, denied
	}
	l := &listener{slots: make(map[endpoint]int), changes: make(chan int, 128)}
	for i, x := range subs {
		addr := endpoint{x.ID, x.Group, x.Side}
		if !validHex(x.ID, 16) || !validHex(x.Auth, 32) || x.Side < 0 || (x.Version != 1 && x.Version != 2) || s.Hosted && x.Version != 2 {
			continue
		}
		if _, dup := l.slots[addr]; dup {
			continue
		}
		if x.Group {
			g := st.Groups[x.ID]
			if x.Version != 2 || g == nil || x.Side >= len(g.Members) || !equal(g.Members[x.Side], cryptokit.Hash(x.Auth)) {
				continue
			}
		} else {
			r := st.Rooms[x.ID]
			if r == nil || protocol(r.Version) != x.Version || x.Side > 1 || !equal(r.Auth[x.Side], cryptokit.Hash(x.Auth)) {
				continue
			}
		}
		l.slots[addr] = i
		ready.Slots = append(ready.Slots, i)
	}
	if len(l.slots) == 0 {
		return nil, ready, denied
	}
	if s.listeners == nil {
		s.listeners = make(map[*listener]struct{})
	}
	s.listeners[l] = struct{}{}
	return l, ready, nil
}
func (s *Service) events(w http.ResponseWriter, r *http.Request) {
	if !s.Hosted && !localRequest(r) {
		w.WriteHeader(http.StatusForbidden)
		return
	}
	r.Body = http.MaxBytesReader(w, r.Body, 128<<10)
	defer r.Body.Close()
	var subs []Subscription
	d := json.NewDecoder(r.Body)
	d.DisallowUnknownFields()
	if d.Decode(&subs) != nil || d.Decode(new(any)) != io.EOF {
		w.WriteHeader(http.StatusBadRequest)
		return
	}
	l, ready, err := s.register(subs)
	if err != nil {
		w.WriteHeader(http.StatusConflict)
		return
	}
	defer func() { s.mu.Lock(); delete(s.listeners, l); s.mu.Unlock() }()
	w.Header().Set("Content-Type", "application/x-ndjson")
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("X-Accel-Buffering", "no")
	rc := http.NewResponseController(w)
	send := func(event *StreamEvent) bool {
		_ = rc.SetWriteDeadline(time.Now().Add(5 * time.Second))
		if event == nil {
			if _, e := io.WriteString(w, "\n"); e != nil {
				return false
			}
		} else if json.NewEncoder(w).Encode(event) != nil {
			return false
		}
		if rc.Flush() != nil {
			return false
		}
		_ = rc.SetWriteDeadline(time.Time{})
		return true
	}
	if !send(&ready) {
		return
	}
	// A blank line keeps intermediaries from dropping an idle connection.
	// It never reads storage, asks for a response or reaches an agent.
	keep := time.NewTicker(25 * time.Second)
	defer keep.Stop()
	for {
		select {
		case <-r.Context().Done():
			return
		case <-keep.C:
			if !send(nil) {
				return
			}
		case slot, ok := <-l.changes:
			if !ok {
				return
			}
			ev := StreamEvent{Slots: []int{slot}}
			seen := map[int]bool{slot: true}
			for range len(l.changes) {
				n, open := <-l.changes
				if !open {
					return
				}
				if !seen[n] {
					ev.Slots = append(ev.Slots, n)
					seen[n] = true
				}
			}
			if !send(&ev) {
				return
			}
		}
	}
}

var ErrStreamUnavailable = errors.New("live delivery unavailable on this mailbox")

func (h *HTTP) Subscribe(ctx context.Context, base string, subs []Subscription, emit func(StreamEvent) error) error {
	if e := ValidateURL(base); e != nil {
		return e
	}
	if len(subs) == 0 || len(subs) > 128 {
		return ErrStreamUnavailable
	}
	for _, sub := range subs {
		if strings.HasPrefix(base, "https:") && sub.Version != 2 {
			return ErrStreamUnavailable
		}
	}
	b, err := json.Marshal(subs)
	if err != nil {
		return ErrStreamUnavailable
	}
	work, cancel := context.WithCancel(ctx)
	defer cancel()
	req, err := http.NewRequestWithContext(work, "POST", strings.TrimRight(base, "/")+"/v2/events", bytes.NewReader(b))
	if err != nil {
		return ErrStreamUnavailable
	}
	req.Header.Set("Content-Type", "application/json")
	client := *h.httpClient()
	client.Timeout = 0
	// Detect a dead connection without sending requests to check for messages.
	deadline := time.AfterFunc(12*time.Second, cancel)
	defer deadline.Stop()
	res, err := client.Do(req)
	if err != nil {
		return errors.New("mailbox stream interrupted")
	}
	defer res.Body.Close()
	if res.StatusCode != 200 {
		if res.StatusCode == 404 || res.StatusCode == 405 || res.StatusCode == 409 || res.StatusCode == 403 {
			return ErrStreamUnavailable
		}
		return errors.New("mailbox stream interrupted")
	}
	if res.Header.Get("Content-Type") != "application/x-ndjson" {
		return ErrStreamUnavailable
	}
	sc := bufio.NewScanner(res.Body)
	sc.Buffer(make([]byte, 4096), 4096)
	first := true
	for sc.Scan() {
		deadline.Reset(80 * time.Second)
		if len(sc.Bytes()) == 0 {
			continue
		}
		var ev StreamEvent
		if json.Unmarshal(sc.Bytes(), &ev) != nil || ev.Ready != first || len(ev.Slots) == 0 || len(ev.Slots) > len(subs) {
			return ErrStreamUnavailable
		}
		for _, n := range ev.Slots {
			if n < 0 || n >= len(subs) {
				return ErrStreamUnavailable
			}
		}
		first = false
		if e := emit(ev); e != nil {
			return e
		}
	}
	return errors.New("mailbox stream interrupted")
}
