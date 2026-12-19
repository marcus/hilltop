package client

// People update at different times, and so do servers. Whatever meets whatever,
// nobody loses anything and nobody notices.

import (
	"bytes"
	"context"
	"database/sql"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/meet/proto"
	"github.com/marcus/hilltop/internal/meet/server"
)

// beforeSets answers as a server from before sets does.
func beforeSets(next http.Handler) http.Handler {
	known := func(credential string) string {
		if len(credential) != 64 {
			return cryptokit.Token() // nobody's
		}
		return credential
	}
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch {
		case r.URL.Path == "/v1/health":
			w.Header().Set(proto.EpochHeader, "")
			next.ServeHTTP(&without{ResponseWriter: w, field: "sets"}, r)
			return
		case strings.HasPrefix(r.URL.Path, "/v1/sets/") || strings.HasSuffix(r.URL.Path, "/set"):
			http.NotFound(w, r)
			return
		case r.URL.Path == "/v1/stream":
			var req proto.StreamRequest
			json.NewDecoder(r.Body).Decode(&req)
			for i := range req.Chats {
				req.Chats[i].Credential = known(req.Chats[i].Credential)
			}
			b, _ := json.Marshal(req)
			r.Body = io.NopCloser(bytes.NewReader(b))
		case r.Header.Get("Authorization") != "":
			r.Header.Set("Authorization", "Bearer "+known(strings.TrimPrefix(r.Header.Get("Authorization"), "Bearer ")))
		}
		next.ServeHTTP(w, r)
	})
}

// without leaves a field out of an answer.
type without struct {
	http.ResponseWriter
	field string
}

func (w *without) Write(b []byte) (int, error) {
	var m map[string]any
	json.Unmarshal(b, &m)
	delete(m, w.field)
	out, _ := json.Marshal(m)
	_, err := w.ResponseWriter.Write(out)
	return len(b), err
}

// midway answers as two versions of a server do behind one address, while it is
// being updated: the new one says what it can do, and the old one does the rest.
func (p *place) midway() {
	newer := p.s.Handler()
	older := beforeSets(newer)
	h := http.Handler(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/v1/health" {
			newer.ServeHTTP(w, r)
			return
		}
		older.ServeHTTP(w, r)
	}))
	p.handler.Store(&h)
}

// older puts the server back to a version from before sets, or forward again.
// What a newer one wrote down about a seat, the older one doesn't read.
func (p *place) older(yes bool) {
	h := p.s.Handler()
	if yes {
		p.change(`UPDATE seats SET owner=''`)
		h = beforeSets(h)
	}
	p.handler.Store(&h)
	p.restartStreams()
	// A request on a connection that was just cut fails, and that says nothing about sets.
	for c := range p.dirs {
		c.HTTP.CloseIdleConnections()
	}
}

func (p *place) inside(fn func(*sql.DB)) {
	p.t.Helper()
	db, err := sql.Open("sqlite", "file:"+filepath.Join(p.dir, "server.db")+"?_pragma=busy_timeout(10000)")
	if err != nil {
		p.t.Fatal(err)
	}
	defer db.Close()
	fn(db)
}

func (p *place) change(q string) {
	p.t.Helper()
	p.inside(func(db *sql.DB) {
		if _, err := db.Exec(q); err != nil {
			p.t.Fatal(err)
		}
	})
}

// loose counts the seats that still belong to no set.
func (p *place) loose() (n int) {
	p.t.Helper()
	p.inside(func(db *sql.DB) {
		if err := db.QueryRow(`SELECT COUNT(*) FROM seats WHERE owner='' AND state='in'`).Scan(&n); err != nil {
			p.t.Fatal(err)
		}
	})
	return
}

