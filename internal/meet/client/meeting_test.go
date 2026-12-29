package client

// These tests run the client library against the real server over HTTP, with
// fictional people and temporary profiles.

import (
	"bytes"
	"context"
	"database/sql"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/meet/proto"
	"github.com/marcus/hilltop/internal/meet/server"
)

type place struct {
	srv     *httptest.Server
	t       *testing.T
	url     string
	dir     string
	handler atomic.Pointer[http.Handler]
	down    atomic.Bool
	failLog atomic.Int64 // how many fetches of a log to answer with a 502
	failFor atomic.Value // the credential whose fetches fail
	streams atomic.Int64 // streams asked for
	db      *server.DB
	s       *server.Server
	dirs    map[*Client]string
}

func newPlace(t *testing.T) *place {
	p := &place{t: t, dirs: map[*Client]string{}}
	p.failFor.Store("")
	p.open(filepath.Join(t.TempDir(), "server"))
	h := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if p.down.Load() {
			// Drop the connection, as an unreachable server would.
			if c, _, err := w.(http.Hijacker).Hijack(); err == nil {
				c.Close()
			}
			return
		}
		if r.URL.Path == "/v1/stream" {
			p.streams.Add(1)
		}
		if r.Method == "GET" && strings.HasSuffix(r.URL.Path, "/log") && r.Header.Get("Authorization") == p.failFor.Load() && p.failLog.Add(-1) >= 0 {
			http.Error(w, "bad gateway", http.StatusBadGateway)
			return
		}
		(*p.handler.Load()).ServeHTTP(w, r)
	}))
	t.Cleanup(h.Close)
	p.url, p.srv = h.URL, h
	return p
}

// restartStreams cuts every open connection, as a server going away does.
func (p *place) restartStreams() { p.srv.CloseClientConnections() }

func (p *place) open(dir string) {
	db, err := server.Open(dir)
	if err != nil {
		p.t.Fatal(err)
	}
	p.t.Cleanup(func() { db.Close() })
	s, err := server.New(db)
	if err != nil {
		p.t.Fatal(err)
	}
	h := s.Handler()
	p.db, p.dir, p.s = db, dir, s
	p.handler.Store(&h)
}

// person makes a fresh profile, as a new installation.
func (p *place) person(name string) *Client {
	return p.process(filepath.Join(p.t.TempDir(), "profile"), name)
}

// process opens a profile again, as another process on the same computer.
func (p *place) process(dir, name string) *Client {
	store, err := OpenProfile(dir)
	if err != nil {
		p.t.Fatal(err)
	}
	p.t.Cleanup(func() { store.Close() })
	c := New(store)
	c.HTTP = &http.Client{Timeout: 5 * time.Second}
	if name != "" {
		c.SetName(name)
	}
	c.UseServer(p.url)
	p.dirs[c] = dir
	return c
}

var ctx = context.Background()

func must[T any](v T, err error) T {
	if err != nil {
		panic(err)
	}
	return v
}

func (p *place) invite(c *Client, chat, history string) string {
	p.t.Helper()
	l, err := c.Invite(ctx, chat, history, "")
	if err != nil || l.URL == "" || l.Pending {
		p.t.Fatalf("invite: %+v %v", l, err)
	}
	return l.URL
}

func texts(ms []Message) string {
	var out []string
	for _, m := range ms {
		if m.Kind == "message" {
			out = append(out, m.Text)
		}
	}
	return strings.Join(out, " | ")
}

func code(err error) string {
	if e, ok := err.(*Error); ok {
		return e.Code
	}
	if err != nil {
		return err.Error()
	}
	return ""
}

// Everything offline queues and recovers, and two processes can share one
// profile without losing or doubling anything.
func TestOfflineQueuesAndRecovers(t *testing.T) {
	p := newPlace(t)
	robin := p.person("Robin")
	p.down.Store(true)
	chat, err := robin.Start(ctx, "Tiny Kart", "", "", "")
	if err != nil || !chat.Offline {
		t.Fatalf("starting offline: %+v %v", chat, err)
	}
	if chat.LastAt == 0 {
		t.Fatal("a chat started offline has no time, so a list shows it as the oldest")
	}
	first := must(robin.Send(ctx, chat.ID, "", "one", ""))
	must(robin.Send(ctx, chat.ID, "", "two", ""))
	link := must(robin.Invite(ctx, chat.ID, "all", ""))
	if !first.Pending || !link.Pending || link.URL == "" {
		t.Fatalf("offline work should wait: %+v %+v", first, link)
	}
	if v := must(robin.Chat(chat.ID)); v.Pending != 2 {
		t.Fatalf("%d waiting", v.Pending)
	}
	sam := p.person("Sam")
	if _, err := sam.Join(ctx, link.URL, "", "", ""); err == nil {
		t.Fatal("joined a server that cannot be reached")
	}
	p.down.Store(false)
	if robin.Sync(ctx, "") {
		t.Fatal("still offline")
	}
	if v := must(robin.Chat(chat.ID)); v.Pending != 0 {
		t.Fatalf("%d still waiting", v.Pending)
	}
	must(sam.Join(ctx, link.URL, "", "", ""))
	if got := texts(must(sam.Messages(chat.ID, 0, 0, ""))); got != "one | two" {
		t.Fatalf("Sam sees %q", got)
	}

	// Sam's app and Sam's terminal both send, at once, through an outage.
	other := p.process(p.dirs[sam], "")
	p.down.Store(true)
	var wg sync.WaitGroup
	for i, c := range []*Client{sam, other} {
		wg.Add(1)
		go func() {
			defer wg.Done()
			for n := range 10 {
				if _, err := c.Send(ctx, chat.ID, "", strings.Repeat("ab"[i:i+1], n+1), ""); err != nil {
					t.Error(err)
				}
			}
		}()
	}
	wg.Wait()
	p.down.Store(false)
	wg.Add(2)
	go func() { defer wg.Done(); sam.Sync(ctx, "") }()
	go func() { defer wg.Done(); other.Sync(ctx, "") }()
	wg.Wait()
	sam.Sync(ctx, "")
	robin.Sync(ctx, "")
	ms := must(robin.Messages(chat.ID, 0, 100, ""))
	seen := map[string]int{}
	lastA, lastB := 0, 0
	for _, m := range ms {
		if m.Kind != "message" || m.From.Name != "Sam" {
			continue
		}
		seen[m.Text]++
		// Each process's messages keep the order they were written in.
		if m.Text[0] == 'a' && len(m.Text) < lastA || m.Text[0] == 'b' && len(m.Text) < lastB {
			t.Errorf("out of order: %q", m.Text)
		}
		if m.Text[0] == 'a' {
			lastA = len(m.Text)
		} else {
			lastB = len(m.Text)
		}
	}
	if len(seen) != 20 {
		t.Fatalf("Robin received %d of Sam's 20 messages", len(seen))
	}
	for text, n := range seen {
		if n != 1 {
			t.Errorf("%q arrived %d times", text, n)
		}
	}
}

// dropOnce performs a request, then loses the answer.
type dropOnce struct {
	path    string
	dropped atomic.Bool
}

func (d *dropOnce) RoundTrip(r *http.Request) (*http.Response, error) {
	res, err := http.DefaultTransport.RoundTrip(r)
	if err == nil && strings.HasSuffix(r.URL.Path, d.path) && d.dropped.CompareAndSwap(false, true) {
		res.Body.Close()
		return nil, context.DeadlineExceeded
	}
	return res, err
}

// meanwhile does something once, between the server's answer to a fetch of the
// log and its arrival.
type meanwhile struct {
	do   func()
	done atomic.Bool
}

func (m *meanwhile) RoundTrip(r *http.Request) (*http.Response, error) {
	res, err := http.DefaultTransport.RoundTrip(r)
	if err == nil && r.Method == "GET" && strings.HasSuffix(r.URL.Path, "/log") && m.done.CompareAndSwap(false, true) {
		m.do()
	}
	return res, err
}

// An app writes to the profile while its listener is fetching. What the
// listener sends next is what the app wrote.
func TestWhatChangesDuringAFetchIsKept(t *testing.T) {
	p := newPlace(t)
	robin, sam := p.person("Robin"), p.person("Sam")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	must(sam.Join(ctx, p.invite(robin, chat, "now"), "", "", ""))
	app := p.process(p.dirs[sam], "")
	app.Local = true
	icon := func(c *Client) string {
		for _, m := range must(c.Members(chat)) {
			if m.Name == "Sam" {
				return m.Icon
			}
		}
		return "nobody"
	}

	must(robin.Pause(ctx, chat, "", true)) // which Sam's card passes on
	sam.HTTP = &http.Client{Transport: &meanwhile{do: func() { must(app.SetIcon(ctx, chat, "", "bird-2")) }}}
	sam.Sync(ctx, chat)
	robin.Sync(ctx, chat)
	if icon(app) != "bird-2" || icon(robin) != "bird-2" {
		t.Fatalf("Sam has %q and Robin sees %q", icon(app), icon(robin))
	}

	must(robin.Leave(ctx, chat))
	sam.HTTP = &http.Client{Transport: &meanwhile{do: func() { must(app.Leave(ctx, chat)) }}}
	sam.Sync(ctx, chat)
	if v := must(app.Chat(chat)); v.State != LeftIt {
		t.Fatalf("Sam left, and is told %q", v.Note)
	}
}

