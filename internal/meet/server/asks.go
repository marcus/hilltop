package server

import (
	"io"
	"net/http"
	"strconv"
	"sync"
	"time"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/meet/proto"
)

// A file too large to keep goes straight from someone who has it to someone
// who asks. Each piece is held only while it passes, in memory. The database
// never hears of it.

type asks struct {
	mu   sync.Mutex
	open map[string]*ask
}

type ask struct {
	as                  proto.Ask // as everyone in the chat is told
	chat, seat, address string
	giver               string // the seat that took it
	made, seen          time.Time
	// Who waits for each piece, and which have passed.
	waiting map[int]*waiter
	passed  map[int]bool
	came    chan struct{} // closed when someone begins to wait
}

// waiter gets one piece, or nil when it broke off. Once taken, one of them
// always comes.
type waiter struct {
	piece chan []byte
	taken bool
}

// find gives an ask that is still wanted. Called with asks locked.
func (a *asks) find(chat, id string) (*ask, error) {
	x := a.open[id]
	if x == nil || x.chat != chat || time.Since(x.seen) > AskLife {
		return nil, refuse(proto.ErrFileGone)
	}
	return x, nil
}

// untaken are the asks in a chat that wait for someone to give.
func (s *Server) untaken(chat string) (out []proto.Ask) {
	s.asks.mu.Lock()
	defer s.asks.mu.Unlock()
	for _, x := range s.asks.open {
		if x.chat == chat && x.giver == "" && time.Since(x.made) < s.TakeTime {
			out = append(out, x.as)
		}
	}
	return
}

func (s *Server) passedOn(n int) (full bool) {
	s.mu.Lock()
	defer s.mu.Unlock()
	x := s.rate("passed on", 24*time.Hour)
	x.n += n
	return x.n >= PassedBytesPerDay
}

func (s *Server) askFile(w http.ResponseWriter, r *http.Request) {
	var req proto.AskFile
	if err := s.read(w, r, RequestBytes, &req); err != nil {
		s.reply(w, nil, err)
		return
	}
	chat := r.PathValue("chat")
	seat, _, err := s.Store.Read(chat, credential(r))
	if err != nil {
		s.reply(w, nil, err)
		return
	}
	if !proto.ValidID(req.File, 16) || req.Next < 0 {
		s.reply(w, nil, refuse(proto.ErrBadRequest))
		return
	}
	if s.passedOn(0) {
		s.reply(w, nil, refuse(proto.ErrDayFull))
		return
	}
	now, address := time.Now(), s.address(r)
	made := proto.Ask{ID: cryptokit.ID(), Chat: chat, AskFile: req}
	s.asks.mu.Lock()
	here := 0
	for id, x := range s.asks.open {
		if now.Sub(x.seen) > AskLife {
			delete(s.asks.open, id)
		} else if x.address == address {
			here++
		}
	}
	if len(s.asks.open) >= Asks || here >= AsksPerAddress {
		s.asks.mu.Unlock()
		s.reply(w, nil, refuse(proto.ErrLimited))
		return
	}
	if s.asks.open == nil {
		s.asks.open = map[string]*ask{}
	}
	s.asks.open[made.ID] = &ask{as: made, chat: chat, seat: seat, address: address, made: now, seen: now, waiting: map[int]*waiter{}, passed: map[int]bool{}, came: make(chan struct{})}
	s.asks.mu.Unlock()
	s.hub.ask(made)
	s.reply(w, made, nil)
}

// takeAsk settles who gives, since several may have the file.
func (s *Server) takeAsk(w http.ResponseWriter, r *http.Request) {
	seat, _, err := s.Store.Watch(r.PathValue("chat"), credential(r))
	if err == nil {
		s.asks.mu.Lock()
		var x *ask
		if x, err = s.asks.find(r.PathValue("chat"), r.PathValue("ask")); err == nil {
			if x.giver != "" {
				err = refuse(proto.ErrConflict)
			} else {
				x.giver = seat
			}
		}
		s.asks.mu.Unlock()
	}
	s.reply(w, struct{}{}, err)
}