// still checks that a chat goes on for everyone in it.
func (p *place) still(chat, words string, all ...*Client) {
	p.t.Helper()
	for i, c := range all {
		if m, err := c.Send(ctx, chat, "", words+string(rune('a'+i)), ""); err != nil || m.Pending {
			p.t.Fatalf("%s%c doesn't go out: %+v %v", words, 'a'+i, m, err)
		}
	}
	for i, c := range all {
		if c.Sync(ctx, chat) {
			p.t.Errorf("%d is offline", i)
		}
		got := texts(must(c.Messages(chat, 0, 0, "")))
		for j := range all {
			if n := strings.Count(got, words+string(rune('a'+j))); n != 1 {
				p.t.Errorf("%d has %s%c %d times", i, words, 'a'+j, n)
			}
		}
	}
}

// copyOf copies a profile's folder, as a backup or a move to a new Mac does.
func (p *place) copyOf(c *Client) string {
	p.t.Helper()
	to := filepath.Join(p.t.TempDir(), "copy")
	if err := os.CopyFS(to, os.DirFS(p.dirs[c])); err != nil {
		p.t.Fatal(err)
	}
	os.Chmod(to, 0700)
	return to
}

// asBefore makes a profile what an older version leaves behind.
func (p *place) asBefore(c *Client) {
	p.t.Helper()
	must(1, c.Store.Update(func(tx *sql.Tx) error {
		for _, q := range []string{`ALTER TABLE chats DROP COLUMN token`, `DELETE FROM config WHERE key='set'`} {
			if _, err := tx.Exec(q); err != nil {
				return err
			}
		}
		return nil
	}))
}

// The server is older than the apps at first. It is updated, put back and
// updated again, with the apps open all along.
func TestAServerGoesForwardAndBack(t *testing.T) {
	p := newPlace(t)
	p.older(true)
	robin, sam := p.person("Robin"), p.person("Sam")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	must(sam.Join(ctx, p.invite(robin, chat, "all"), "", "", ""))
	idle := must(robin.Start(ctx, "Nothing happens here", "", "", "")).ID
	p.still(chat, "older ", robin, sam)
	p.watch(robin)
	p.watch(sam)
	app := p.process(p.dirs[robin], "")
	for _, step := range []struct {
		words string
		older bool
	}{{"updated ", false}, {"put back ", true}, {"updated again ", false}} {
		p.older(step.older)
		if !step.older {
			eventually(t, "every seat belongs to a set, also where nothing happens", func() bool { return p.loose() == 0 })
		}
		eventually(t, "the server answers", func() bool { return !robin.Sync(ctx, "") && !sam.Sync(ctx, "") })
		p.still(chat, step.words, robin, sam, app)
		for _, id := range []string{chat, idle} {
			if v := must(robin.Chat(id)); v.State != Active {
				t.Fatalf("after it was %s%s is %s", step.words, v.Title, v.State)
			}
		}
	}
}

// Nobody sees a chat change hands: no message, no news, no moment offline.
func TestNobodyNoticesAChatChangingHands(t *testing.T) {
	p := newPlace(t)
	p.older(true)
	robin, sam := p.person("Robin"), p.person("Sam")
	var ids []string
	for _, title := range []string{"One", "Two", "Three"} {
		id := must(robin.Start(ctx, title, "", "", "")).ID
		must(sam.Join(ctx, p.invite(robin, id, "all"), "", "", ""))
		ids = append(ids, id)
	}
	robin.Sync(ctx, "")
	p.older(false)
	var events, offline atomic.Int64
	lctx, cancel := context.WithCancel(ctx)
	done := make(chan struct{})
	for _, c := range []*Client{robin, sam} {
		go func() {
			defer func() { done <- struct{}{} }()
			c.Listen(lctx, ListenOptions{}, func(e Event) error {
				switch {
				case e.Type == "connection" && !*e.Online:
					offline.Add(1)
				case e.Type == "message" || e.Type == "changed":
					events.Add(1)
				}
				return nil
			})
		}()
	}
	defer func() { cancel(); <-done; <-done }()
	eventually(t, "every seat belongs to a set", func() bool { return p.loose() == 0 })
	time.Sleep(1500 * time.Millisecond)
	if events.Load() != 0 || offline.Load() != 0 {
		t.Errorf("%d events, offline %d times", events.Load(), offline.Load())
	}
	// And the streams are the ones that will say what comes next.
	must(p.process(p.dirs[sam], "").Send(ctx, ids[2], "", "hi", ""))
	eventually(t, "Robin's app hears it", func() bool { return strings.Contains(texts(must(robin.Messages(ids[2], 0, 0, ""))), "hi") })
}

