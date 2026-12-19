// Package server is the Hilltop meeting place server: an ordered, encrypted
// log for each chat, its seats and its open links. It never holds a chat key.
package server

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net"
	"net/http"
	"net/netip"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/meet/proto"
)

type Server struct {
	Store Store
	// TrustProxy takes the caller's address from the last X-Forwarded-For
	// entry. Set it only behind a reverse proxy that writes that header.
	TrustProxy bool
	Now        func() time.Time
	// StreamsPerAddress and BodyTime default to the limits of the same name.
	StreamsPerAddress int
	BodyTime          time.Duration
	// Blobs holds the files. FilesSpace is the room for all of them, and 0
	// takes none. DiskReserve and PieceTime default to their limits.
	Blobs                   Blobs
	FilesSpace, DiskReserve int64
	PieceTime               time.Duration

	epoch  string
	hub    hub
	pieces gate
	mu     sync.Mutex
	rates  map[string]*rate
}

func New(store Store) (*Server, error) {
	epoch, _, err := store.Epoch()
	if err != nil {
		return nil, err
	}
	s := &Server{Store: store, Now: time.Now, epoch: epoch, rates: map[string]*rate{}, StreamsPerAddress: StreamsPerAddress, BodyTime: BodyTime,
		Blobs: store.Blobs(), FilesSpace: FilesSpace, DiskReserve: DiskReserve, PieceTime: PieceTime}
	s.hub.chats, s.hub.sets, s.hub.addresses = map[string]map[*listener]string{}, map[string]map[*listener]bool{}, map[string]int{}
	return s, nil
}

func (s *Server) now() int64 { return s.Now().UnixMilli() }

func (s *Server) Handler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /v1/health", func(w http.ResponseWriter, r *http.Request) {
		h := proto.Health{Hilltop: "meeting-place", Protocol: 1, Sets: 1}
		if s.FilesSpace > 0 {
			h.Files = FileBytes
		}
		if s.Store.Usernames() {
			h.Users = 1
		}
		s.reply(w, h, nil)
	})
	mux.HandleFunc("POST /v1/chats", s.createChat)
	mux.HandleFunc("POST /v1/links/{link}/look", s.look)
	mux.HandleFunc("POST /v1/links/{link}/join", s.join)
	mux.HandleFunc("GET /v1/chats/{chat}/state", s.state)
	mux.HandleFunc("GET /v1/chats/{chat}/log", s.log)
	mux.HandleFunc("POST /v1/chats/{chat}/log", s.post)
	mux.HandleFunc("PUT /v1/chats/{chat}/seat", s.putSeat)
	mux.HandleFunc("POST /v1/chats/{chat}/seats/{seat}/end", s.endSeat)
	mux.HandleFunc("POST /v1/chats/{chat}/links", s.addLink)
	mux.HandleFunc("DELETE /v1/chats/{chat}/links/{link}", s.revokeLink)
	mux.HandleFunc("POST /v1/chats/{chat}/replay", s.replay)
	mux.HandleFunc("POST /v1/chats/{chat}/files", s.beginFile)
	mux.HandleFunc("PUT /v1/chats/{chat}/files/{file}/{n}", s.putPiece)
	mux.HandleFunc("GET /v1/chats/{chat}/files/{file}/{n}", s.getPiece)
	mux.HandleFunc("POST /v1/sets/{set}/statements", s.putStatements)
	mux.HandleFunc("GET /v1/sets/{set}/statements", s.getStatements)
	mux.HandleFunc("PUT /v1/chats/{chat}/seats/{seat}/set", s.tie)
	mux.HandleFunc("POST /v1/users/open", s.openUser)
	mux.HandleFunc("POST /v1/users/change", s.changeUser)
	mux.HandleFunc("GET /v1/sets/{set}/documents", s.documents)
	mux.HandleFunc("PUT /v1/sets/{set}/document", s.putDocument)
	mux.HandleFunc("POST /v1/stream", s.stream)
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set(proto.EpochHeader, s.epoch)
		w.Header().Set("Cache-Control", "no-store")
		// A client that last spoke to this server before a restore must
		// give back what was forgotten before it reads or writes anything.
		if e := r.Header.Get(proto.EpochHeader); e != "" && e != s.epoch {
			s.reply(w, nil, refuse(proto.ErrRestored))
			return
		}
		mux.ServeHTTP(w, r)
	})
}

