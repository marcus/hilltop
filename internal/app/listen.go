package app

import (
	"context"
	"errors"
	"maps"
	"reflect"
	"slices"
	"strings"
	"time"

	"github.com/marcus/hilltop/internal/relay"
)

// InboxEvent contains no message, invitation, credentials or personal labels.
// Consumers should re-read local state, and filter messages by their own pins.
type InboxEvent struct {
	Event string `json:"event"`
	ID    string `json:"id,omitempty"`
}
type subscription struct {
	subs []relay.Subscription
	stop context.CancelFunc
}
type streamUpdate struct {
	origin string
	stream *subscription
	event  relay.StreamEvent
	err    error
}

func (l *subscription) run(ctx context.Context, t relay.EventTransport, origin string, updates chan<- streamUpdate) {
	send := func(ev relay.StreamEvent, err error) error {
		select {
		case updates <- streamUpdate{origin, l, ev, err}:
			return nil
		case <-ctx.Done():
			return ctx.Err()
		}
	}
	delay := time.Second
	for ctx.Err() == nil {
		began := time.Now()
		err := t.Subscribe(ctx, origin, l.subs, func(ev relay.StreamEvent) error { return send(ev, nil) })
		if ctx.Err() != nil {
			return
		}
		if err == nil {
			err = errors.New("end of stream")
		}
		if send(relay.StreamEvent{}, err) != nil || errors.Is(err, relay.ErrStreamUnavailable) {
			return
		}
		// Back off only on a lost connection. No sync while waiting to reconnect.
		if time.Since(began) > time.Minute {
			delay = time.Second
		}
		select {
		case <-ctx.Done():
			return
		case <-time.After(delay):
		}
		delay = min(time.Minute, 2*delay)
	}
}

func (s *Service) syncEvent(ctx context.Context, id string) bool {
	work, cancel := context.WithTimeout(ctx, 30*time.Second)
	defer cancel()
	// A local send may still hold the commit lock when the peer answers.
	for delay := 20 * time.Millisecond; ; delay = min(500*time.Millisecond, delay*2) {
		_, e := s.Sync(work, id)
		if e == nil {
			return true
		}
		if !strings.HasPrefix(e.Error(), "state busy") {
			return false
		}
		select {
		case <-work.Done():
			return false
		case <-time.After(delay):
		}
	}
}