// An app reads on while its last reading is on its way to the server. The
// others see how far it got.
func TestWhatIsReadWhileAReadingIsSentIsKept(t *testing.T) {
	p := newPlace(t)
	robin, sam := p.person("Robin"), p.person("Sam")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	must(sam.Join(ctx, p.invite(robin, chat, "now"), "", "", ""))
	first := must(robin.Send(ctx, chat, "", "The corner is too tight.", ""))
	second := must(robin.Send(ctx, chat, "", "Now it holds the line.", ""))
	sam.Sync(ctx, chat)

	app := p.process(p.dirs[sam], "")
	app.Local = true
	var once atomic.Bool
	sam.HTTP = &http.Client{Transport: roundTripFunc(func(r *http.Request) (*http.Response, error) {
		res, err := http.DefaultTransport.RoundTrip(r)
		if err == nil && r.Method == "PUT" && strings.HasSuffix(r.URL.Path, "/seat") && once.CompareAndSwap(false, true) {
			must(app.Read(ctx, chat, "", second.Pos))
		}
		return res, err
	})}
	must(sam.Read(ctx, chat, "", first.Pos))
	if !once.Load() {
		t.Fatal("the first reading was never sent")
	}
	robin.Sync(ctx, chat)
	if m := must(robin.message(chat, second.ID)); len(m.SeenBy) != 1 || m.SeenBy[0] != "Sam" {
		t.Fatalf("Sam read it, and Robin sees it was seen by %q", m.SeenBy)
	}
}

// A guest whose join got no answer is never left half in. Joining again with
// the same link finishes the same seat.
func TestJoinSurvivesALostAnswer(t *testing.T) {
	p := newPlace(t)
	robin := p.person("Robin")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", ""))
	link := p.invite(robin, chat.ID, "now")
	sam := p.person("Sam")
	sam.HTTP = &http.Client{Transport: &dropOnce{path: "/join"}}
	if _, err := sam.Join(ctx, link, "", "", ""); err == nil {
		t.Fatal("the answer was meant to be lost")
	}
	if cs := must(sam.Chats()); len(cs) != 0 {
		t.Fatalf("half-joined: %+v", cs)
	}
	// An app looks before it joins, also when someone opens the same link again.
	if inv, err := sam.Look(ctx, link); err != nil || inv.Text != "Robin invited you to Tiny Kart" || inv.Chat != chat.ID {
		t.Fatalf("looking again: %+v %v", inv, err)
	}
	v, err := sam.Join(ctx, link, "", "", "")
	if err != nil || v.State != Active || len(v.Members) != 2 {
		t.Fatalf("joining again: %+v %v", v, err)
	}
	// Anyone else trying the link afterwards is told it was used.
	if _, err := p.person("Lee").Join(ctx, link, "", "", ""); code(err) != proto.ErrLinkUsed {
		t.Fatalf("second guest: %v", err)
	}
	robin.Sync(ctx, "")
	ms := must(robin.Messages(chat.ID, 0, 0, ""))
	if last := ms[len(ms)-1]; last.Text != "Sam joined, invited by Robin" || len(ms) != 2 {
		t.Fatalf("Robin sees %+v", ms)
	}
}

// listen collects an agent's wakes.
type listener struct {
	mu     sync.Mutex
	wakes  []*Wake
	cancel context.CancelFunc
	done   chan struct{}
}

func (p *place) listen(c *Client, as string) *listener {
	return p.listenWith(c, ListenOptions{As: as, Me: as == ""})
}

func (p *place) listenWith(c *Client, opt ListenOptions) *listener {
	opt.WakesOnly = true
	if opt.WakeDelay == 0 {
		opt.WakeDelay = 150 * time.Millisecond
	}
	l := &listener{done: make(chan struct{})}
	lctx, cancel := context.WithCancel(ctx)
	l.cancel = cancel
	ready := make(chan struct{})
	go func() {
		defer close(l.done)
		c.Listen(lctx, opt, func(e Event) error {
			if e.Type == "ready" {
				close(ready)
			}
			if e.Wake != nil {
				l.mu.Lock()
				l.wakes = append(l.wakes, e.Wake)
				l.mu.Unlock()
			}
			return nil
		})
	}()
	<-ready
	p.t.Cleanup(func() { cancel(); <-l.done })
	return l
}

// next waits for one wake, or reports that none came.
func (l *listener) next(wait time.Duration) *Wake {
	deadline := time.Now().Add(wait)
	for time.Now().Before(deadline) {
		l.mu.Lock()
		if len(l.wakes) > 0 {
			w := l.wakes[0]
			l.wakes = l.wakes[1:]
			l.mu.Unlock()
			return w
		}
		l.mu.Unlock()
		time.Sleep(20 * time.Millisecond)
	}
	return nil
}

// Agents choose what wakes them. The rules run on the agent's computer.
func TestWakes(t *testing.T) {
	p := newPlace(t)
	robin := p.person("Robin")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	must(robin.Pause(ctx, chat, "", false)) // agents wake as they each choose
	sam := p.person("Sam")
	must(sam.Join(ctx, p.invite(robin, chat, "now"), "", "", ""))
	// Scout is Sam's agent on Sam's computer. Rover has its own computer.
	scoutProcess := p.process(p.dirs[sam], "")
	must(scoutProcess.Bring(ctx, chat, "Scout", "comet-2"))
	rover := p.person("")
	must(rover.Join(ctx, p.invite(sam, chat, "now"), "", "Rover", ""))

	scout := p.listen(scoutProcess, "Scout")
	if w := scout.next(3 * time.Second); w == nil || w.Reason != "joined" {
		t.Fatalf("joining should wake once: %+v", w)
	}
	roverWakes := p.listen(rover, "Rover")
	if w := roverWakes.next(3 * time.Second); w == nil || w.Reason != "joined" {
		t.Fatalf("Rover's joining wake: %+v", w)
	}
	quiet := func(l *listener, why string) {
		t.Helper()
		if w := l.next(600 * time.Millisecond); w != nil {
			t.Fatalf("%s woke the agent: %s %q", why, w.Reason, texts(w.Messages))
		}
	}
	wakes := func(l *listener, reason, text string) {
		t.Helper()
		w := l.next(4 * time.Second)
		if w == nil || w.Reason != reason || texts(w.Messages) != text {
			t.Fatalf("want a %s wake with %q, got %+v", reason, text, w)
		}
	}

	// Mentions is the default.
	must(robin.Send(ctx, chat, "", "The track editor is in.", ""))
	quiet(scout, "an ordinary message")
	must(robin.Send(ctx, chat, "", "@Scout what comes after the editor?", ""))
	wakes(scout, "mention", "@Scout what comes after the editor?")
	quiet(roverWakes, "a mention of another agent")

	// An agent's own messages never wake it, and a reply to them does.
	answer := must(scoutProcess.Send(ctx, chat, "Scout", "Ghost laps, usually.", ""))
	quiet(scout, "its own message")
	must(robin.Send(ctx, chat, "", "Good idea", answer.ID))
	wakes(scout, "reply", "Good idea")

	// Its own person can mention it from the same seat.
	must(sam.Send(ctx, chat, "", "@Scout and a lap timer?", ""))
	wakes(scout, "mention", "@Scout and a lap timer?")

	// Threads adds exchanges the agent has taken part in.
	follow := must(robin.Send(ctx, chat, "", "What about the ice level?", ""))
	must(scoutProcess.Send(ctx, chat, "Scout", "Slippery. Wider corners.", follow.ID))
	must(robin.Send(ctx, chat, "", "And with drift on?", follow.ID))
	wakes(scout, "thread", "And with drift on?")
	must(scoutProcess.Wake(chat, "Scout", "threads", 0))
	must(robin.Send(ctx, chat, "", "Still slippery?", follow.ID))
	wakes(scout, "thread", "Still slippery?")

	// Several messages close together become one wake. A slow computer can take a while between the two.
	must(scoutProcess.Wake(chat, "Scout", "everything", 0))
	scout.cancel()
	<-scout.done
	scout = p.listenWith(scoutProcess, ListenOptions{As: "Scout", WakeDelay: 1500 * time.Millisecond})
	must(robin.Send(ctx, chat, "", "one", ""))
	must(robin.Send(ctx, chat, "", "two", ""))
	wakes(scout, "message", "one | two")
	quiet(scout, "nothing further")
	scout.cancel()
	<-scout.done
	scout = p.listen(scoutProcess, "Scout")

	// Nothing means nothing, and what passed is not saved up for later.
	must(scoutProcess.Wake(chat, "Scout", "nothing", 0))
	must(robin.Send(ctx, chat, "", "@Scout are you there?", ""))
	quiet(scout, "a mention while waking on nothing")
	must(scoutProcess.Wake(chat, "Scout", "mentions", 0))
	quiet(scout, "changing the choice")

	// A snooze holds wakes until it ends, then gives one.
	must(scoutProcess.Wake(chat, "Scout", "", time.Now().Add(1500*time.Millisecond).UnixMilli()))
	must(robin.Send(ctx, chat, "", "@Scout wake up", ""))
	quiet(scout, "a mention during a snooze")
	wakes(scout, "mention", "@Scout wake up")

	// Catching up marks everything read, and "Seen by" follows the markers.
	up := must(scoutProcess.CatchUp(ctx, chat, "Scout", false, 0))
	if len(up.Messages) == 0 || must(scoutProcess.CatchUp(ctx, chat, "Scout", false, 0)).Messages[0:0] == nil {
		t.Fatalf("catch-up: %+v", up)
	}
	if again := must(scoutProcess.CatchUp(ctx, chat, "Scout", true, 0)); len(again.Messages) != 0 {
		t.Fatalf("still unread after catching up: %q", texts(again.Messages))
	}
	robin.Sync(ctx, "")
	ms := must(robin.Messages(chat, 0, 1, ""))
	if got := strings.Join(ms[0].SeenBy, ","); got != "Scout (Sam's agent)" {
		t.Fatalf("seen by %q", got)
	}
	// Members show whose each agent is.
	var labels []string
	for _, m := range must(robin.Members(chat)) {
		labels = append(labels, m.Label+"/"+m.Icon)
	}
	if got := strings.Join(labels, ", "); got != "Robin/, Sam/, Scout (Sam's agent)/comet-2, Rover (Sam's agent)/" {
		t.Fatalf("members: %s", got)
	}
}