// Serve runs until ctx ends.
func (s *Server) Serve(ctx context.Context, l net.Listener) error {
	h := &http.Server{Handler: s.Handler(), ReadHeaderTimeout: 10 * time.Second, IdleTimeout: 2 * time.Minute}
	go func() {
		s.sweepFiles()
		t := time.NewTicker(time.Hour)
		defer t.Stop()
		for {
			select {
			case <-ctx.Done():
				sc, cancel := context.WithTimeout(context.Background(), 2*time.Second)
				defer cancel()
				s.hub.closeAll()
				h.Shutdown(sc)
				return
			case <-t.C:
				s.Store.Sweep(s.now())
				s.sweepFiles()
			}
		}
	}()
	if err := h.Serve(l); !errors.Is(err, http.ErrServerClosed) {
		return err
	}
	return nil
}

func status(code string) int {
	switch code {
	case proto.ErrNotFound:
		return http.StatusNotFound
	case proto.ErrRemoved, proto.ErrLeft, proto.ErrForbidden, proto.ErrDeviceRemoved, proto.ErrNoMatch:
		return http.StatusForbidden
	case proto.ErrLinkUsed, proto.ErrLinkRevoked, proto.ErrLinkExpired, proto.ErrFileGone:
		return http.StatusGone
	case proto.ErrConflict, proto.ErrRestored, proto.ErrStale, proto.ErrStatements, proto.ErrTaken:
		return http.StatusConflict
	case proto.ErrReplaced:
		// Apps from before this answer wait for a server that fails, and keep
		// what they have to send. Anything else could make them give up.
		return http.StatusServiceUnavailable
	case proto.ErrNoUsernames:
		return http.StatusServiceUnavailable
	case proto.ErrTooLarge, proto.ErrFull, proto.ErrFilesFull, proto.ErrChatFilesFull:
		return http.StatusRequestEntityTooLarge
	case proto.ErrLimited:
		return http.StatusTooManyRequests
	case proto.ErrBadRequest:
		return http.StatusBadRequest
	}
	return http.StatusInternalServerError
}

func (s *Server) reply(w http.ResponseWriter, v any, err error) {
	w.Header().Set("Content-Type", "application/json")
	if err != nil {
		var pe *proto.Error
		if !errors.As(err, &pe) {
			pe = &proto.Error{Code: "server_error"}
		}
		w.WriteHeader(status(pe.Code))
		v = pe
	}
	json.NewEncoder(w).Encode(v)
}

// read takes a request's JSON body, within a size and a time. The time
// limit ends with the body, so it never cuts a stream that follows.
func (s *Server) read(w http.ResponseWriter, r *http.Request, limit int64, v any) error {
	rc := http.NewResponseController(w)
	rc.SetReadDeadline(time.Now().Add(s.BodyTime))
	b, err := io.ReadAll(http.MaxBytesReader(w, r.Body, limit))
	if err != nil {
		var big *http.MaxBytesError
		if !errors.As(err, &big) {
			// Too slow, or cut short. The time limit stays in force so the
			// connection closes now and does not wait for the rest.
			w.Header().Set("Connection", "close")
			return refuse(proto.ErrBadRequest)
		}
		rc.SetReadDeadline(time.Time{})
		return refuse(proto.ErrTooLarge)
	}
	rc.SetReadDeadline(time.Time{})
	if json.Unmarshal(b, v) != nil {
		return refuse(proto.ErrBadRequest)
	}
	return nil
}

// credential reads "Authorization: Bearer <credential>". A missing or
// malformed one fails later as not_found, like any stranger.
func credential(r *http.Request) string {
	c, _ := strings.CutPrefix(r.Header.Get("Authorization"), "Bearer ")
	return c
}

type rate struct {
	start time.Time
	n     int
}

// address is what limits count by: an IPv4 address, or the /64 network an IPv6
// address is in, since that is the least one caller is given.
func (s *Server) address(r *http.Request) string {
	host, _, _ := net.SplitHostPort(r.RemoteAddr)
	if s.TrustProxy {
		if parts := strings.Split(r.Header.Get("X-Forwarded-For"), ","); parts[len(parts)-1] != "" {
			host = strings.TrimSpace(parts[len(parts)-1])
		}
	}
	ip, err := netip.ParseAddr(host)
	if err != nil {
		return host
	}
	if ip = ip.Unmap().WithZone(""); ip.Is6() {
		network, _ := ip.Prefix(64)
		return network.String()
	}
	return ip.String()
}