// Listen subscribes before catching up, including on reconnect. Local file
// changes refresh the roster without a network round trip for ordinary edits.
// A selected listener is restricted to that chat and its usual sync semantics.
func (s *Service) Listen(ctx context.Context, id string, changes <-chan struct{}, emit func(InboxEvent) error) error {
	t, ok := s.Relay.(relay.EventTransport)
	if !ok {
		return relay.ErrStreamUnavailable
	}
	streams := map[string]*subscription{}
	defer func() {
		for _, l := range streams {
			l.stop()
		}
	}()
	updates := make(chan streamUpdate)
	var previous map[string]*Conversation
	var profile Identity
	var expiry *time.Timer
	var deadline <-chan time.Time
	defer func() {
		if expiry != nil {
			expiry.Stop()
		}
	}()
	var expiring string
	attempted := map[string]int64{}
	notify := func(kind, key string) error { return emit(InboxEvent{kind, key}) }
	// A local disconnect permanently closes the chat and removes its stream.
	// Keep failed closure writes independent of that stream. No inbox requests
	// or reconnect events are needed, even if this was the last subscription.
	pendingCloses := map[string]bool{}
	var retryClose <-chan time.Time
	closeDelay := time.Second
	sendClose := func(key string) error {
		if s.syncEvent(ctx, key) {
			delete(pendingCloses, key)
			return notify("synced", key)
		}
		if !pendingCloses[key] {
			pendingCloses[key] = true
			return notify("sync_failed", key)
		}
		return nil
	}
	scheduleClose := func() {
		if len(pendingCloses) == 0 {
			retryClose = nil
			closeDelay = time.Second
		} else if retryClose == nil {
			retryClose = time.After(closeDelay)
			closeDelay = min(time.Minute, 2*closeDelay)
		}
	}
	refresh := func() error {
		var st State
		if e := s.Store.Read(&st); e != nil {
			return e
		}
		if id != "" {
			c, e := lookup(&st, id)
			if e != nil {
				return e
			}
			st.Conversations = map[string]*Conversation{id: c}
		}
		if id == "" && previous != nil && profile != st.Profile {
			if e := notify("changed", ""); e != nil {
				return e
			}
		}
		profile = st.Profile
		if st.Conversations == nil {
			st.Conversations = map[string]*Conversation{}
		}
		next := map[string][]relay.Subscription{}
		if expiry != nil {
			expiry.Stop()
		}
		deadline = nil
		expiring = ""
		for _, key := range slices.Sorted(maps.Keys(st.Conversations)) {
			c := st.Conversations[key]
			if c == nil || c.ID != key {
				return errors.New("invalid conversation in profile")
			}
			last := previous[key]
			if previous != nil && !reflect.DeepEqual(last, c) {
				if e := notify("changed", key); e != nil {
					return e
				}
			}
			if c.Closed {
				if !c.ClosePending {
					delete(pendingCloses, key)
				} else if !pendingCloses[key] {
					if e := sendClose(key); e != nil {
						return e
					}
				}
				continue
			}
			if !c.Admitted {
				if previous == nil && !s.syncEvent(ctx, key) {
					if e := notify("sync_failed", key); e != nil {
						return e
					}
				}
				continue
			}
			sub := relay.Subscription{ID: key, Auth: c.Auth, Side: c.Side, Version: c.Invitation.Version}
			if c.Group != nil {
				sub.Group = true
				sub.Version = 2
				sub.Side = c.Group.Index
				// A join or final roster arrives over a direct chat. Complete that
				// specific group when its membership changes, even on an idle mailbox.
				if previous != nil && last != nil && last.Group != nil && !last.Group.Ready && (c.Group.Ready || !reflect.DeepEqual(last.Group.Members, c.Group.Members)) {
					if !s.syncEvent(ctx, key) {
						if e := notify("sync_failed", key); e != nil {
							return e
						}
					}
				}
			} else if !(c.Confirmed && c.PeerConfirmed) && c.Expires > 0 && attempted[key] != c.Expires && (expiring == "" || st.Conversations[expiring].Expires > c.Expires) {
				expiring = key
			}
			next[c.Relay] = append(next[c.Relay], sub)
		}
		if expiring != "" {
			expiry = time.NewTimer(time.Unix(st.Conversations[expiring].Expires, 0).Sub(s.now()))
			deadline = expiry.C
		}
		for origin, l := range streams {
			if !slices.Equal(l.subs, next[origin]) {
				l.stop()
				delete(streams, origin)
			}
		}
		for origin, subs := range next {
			if streams[origin] != nil {
				continue
			}
			work, stop := context.WithCancel(ctx)
			l := &subscription{subs, stop}
			streams[origin] = l
			go l.run(work, t, origin, updates)
		}
		scheduleClose()
		previous = st.Conversations
		return nil
	}
	if e := refresh(); e != nil {
		return e
	}
	if e := notify("listening", id); e != nil {
		return e
	}
	for {
		select {
		case <-ctx.Done():
			return nil
		case _, ok := <-changes:
			if !ok {
				return errors.New("local event stream closed")
			}
			if e := refresh(); e != nil {
				return e
			}
		case <-retryClose:
			retryClose = nil
			for key := range pendingCloses {
				if ctx.Err() != nil {
					return nil
				}
				if e := sendClose(key); e != nil {
					return e
				}
			}
			scheduleClose()
		case <-deadline:
			attempted[expiring] = previous[expiring].Expires
			if !s.syncEvent(ctx, expiring) {
				if e := notify("sync_failed", expiring); e != nil {
					return e
				}
			}
			if e := refresh(); e != nil {
				return e
			}
		case u := <-updates:
			if streams[u.origin] != u.stream {
				continue
			}
			if u.err != nil {
				kind := "reconnecting"
				if errors.Is(u.err, relay.ErrStreamUnavailable) {
					kind = "manual"
				}
				for _, sub := range u.stream.subs {
					if e := notify(kind, sub.ID); e != nil {
						return e
					}
				}
				continue
			}
			for i, sub := range u.stream.subs {
				if !slices.Contains(u.event.Slots, i) {
					if u.event.Ready {
						if e := notify("manual", sub.ID); e != nil {
							return e
						}
					}
					continue
				}
				kind := "synced"
				if !s.syncEvent(ctx, sub.ID) {
					kind = "sync_failed"
				}
				if e := notify(kind, sub.ID); e != nil {
					return e
				}
			}
		}
	}
}