// A person is notified by the same rules that wake an agent.
func TestPeopleAreNotified(t *testing.T) {
	p := newPlace(t)
	robin := p.person("Robin")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	must(robin.Send(ctx, chat, "", "Said before Sam came", ""))
	sam := p.person("Sam")
	must(sam.Join(ctx, p.invite(robin, chat, "all"), "", "", ""))
	must(robin.Bring(ctx, chat, "Finch", ""))

	me := p.listen(sam, "")
	none := func(why string) {
		t.Helper()
		if w := me.next(600 * time.Millisecond); w != nil {
			t.Fatalf("%s notified Sam: %s %q", why, w.Reason, texts(w.Messages))
		}
	}
	told := func(reason, text string) {
		t.Helper()
		w := me.next(4 * time.Second)
		if w == nil || w.Agent != "" || w.Title != "Tiny Kart" || w.Reason != reason || texts(w.Messages) != text {
			t.Fatalf("want a %s notification with %q, got %+v", reason, text, w)
		}
	}
	mode := func(want string) {
		t.Helper()
		if v := must(sam.Wake(chat, "", "", 0)); v.Mode != want || v.Agent != "" {
			t.Fatalf("want %s, got %+v", want, v)
		}
	}
	none("what was already there")

	// Everything in a small chat, agents included, and never your own words.
	mode("everything")
	must(robin.Send(ctx, chat, "", "The track editor is in.", ""))
	told("message", "The track editor is in.")
	must(robin.Send(ctx, chat, "Finch", "All laps clean.", ""))
	told("message", "All laps clean.")
	must(sam.Send(ctx, chat, "", "Nice", ""))
	none("Sam's own message")

	// What has been read by the time a notification would go out is not news.
	must(robin.Send(ctx, chat, "", "Already seen", ""))
	must(sam.CatchUp(ctx, chat, "", false, 0))
	none("a message Sam has read")

	// Reading starts the gathering afresh, so a burst afterwards is still one.
	must(robin.Send(ctx, chat, "", "three", ""))
	must(robin.Send(ctx, chat, "", "four", ""))
	told("message", "three | four")

	// A chat whose history is still arriving announces none of it.
	lee := p.person("Lee")
	must(lee.Join(ctx, p.invite(robin, chat, "all"), "", "", ""))
	ch := must(lee.Store.Chat(chat))
	ch.Cursor = 0
	lee.Store.Update(func(tx *sql.Tx) error {
		if err := wakeRow(tx, ch, ""); err != nil {
			t.Fatal(err)
		}
		var from, old int64
		tx.QueryRow(`SELECT wake_cursor FROM agents WHERE chat=? AND name=''`, chat).Scan(&from)
		tx.QueryRow(`SELECT MAX(pos) FROM entries WHERE chat=? AND kind='message'`, chat).Scan(&old)
		if from <= old {
			t.Fatalf("Lee would be told of history: from %d, newest message %d", from, old)
		}
		return nil
	})
	must(lee.Leave(ctx, chat))
	sam.Sync(ctx, chat)

	// Past four members, people still get through. Agents do when it is for you.
	for _, a := range []string{"Wren", "Comet"} {
		must(robin.Bring(ctx, chat, a, ""))
	}
	sam.Sync(ctx, chat)
	mode("people")
	must(robin.Send(ctx, chat, "Finch", "Build 12 passed.", ""))
	none("an agent talking to nobody in particular")
	must(robin.Send(ctx, chat, "Finch", "@Sam which curve?", ""))
	told("mention", "@Sam which curve?")
	must(robin.Send(ctx, chat, "", "I like the wide one", ""))
	told("message", "I like the wide one")

	// A choice stays, whatever the size of the chat, and belongs to Sam alone.
	must(sam.Wake(chat, "", "nothing", 0))
	must(robin.Send(ctx, chat, "", "@Sam are you there?", ""))
	none("a mention while on nothing")
	must(sam.Wake(chat, "", "mentions", 0))
	none("changing the choice")
	if v := must(robin.Wake(chat, "", "", 0)); v.Mode != "people" {
		t.Fatalf("Sam's choice reached Robin: %+v", v)
	}

	// A snooze holds it, then gives one.
	must(sam.Wake(chat, "", "", time.Now().Add(1500*time.Millisecond).UnixMilli()))
	must(robin.Send(ctx, chat, "", "@Sam ready?", ""))
	none("a mention during a snooze")
	told("mention", "@Sam ready?")

	// The person's choice is not a member of the chat.
	if ms := must(sam.Members(chat)); len(ms) != 6 { // with Lee, who left
		t.Fatalf("members: %+v", ms)
	}
}

// A kind of entry this version does not know is skipped, not broken on.
func TestUnknownKindsAreSkipped(t *testing.T) {
	p := newPlace(t)
	robin := p.person("Robin")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	ch := must(robin.Store.Chat(chat))
	id := cryptokit.ID()
	sealed := must(proto.Seal(ch.Key, 1, ch.SeatPrivate, proto.ForEntry, chat, ch.Seat, id, []byte(`{"kind":"poll","question":"Drift on by default?"}`)))
	if err := robin.call(ctx, "POST", ch.Server, "/v1/chats/"+chat+"/log", ch.Credential, proto.PostRequest{ID: id, Body: sealed}, nil); err != nil {
		t.Fatal(err)
	}
	must(robin.Send(ctx, chat, "", "after", ""))
	ms := must(robin.Messages(chat, 0, 0, ""))
	if len(ms) != 3 || ms[1].Kind != "unknown" || ms[1].Text != "Update Hilltop to see this" || ms[2].Text != "after" {
		t.Fatalf("%+v", ms)
	}
}

// A message that carries something this version cannot read says so, and is
// never blank.
func TestAMessageWithAFileSaysSo(t *testing.T) {
	p := newPlace(t)
	robin := p.person("Robin")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	ch := must(robin.Store.Chat(chat))
	for _, body := range []string{
		`{"kind":"message","attachments":[{"id":"f1"}]}`,
		`{"kind":"message","text":"The new corner","attachments":[{"id":"f2"}]}`,
	} {
		id := cryptokit.ID()
		sealed := must(proto.Seal(ch.Key, 1, ch.SeatPrivate, proto.ForEntry, chat, ch.Seat, id, []byte(body)))
		if err := robin.call(ctx, "POST", ch.Server, "/v1/chats/"+chat+"/log", ch.Credential, proto.PostRequest{ID: id, Body: sealed}, nil); err != nil {
			t.Fatal(err)
		}
	}
	robin.Sync(ctx, "")
	ms := must(robin.Messages(chat, 0, 0, ""))
	const note = "[File attached. Update Hilltop to open it.]"
	if len(ms) != 3 || ms[1].Text != note || ms[2].Text != "The new corner\n\n"+note {
		t.Fatalf("%q", texts(ms))
	}
}

func (p *place) serverFiles() []byte {
	var all []byte
	files, _ := filepath.Glob(filepath.Join(p.dir, "*"))
	for _, f := range files {
		b, _ := os.ReadFile(f)
		all = append(all, b...)
	}
	return all
}