// The server took the seat into the set and the answer was lost. Or another
// process is doing it, and this one still holds the credential.
func TestAChatChangesHandsOnce(t *testing.T) {
	p := newPlace(t)
	p.older(true)
	robin := p.person("Robin")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	sent := must(robin.SendFiles(ctx, chat, "", "the laps", "", []string{p.file("laps.csv", []byte("lap,seconds"))}))
	file := robin.carried(chat, sent.ID)[0]
	before, fetching := must(robin.Store.Chat(chat)), must(robin.Store.Chat(chat))
	p.older(false)

	other := p.process(p.dirs[robin], "")
	other.HTTP = &http.Client{Timeout: 5 * time.Second, Transport: &dropOnce{path: "/set"}}
	p.still(chat, "lost answer ", other)
	if p.loose() != 0 {
		t.Error("the seat belongs to no set")
	}
	var st proto.StateResponse
	if err := robin.in(ctx, before, "GET", "/state", nil, &st); err != nil || st.Seat != before.Seat {
		t.Errorf("a process that was under way gets %v", err)
	}
	if _, err := robin.pieceOnce(ctx, fetching, "GET", file.ID, 0, nil, func(int64) {}); err != nil {
		t.Errorf("a file that was on its way gets %v", err)
	}
	p.still(chat, "both ", robin, other)

	// And it goes back once, to what the seat had at first.
	a, b := must(robin.Store.Chat(chat)), must(robin.Store.Chat(chat))
	if a.Token != before.Token || a.Token == a.Credential {
		t.Fatalf("the profile keeps %q for %q", a.Token, before.Token)
	}
	p.older(true)
	for _, ch := range []*chatRow{a, b} {
		if err := robin.in(ctx, ch, "GET", "/state", nil, &st); err != nil {
			t.Errorf("on the older server it gets %v", err)
		}
	}
	p.still(chat, "back ", robin, other)
}

// A server that can't be asked, or answers something else for a while, never
// makes an app give up a chat.
func TestAnOddAnswerCostsNoChat(t *testing.T) {
	p := newPlace(t)
	robin := p.person("Robin")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	p.still(chat, "before ", robin)
	p.midway()
	m := must(robin.Send(ctx, chat, "", "in between", ""))
	if v := must(robin.Chat(chat)); v.State != Active || !m.Pending {
		t.Fatalf("the chat is %s and the message waits: %v", v.State, m.Pending)
	}
	for _, code := range []string{proto.ErrReplaced, proto.ErrStatements, proto.ErrDeviceRemoved} {
		h := http.Handler(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			tie := strings.HasSuffix(r.URL.Path, "/set") && code == proto.ErrReplaced // works, and changes nothing
			if strings.HasPrefix(r.URL.Path, "/v1/chats/") && !tie {
				w.WriteHeader(map[string]int{proto.ErrReplaced: 503, proto.ErrStatements: 409, proto.ErrDeviceRemoved: 403}[code])
				json.NewEncoder(w).Encode(proto.Error{Code: code})
				return
			}
			p.s.Handler().ServeHTTP(w, r)
		}))
		p.handler.Store(&h)
		if m := must(robin.Send(ctx, chat, "", code, "")); !m.Pending || m.Failed != "" {
			t.Errorf("after %s a message waits: %v, and failed: %q", code, m.Pending, m.Failed)
		}
	}
	p.older(false)
	p.still(chat, "after ", robin)
	if got := texts(must(robin.Messages(chat, 0, 0, ""))); !strings.Contains(got, "in between") {
		t.Errorf("Robin reads %q", got)
	}
	// A chat that really is gone is believed.
	other := p.process(p.dirs[robin], "")
	gone := p.copyOf(robin)
	must(other.Leave(ctx, chat))
	late := p.process(gone, "")
	late.Sync(ctx, "")
	if v := must(late.Chat(chat)); v.State != Gone {
		t.Errorf("a chat everyone left is %s", v.State)
	}
}

