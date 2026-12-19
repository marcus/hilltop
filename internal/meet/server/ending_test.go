package server

import (
	"bytes"
	"database/sql"
	"net/http/httptest"
	"path/filepath"
	"testing"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/meet/proto"
)

// postAs posts under an ID of the caller's choosing.
func (w *world) postAs(p *who, id string) string {
	_, code, _ := w.do("POST", "/v1/chats/"+p.chat+"/log", p.cred, proto.PostRequest{ID: id, Body: p.seal(proto.ForEntry, id, "hi")}, nil)
	return code
}

// postBefore is postAs on a server from before 0.14, which took any ID.
func (w *world) postBefore(p *who, id string) {
	w.t.Helper()
	body := p.seal(proto.ForEntry, id, "hi")
	if err := w.s.Store.(*DB).tx(func(tx *sql.Tx) error {
		_, err := appendLog(tx, p.chat, proto.Entry{ID: id, Kind: proto.Post, Seat: p.id, At: 1, Body: &body}, false)
		return err
	}); err != nil {
		w.t.Fatal(err)
	}
}

func (w *world) replay(p *who, entries ...proto.Entry) string {
	_, code, _ := w.do("POST", "/v1/chats/"+p.chat+"/replay", p.cred, proto.ReplayRequest{Entries: entries}, nil)
	return code
}

// snapshot returns a way to go back to the server as it is now.
func (w *world) snapshot(dir string) (restore func()) {
	w.t.Helper()
	var snap bytes.Buffer
	if err := Snapshot(dir, &snap); err != nil {
		w.t.Fatal(err)
	}
	return func() {
		w.t.Helper()
		to := filepath.Join(w.t.TempDir(), "restored")
		if _, err := Restore(to, &snap); err != nil {
			w.t.Fatal(err)
		}
		db, err := Open(to)
		if err != nil {
			w.t.Fatal(err)
		}
		w.t.Cleanup(func() { db.Close() })
		if w.s, err = New(db); err != nil {
			w.t.Fatal(err)
		}
		h := httptest.NewServer(w.s.Handler())
		w.t.Cleanup(h.Close)
		w.url = h.URL
	}
}

// dir is where the server keeps its database.
func (w *world) dir() (path string) {
	w.t.Helper()
	var n int
	var name string
	if err := w.s.Store.(*DB).db.QueryRow(`PRAGMA database_list`).Scan(&n, &name, &path); err != nil {
		w.t.Fatal(err)
	}
	return filepath.Dir(path)
}

// isOut checks that a seat reads nothing more, and returns the entry that says so.
func (w *world) isOut(reader, p *who, kind string) (ending proto.Entry) {
	w.t.Helper()
	if _, code := w.log(p, 0); code != kind {
		w.t.Errorf("after it was over, a seat's log answers %q", code)
	}
	res, code := w.log(reader, 0)
	n := 0
	for _, e := range res.Entries {
		if e.Kind == kind && e.Seat == p.id {
			ending, n = e, n+1
		}
	}
	by := ending.By
	if kind == proto.Left {
		by = ending.Seat
	}
	if n != 1 || !proto.EndSigned(ending.Sig, p.chat, by, p.id) {
		w.t.Errorf("the log says so %d times, signed or not (%s): %+v", n, code, ending)
	}
	return ending
}