// givePiece waits until the piece is wanted, then hands it over.
func (s *Server) givePiece(w http.ResponseWriter, r *http.Request) {
	chat, id, n := r.PathValue("chat"), r.PathValue("ask"), pieceNumber(r)
	seat, _, err := s.Store.Watch(chat, credential(r))
	if err != nil || n < 0 {
		if err == nil {
			err = refuse(proto.ErrBadRequest)
		}
		s.reply(w, nil, err)
		return
	}
	if !s.giving.enter(s.address(r), MeetingAtOnce, MeetingAtOncePerAddress) {
		w.Header().Set("Connection", "close") // the piece wasn't read
		s.reply(w, nil, refuse(proto.ErrLimited))
		return
	}
	defer s.giving.leave(s.address(r))
	late := time.NewTimer(s.MeetTime)
	defer late.Stop()
	for {
		s.asks.mu.Lock()
		x, err := s.asks.find(chat, id)
		if err == nil && x.giver != seat {
			err = refuse(proto.ErrConflict)
		}
		if err != nil || x.passed[n] {
			s.asks.mu.Unlock()
			w.Header().Set("Connection", "close") // the piece wasn't read
			s.reply(w, struct{}{}, err)
			return
		}
		to, came := x.waiting[n], x.came
		if to != nil {
			delete(x.waiting, n)
			to.taken, x.passed[n] = true, true
		}
		s.asks.mu.Unlock()
		if to != nil {
			rc := http.NewResponseController(w)
			rc.SetReadDeadline(time.Now().Add(s.PieceTime))
			b, err := io.ReadAll(http.MaxBytesReader(w, r.Body, proto.PieceBytes+proto.PieceExtra))
			if err != nil {
				s.asks.mu.Lock()
				delete(x.passed, n)
				s.asks.mu.Unlock()
				to.piece <- nil
				w.Header().Set("Connection", "close")
				s.reply(w, nil, refuse(proto.ErrBadRequest))
				return
			}
			rc.SetReadDeadline(time.Time{})
			s.passedOn(len(b))
			to.piece <- b
			s.reply(w, struct{}{}, nil)
			return
		}
		select {
		case <-came:
		case <-late.C:
			w.Header().Set("Connection", "close")
			s.reply(w, nil, refuse(proto.ErrNotYet))
			return
		}
	}
}

func (s *Server) getGiven(w http.ResponseWriter, r *http.Request) {
	chat, id, n := r.PathValue("chat"), r.PathValue("ask"), pieceNumber(r)
	seat, _, err := s.Store.Read(chat, credential(r))
	if err == nil && s.passedOn(0) {
		err = refuse(proto.ErrDayFull)
	}
	if err != nil {
		s.reply(w, nil, err)
		return
	}
	if !s.getting.enter(s.address(r), MeetingAtOnce, MeetingAtOncePerAddress) {
		s.reply(w, nil, refuse(proto.ErrLimited))
		return
	}
	defer s.getting.leave(s.address(r))
	mine := &waiter{piece: make(chan []byte, 1)} // whoever hands over never waits
	s.asks.mu.Lock()
	x, err := s.asks.find(chat, id)
	if err == nil && (x.seat != seat || n < 0 || x.passed[n]) {
		err = refuse(proto.ErrFileGone)
	}
	if err != nil {
		s.asks.mu.Unlock()
		s.reply(w, nil, err)
		return
	}
	x.seen = time.Now()
	x.waiting[n] = mine
	close(x.came)
	x.came = make(chan struct{})
	wait := s.MeetTime
	if x.giver == "" {
		wait = max(s.TakeTime-time.Since(x.made), 0)
	}
	s.asks.mu.Unlock()

	late := time.NewTimer(wait)
	defer late.Stop()
	var b []byte
	came := false
	select {
	case b = <-mine.piece:
		came = true
	case <-late.C:
	case <-r.Context().Done():
	}
	s.asks.mu.Lock()
	x.seen = time.Now()
	if x.waiting[n] == mine {
		delete(x.waiting, n)
	}
	coming, nobody := mine.taken && !came, x.giver == ""
	s.asks.mu.Unlock()
	if coming {
		b = <-mine.piece
	}
	if _, _, err := s.Store.Read(chat, credential(r)); err != nil {
		s.reply(w, nil, err) // the seat ended while it waited
		return
	}
	if b == nil {
		code := proto.ErrNotYet
		if nobody {
			code = proto.ErrNobody
		}
		s.reply(w, nil, refuse(code))
		return
	}
	http.NewResponseController(w).SetWriteDeadline(time.Now().Add(s.PieceTime))
	w.Header().Set("Content-Type", "application/octet-stream")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	w.Header().Set("Content-Length", strconv.Itoa(len(b)))
	w.Write(b)
	http.NewResponseController(w).SetWriteDeadline(time.Time{})
}
