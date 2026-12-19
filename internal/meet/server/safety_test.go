package server

// These are the plan's "Proof that it is safe" tests. Each drives the real
// handler over HTTP with a real SQLite store, using only what a stranger or a
// misbehaving member could send.

import (
	"bufio"
	"bytes"
	"encoding/hex"
	"encoding/json"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/meet/proto"
)

type world struct {
	t   *testing.T
	s   *Server
	url string
	now time.Time
	mu  sync.Mutex
	// Every seat made belongs to a set of its own, as with today's apps.
	// Otherwise it has a credential, as with those before.
	sets bool
}

var withSets bool // what newWorld starts with

func newWorld(t *testing.T) *world {
	db, err := Open(filepath.Join(t.TempDir(), "server"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { db.Close() })
	s, err := New(db)
	if err != nil {
		t.Fatal(err)
	}
	w := &world{t: t, s: s, now: time.Now(), sets: withSets}
	s.Now = func() time.Time { w.mu.Lock(); defer w.mu.Unlock(); return w.now }
	h := httptest.NewServer(s.Handler())
	t.Cleanup(h.Close)
	w.url = h.URL
	return w
}

// do sends one request and returns the status, the refusal code and the body.
func (w *world) do(method, path, cred string, in, out any) (int, string, []byte) {
	w.t.Helper()
	var body io.Reader
	if in != nil {
		b, _ := json.Marshal(in)
		body = bytes.NewReader(b)
	}
	req, _ := http.NewRequest(method, w.url+path, body)
	if cred != "" {
		req.Header.Set("Authorization", "Bearer "+cred)
	}
	res, err := http.DefaultClient.Do(req)
	if err != nil {
		w.t.Fatal(err)
	}
	defer res.Body.Close()
	b, _ := io.ReadAll(res.Body)
	var pe proto.Error
	if res.StatusCode != 200 {
		json.Unmarshal(b, &pe)
	} else if out != nil {
		if err := json.Unmarshal(b, out); err != nil {
			w.t.Fatal(err)
		}
	}
	return res.StatusCode, pe.Code, b
}

type who struct {
	chat, id, cred string
	private, key   []byte
	me             *person // when the seat belongs to a set
}

// hash is what a seat with a credential sends to be made.
func (p *who) hash() string {
	if p.me != nil {
		return ""
	}
	return cryptokit.Hash(p.cred)
}

// shown is what a seat that belongs to a set sends to be made.
func (p *who) shown() string {
	if p.me != nil {
		return p.cred
	}
	return ""
}

func (w *world) newSeat(chat string, key []byte) *who {
	priv, pub, _ := cryptokit.SigningKey()
	p := &who{chat: chat, id: hex.EncodeToString(pub), cred: cryptokit.Token(), private: priv, key: key}
	if w.sets {
		p.me = newPerson(w.t, "mac")
		if code := w.tell(p.me); code != "" {
			w.t.Fatalf("a set of one: %s", code)
		}
		p.cred = p.me.shows("mac") + "." + p.id
	}
	return p
}

func (p *who) seal(purpose, id, text string) proto.Sealed {
	s, _ := proto.Seal(p.key, 1, p.private, purpose, p.chat, p.id, id, []byte(text))
	return s
}

func (w *world) start() *who {
	w.t.Helper()
	p := w.newSeat(cryptokit.ID(), cryptokit.Random(32))
	if code, _, b := w.do("POST", "/v1/chats", p.shown(), proto.CreateChat{Chat: p.chat, Seat: p.id, CredentialHash: p.hash(), Card: p.seal(proto.ForCard, "", `{"person":"Robin"}`)}, nil); code != 200 {
		w.t.Fatalf("start: %d %s", code, b)
	}
	return p
}

// invite makes a link and returns its secret.
func (w *world) invite(p *who, history string) []byte {
	w.t.Helper()
	secret := cryptokit.Random(32)
	id, proof, noteKey, _ := proto.LinkParts(secret)
	note, _ := proto.SealNote(noteKey, id, p.key)
	if code, _, b := w.do("POST", "/v1/chats/"+p.chat+"/links", p.cred, proto.CreateLink{ID: id, ProofHash: cryptokit.Hash(proof), Note: note, History: history}, nil); code != 200 {
		w.t.Fatalf("invite: %d %s", code, b)
	}
	return secret
}

// join tries a link as a fresh seat and returns the refusal code, if any.
func (w *world) join(secret []byte, p *who) (string, proto.JoinResponse) {
	id, proof, _, _ := proto.LinkParts(secret)
	var res proto.JoinResponse
	_, code, _ := w.do("POST", "/v1/links/"+id+"/join", p.shown(), proto.JoinRequest{Proof: proof, Seat: p.id, CredentialHash: p.hash(), Card: p.seal(proto.ForCard, "", `{"person":"Guest"}`)}, &res)
	return code, res
}

func (w *world) mustJoin(inviter *who, history string) *who {
	w.t.Helper()
	p := w.newSeat(inviter.chat, inviter.key)
	if code, _ := w.join(w.invite(inviter, history), p); code != "" {
		w.t.Fatalf("join refused: %s", code)
	}
	return p
}

func (w *world) post(p *who, text string) (string, string) {
	id := cryptokit.ID()
	_, code, _ := w.do("POST", "/v1/chats/"+p.chat+"/log", p.cred, proto.PostRequest{ID: id, Body: p.seal(proto.ForEntry, id, text)}, nil)
	return id, code
}

func (w *world) log(p *who, after int64) (proto.LogResponse, string) {
	var res proto.LogResponse
	_, code, _ := w.do("GET", "/v1/chats/"+p.chat+"/log?after="+strconv.FormatInt(after, 10), p.cred, nil, &res)
	return res, code
}

func (w *world) end(actor *who, target string) string {
	sig, _ := proto.SignEnd(actor.private, actor.chat, actor.id, target)
	_, code, _ := w.do("POST", "/v1/chats/"+actor.chat+"/seats/"+target+"/end", actor.cred, proto.EndRequest{Sig: sig}, nil)
	return code
}

// stream opens a stream and returns a channel of its events.
func (w *world) stream(p *who) <-chan proto.StreamEvent {
	w.t.Helper()
	b, _ := json.Marshal(proto.StreamRequest{Chats: []proto.StreamChat{{Chat: p.chat, Credential: p.cred}}})
	res, err := http.Post(w.url+"/v1/stream", "application/json", bytes.NewReader(b))
	if err != nil {
		w.t.Fatal(err)
	}
	w.t.Cleanup(func() { res.Body.Close() })
	ch := make(chan proto.StreamEvent, 64)
	go func() {
		defer close(ch)
		sc := bufio.NewScanner(res.Body)
		for sc.Scan() {
			var ev proto.StreamEvent
			if len(sc.Bytes()) > 0 && json.Unmarshal(sc.Bytes(), &ev) == nil {
				ch <- ev
			}
		}
	}()
	return ch
}

func next(t *testing.T, ch <-chan proto.StreamEvent) proto.StreamEvent {
	t.Helper()
	select {
	case ev, ok := <-ch:
		if !ok {
			t.Fatal("stream closed")
		}
		return ev
	case <-time.After(5 * time.Second):
		t.Fatal("no stream event")
	}
	return proto.StreamEvent{}
}

// Someone without a seat cannot read, post, stream, invite or see who is in a
// chat, even with its ID. A real chat and an invented one look the same.
func TestStrangerGetsNothing(t *testing.T) {
	w := newWorld(t)
	robin := w.start()
	w.post(robin, "the secret plan")
	other := w.start() // a member of a different chat
	stranger := w.newSeat(robin.chat, cryptokit.Random(32))
	id := cryptokit.ID()
	linkID, proof, _, _ := proto.LinkParts(cryptokit.Random(32))
	sig, _ := proto.SignEnd(stranger.private, robin.chat, stranger.id, robin.id)
	requests := []struct {
		method, path string
		in           any
	}{
		{"GET", "/log?after=0", nil},
		{"GET", "/state", nil},
		{"POST", "/log", proto.PostRequest{ID: id, Body: stranger.seal(proto.ForEntry, id, "hi")}},
		{"POST", "/links", proto.CreateLink{ID: linkID, ProofHash: cryptokit.Hash(proof), Note: []byte("x"), History: "all"}},
		{"DELETE", "/links/" + linkID, nil},
		{"PUT", "/seat", proto.PutSeat{}},
		{"POST", "/seats/" + robin.id + "/end", proto.EndRequest{Sig: sig}},
		{"POST", "/replay", proto.ReplayRequest{}},
	}
	invented := cryptokit.ID()
	for _, r := range requests {
		for _, cred := range []string{"", "nonsense", stranger.cred, other.cred, robin.id} {
			code, refusal, real := w.do(r.method, "/v1/chats/"+robin.chat+r.path, cred, r.in, nil)
			_, _, fake := w.do(r.method, "/v1/chats/"+invented+r.path, cred, r.in, nil)
			if code != 404 || refusal != proto.ErrNotFound || !bytes.Equal(real, fake) {
				t.Errorf("%s %s with %q: %d %s, invented chat answered %s", r.method, r.path, cred, code, real, fake)
			}
		}
	}
	// A stream names the chat as not found and never reports it again.
	bad := *stranger
	events := w.stream(&bad)
	if ev := next(t, events); !ev.Ready || len(ev.Chats) != 1 || ev.Chats[0].Gone != proto.ErrNotFound || ev.Chats[0].Head != 0 {
		t.Fatalf("stranger's stream: %+v", ev)
	}
	w.post(robin, "more")
	select {
	case ev, open := <-events:
		if open {
			t.Fatalf("stranger heard %+v", ev)
		}
	case <-time.After(200 * time.Millisecond):
	}
	// The chat is untouched.
	if res, _ := w.log(robin, 0); len(res.Entries) != 3 {
		t.Fatalf("log has %d entries", len(res.Entries))
	}
}

// A used, revoked or expired link gets nobody in and reveals nothing. Two
// people racing for one link produce one seat.
func TestSpentLinks(t *testing.T) {
	w := newWorld(t)
	robin := w.start()
	look := func(secret []byte) (string, []byte) {
		id, proof, _, _ := proto.LinkParts(secret)
		var res proto.LookResponse
		_, code, _ := w.do("POST", "/v1/links/"+id+"/look", "", proto.LookRequest{Proof: proof}, &res)
		return code, res.Note
	}
	refused := func(name string, secret []byte, want string) {
		t.Helper()
		if code, note := look(secret); code != want || note != nil {
			t.Errorf("%s link: look gave %q with note %v, want %q", name, code, note != nil, want)
		}
		if code, _ := w.join(secret, w.newSeat(robin.chat, robin.key)); code != want {
			t.Errorf("%s link: join gave %q, want %q", name, code, want)
		}
	}

	open := w.invite(robin, "now")
	if code, note := look(open); code != "" || note == nil {
		t.Fatalf("an open link should show its note: %q", code)
	}
	// The right ID with the wrong proof is indistinguishable from no link.
	id, _, _, _ := proto.LinkParts(open)
	_, c1, b1 := w.do("POST", "/v1/links/"+id+"/look", "", proto.LookRequest{Proof: cryptokit.Token()}, nil)
	_, c2, b2 := w.do("POST", "/v1/links/"+cryptokit.ID()+"/look", "", proto.LookRequest{Proof: cryptokit.Token()}, nil)
	if c1 != proto.ErrNotFound || c2 != proto.ErrNotFound || !bytes.Equal(b1, b2) {
		t.Fatalf("wrong proof %s, unknown link %s", b1, b2)
	}

	// Twenty guests race for one link. One gets a seat.
	var wg sync.WaitGroup
	var mu sync.Mutex
	codes := map[string]int{}
	var winner *who
	for range 20 {
		wg.Add(1)
		go func() {
			defer wg.Done()
			p := w.newSeat(robin.chat, robin.key)
			code, _ := w.join(open, p)
			mu.Lock()
			codes[code]++
			if code == "" {
				winner = p
			}
			mu.Unlock()
		}()
	}
	wg.Wait()
	if codes[""] != 1 || codes[proto.ErrLinkUsed] != 19 {
		t.Fatalf("race: %v", codes)
	}
	var st proto.StateResponse
	w.do("GET", "/v1/chats/"+robin.chat+"/state", robin.cred, nil, &st)
	if len(st.Seats) != 2 {
		t.Fatalf("%d seats after the race", len(st.Seats))
	}
	// The winner repeating its join, as after a lost response, still succeeds.
	if code, _ := w.join(open, winner); code != "" {
		t.Fatalf("repeated join refused: %s", code)
	}
	refused("used", open, proto.ErrLinkUsed)

	revoked := w.invite(robin, "all")
	rid, _, _, _ := proto.LinkParts(revoked)
	if code, _, _ := w.do("DELETE", "/v1/chats/"+robin.chat+"/links/"+rid, robin.cred, nil, nil); code != 200 {
		t.Fatal("revoke failed")
	}
	refused("revoked", revoked, proto.ErrLinkRevoked)

	expired := w.invite(robin, "all")
	w.mu.Lock()
	w.now = w.now.Add(LinkLife + time.Minute)
	w.mu.Unlock()
	refused("expired", expired, proto.ErrLinkExpired)

	// A leaver's open links close with them.
	sam := w.mustJoin(robin, "now")
	left := w.invite(sam, "all")
	if code := w.end(sam, sam.id); code != "" {
		t.Fatal(code)
	}
	refused("leaver's", left, proto.ErrLinkRevoked)

	// No note of a finished link remains in the database.
	var notes int
	w.s.Store.(*DB).db.QueryRow(`SELECT COUNT(*) FROM links WHERE note IS NOT NULL`).Scan(&notes)
	if notes != 0 {
		t.Fatalf("%d notes kept for finished links", notes)
	}
}

// Leaving or being removed ends access at once, including on a stream that
// is already open.
func TestLeavingEndsAccessAtOnce(t *testing.T) {
	w := newWorld(t)
	robin := w.start()
	sam := w.mustJoin(robin, "all")
	lee := w.mustJoin(robin, "all")
	samStream, leeStream, robinStream := w.stream(sam), w.stream(lee), w.stream(robin)
	for _, s := range []<-chan proto.StreamEvent{samStream, leeStream, robinStream} {
		if ev := next(t, s); !ev.Ready || ev.Chats[0].Gone != "" {
			t.Fatalf("ready: %+v", ev)
		}
	}
	if code := w.end(robin, lee.id); code != "" {
		t.Fatalf("remove: %s", code)
	}
	// By the time the removal is answered, Lee's stream has been told and cut.
	if ev := next(t, leeStream); ev.Chats[0].Gone != proto.ErrRemoved {
		t.Fatalf("removed seat's stream: %+v", ev)
	}
	if code := w.end(sam, sam.id); code != "" {
		t.Fatalf("leave: %s", code)
	}
	if ev := next(t, samStream); ev.Chats[len(ev.Chats)-1].Gone != proto.ErrLeft {
		// Sam first hears that Lee was removed, then that Sam's own seat ended.
		if ev = next(t, samStream); ev.Chats[len(ev.Chats)-1].Gone != proto.ErrLeft {
			t.Fatalf("leaver's stream: %+v", ev)
		}
	}
	w.post(robin, "after they went")
	for name, s := range map[string]<-chan proto.StreamEvent{"removed": leeStream, "left": samStream} {
		select {
		case ev, ok := <-s:
			if ok {
				t.Errorf("%s seat still hears %+v", name, ev)
			}
		case <-time.After(200 * time.Millisecond):
		}
	}
	for _, c := range []struct {
		p    *who
		want string
	}{{lee, proto.ErrRemoved}, {sam, proto.ErrLeft}} {
		if _, code := w.log(c.p, 0); code != c.want {
			t.Errorf("log: %q, want %q", code, c.want)
		}
		if _, code := w.post(c.p, "still here?"); code != c.want {
			t.Errorf("post: %q, want %q", code, c.want)
		}
		if _, code, _ := w.do("GET", "/v1/chats/"+c.p.chat+"/state", c.p.cred, nil, nil); code != c.want {
			t.Errorf("state: %q, want %q", code, c.want)
		}
		again := w.stream(c.p)
		if ev := next(t, again); ev.Chats[0].Gone != c.want {
			t.Errorf("new stream: %+v", ev)
		}
	}
	// When the last seat leaves, the chat's data is deleted.
	if code := w.end(robin, robin.id); code != "" {
		t.Fatal(code)
	}
	db := w.s.Store.(*DB).db
	for _, table := range []string{"chats", "seats", "log", "links"} {
		var n int
		db.QueryRow(`SELECT COUNT(*) FROM ` + table).Scan(&n)
		if n != 0 {
			t.Errorf("%d rows left in %s after everyone left", n, table)
		}
	}
	if _, code := w.log(robin, 0); code != proto.ErrNotFound {
		t.Errorf("deleted chat answered %q", code)
	}
}

// A seat that joined "from now on" cannot get earlier messages by any route.
// No one can share history they cannot see.
func TestHistoryStopsWhereTheInviterSaid(t *testing.T) {
	w := newWorld(t)
	robin := w.start()
	early, _ := w.post(robin, "before Sam")
	old := w.mustJoin(robin, "all")
	w.end(old, old.id) // someone who came and went before Sam
	sam := w.mustJoin(robin, "now")
	w.post(robin, "after Sam")

	sees := func(p *who, id string) bool {
		for _, after := range []int64{0, -5, 1} {
			res, code := w.log(p, after)
			if code != "" {
				t.Fatal(code)
			}
			for _, e := range res.Entries {
				if e.ID == id {
					return true
				}
			}
		}
		return false
	}
	if sees(sam, early) {
		t.Fatal("a from-now-on seat read an earlier message")
	}
	res, _ := w.log(sam, 0)
	if len(res.Entries) != 2 || res.Entries[0].Kind != proto.Joined || res.Entries[0].Seat != sam.id {
		t.Fatalf("Sam's log should start at Sam's own arrival: %+v", res.Entries)
	}
	var st proto.StateResponse
	w.do("GET", "/v1/chats/"+sam.chat+"/state", sam.cred, nil, &st)
	for _, s := range st.Seats {
		if s.ID == old.id {
			t.Fatal("Sam can see a seat that left before Sam arrived")
		}
	}
	// Replaying an earlier entry's ID does not fetch it either.
	if _, code, _ := w.do("POST", "/v1/chats/"+sam.chat+"/replay", sam.cred, proto.ReplayRequest{Entries: []proto.Entry{{ID: early, Kind: proto.Post, Seat: robin.id}}}, nil); code != proto.ErrForbidden {
		t.Fatalf("replay on a server that was never restored: %q", code)
	}
	// Sam shares "everything so far". Lee gets what Sam can see, no more.
	lee := w.newSeat(sam.chat, sam.key)
	code, joined := w.join(w.invite(sam, "all"), lee)
	if code != "" || joined.From != st.From {
		t.Fatalf("Lee reads from %d, Sam from %d (%s)", joined.From, st.From, code)
	}
	if sees(lee, early) {
		t.Fatal("history was shared by someone who could not see it")
	}
	// Robin shares everything, and that guest does see it.
	if pat := w.mustJoin(robin, "all"); !sees(pat, early) {
		t.Fatal("share everything did not share")
	}
}

// A member cannot post as another seat or revoke a link they did not make.
func TestMembersCannotPoseAsEachOther(t *testing.T) {
	w := newWorld(t)
	robin := w.start()
	sam := w.mustJoin(robin, "all")
	lee := w.mustJoin(robin, "all")
	path := "/v1/chats/" + sam.chat

	// Sam holds the chat key, so Sam can encrypt as anyone. Signing is another matter.
	id := cryptokit.ID()
	asRobin, _ := proto.Seal(sam.key, 1, sam.private, proto.ForEntry, sam.chat, robin.id, id, []byte("I am Robin"))
	if _, code, _ := w.do("POST", path+"/log", sam.cred, proto.PostRequest{ID: id, Body: asRobin}, nil); code != proto.ErrForbidden {
		t.Errorf("forged post: %q", code)
	}
	// Robin's own signed message, sent again by Sam under a new ID.
	rid, _ := w.post(robin, "Robin's words")
	res, _ := w.log(sam, 0)
	var genuine proto.Sealed
	for _, e := range res.Entries {
		if e.ID == rid {
			genuine = *e.Body
		}
	}
	if _, code, _ := w.do("POST", path+"/log", sam.cred, proto.PostRequest{ID: cryptokit.ID(), Body: genuine}, nil); code != proto.ErrForbidden {
		t.Errorf("replayed post: %q", code)
	}
	// The same ID again, to overwrite it.
	if _, code, _ := w.do("POST", path+"/log", sam.cred, proto.PostRequest{ID: rid, Body: sam.seal(proto.ForEntry, rid, "changed")}, nil); code != proto.ErrConflict {
		t.Errorf("overwrite: %q", code)
	}
	// A card or marker for Robin's seat.
	card, _ := proto.Seal(sam.key, 1, sam.private, proto.ForCard, sam.chat, robin.id, "", []byte(`{"person":"Not Robin"}`))
	if _, code, _ := w.do("PUT", path+"/seat", sam.cred, proto.PutSeat{Card: &card}, nil); code != proto.ErrBadRequest {
		t.Errorf("forged card: %q", code)
	}
	// Robin's link.
	link, _, _, _ := proto.LinkParts(w.invite(robin, "now"))
	if _, code, _ := w.do("DELETE", path+"/links/"+link, sam.cred, nil, nil); code != proto.ErrForbidden {
		t.Errorf("revoking another's link: %q", code)
	}
	// Removing someone when not the longest-standing member, and leaving on
	// someone else's behalf with a signature that is not theirs.
	if code := w.end(sam, lee.id); code != proto.ErrForbidden {
		t.Errorf("remove by a newer member: %q", code)
	}
	if code := w.end(lee, robin.id); code != proto.ErrForbidden {
		t.Errorf("removing the longest-standing member: %q", code)
	}
	var st proto.StateResponse
	w.do("GET", path+"/state", robin.cred, nil, &st)
	in, open := 0, 0
	for _, s := range st.Seats {
		if s.State == "in" {
			in++
		}
	}
	for _, l := range st.Links {
		if l.State == "open" {
			open++
		}
	}
	if in != 3 || open != 1 {
		t.Fatalf("something got through: %d seats in, links %+v", in, st.Links)
	}
	res, _ = w.log(robin, 0)
	for _, e := range res.Entries {
		if e.Kind == proto.Post && (e.Seat != robin.id || !proto.Signed(*e.Body, proto.ForEntry, robin.chat, e.Seat, e.ID)) {
			t.Errorf("a post in the log is not its author's: %+v", e)
		}
	}
}

// Limits stop abuse by address and never by membership.
func TestLimitsCountFailedLinkAttempts(t *testing.T) {
	w := newWorld(t)
	robin := w.start()
	good := w.invite(robin, "now")
	for range FailedLinksPerTenMinutes {
		w.do("POST", "/v1/links/"+cryptokit.ID()+"/look", "", proto.LookRequest{Proof: cryptokit.Token()}, nil)
	}
	id, proof, _, _ := proto.LinkParts(good)
	if _, code, _ := w.do("POST", "/v1/links/"+id+"/look", "", proto.LookRequest{Proof: proof}, nil); code != proto.ErrLimited {
		t.Fatalf("after many failed guesses: %q", code)
	}
	w.mu.Lock()
	w.now = w.now.Add(11 * time.Minute)
	w.mu.Unlock()
	if _, code, _ := w.do("POST", "/v1/links/"+id+"/look", "", proto.LookRequest{Proof: proof}, nil); code != "" {
		t.Fatalf("after the window passed: %q", code)
	}
}

// One caller has a whole IPv6 network, so it counts as one. An IPv4 address is
// itself, also when it is written as IPv6.
func TestLimitsCountANetworkAsOne(t *testing.T) {
	s := &Server{TrustProxy: true}
	from := func(x string) string {
		r := httptest.NewRequest("GET", "/", nil)
		r.Header.Set("X-Forwarded-For", x)
		return s.address(r)
	}
	for _, x := range []struct {
		a, b string
		same bool
	}{
		{"2001:db8:1:2::9", "2001:db8:1:2:ffff:1:2:3", true},
		{"2001:db8:1:2::9", "2001:db8:1:3::9", false},
		{"198.51.100.1", "::ffff:198.51.100.1", true},
		{"::ffff:198.51.100.1", "::ffff:198.51.100.2", false},
		{"198.51.100.1", "198.51.100.2", false},
		{"one", "other", false},
	} {
		if got := from(x.a) == from(x.b); got != x.same {
			t.Errorf("%s and %s count as one: %v", x.a, x.b, got)
		}
	}
	r := httptest.NewRequest("GET", "/", nil)
	r.RemoteAddr = "[fe80::1%en0]:4000"
	if got := (&Server{}).address(r); got != "fe80::/64" {
		t.Errorf("without a proxy: %q", got)
	}
}

// Only seats hold streams open. A stream that names nothing its caller may
// watch is answered and closed, and one address cannot take every stream.
func TestStreamsAreForSeats(t *testing.T) {
	w := newWorld(t)
	w.s.StreamsPerAddress = 3
	robin := w.start()
	sam := w.mustJoin(robin, "all")
	closed := func(name string, ch <-chan proto.StreamEvent) {
		t.Helper()
		for {
			select {
			case _, open := <-ch:
				if !open {
					return
				}
			case <-time.After(3 * time.Second):
				t.Fatalf("%s: the stream was held open", name)
			}
		}
	}
	// Someone with no seat, as often as they like, never holds a stream.
	stranger := w.newSeat(robin.chat, robin.key)
	for range 10 {
		events := w.stream(stranger)
		if ev := next(t, events); !ev.Ready || ev.Chats[0].Gone != proto.ErrNotFound {
			t.Fatalf("stranger's stream: %+v", ev)
		}
		closed("a stranger", events)
	}
	// A seat's stream ends when its last chat does, and frees its place.
	samStream := w.stream(sam)
	next(t, samStream)
	w.end(robin, sam.id)
	closed("a removed seat", samStream)

	limited := func() bool {
		b, _ := json.Marshal(proto.StreamRequest{Chats: []proto.StreamChat{{Chat: robin.chat, Credential: robin.cred}}})
		res, err := http.Post(w.url+"/v1/stream", "application/json", bytes.NewReader(b))
		if err != nil {
			t.Fatal(err)
		}
		if res.StatusCode != 200 {
			res.Body.Close()
			return true
		}
		t.Cleanup(func() { res.Body.Close() })
		return false
	}
	for i := range 3 {
		if limited() {
			t.Fatalf("stream %d of 3 was refused", i+1)
		}
	}
	if !limited() {
		t.Fatal("one address opened more streams than its share")
	}
}

// A request body that dribbles in cannot hold a connection open.
func TestSlowBodiesAreCutOff(t *testing.T) {
	w := newWorld(t)
	w.s.BodyTime = 300 * time.Millisecond
	conn, err := net.Dial("tcp", strings.TrimPrefix(w.url, "http://"))
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	conn.Write([]byte("POST /v1/stream HTTP/1.1\r\nHost: x\r\nContent-Type: application/json\r\nContent-Length: 500\r\n\r\n{\"chats\":"))
	conn.SetReadDeadline(time.Now().Add(3 * time.Second))
	answer, err := io.ReadAll(conn)
	if err != nil {
		t.Fatalf("the server kept waiting for the rest of the body: %v", err)
	}
	if !strings.HasPrefix(string(answer), "HTTP/1.1 400") {
		t.Fatalf("answer: %q", answer)
	}
	// A stream opened properly outlives the limit.
	robin := w.start()
	events := w.stream(robin)
	next(t, events)
	time.Sleep(600 * time.Millisecond)
	w.post(robin, "still listening?")
	if ev := next(t, events); ev.Chats[0].Head == 0 {
		t.Fatalf("the stream did not outlive the body limit: %+v", ev)
	}
}