// The entry that ends a seat has an ID that anyone can work out. It belongs to
// that entry alone, so nobody can be in its way.
func TestRemovingSomeoneAlwaysWorks(t *testing.T) {
	w := newWorld(t)
	robin := w.start()
	sam, lee := w.mustJoin(robin, "all"), w.mustJoin(robin, "all")
	for name, target := range map[string]*who{"their own": sam, "another's": lee, "the first member's": robin} {
		if code := w.postAs(sam, proto.EndID(robin.chat, target.id)); code != proto.ErrConflict {
			t.Errorf("a post under the ID for %s ending: %q", name, code)
		}
	}
	if code := w.end(lee, lee.id); code != "" {
		t.Errorf("leaving: %q", code)
	}
	// Also once that seat has ended, or it could be given back differently.
	if code := w.postAs(sam, proto.EndID(robin.chat, lee.id)); code != proto.ErrConflict {
		t.Errorf("a post under the ID of an ending: %q", code)
	}
	// One can also be worked out for a seat that has yet to join.
	pat := w.newSeat(robin.chat, robin.key)
	if code := w.postAs(sam, proto.EndID(robin.chat, pat.id)); code != "" {
		t.Fatal(code)
	}
	if code, _ := w.join(w.invite(robin, "all"), pat); code != "" {
		t.Fatal(code)
	}
	for _, p := range []*who{sam, pat} {
		if code := w.end(robin, p.id); code != "" {
			t.Errorf("removing: %q", code)
		}
	}
	w.isOut(robin, sam, proto.Removed)
	w.isOut(robin, lee, proto.Left)
	w.isOut(robin, pat, proto.Removed)
	if _, code := w.post(robin, "still here"); code != "" {
		t.Errorf("a post afterwards: %q", code)
	}
}

// A server from before may hold posts under such IDs.
func TestRemovingSomeoneWhoseIDWasTakenBefore(t *testing.T) {
	w := newWorld(t)
	robin := w.start()
	sam, lee := w.mustJoin(robin, "all"), w.mustJoin(robin, "all")
	taken := []string{proto.EndID(robin.chat, sam.id), proto.EndID(robin.chat, lee.id)}
	for _, id := range taken {
		w.postBefore(sam, id)
	}
	if code := w.end(lee, lee.id); code != "" {
		t.Errorf("leaving: %q", code)
	}
	if code := w.end(robin, sam.id); code != "" {
		t.Errorf("removing: %q", code)
	}
	for _, e := range []proto.Entry{w.isOut(robin, lee, proto.Left), w.isOut(robin, sam, proto.Removed)} {
		for _, id := range taken {
			if e.ID == id {
				t.Error("an ending under the ID of a post, which apps would take for the same entry")
			}
		}
	}
	if code := w.end(robin, sam.id); code != "" {
		t.Errorf("removing again: %q", code)
	}
}

// After a restore, what is given back cannot be in the way either.
func TestRemovingSomeoneAlwaysWorksAfterARestore(t *testing.T) {
	for _, before := range []bool{false, true} { // whether the ID was taken on an older server
		w := newWorld(t)
		robin := w.start()
		sam, lee := w.mustJoin(robin, "all"), w.mustJoin(robin, "all")
		restore := w.snapshot(w.dir())
		own := proto.EndID(robin.chat, sam.id)
		if before {
			w.postBefore(sam, own)
		}
		if code := w.end(robin, sam.id); code != "" {
			t.Fatal(code)
		}
		ending := w.isOut(robin, sam, proto.Removed)
		restore()
		body := sam.seal(proto.ForEntry, own, "hi")
		if code := w.replay(sam, proto.Entry{ID: own, Kind: proto.Post, Seat: sam.id, At: 1, Body: &body}); code != "" {
			t.Errorf("giving back a post under that ID: %q", code)
		}
		res, _ := w.log(robin, 0)
		for _, e := range res.Entries {
			if e.ID == own {
				t.Error("a post was given back under the ID of an ending")
			}
		}
		// Whatever ID the ending had, and though something else has that now.
		if ending.ID != own {
			if code := w.postAs(sam, ending.ID); code != "" {
				t.Fatal(code)
			}
		}
		if _, code := w.log(sam, 0); code != "" {
			t.Fatalf("Sam is not back, so this shows nothing: %q", code)
		}
		for _, p := range []*who{robin, lee} { // each gives it back, and it lands once
			if code := w.replay(p, ending); code != "" {
				t.Errorf("giving back the removal: %q", code)
			}
		}
		w.isOut(robin, sam, proto.Removed)
		// Nobody can end a seat this way who could not have before.
		forged := ending
		forged.ID, forged.Seat, forged.By = cryptokit.ID(), robin.id, lee.id
		forged.Sig, _ = proto.SignEnd(lee.private, lee.chat, lee.id, robin.id)
		if code := w.replay(lee, forged); code != "" {
			t.Error(code)
		}
		if _, code := w.log(robin, 0); code != "" {
			t.Errorf("Lee removed the longest-standing member: %q", code)
		}
	}
}