// A server restored from before it knew sets, or from before a chat began.
func TestARestoreFromBeforeSets(t *testing.T) {
	p := newPlace(t)
	p.older(true)
	robin, sam, pat := p.person("Robin"), p.person("Sam"), p.person("Pat")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	must(sam.Join(ctx, p.invite(robin, chat, "all"), "", "", ""))
	p.still(chat, "snapshot ", robin, sam)
	var snap bytes.Buffer
	if err := server.Snapshot(p.dir, &snap); err != nil {
		t.Fatal(err)
	}
	p.older(false)
	p.still(chat, "forgotten ", robin, sam)
	must(pat.Join(ctx, p.invite(robin, chat, "all"), "", "", ""))
	later := must(robin.Start(ctx, "Begun later", "", "", "")).ID
	p.still(later, "begun ", robin)
	if p.loose() != 0 {
		t.Fatal("the seats belong to no set")
	}

	restored := filepath.Join(t.TempDir(), "restored")
	if _, err := server.Restore(restored, &snap); err != nil {
		t.Fatal(err)
	}
	p.open(restored)
	p.still(chat, "restored ", robin, sam)
	p.still(later, "again ", robin)
	for _, c := range []*Client{robin, sam} {
		for _, words := range []string{"snapshot a", "forgotten a", "forgotten b", "restored b"} {
			if got := texts(must(c.Messages(chat, 0, 0, ""))); strings.Count(got, words) != 1 {
				t.Errorf("%q is not there once: %q", words, got)
			}
		}
	}
	if p.loose() != 0 {
		t.Error("the restored seats belong to no set")
	}
	// Pat came after the snapshot, and comes back as before.
	pat.Sync(ctx, "")
	if v := must(pat.Chat(chat)); v.State != Lost {
		t.Fatalf("Pat's chat is %s", v.State)
	}
	must(pat.Join(ctx, p.invite(robin, chat, "all"), "", "", ""))
	p.still(chat, "back ", robin, sam, pat)
	// The chat Robin started again has the credential it had at first.
	p.older(true)
	p.still(later, "older ", robin)
}

// Someone updates, and later goes back to a backup from before. Or they moved to
// a new Mac and still use the old one.
func TestACopyFromBeforeTheUpdateKeepsItsChats(t *testing.T) {
	p := newPlace(t)
	p.older(true)
	robin, sam := p.person("Robin"), p.person("Sam")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	must(sam.Join(ctx, p.invite(robin, chat, "all"), "", "", ""))
	p.still(chat, "old ", robin, sam)
	p.asBefore(robin)
	backup := p.copyOf(robin)
	p.older(false)

	updated := p.process(p.dirs[robin], "")
	p.still(chat, "updated ", updated, sam)
	copied := p.process(backup, "")
	p.still(chat, "copy ", copied, updated, sam)
	if a, b := updated.Store.Config("set"), copied.Store.Config("set"); a == "" || a != b {
		t.Error("the copy is another device")
	}
	// Two people are two people, and so are two new profiles.
	if sam.Store.Config("set") == updated.Store.Config("set") {
		t.Error("two people have one set")
	}
	x, y := p.person("X"), p.person("Y")
	if a, b := x.Store.Config("set"), y.Store.Config("set"); a == "" || a == b {
		t.Error("two new profiles have one set")
	}
}