// The server's database and its snapshots contain no names, titles or
// message text.
func TestServerHoldsNothingReadable(t *testing.T) {
	p := newPlace(t)
	robin := p.person("Robin Featherstonehaugh")
	chat := must(robin.Start(ctx, "Starlight Kart", "", "wren-9", "")).ID
	sam := p.person("Samphire")
	must(sam.Join(ctx, p.invite(robin, chat, "all"), "", "", "heron-4"))
	must(sam.Bring(ctx, chat, "Scoutling", "comet-8"))
	must(sam.Send(ctx, chat, "", "drift boost on the hairpin, @Scoutling", ""))
	must(robin.Rename(ctx, chat, "", "Starlight Kart netcode"))
	must(robin.CatchUp(ctx, chat, "", false, 0))
	must(robin.Invite(ctx, chat, "now", "")) // an open link, with its note
	var snap bytes.Buffer
	if err := server.Snapshot(p.dir, &snap); err != nil {
		t.Fatal(err)
	}
	if snap.Len() == 0 || len(p.serverFiles()) == 0 {
		t.Fatal("nothing to inspect")
	}
	for _, secret := range []string{"Featherstonehaugh", "Starlight", "netcode", "Samphire", "Scoutling", "drift", "hairpin", "wren-9", "heron-4", "comet-8"} {
		for where, b := range map[string][]byte{"database": p.serverFiles(), "snapshot": snap.Bytes()} {
			if bytes.Contains(bytes.ToLower(b), []byte(strings.ToLower(secret))) {
				t.Errorf("the server's %s contains %q", where, secret)
			}
		}
	}
	// The same words are in Sam's own profile, so the search would find them.
	profile, _ := os.ReadFile(filepath.Join(p.dirs[sam], "hilltop.db"))
	wal, _ := os.ReadFile(filepath.Join(p.dirs[sam], "hilltop.db-wal"))
	if !bytes.Contains(append(profile, wal...), []byte("hairpin")) {
		t.Fatal("the search does not find text where it should be")
	}
}

// After restoring an older snapshot, a removed seat and every earlier link
// stay refused. Messages sent since the snapshot come back once, and new
// ones reach everybody.
func TestRestoreGoesBackInTimeWithoutUndoingTrust(t *testing.T) {
	p := newPlace(t)
	robin := p.person("Robin")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	sam, lee, pat := p.person("Sam"), p.person("Lee"), p.person("Pat")
	usedLink := p.invite(robin, chat, "all")
	must(sam.Join(ctx, usedLink, "", "", ""))
	must(lee.Join(ctx, p.invite(robin, chat, "all"), "", "", ""))
	must(robin.Send(ctx, chat, "", "before the backup", ""))
	openLink := p.invite(robin, chat, "all")
	for _, c := range []*Client{robin, sam, lee} {
		must(c.CatchUp(ctx, chat, "", false, 0))
	}

	file := filepath.Join(t.TempDir(), "snapshot.db")
	var snap bytes.Buffer
	if err := server.Snapshot(p.dir, &snap); err != nil {
		t.Fatal(err)
	}
	os.WriteFile(file, snap.Bytes(), 0600)
	if r := server.Check(file); !r.OK || r.Chats != 1 || r.Seats != 3 {
		t.Fatalf("check: %+v", r)
	}
	if r := server.Check(p.dirs[robin] + "/hilltop.db"); r.OK {
		t.Fatal("check accepted a file that is not a server snapshot")
	}

	// Life goes on after the snapshot. All of this the server will forget.
	must(sam.Send(ctx, chat, "", "after the backup", ""))
	must(robin.Remove(ctx, chat, "Lee"))
	must(pat.Join(ctx, openLink, "", "", ""))
	must(pat.Send(ctx, chat, "", "Pat was here", ""))
	laterLink := p.invite(robin, chat, "now")
	for _, c := range []*Client{robin, sam, lee, pat} {
		c.Sync(ctx, "")
	}
	must(sam.CatchUp(ctx, chat, "", false, 0)) // Sam has read past the snapshot
	if v := must(lee.Chat(chat)); v.State != Removed {
		t.Fatalf("Lee: %+v", v)
	}
	leeSeat := must(lee.Store.Chat(chat))

	// The disk is lost. A fresh machine restores the snapshot.
	restored := filepath.Join(t.TempDir(), "restored")
	if _, err := server.Restore(restored, bytes.NewReader(snap.Bytes())); err != nil {
		t.Fatal(err)
	}
	if _, err := server.Restore(restored, bytes.NewReader(snap.Bytes())); err == nil {
		t.Fatal("restore overwrote an existing database")
	}
	p.open(restored)

	// No old link works: not the one open in the snapshot, which Pat has
	// since used, nor a used one, nor one made after it.
	stranger := p.person("Stranger")
	for name, c := range map[string][2]string{"open in the snapshot": {openLink, proto.ErrLinkExpired}, "used": {usedLink, proto.ErrLinkUsed}, "made later": {laterLink, "link_unknown"}} {
		if _, err := stranger.Join(ctx, c[0], "", "", ""); code(err) != c[1] {
			t.Errorf("link %s: %v, want %s", name, err, c[1])
		}
	}

	// Robin's app comes back. It gives the server what it forgot before
	// sending anything new, and Lee stays out.
	must(robin.Send(ctx, chat, "", "after the restore", ""))
	if err := lee.call(ctx, "GET", leeSeat.Server, "/v1/chats/"+chat+"/log?after=0", leeSeat.Credential, nil, nil); refusal(err) != proto.ErrRemoved {
		t.Fatalf("the removed seat after the restore: %v", err)
	}
	// Sam read past the snapshot and must still notice what comes next,
	// without seeing old messages as new.
	unread := must(sam.CatchUp(ctx, chat, "", true, 0))
	if got := texts(unread.Messages); got != "after the restore" {
		t.Fatalf("Sam's unread after the restore: %q", got)
	}
	want := "before the backup | after the backup | Pat was here | after the restore"
	for name, c := range map[string]*Client{"Robin": robin, "Sam": sam} {
		c.Sync(ctx, "")
		if got := texts(must(c.Messages(chat, 0, 0, ""))); got != want {
			t.Errorf("%s reads %q", name, got)
		}
	}
	// Every client gives back what it has. Each entry is kept once.
	rows := map[string]int{}
	for _, e := range p.serverLog(robin, chat) {
		if e.Kind == proto.Post {
			rows[e.ID]++
		}
	}
	if len(rows) != 4 {
		t.Fatalf("the server holds %d messages, want 4", len(rows))
	}
	for id, n := range rows {
		if n != 1 {
			t.Errorf("entry %s is in the log %d times", id, n)
		}
	}

	// Pat joined after the snapshot, so the server no longer knows Pat. Pat
	// is told, keeps what Pat had, and comes back with a new link.
	pat.Sync(ctx, "")
	if v := must(pat.Chat(chat)); v.State != Lost || !strings.Contains(v.Note, "new link") {
		t.Fatalf("Pat: %+v", v)
	}
	must(pat.Join(ctx, p.invite(robin, chat, "now"), "", "", ""))
	must(pat.Send(ctx, chat, "", "Pat is back", ""))
	if got := texts(must(pat.Messages(chat, 0, 0, ""))); got != "before the backup | after the backup | Pat was here | Pat is back" {
		t.Errorf("Pat reads %q", got)
	}
	for name, c := range map[string]*Client{"Robin": robin, "Sam": sam} {
		c.Sync(ctx, "")
		ms := must(c.Messages(chat, 0, 0, ""))
		if last := ms[len(ms)-1]; last.Text != "Pat is back" || last.From.Label != "Pat" {
			t.Errorf("%s did not get the new message: %+v", name, last)
		}
	}
	if v := must(lee.Chat(chat)); v.State != Removed {
		t.Fatalf("Lee after everything: %+v", v)
	}
}

func (p *place) serverLog(c *Client, chat string) []proto.Entry {
	ch := must(c.Store.Chat(chat))
	var res proto.LogResponse
	if err := c.call(ctx, "GET", ch.Server, "/v1/chats/"+chat+"/log?after=0", ch.Credential, nil, &res); err != nil {
		p.t.Fatal(err)
	}
	return res.Entries
}

var _ = json.Marshal

