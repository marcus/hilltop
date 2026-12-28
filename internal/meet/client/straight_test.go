package client

import (
	"context"
	"crypto/sha256"
	"encoding/json"
	"math/rand/v2"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/marcus/hilltop/internal/meet/proto"
	"github.com/marcus/hilltop/internal/meet/server"
)

func init() { stalled = time.Second }

// huge is a file too large for the server to keep.
func (p *place) huge(name string) (path string, sum [32]byte) {
	b := make([]byte, proto.FileBytes+3*proto.PieceBytes+77)
	r := rand.NewChaCha8([32]byte{7})
	r.Read(b)
	return p.file(name, b), sha256.Sum256(b)
}

func same(t *testing.T, files []File, err error, sum [32]byte) {
	t.Helper()
	if err != nil || len(files) != 1 {
		t.Fatalf("fetched %+v: %v", files, err)
	}
	if b := read(files[0].Path); sha256.Sum256(b) != sum {
		t.Fatalf("%d bytes arrived, not the ones that were sent", len(b))
	}
}

// counts what a client asks for, and may break off.
type watched struct {
	pieces, asks atomic.Int32
	stopAt       int32
	stop         func()
}

func (w *watched) RoundTrip(r *http.Request) (*http.Response, error) {
	if strings.Contains(r.URL.Path, "/asks/") && r.Method == "GET" {
		if n := w.pieces.Add(1); n == w.stopAt {
			w.stop()
		}
	} else if strings.HasSuffix(r.URL.Path, "/asks") {
		w.asks.Add(1)
	}
	return http.DefaultTransport.RoundTrip(r)
}

func TestALargeFileGoesStraight(t *testing.T) {
	p := newPlace(t)
	p.s.TakeTime = time.Second
	robin, sam, chat := p.two()
	path, sum := p.huge("chicken.ply")
	m := must(robin.SendFiles(ctx, chat, "", "Scanned it", "", []string{path}))
	if m.Pending || m.Failed != "" || !m.Files[0].Straight || m.Files[0].Path == "" {
		t.Fatalf("what Robin sent: %+v", m)
	}
	got := last(sam, chat)
	if f := got.Files[0]; !f.Straight || f.Picture || f.Name != "chicken.ply" || f.Path != "" || got.Fetch == "" {
		t.Fatalf("what Sam sees: %+v", got)
	}

	// Nobody who has it is there.
	if _, err := sam.Fetch(ctx, chat, got.ID, "", "", nil); code(err) != "nobody" || err.Error() != "Robin isn’t connected. Try again later." {
		t.Fatalf("with Robin away: %v", err)
	}
	p.s.TakeTime = server.TakeTime // a busy computer may need some of it

	// Robin's computer connects just after Sam asks.
	came := make(chan *listener, 1)
	time.AfterFunc(300*time.Millisecond, func() { came <- p.listen(robin, "") })
	var told []Progress
	to := t.TempDir()
	files, err := sam.Fetch(ctx, chat, got.ID, "", to, func(p Progress) { told = append(told, p) })
	same(t, files, err, sum)
	if files[0].Path != filepath.Join(to, "chicken.ply") {
		t.Errorf("saved as %s", files[0].Path)
	}
	if end := told[len(told)-1]; end.Done != end.Total || end.Total != got.Files[0].Size {
		t.Errorf("progress ended at %+v", end)
	}
	if n := len(p.serverFiles()); n > 5<<20 {
		t.Errorf("the server holds %d bytes", n)
	}

	// Sam has it now, so it can come from there when Robin has gone.
	l := <-came
	l.cancel()
	<-l.done
	kim := p.person("Kim")
	must(kim.Join(ctx, p.invite(robin, chat, "all"), "", "", ""))
	p.listen(sam, "")
	files, err = kim.Fetch(ctx, chat, got.ID, "", "", nil)
	same(t, files, err, sum)
}

func TestALargeFileCarriesOn(t *testing.T) {
	p := newPlace(t)
	p.s.MeetTime = 500 * time.Millisecond
	robin, sam, chat := p.two()
	path, sum := p.huge("film.mov")
	id := must(robin.SendFiles(ctx, chat, "", "", "", []string{path})).ID
	sam.Sync(ctx, "")
	l := p.listen(robin, "")

	// Sam stops halfway. What had come is kept, and not asked for again.
	stopped, stop := context.WithCancel(ctx)
	w := &watched{stopAt: 60, stop: stop}
	sam.HTTP = &http.Client{Transport: w}
	if _, err := sam.Fetch(stopped, chat, id, "", "", nil); err == nil {
		t.Fatal("it was stopped")
	}
	w.pieces.Store(0)
	w.asks.Store(0)

	// Robin's computer goes away in the middle, and comes back.
	w.stopAt, w.stop = 20, func() {
		l.cancel()
		time.AfterFunc(300*time.Millisecond, func() { p.listen(robin, "") })
	}
	files, err := sam.Fetch(ctx, chat, id, "", "", nil)
	same(t, files, err, sum)
	if n := w.pieces.Load(); n > 110 {
		t.Errorf("%d pieces were asked for again", n)
	}
	if w.asks.Load() < 2 {
		t.Error("Robin never went away")
	}
	if left, _ := filepath.Glob(filepath.Join(sam.fileFolder(chat), ".*")); len(left) != 0 {
		t.Errorf("left behind: %v", left)
	}
}

// A server from before this says so, and nobody is told a file will come.
func TestALargeFileOnAnOlderServer(t *testing.T) {
	p := newPlace(t)
	robin, _, chat := p.two()
	now := *p.handler.Load()
	h := http.Handler(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/v1/health" {
			json.NewEncoder(w).Encode(proto.Health{Hilltop: "meeting-place", Protocol: 1, Files: proto.FileBytes})
			return
		}
		now.ServeHTTP(w, r)
	}))
	p.handler.Store(&h)
	path, _ := p.huge("film.mov")
	if m := must(robin.SendFiles(ctx, chat, "", "", "", []string{path})); m.Failed != "This file is too large." {
		t.Fatalf("sent: %+v", m)
	}
}

func TestOwnLargeCopiesGoAfterAMonth(t *testing.T) {
	p := newPlace(t)
	robin, _, chat := p.two()
	path, _ := p.huge("film.mov")
	m := must(robin.SendFiles(ctx, chat, "", "", "", []string{path, p.file("small.txt", []byte("hi"))}))
	robin.dropGiven()
	if f := last2(robin, chat, m.ID).Files; f[0].Path == "" {
		t.Fatal("it went too soon")
	}
	robin.Now = func() time.Time { return time.Now().Add(31 * 24 * time.Hour) }
	robin.dropGiven()
	if f := last2(robin, chat, m.ID).Files; f[0].Path != "" || !f[0].Gone || f[1].Path == "" {
		t.Fatalf("after a month: %+v", f)
	}
	if _, err := os.Stat(path); err != nil {
		t.Fatal("the original went too")
	}
}