// over reports whether this address has used up a limit. With add it also
// counts one more use.
func (s *Server) over(r *http.Request, what string, limit int, window time.Duration, add bool) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	x := s.rate(what+" "+s.address(r), window)
	if add {
		x.n++
		return x.n > limit
	}
	return x.n >= limit
}

// rate finds a running count, or starts one when its window is over. Called
// with the server locked.
func (s *Server) rate(key string, window time.Duration) *rate {
	now := s.Now()
	if len(s.rates) > 100000 {
		for k, v := range s.rates {
			if now.Sub(v.start) > time.Hour {
				delete(s.rates, k)
			}
		}
	}
	x := s.rates[key]
	if x == nil || now.Sub(x.start) > window {
		x = &rate{start: now}
		s.rates[key] = x
	}
	return x
}

func (s *Server) createChat(w http.ResponseWriter, r *http.Request) {
	var req proto.CreateChat
	if err := s.read(w, r, RequestBytes, &req); err != nil {
		s.reply(w, nil, err)
		return
	}
	if s.over(r, "chats", NewChatsPerHour, time.Hour, true) {
		s.reply(w, nil, refuse(proto.ErrLimited))
		return
	}
	c, err := s.Store.CreateChat(credential(r), req, s.now())
	s.reply(w, struct{}{}, err)
	s.hub.notify(c)
}

func (s *Server) look(w http.ResponseWriter, r *http.Request) {
	var req proto.LookRequest
	if err := s.read(w, r, RequestBytes, &req); err != nil {
		s.reply(w, nil, err)
		return
	}
	if s.over(r, "links", FailedLinksPerTenMinutes, 10*time.Minute, false) {
		s.reply(w, nil, refuse(proto.ErrLimited))
		return
	}
	res, err := s.Store.Look(r.PathValue("link"), cryptokit.Hash(req.Proof), s.now())
	s.failedLink(r, err)
	s.reply(w, res, err)
}

func (s *Server) failedLink(r *http.Request, err error) {
	var pe *proto.Error
	if errors.As(err, &pe) && pe.Code == proto.ErrNotFound {
		s.over(r, "links", FailedLinksPerTenMinutes, 10*time.Minute, true)
	}
}

func (s *Server) join(w http.ResponseWriter, r *http.Request) {
	var req proto.JoinRequest
	if err := s.read(w, r, RequestBytes, &req); err != nil {
		s.reply(w, nil, err)
		return
	}
	if s.over(r, "links", FailedLinksPerTenMinutes, 10*time.Minute, false) {
		s.reply(w, nil, refuse(proto.ErrLimited))
		return
	}
	res, c, err := s.Store.Join(r.PathValue("link"), credential(r), req, s.now())
	s.failedLink(r, err)
	s.reply(w, res, err)
	s.hub.notify(c)
}

func (s *Server) state(w http.ResponseWriter, r *http.Request) {
	res, err := s.Store.State(r.PathValue("chat"), credential(r), s.now())
	s.reply(w, res, err)
}

func (s *Server) log(w http.ResponseWriter, r *http.Request) {
	after, _ := strconv.ParseInt(r.URL.Query().Get("after"), 10, 64)
	res, err := s.Store.Log(r.PathValue("chat"), credential(r), after)
	s.reply(w, res, err)
}

func (s *Server) post(w http.ResponseWriter, r *http.Request) {
	var req proto.PostRequest
	if err := s.read(w, r, EntryBytes*2, &req); err != nil {
		s.reply(w, nil, err)
		return
	}
	pos, c, err := s.Store.Post(r.PathValue("chat"), credential(r), req, s.now())
	s.reply(w, proto.PostResponse{Pos: pos}, err)
	s.hub.notify(c)
}

func (s *Server) putSeat(w http.ResponseWriter, r *http.Request) {
	var req proto.PutSeat
	if err := s.read(w, r, RequestBytes, &req); err != nil {
		s.reply(w, nil, err)
		return
	}
	ver, c, err := s.Store.PutSeat(r.PathValue("chat"), credential(r), req)
	s.reply(w, proto.PutSeatResponse{Ver: ver}, err)
	s.hub.notify(c)
}

func (s *Server) endSeat(w http.ResponseWriter, r *http.Request) {
	var req proto.EndRequest
	if err := s.read(w, r, RequestBytes, &req); err != nil {
		s.reply(w, nil, err)
		return
	}
	c, err := s.Store.EndSeat(r.PathValue("chat"), credential(r), r.PathValue("seat"), req.Sig, s.now())
	// Close the seat's stream before answering, so "removed" means removed.
	s.hub.notify(c)
	s.reply(w, struct{}{}, err)
}