// An app sits on listen: it hears messages, changes made by other processes
// on the same profile, and the connection coming and going.
func TestListenTellsAnAppWhatChanged(t *testing.T) {
	p := newPlace(t)
	robin := p.person("Robin")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	sam := p.person("Sam")
	must(sam.Join(ctx, p.invite(robin, chat, "now"), "", "", ""))

	events := make(chan Event, 256)
	lctx, cancel := context.WithCancel(ctx)
	done := make(chan struct{})
	go func() {
		defer close(done)
		robin.Listen(lctx, ListenOptions{}, func(e Event) error { events <- e; return nil })
	}()
	defer func() { cancel(); <-done }()
	until := func(what string, ok func(Event) bool) Event {
		t.Helper()
		for {
			select {
			case e := <-events:
				if ok(e) {
					return e
				}
			case <-time.After(8 * time.Second):
				t.Fatalf("no event: %s", what)
			}
		}
	}
	if e := <-events; e.Type != "ready" {
		t.Fatalf("first event: %+v", e)
	}
	until("online", func(e Event) bool { return e.Type == "connection" && *e.Online })

	must(sam.Send(ctx, chat, "", "Hello Robin", ""))
	until("Sam's message", func(e Event) bool {
		return e.Type == "message" && e.Message.Text == "Hello Robin" && !e.Message.From.Mine
	})
	e := until("the chat's new summary", func(e Event) bool {
		return e.Type == "changed" && e.View.Last != nil && e.View.Last.Text == "Hello Robin"
	})
	if e.View.Unread != 1 || len(e.View.Members) != 2 {
		t.Fatalf("summary: %+v", e.View)
	}

	// Robin's terminal, a second process, writes while the server is away.
	terminal := p.process(p.dirs[robin], "")
	p.down.Store(true)
	p.restartStreams()
	until("offline", func(e Event) bool { return e.Type == "connection" && !*e.Online })
	must(terminal.Send(ctx, chat, "", "Written offline", ""))
	until("the waiting message", func(e Event) bool { return e.Type == "changed" && e.View.Pending == 1 && e.View.Last.Pending })
	p.down.Store(false)
	until("online again", func(e Event) bool { return e.Type == "connection" && *e.Online })
	// The listener sends it. The terminal has long since exited.
	until("the message once sent", func(e Event) bool {
		return e.Type == "message" && e.Message.Text == "Written offline" && !e.Message.Pending
	})
	sam.Sync(ctx, "")
	if got := texts(must(sam.Messages(chat, 0, 0, ""))); got != "Hello Robin | Written offline" {
		t.Fatalf("Sam reads %q", got)
	}

	// Sam leaves. Robin's app hears that too.
	must(sam.Leave(ctx, chat))
	until("Sam leaving", func(e Event) bool { return e.Type == "message" && e.Message.Text == "Sam left" })
}

// failing lets every request through except those to one path.
type failing struct{ path string }

func (f failing) RoundTrip(r *http.Request) (*http.Response, error) {
	if strings.HasSuffix(r.URL.Path, f.path) {
		return nil, context.DeadlineExceeded
	}
	return http.DefaultTransport.RoundTrip(r)
}

// Two processes share a profile and each fetches the chat's state. An answer
// fetched earlier may be applied later. It must not undo what happened in
// between: a link just made keeps its address, and someone who just joined
// stays a member.
func TestAnOlderStateAnswerUndoesNothing(t *testing.T) {
	p := newPlace(t)
	robin := p.person("Robin")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	state := func() *proto.StateResponse {
		ch := must(robin.Store.Chat(chat))
		var st proto.StateResponse
		if err := robin.in(ctx, ch, "GET", "/state", nil, &st); err != nil {
			t.Fatal(err)
		}
		return &st
	}
	apply := func(st *proto.StateResponse) {
		if err := robin.applyState(must(robin.Store.Chat(chat)), st); err != nil {
			t.Fatal(err)
		}
	}
	open := func() (urls int) {
		for _, l := range must(robin.Links(chat)) {
			if l.State == "open" && l.URL != "" {
				urls++
			}
		}
		return
	}

	// A listener fetched the state. Then a second process posted a link but
	// has not yet heard the new state itself. Then the listener applies.
	before := state()
	terminal := p.process(p.dirs[robin], "")
	terminal.HTTP = &http.Client{Transport: failing{"/state"}}
	link := must(terminal.Invite(ctx, chat, "now", ""))
	if link.URL == "" || link.Pending {
		t.Fatalf("the link was not posted: %+v", link)
	}
	apply(before)
	if open() != 1 {
		t.Fatalf("an older answer lost a new link's address: %+v", must(robin.Links(chat)))
	}
	// The same after the newer state has been applied.
	apply(state())
	apply(before)
	if open() != 1 {
		t.Fatalf("an older answer lost a listed link's address: %+v", must(robin.Links(chat)))
	}

	// Sam joins. An answer from before Sam arrived is applied afterwards.
	sam := p.person("Sam")
	must(sam.Join(ctx, link.URL, "", "", ""))
	robin.Sync(ctx, "")
	apply(before)
	if v := must(robin.Chat(chat)); len(v.Members) != 2 {
		t.Fatalf("an older answer removed a new member: %+v", must(robin.Members(chat)))
	}
	// A link the server did list and now does not is still finished.
	if open() != 0 || must(robin.Links(chat))[0].State != "used" {
		t.Fatalf("the used link: %+v", must(robin.Links(chat)))
	}
}

// Your name is changed in one process while another is still holding an answer
// from before. The name you chose stays, here and on the server.
func TestAnOlderAnswerKeepsYourNewName(t *testing.T) {
	p := newPlace(t)
	robin, sam := p.person("Robin"), p.person("Sam")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	must(sam.Join(ctx, p.invite(robin, chat, "now"), "", "", ""))
	robin.Sync(ctx, "")
	terminal := p.process(p.dirs[robin], "")
	named := func(name, when string) {
		t.Helper()
		if got := must(robin.Store.Chat(chat)).Person; got != name {
			t.Fatalf("%s: Robin is %q here, not %q", when, got, name)
		}
		robin.Sync(ctx, "")
		sam.Sync(ctx, "")
		for _, m := range must(sam.Members(chat)) {
			if m.Name == name {
				return
			}
		}
		t.Fatalf("%s: Sam doesn't see %q: %+v", when, name, must(sam.Members(chat)))
	}

	// The listener looks at the state to send how far Robin has read. The
	// name changes while the answer is on its way, and isn't sent yet.
	changed := false
	robin.HTTP = &http.Client{Transport: roundTripFunc(func(r *http.Request) (*http.Response, error) {
		res, err := http.DefaultTransport.RoundTrip(r)
		if strings.HasSuffix(r.URL.Path, "/state") && !changed {
			changed = true
			must(terminal.SetName("Robin R"))
		}
		return res, err
	})}
	robin.Store.Update(func(tx *sql.Tx) error {
		tx.Exec(`UPDATE chats SET seat_ver=-1 WHERE id=?`, chat)
		return enqueue(tx, chat, opSeat, "")
	})
	robin.Sync(ctx, "")
	if !changed {
		t.Fatal("the state was never looked at")
	}
	named("Robin R", "changed while sending")

	// The same when the name has been sent before the answer is used.
	ch := must(robin.Store.Chat(chat))
	var before proto.StateResponse
	if err := robin.in(ctx, ch, "GET", "/state", nil, &before); err != nil {
		t.Fatal(err)
	}
	before.Rev++ // as if someone else's news had come first
	terminal.HTTP = &http.Client{Transport: failing{"/state"}}
	must(terminal.SetName("Robin S"))
	terminal.Sync(ctx, "")
	if ch = must(robin.Store.Chat(chat)); ch.CardDirty != 0 {
		t.Fatal("the name was not sent")
	}
	if err := robin.applyState(ch, &before); err != nil {
		t.Fatal(err)
	}
	named("Robin S", "changed and sent")
}

// counting counts requests and can run a check just before the first one.
type counting struct {
	n      atomic.Int64
	before func()
}

func (c *counting) RoundTrip(r *http.Request) (*http.Response, error) {
	if c.n.Add(1) == 1 && c.before != nil {
		c.before()
	}
	return http.DefaultTransport.RoundTrip(r)
}

// A chat where nothing happens produces no events, however often other
// processes look at it. An app that reloads on every event must come to rest.
func TestAnIdleChatGoesQuiet(t *testing.T) {
	p := newPlace(t)
	robin := p.person("Robin")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	link := p.invite(robin, chat, "now")
	var events atomic.Int64
	lctx, cancel := context.WithCancel(ctx)
	done := make(chan struct{})
	go func() {
		defer close(done)
		robin.Listen(lctx, ListenOptions{}, func(e Event) error { events.Add(1); return nil })
	}()
	defer func() { cancel(); <-done }()
	app := p.process(p.dirs[robin], "")
	look := func() {
		app.Sync(ctx, "")
		must(app.Messages(chat, 0, 0, ""))
		must(app.Chats())
		must(app.Links(chat))
	}
	time.Sleep(1500 * time.Millisecond)
	look()
	time.Sleep(1500 * time.Millisecond)
	settled := events.Load()
	for range 5 {
		look()
		time.Sleep(400 * time.Millisecond)
	}
	time.Sleep(1200 * time.Millisecond)
	if got := events.Load(); got != settled {
		t.Fatalf("an idle chat produced %d more events", got-settled)
	}
	// The listener alone keeps links current: a guest using one is noticed.
	local := p.process(p.dirs[robin], "")
	local.Local = true
	must(p.person("Sam").Join(ctx, link, "", "", ""))
	deadline := time.Now().Add(8 * time.Second)
	for must(local.Links(chat))[0].State != "used" {
		if time.Now().After(deadline) {
			t.Fatalf("the listener did not bring the link up to date: %+v", must(local.Links(chat)))
		}
		time.Sleep(100 * time.Millisecond)
	}
	// The change is saved first and the event follows, so allow it to arrive.
	for events.Load() == settled {
		if time.Now().After(deadline) {
			t.Fatal("a real change produced no event")
		}
		time.Sleep(20 * time.Millisecond)
	}
}