// What an older version sends is whatever stands in the profile for the
// credential. It goes on working, and a chat the older one adds is given to the
// set by the newer one.
func TestAnOlderVersionSharesTheProfile(t *testing.T) {
	p := newPlace(t)
	robin := p.person("Robin")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	ch := must(robin.Store.Chat(chat))
	if ch.Token == "" || ch.Credential == ch.Token {
		t.Fatalf("the seat belongs to no set: %+v", ch)
	}
	older := func(method, path string, in any) error {
		return robin.callAt(ctx, ch.Epoch, method, ch.Server, "/v1/chats/"+chat+path, ch.Credential, in, nil)
	}
	id := cryptokit.ID()
	body := must(robin.seal(ch, proto.ForEntry, id, []byte(`{"kind":"message","text":"from the older one"}`)))
	for what, err := range map[string]error{"reading": older("GET", "/log?after=0", nil), "the state": older("GET", "/state", nil), "writing": older("POST", "/log", proto.PostRequest{ID: id, Body: body})} {
		if err != nil {
			t.Errorf("%s answers %v", what, err)
		}
	}
	p.still(chat, "newer ", robin)
	if got := texts(must(robin.Messages(chat, 0, 0, ""))); !strings.Contains(got, "from the older one") {
		t.Errorf("Robin reads %q", got)
	}
}

// An older version can't answer a server that was put back, or one that forgot a
// chat in a restore. It gives the chat up. The newer one takes it up again, with
// what was waiting, whether it runs already or starts later.
func TestAChatAnOlderVersionGaveUpIsTakenUp(t *testing.T) {
	p := newPlace(t)
	robin, sam, chat := p.two()
	p.still(chat, "before ", robin, sam)
	gaveUp := func(state string) {
		t.Helper()
		must(1, robin.Store.Update(func(tx *sql.Tx) error {
			for _, q := range []string{`DELETE FROM outbox`, `DELETE FROM uploads`, `UPDATE chats SET changed=changed+1, state='` + state + `'`} {
				if _, err := tx.Exec(q); err != nil {
					return err
				}
			}
			return nil
		}))
	}
	local := p.process(p.dirs[robin], "")
	local.Local = true
	wait := func(words string) {
		t.Helper()
		for _, w := range []string{words + " one", words + " two"} {
			if m := must(local.Send(ctx, chat, "", w, "")); !m.Pending {
				t.Fatal("it didn't wait")
			}
		}
		must(local.SendFiles(ctx, chat, "", words+" file", "", []string{p.file("laps.csv", []byte(words))}))
	}
	arrived := func(words string) {
		t.Helper()
		eventually(t, words+" arrives once and in order", func() bool {
			sam.Sync(ctx, "")
			var got []string
			for _, m := range must(sam.Messages(chat, 0, 0, "")) {
				if strings.HasPrefix(m.Text, words) {
					got = append(got, m.Text)
				}
			}
			return strings.Join(got, ",") == words+" one,"+words+" two,"+words+" file"
		})
		if v := must(robin.Chat(chat)); v.State != Active {
			t.Errorf("the chat is %s", v.State)
		}
	}

	p.older(true)
	wait("later")
	must(local.Bring(ctx, chat, "Scout", ""))
	gaveUp(Gone)
	p.process(p.dirs[robin], "").Sync(ctx, "")
	arrived("later")
	if v := must(sam.Chat(chat)); !strings.Contains(fmt.Sprint(v.Members), "Scout") {
		t.Errorf("Sam doesn't see Scout: %v", v.Members)
	}

	p.older(false)
	robin.Sync(ctx, "")
	p.watch(robin)
	wait("watching")
	gaveUp(Lost)
	arrived("watching")

	// One that really is gone stays so, and isn't asked about again.
	p.change(`DELETE FROM seats`)
	p.change(`DELETE FROM chats`)
	gaveUp(Gone)
	late := p.process(p.dirs[robin], "")
	late.Sync(ctx, "")
	if ch := must(late.Store.Chat(chat)); ch.State != Gone || ch.Token != "" {
		t.Errorf("a chat that is gone is %s, with the token %q", ch.State, ch.Token)
	}
}