func (s *Server) addLink(w http.ResponseWriter, r *http.Request) {
	var req proto.CreateLink
	if err := s.read(w, r, RequestBytes, &req); err != nil {
		s.reply(w, nil, err)
		return
	}
	c, err := s.Store.AddLink(r.PathValue("chat"), credential(r), req, s.now())
	s.reply(w, struct{}{}, err)
	s.hub.notify(c)
}

func (s *Server) revokeLink(w http.ResponseWriter, r *http.Request) {
	c, err := s.Store.RevokeLink(r.PathValue("chat"), credential(r), r.PathValue("link"))
	s.reply(w, struct{}{}, err)
	s.hub.notify(c)
}

func (s *Server) replay(w http.ResponseWriter, r *http.Request) {
	var req proto.ReplayRequest
	if err := s.read(w, r, ReplayBytes, &req); err != nil {
		s.reply(w, nil, err)
		return
	}
	c, err := s.Store.Replay(r.PathValue("chat"), credential(r), req.Entries, s.now())
	s.hub.notify(c)
	s.reply(w, struct{}{}, err)
}

// A stream says which chats moved and never what was said. The client
// subscribes first and then catches up through the log, so nothing falls
// between the two. A subscriber too slow to keep up is disconnected and
// catches up when it reconnects.
type listener struct {
	events   chan proto.StreamEvent
	closed   bool
	address  string
	watching int // chats this stream still reports on, and its set
	shows    map[showing]bool
}

type hub struct {
	mu        sync.Mutex
	chats     map[string]map[*listener]string // chat -> listener -> seat
	sets      map[string]map[*listener]bool   // by the sets with a username
	addresses map[string]int                  // open streams by caller's address
	open      int
}

// Those below are called with the hub locked.

func (h *hub) listeners() map[*listener]bool {
	all := map[*listener]bool{}
	for _, ls := range h.chats {
		for l := range ls {
			all[l] = true
		}
	}
	for _, ls := range h.sets {
		for l := range ls {
			all[l] = true
		}
	}
	return all
}

// send passes something on, or disconnects a stream that is too slow for it.
func (h *hub) send(l *listener, ev proto.StreamEvent) {
	select {
	case l.events <- ev:
	default:
		h.drop(l)
	}
}

func (h *hub) watch(set string, l *listener) {
	if l.closed {
		return // while it was being set up
	}
	if h.sets[set] == nil {
		h.sets[set] = map[*listener]bool{}
	}
	h.sets[set][l] = true
	l.watching++
}

func (h *hub) unwatch(set string, l *listener) {
	if h.sets[set][l] {
		l.watching--
		if delete(h.sets[set], l); len(h.sets[set]) == 0 {
			delete(h.sets, set)
		}
	}
}

func (h *hub) add(chat string, l *listener, seat string) {
	if l.closed {
		return
	}
	if h.chats[chat] == nil {
		h.chats[chat] = map[*listener]string{}
	}
	if _, already := h.chats[chat][l]; !already {
		l.watching++
	}
	h.chats[chat][l] = seat
}

func (h *hub) remove(chat string, l *listener) {
	if _, there := h.chats[chat][l]; there {
		delete(h.chats[chat], l)
		l.watching--
		if len(h.chats[chat]) == 0 {
			delete(h.chats, chat)
		}
	}
}

func (h *hub) drop(l *listener) {
	for chat := range h.chats {
		h.remove(chat, l)
	}
	for set := range h.sets {
		h.unwatch(set, l)
	}
	if !l.closed {
		l.closed = true
		close(l.events)
		h.open--
		if h.addresses[l.address]--; h.addresses[l.address] <= 0 {
			delete(h.addresses, l.address)
		}
	}
}

func (h *hub) closeAll() {
	h.mu.Lock()
	defer h.mu.Unlock()
	for l := range h.listeners() {
		h.drop(l)
	}
}

func (h *hub) notify(c Change) {
	if c.Chat == "" {
		return
	}
	h.mu.Lock()
	defer h.mu.Unlock()
	for l, seat := range h.chats[c.Chat] {
		ev := proto.ChatChange{Chat: c.Chat, Head: c.Head, Rev: c.Rev}
		gone := c.Deleted
		for _, id := range c.Ended {
			gone = gone || id == seat
		}
		if gone {
			ev = proto.ChatChange{Chat: c.Chat, Gone: c.Reason}
			h.remove(c.Chat, l)
		}
		h.send(l, proto.StreamEvent{Chats: []proto.ChatChange{ev}})
	}
}