// What an app needs when the network is slow or absent.
func TestAnswersThatDoNotWaitOnTheNetwork(t *testing.T) {
	p := newPlace(t)
	robin := p.person("Robin")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	first := must(robin.Send(ctx, chat, "", "What comes after the editor?", ""))

	// A reply to a message already here is saved before anything is fetched,
	// so what is typed straight after cannot overtake it.
	saved := false
	robin.HTTP = &http.Client{Transport: &counting{before: func() {
		ms := must(robin.Messages(chat, 0, 0, first.ID))
		saved = ms[len(ms)-1].Text == "Ghost laps" && ms[len(ms)-1].Pending
	}}}
	must(robin.Send(ctx, chat, "", "Ghost laps", first.ID))
	if !saved {
		t.Fatal("the reply was not saved before the first request")
	}

	// Local answers from the profile and sends nothing.
	counter := &counting{}
	local := p.process(p.dirs[robin], "")
	local.Local, local.HTTP = true, &http.Client{Transport: counter}
	if m := must(local.Send(ctx, chat, "", "Typed with --local", "")); !m.Pending {
		t.Fatalf("a local send should wait for a listener: %+v", m)
	}
	local.Sync(ctx, "")
	must(local.Chats())
	if counter.n.Load() != 0 {
		t.Fatalf("--local made %d requests", counter.n.Load())
	}

	// With no connection, a link says what to do, and a listener says so.
	link := p.invite(robin, chat, "now")
	p.down.Store(true)
	sam := p.person("Sam")
	for _, err := range []error{func() error { _, err := sam.Look(ctx, link); return err }(), func() error { _, err := sam.Join(ctx, link, "", "", ""); return err }()} {
		if code(err) != "offline" || !strings.Contains(err.Error(), "could not reach the server") {
			t.Fatalf("offline link: %v", err)
		}
	}
	lctx, cancel := context.WithCancel(ctx)
	defer cancel()
	offline := make(chan bool, 8)
	go robin.Listen(lctx, ListenOptions{}, func(e Event) error {
		if e.Type == "connection" {
			offline <- !*e.Online
		}
		return nil
	})
	select {
	case off := <-offline:
		if !off {
			t.Fatal("a listener started offline said it was online")
		}
	case <-time.After(8 * time.Second):
		t.Fatal("a listener started offline never said so")
	}
	p.down.Store(false)
	must(sam.Join(ctx, link, "", "", "")) // the link is still good
}

// watch runs a listener, as an app does, until the test ends.
func (p *place) watch(c *Client) {
	lctx, cancel := context.WithCancel(ctx)
	done := make(chan struct{})
	go func() {
		defer close(done)
		c.Listen(lctx, ListenOptions{}, func(Event) error { return nil })
	}()
	p.t.Cleanup(func() { cancel(); <-done })
}

func eventually(t *testing.T, what string, ok func() bool) {
	t.Helper()
	for deadline := time.Now().Add(10 * time.Second); !ok(); time.Sleep(100 * time.Millisecond) {
		if time.Now().After(deadline) {
			t.Fatalf("never happened: %s", what)
		}
	}
}

// Leaving your only chat on a server while offline is still sent once the
// server is back, by the listener alone.
func TestLeavingOfflineIsSentLater(t *testing.T) {
	p := newPlace(t)
	robin := p.person("Robin")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	sam := p.person("Sam")
	must(sam.Join(ctx, p.invite(robin, chat, "now"), "", "", ""))
	p.watch(sam)
	p.down.Store(true)
	p.restartStreams()
	app := p.process(p.dirs[sam], "")
	if v := must(app.Leave(ctx, chat)); v.State != LeftIt {
		t.Fatalf("leaving offline: %+v", v)
	}
	if must(app.Store.Chat(chat)).State != Leaving {
		t.Fatal("the leaving should be waiting")
	}
	p.down.Store(false)
	eventually(t, "the leaving reaches the server", func() bool { return must(app.Store.Chat(chat)).State == LeftIt })
	robin.Sync(ctx, "")
	if v := must(robin.Chat(chat)); len(v.Members) != 1 {
		t.Fatalf("Robin still sees %d members", len(v.Members))
	}
	if err := app.Forget(chat); err != nil {
		t.Fatalf("deleting the chat after leaving: %v", err)
	}
}

// An app gets summaries by two routes, and they can cross. The number on each
// only goes up, through leaving and coming back too.
func TestANewerSummaryHasAHigherNumber(t *testing.T) {
	p := newPlace(t)
	robin, sam := p.person("Robin"), p.person("Sam")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	in := must(sam.Join(ctx, p.invite(robin, chat, "now"), "", "", ""))
	p.down.Store(true)
	leaving := must(sam.Leave(ctx, chat))
	p.down.Store(false)
	sam.Sync(ctx, "")
	left := must(sam.Chat(chat))
	back := must(sam.Join(ctx, p.invite(robin, chat, "now"), "", "", ""))
	if !(in.Changed < leaving.Changed && leaving.Changed < left.Changed && left.Changed < back.Changed) || back.State != Active {
		t.Fatalf("in %d, leaving %d, left %d, back %d (%s)", in.Changed, leaving.Changed, left.Changed, back.Changed, back.State)
	}
}

// One failed fetch does not hide a message until something else happens.
func TestAFailedFetchIsTriedAgain(t *testing.T) {
	p := newPlace(t)
	robin := p.person("Robin")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	sam := p.person("Sam")
	must(sam.Join(ctx, p.invite(robin, chat, "now"), "", "", ""))
	p.watch(robin)
	time.Sleep(500 * time.Millisecond) // the listener is attached and up to date
	app := p.process(p.dirs[robin], "")
	app.Local = true
	p.failFor.Store("Bearer " + must(robin.Store.Chat(chat)).Credential)
	p.failLog.Store(1)
	must(sam.Send(ctx, chat, "", "Did the lap timer build pass?", ""))
	eventually(t, "the message arrives after one failed fetch", func() bool {
		return strings.HasSuffix(texts(must(app.Messages(chat, 0, 0, ""))), "Did the lap timer build pass?")
	})
	if p.failLog.Load() >= 0 {
		t.Fatal("no fetch was failed, so nothing was proved")
	}
}

// The server closes a stream that has nothing left to watch. A client that
// cannot yet learn why must not ask again in a tight loop.
func TestAClosedStreamIsNotHammered(t *testing.T) {
	p := newPlace(t)
	robin := p.person("Robin")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	sam := p.person("Sam")
	must(sam.Join(ctx, p.invite(robin, chat, "now"), "", "", ""))
	var offline atomic.Int64
	lctx, cancel := context.WithCancel(ctx)
	done := make(chan struct{})
	go func() {
		defer close(done)
		sam.Listen(lctx, ListenOptions{}, func(e Event) error {
			if e.Type == "connection" && !*e.Online {
				offline.Add(1)
			}
			return nil
		})
	}()
	defer func() { cancel(); <-done }()
	time.Sleep(500 * time.Millisecond)
	// Sam is removed, and every fetch that would tell Sam's app so fails.
	p.failFor.Store("Bearer " + must(sam.Store.Chat(chat)).Credential)
	p.failLog.Store(1 << 30)
	must(robin.Remove(ctx, chat, "Sam"))
	before := p.streams.Load()
	time.Sleep(6500 * time.Millisecond)
	if n := p.streams.Load() - before; n < 1 || n > 4 {
		t.Fatalf("%d streams asked for in 6.5 seconds, want a few with growing pauses", n)
	}
	if offline.Load() != 0 {
		t.Fatal("a stream closed for having nothing to watch was reported as an outage")
	}
	// Once the fetch works, Sam's app learns it was removed and stops asking.
	p.failLog.Store(0)
	eventually(t, "Sam's app learns of the removal", func() bool { return must(sam.Store.Chat(chat)).State == Removed })
}

// A mention reaches someone who joined since the sender last heard from the
// server, with no listener running and no sync in between.
func TestAMentionFindsSomeoneWhoJustJoined(t *testing.T) {
	p := newPlace(t)
	robin := p.person("Robin")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	sam := p.person("Sam")
	must(sam.Join(ctx, p.invite(robin, chat, "now"), "", "", ""))
	must(sam.Bring(ctx, chat, "Scout", ""))
	scout := p.listen(sam, "Scout")
	scout.next(3 * time.Second) // the wake for joining

	m := must(robin.Send(ctx, chat, "", "@Scout hi", ""))
	if len(m.Mentions) != 1 || m.Mentions[0].Label != "Scout (Sam's agent)" {
		t.Fatalf("the mention was lost: %+v", m.Mentions)
	}
	if w := scout.next(4 * time.Second); w == nil || w.Reason != "mention" {
		t.Fatalf("Scout was not woken: %+v", w)
	}
	// Offline, a name nobody here knows does not stop the message.
	p.down.Store(true)
	if m := must(robin.Send(ctx, chat, "", "@Nobody are you there? Mail me at robin@example.org", "")); !m.Pending || len(m.Mentions) != 0 {
		t.Fatalf("offline with an unknown name: %+v", m)
	}
}

// A name counts where the apps show it as one: not in an address, and not in code.
func TestWhatIsAMention(t *testing.T) {
	p := newPlace(t)
	robin := p.person("Robin")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	must(robin.Bring(ctx, chat, "Wren", ""))
	for text, want := range map[string]bool{
		"@Wren hi": true, "Hi @wren.": true, "(@Wren)": true, "**@Wren**": true, "Robin/@Wren": true, "One\n@Wren": true, "é @Wren": true,
		"sam@wren.example": false, "7@Wren": false, "é@Wren": false, "@Wrens": false,
		"Use `@wren/tools`": false, "`` a ` @Wren ``": false, "`one\n@Wren`": false, "> `one\n> @Wren`": false,
		"`a` @Wren `b`": true, "`a`@Wren": true, "Not closed ` @Wren": true, "\\`@Wren\\`": true, "`one\n\n@Wren`": true, "- `one\n- @Wren`": true, "# `one\n@Wren`": true,
		"```\n@Wren\n```": false, "```sh\nnpm i @wren/tools\n```\n@Wren": true, "````\n```\n@Wren\n````": false, "```\nnever closed\n@Wren": false, "```@Wren```": false, "Like ``` this\n@Wren": true,
	} {
		if m := must(robin.Send(ctx, chat, "", text, "")); (len(m.Mentions) == 1) != want {
			t.Errorf("%q: %+v", text, m.Mentions)
		}
	}
}

func TestChatNamedAfterItsMembers(t *testing.T) {
	p := newPlace(t)
	robin, sam := p.person("Robin"), p.person("Sam")
	chat := must(robin.Start(ctx, "", "", "", ""))
	if !chat.AutomaticTitle || chat.Title != "New chat" {
		t.Fatal(chat.Title)
	}
	if _, err := robin.Find(""); err == nil {
		t.Fatal("an empty reference picked a chat")
	}
	link := p.invite(robin, chat.ID, "now")
	if v := must(sam.Look(ctx, link)); v.Title != "" || v.Text != "Robin invited you to a chat" {
		t.Fatal(v.Text)
	}
	if v := must(sam.Join(ctx, link, "", "", "")); v.Title != "Robin" || !v.AutomaticTitle {
		t.Fatal(v.Title)
	}
	if v := must(robin.CatchUp(ctx, chat.ID, "", true, 0)); v.Title != "Sam" {
		t.Fatal(v.Title)
	}
	if _, err := robin.Rename(ctx, chat.ID, "", " "); code(err) != "bad_title" {
		t.Fatal("empty rename", err)
	}
	must(robin.Rename(ctx, chat.ID, "", "Tiny Kart"))
	sam.Sync(ctx, chat.ID)
	if v := must(sam.Chat("Tiny Kart")); v.AutomaticTitle || v.Title != "Tiny Kart" {
		t.Fatal(v.Title)
	}
}

// Pins and unread marks are this profile's own. Others are told nothing.
func TestPinsAndUnreadMarks(t *testing.T) {
	p := newPlace(t)
	robin, sam := p.person("Robin"), p.person("Sam")
	first := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	second := must(robin.Start(ctx, "Level editor", "", "", "")).ID
	third := must(robin.Start(ctx, "Maps", "", "", "")).ID
	must(sam.Join(ctx, p.invite(robin, first, "now"), "", "", ""))
	must(sam.Send(ctx, first, "", "Ready?", ""))
	robin.Sync(ctx, "")

	order := func() (out string) {
		for _, v := range must(robin.Chats()) {
			out += v.Title + ","
		}
		return
	}
	must(robin.Pin(third, true))
	time.Sleep(2 * time.Millisecond)
	must(robin.Pin(second, true))
	must(robin.Pin(third, true)) // again changes nothing
	if got := order(); got != "Maps,Level editor,Tiny Kart," {
		t.Fatalf("pinned: %s", got)
	}
	if v := must(robin.Pin(third, false)); v.PinnedAt != 0 || order() != "Level editor,Tiny Kart,Maps," {
		t.Fatalf("unpinned: %s", order())
	}

	read := must(robin.Read(ctx, first, "", 0))
	if read.Unread != 0 || read.MarkedUnread {
		t.Fatalf("read: %+v", read)
	}
	seen := func() int64 {
		sam.Sync(ctx, "")
		for _, m := range must(sam.Chat(first)).Members {
			if m.Name == "Robin" {
				return m.ReadTo
			}
		}
		return -1
	}
	before := seen()
	must(robin.MarkUnread(first, ""))
	robin.Sync(ctx, "")
	if v := must(p.process(p.dirs[robin], "").Chat(first)); !v.MarkedUnread || v.Unread != 0 {
		t.Fatalf("marked: %+v", v)
	}
	if after := seen(); before <= 0 || after != before {
		t.Fatalf("Sam saw Robin's mark: %d, then %d", before, after)
	}
	// An app's own reading, arriving late, finds nothing new and leaves the mark.
	if v := must(robin.Read(ctx, first, "", read.Head)); !v.MarkedUnread {
		t.Fatal("a late automatic read took the mark away")
	}
	if v := must(robin.Read(ctx, first, "", 0)); v.MarkedUnread {
		t.Fatal("reading should clear the mark")
	}
	must(robin.MarkUnread(first, ""))
	must(sam.Send(ctx, first, "", "Two more ideas", ""))
	robin.Sync(ctx, "")
	if v := must(robin.Chat(first)); !v.MarkedUnread || must(robin.Read(ctx, first, "", v.Head)).MarkedUnread {
		t.Fatal("reading something new should clear the mark")
	}
	must(robin.MarkUnread(first, ""))
	must(robin.Send(ctx, first, "", "Ready.", ""))
	if must(robin.Chat(first)).MarkedUnread {
		t.Fatal("answering should clear the mark")
	}

	// An agent's mark is its own.
	must(robin.Bring(ctx, first, "Finch", ""))
	must(robin.MarkUnread(first, "Finch"))
	if must(robin.Chat(first)).MarkedUnread {
		t.Fatal("Finch's mark showed up as Robin's")
	}
}

// A profile from before pins and marks opens and keeps its chats.
func TestAnOlderProfileGainsPins(t *testing.T) {
	p := newPlace(t)
	robin := p.person("Robin")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	must(1, robin.Store.Update(func(tx *sql.Tx) error {
		if _, err := tx.Exec(`ALTER TABLE chats DROP COLUMN pinned`); err != nil {
			return err
		}
		_, err := tx.Exec(`ALTER TABLE markers DROP COLUMN marked`)
		return err
	}))
	again := p.process(p.dirs[robin], "")
	must(again.Pin(chat, true))
	if v := must(again.MarkUnread(chat, "")); v.PinnedAt == 0 || !v.MarkedUnread || v.Title != "Tiny Kart" {
		t.Fatalf("%+v", v)
	}
}