func (s *Server) stream(w http.ResponseWriter, r *http.Request) {
	var req proto.StreamRequest
	if err := s.read(w, r, RequestBytes, &req); err != nil {
		s.reply(w, nil, err)
		return
	}
	if (len(req.Chats) == 0 && req.Set == "") || len(req.Chats) > ChatsPerStream {
		s.reply(w, nil, refuse(proto.ErrBadRequest))
		return
	}
	l := &listener{events: make(chan proto.StreamEvent, 256), address: s.address(r), shows: map[showing]bool{}}
	s.hub.mu.Lock()
	if s.hub.open >= Streams || s.hub.addresses[l.address] >= s.StreamsPerAddress {
		s.hub.mu.Unlock()
		s.reply(w, nil, refuse(proto.ErrLimited))
		return
	}
	s.hub.open++
	s.hub.addresses[l.address]++
	s.hub.mu.Unlock()
	defer func() { s.hub.mu.Lock(); s.hub.drop(l); s.hub.mu.Unlock() }()

	ready := proto.StreamEvent{Ready: true, Epoch: s.epoch}
	for _, c := range req.Chats {
		gone := func(err error) {
			ready.Chats = append(ready.Chats, proto.ChatChange{Chat: c.Chat, Gone: goneCode(err)})
		}
		seat, _, err := s.Store.Watch(c.Chat, c.Credential)
		if err != nil {
			gone(err)
			continue
		}
		s.hub.mu.Lock()
		s.hub.add(c.Chat, l, seat)
		if x, ok := readShown(c.Credential); ok {
			l.shows[showing{x.Set, x.Device}] = true
		}
		s.hub.mu.Unlock()
		// Look again now that changes reach this listener. A seat that ended or
		// a device removed in between is caught here. One that ends later is told
		// on the stream, and one removed later has its stream closed.
		_, ch, err := s.Store.Watch(c.Chat, c.Credential)
		if err != nil {
			s.hub.mu.Lock()
			s.hub.remove(c.Chat, l)
			s.hub.mu.Unlock()
			gone(err)
			continue
		}
		ready.Chats = append(ready.Chats, proto.ChatChange{Chat: c.Chat, Head: ch.Head, Rev: ch.Rev})
	}
	if req.Set != "" {
		// The same for the caller's own set: listen first, and then look.
		x, _ := readShown(req.Set)
		s.hub.mu.Lock()
		s.hub.watch(x.Set, l)
		l.shows[showing{x.Set, x.Device}] = true
		s.hub.mu.Unlock()
		at, err := s.Store.WatchSet(x.Set, req.Set)
		if err != nil {
			s.hub.mu.Lock()
			s.hub.unwatch(x.Set, l)
			s.hub.mu.Unlock()
			at = proto.SetChange{Gone: goneCode(err)}
		}
		ready.Set = &at
	}

	w.Header().Set("Content-Type", "application/x-ndjson")
	w.Header().Set("X-Accel-Buffering", "no")
	rc := http.NewResponseController(w)
	send := func(ev *proto.StreamEvent) bool {
		rc.SetWriteDeadline(time.Now().Add(10 * time.Second))
		if ev == nil {
			// A blank line keeps intermediaries from dropping an idle connection.
			if _, err := io.WriteString(w, "\n"); err != nil {
				return false
			}
		} else if json.NewEncoder(w).Encode(ev) != nil {
			return false
		}
		return rc.Flush() == nil
	}
	// A stream with no chat left to report on has nothing more to say. It is
	// closed, so that only seats can hold streams open.
	idle := func() bool {
		s.hub.mu.Lock()
		defer s.hub.mu.Unlock()
		return l.watching == 0 && len(l.events) == 0
	}
	if !send(&ready) || idle() {
		return
	}
	keep := time.NewTicker(streamKeepAlive)
	defer keep.Stop()
	for {
		select {
		case <-r.Context().Done():
			return
		case <-keep.C:
			if !send(nil) {
				return
			}
		case ev, ok := <-l.events:
			if !ok {
				return
			}
			for range len(l.events) {
				if more, ok := <-l.events; ok {
					ev.Chats = append(ev.Chats, more.Chats...)
					if more.Set != nil {
						ev.Set = more.Set
					}
				}
			}
			if !send(&ev) || idle() {
				return
			}
		}
	}
}