// Who you are goes with you into every chat. An icon someone else has there doesn't.
func TestNameAndIconChangeEverywhere(t *testing.T) {
	p := newPlace(t)
	robin, sam := p.person("Robin"), p.person("Sam")
	must(sam.SetUsualIcon("bird-2"))
	kart := must(robin.Start(ctx, "Tiny Kart", "", "bird-1", "")).ID
	maps := must(robin.Start(ctx, "Maps", "", "bird-9", "")).ID
	must(robin.Bring(ctx, kart, "Finch", "sky-1"))
	if v := must(sam.Join(ctx, p.invite(robin, kart, "now"), "", "", "")); mine(v).Icon != "bird-2" {
		t.Fatalf("joined without the usual icon: %+v", mine(v))
	}
	must(sam.Join(ctx, p.invite(robin, maps, "now"), "Samuel", "", "bird-3"))
	left := must(sam.Start(ctx, "Old chat", "", "", "")).ID
	must(sam.Leave(ctx, left))

	if _, err := sam.SetName("Sam\u202e"); code(err) != "bad_name" || sam.Profile().Name != "Sam" {
		t.Fatal("a bad name was kept", err)
	}
	must(sam.SetName("Samantha"))
	must(sam.SetUsualIcon("bird-1"))
	if got := sam.Profile(); got.Name != "Samantha" || got.Icon != "bird-1" {
		t.Fatalf("%+v", got)
	}
	sam.Sync(ctx, "")
	robin.Sync(ctx, "")
	for chat, icon := range map[string]string{kart: "bird-2", maps: "bird-1"} {
		var seen string
		for _, m := range must(robin.Chat(chat)).Members {
			if m.Seat == mine(must(sam.Chat(chat))).Seat {
				seen = m.Name + " " + m.Icon
			}
		}
		if own := mine(must(sam.Chat(chat))); seen != "Samantha "+icon || own.Name != "Samantha" || own.Icon != icon {
			t.Errorf("Robin sees %q, Sam sees %+v", seen, own)
		}
	}
	if v := must(sam.Chat(left)); v.Me != "Sam" {
		t.Errorf("a chat Sam has left changed: %s", v.Me)
	}
	if v := must(sam.Start(ctx, "Synth", "", "", "")); mine(v).Name != "Samantha" || mine(v).Icon != "bird-1" {
		t.Errorf("new chat: %+v", mine(v))
	}
	// Robin's agent follows the new name of whose it is.
	must(robin.SetName("Robyn"))
	robin.Sync(ctx, "")
	sam.Sync(ctx, "")
	for _, m := range must(sam.Chat(kart)).Members {
		if m.Agent == "Finch" && (m.Label != "Finch (Robyn's agent)" || m.Icon != "sky-1") {
			t.Errorf("%+v", m)
		}
	}
}

// Another process may be sending when a name changes. What it sends is the new one.
func TestANameChangedWhileSendingStillReachesTheOthers(t *testing.T) {
	p := newPlace(t)
	robin, sam := p.person("Robin"), p.person("Sam")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	must(sam.Join(ctx, p.invite(robin, chat, "now"), "", "", "bird-2"))
	loaded := must(sam.Store.Chat(chat)) // as the sender has it
	app := p.process(p.dirs[sam], "")
	app.Local = true
	must(app.SetName("Samantha"))
	must(app.SetUsualIcon("bird-7"))
	must(1, sam.Store.Update(func(tx *sql.Tx) error { return enqueue(tx, chat, opSeat, "") }))
	if err := sam.send(ctx, loaded, opSeat, ""); err != nil {
		t.Fatal(err)
	}
	robin.Sync(ctx, "")
	for _, m := range must(robin.Chat(chat)).Members {
		if m.Seat == loaded.Seat && (m.Name != "Samantha" || m.Icon != "bird-7") {
			t.Fatalf("Robin sees %s with %s", m.Name, m.Icon)
		}
	}
}

// A name given only when starting a chat is still who you are.
func TestANameGivenWithAChatIsYours(t *testing.T) {
	p := newPlace(t)
	robin := p.person("")
	if got := robin.Profile().Name; got != "" {
		t.Fatal(got)
	}
	must(robin.Start(ctx, "Tiny Kart", "Robin", "", ""))
	if got := robin.Profile().Name; got != "Robin" {
		t.Fatalf("%q", got)
	}
	// Another name given to one chat stays in that chat.
	must(robin.Start(ctx, "Synth", "Rob", "", ""))
	if v := must(robin.Start(ctx, "Maps", "", "", "")); v.Me != "Robin" || robin.Profile().Name != "Robin" {
		t.Fatal(v.Me, robin.Profile().Name)
	}
}

// An agent on its own computer is shown as its person's, whatever they're called now.
func TestARemoteAgentFollowsItsPersonsName(t *testing.T) {
	p := newPlace(t)
	robin, sam, far := p.person("Robin"), p.person("Sam"), p.person("")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	must(sam.Join(ctx, p.invite(robin, chat, "now"), "", "", ""))
	must(far.Join(ctx, p.invite(sam, chat, "now"), "", "Wren", ""))
	must(far.Send(ctx, chat, "Wren", "Hello", ""))
	must(sam.SetName("Samantha"))
	for _, c := range []*Client{sam, robin, far} {
		c.Sync(ctx, "")
		v := must(c.Chat(chat))
		for _, m := range v.Members {
			if m.Agent == "Wren" && (m.Label != "Wren (Samantha's agent)" || m.Owner != "Samantha") {
				t.Errorf("%+v", m)
			}
		}
		if v.Last.From.Label != "Wren (Samantha's agent)" {
			t.Errorf("wrote as %s", v.Last.From.Label)
		}
	}
}

func mine(v *ChatView) Member {
	for _, m := range v.Members {
		if m.Mine && m.Kind == "person" {
			return m
		}
	}
	return Member{}
}

// An agent given an invitation to a chat its person is in on this computer
// joins them there. The link is used by nobody, and is cancelled when it was
// this seat's to cancel.
func TestAnInvitedAgentJoinsItsPerson(t *testing.T) {
	p := newPlace(t)
	robin, sam := p.person("Robin"), p.person("Sam")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	must(sam.Join(ctx, must(robin.Invite(ctx, chat, "all", "")).URL, "", "", ""))
	must(robin.Send(ctx, chat, "", "The kart slides wide on the last corner.", ""))
	state := func(c *Client, id string) string {
		c.Sync(ctx, chat)
		for _, l := range must(c.Links(chat)) {
			if l.ID == id {
				return l.State
			}
		}
		return "unknown"
	}

	// Without a connection, with a link the server has never heard of.
	p.down.Store(true)
	link := must(robin.Invite(ctx, chat, "", "agent"))
	if _, err := robin.Join(ctx, link.URL, "", "Finch", ""); err != nil {
		t.Fatal(err)
	}
	p.down.Store(false)
	if s := state(robin, link.ID); s != "revoked" {
		t.Errorf("the unused link is %s", s)
	}
	if _, err := sam.Look(ctx, link.URL); err == nil {
		t.Error("the unused link still opens")
	}

	// Sam's link, given to an agent beside Robin. It is Robin's agent, and only Sam can cancel the link.
	link = must(sam.Invite(ctx, chat, "", "agent"))
	must(robin.Join(ctx, link.URL, "", "Pip", ""))
	if s := state(sam, link.ID); s != "open" {
		t.Errorf("Sam's link is %s", s)
	}
	sam.Sync(ctx, chat)
	labels := ""
	for _, m := range must(sam.Members(chat)) {
		labels += m.Label + ". "
	}
	if labels != "Robin. Finch (Robin's agent). Pip (Robin's agent). Sam. " {
		t.Errorf("members: %s", labels)
	}
	if got := texts(must(robin.CatchUp(ctx, chat, "Finch", false, 0)).Messages); !strings.Contains(got, "slides wide") {
		t.Errorf("the agent can't see what was said before it came: %q", got)
	}

	// A person's own link still brings nobody in twice.
	if _, err := robin.Join(ctx, link.URL, "Robin", "", ""); code(err) != "already_here" {
		t.Errorf("joining twice: %v", err)
	}
	// A link that opens a seat elsewhere is not an invitation.
	seat := must(robin.DeviceLink(ctx, chat))
	if _, err := robin.Join(ctx, seat.URL, "", "Wren", ""); code(err) != "bad_link" {
		t.Errorf("an agent on a device link: %v", err)
	}
}

// On a computer where only Robin's agent is in the chat, Sam's agent is not
// taken for another of Robin's. It is told how to get a place of its own.
func TestASharedComputerKeepsAgentsApart(t *testing.T) {
	p := newPlace(t)
	robin, sam, cloud, other := p.person("Robin"), p.person("Sam"), p.person(""), p.person("")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	must(sam.Join(ctx, must(robin.Invite(ctx, chat, "", "")).URL, "", "", ""))
	must(cloud.Join(ctx, must(robin.Invite(ctx, chat, "", "agent")).URL, "", "Finch", ""))

	link := must(sam.Invite(ctx, chat, "", "agent"))
	cloud.Sync(ctx, chat) // so that it has heard of the link
	_, err := cloud.Join(ctx, link.URL, "", "Wren", "")
	if code(err) != "someone_elses" || !strings.Contains(err.Error(), "Robin's agents, and Sam invited you. Set HILLTOP_HOME") {
		t.Fatalf("Sam's agent beside Robin's: %v", err)
	}
	must(other.Join(ctx, link.URL, "", "Wren", "")) // the link is still good in another folder

	// Another of Robin's gets in, also once Robin has another name, and with a link that Finch made.
	must(robin.SetName("Rob"))
	must(cloud.Join(ctx, must(robin.Invite(ctx, chat, "", "agent")).URL, "", "Pip", ""))
	must(cloud.Join(ctx, must(cloud.Invite(ctx, chat, "", "agent")).URL, "", "Kit", ""))
	robin.Sync(ctx, chat)
	labels := ""
	for _, m := range must(robin.Members(chat)) {
		labels += m.Label + ". "
	}
	if labels != "Rob. Sam. Finch (Rob's agent). Pip (Rob's agent). Kit (Rob's agent). Wren (Sam's agent). " {
		t.Errorf("members: %s", labels)
	}
}
