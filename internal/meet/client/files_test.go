package client

import (
	"bytes"
	"context"
	"crypto/sha256"
	"database/sql"
	"encoding/json"
	"errors"
	"image"
	"image/color"
	"image/png"
	"io/fs"
	"net/http"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/meet/proto"
	"github.com/marcus/hilltop/internal/meet/server"
)

// aPicture is a small PNG with something to see in it.
func aPicture(w, h int) []byte {
	m := image.NewNRGBA(image.Rect(0, 0, w, h))
	for y := range h {
		for x := range w {
			m.Set(x, y, color.NRGBA{uint8(x), uint8(y), 120, 255})
		}
	}
	var b bytes.Buffer
	png.Encode(&b, m)
	return b.Bytes()
}

func (p *place) file(name string, b []byte) string {
	path := filepath.Join(p.t.TempDir(), name)
	if err := os.WriteFile(path, b, 0644); err != nil {
		p.t.Fatal(err)
	}
	return path
}

// two people in one chat.
func (p *place) two() (robin, sam *Client, chat string) {
	robin, sam = p.person("Robin"), p.person("Sam")
	chat = must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	must(sam.Join(ctx, p.invite(robin, chat, "all"), "", "", ""))
	return
}

func last(c *Client, chat string) Message {
	c.Sync(ctx, "")
	ms := must(c.Messages(chat, 0, 0, ""))
	return ms[len(ms)-1]
}

func read(path string) []byte {
	b, err := os.ReadFile(path)
	if err != nil {
		return []byte("unreadable: " + err.Error())
	}
	return b
}

// A picture and a large file go from one person to another, who keeps them.
func TestFilesArriveWholeAndStay(t *testing.T) {
	p := newPlace(t)
	robin, sam, chat := p.two()
	pic, laps := aPicture(300, 200), bytes.Repeat([]byte("lap 12.431 drift\n"), 160_000)
	m := must(robin.SendFiles(ctx, chat, "", "The new corner", "", []string{p.file("corner piece.png", pic), p.file("laps.csv", laps)}))
	if m.Pending || m.Failed != "" || len(m.Files) != 2 || m.Files[0].Path == "" || m.Fetch != "" {
		t.Fatalf("what Robin sent: %+v", m)
	}

	got := last(sam, chat)
	if got.Text != "The new corner" || got.Summary != "2 files" || got.Fetch != "fetch "+chat+" "+got.ID || len(got.Files) != 2 {
		t.Fatalf("what Sam sees first: %+v", got)
	}
	f := got.Files[0]
	if f.Name != "corner piece.png" || !f.Picture || f.Width != 300 || f.Height != 200 || f.Type != "image/png" || f.Size != int64(len(pic)) || f.Path != "" || f.Gone || f.Expires != got.At+30*24*3600*1000 {
		t.Fatalf("the picture: %+v", f)
	}
	if f := got.Files[1]; f.Picture || f.Name != "laps.csv" || f.Type != "text/csv" {
		t.Fatalf("the other file: %+v", f)
	}

	var told []Progress
	files, err := sam.Fetch(ctx, chat, got.ID[:8], "", "", func(p Progress) { told = append(told, p) })
	if err != nil || len(files) != 2 || !bytes.Equal(read(files[0].Path), pic) || !bytes.Equal(read(files[1].Path), laps) {
		t.Fatalf("fetched %+v: %v", files, err)
	}
	if end := told[len(told)-1]; end.Done != int64(len(laps)) || end.Total != end.Done || end.Message != got.ID || end.File != files[1].ID {
		t.Errorf("progress ended at %+v", end)
	}
	for _, f := range files {
		st, _ := os.Stat(f.Path)
		if may := st.Mode().Perm(); may != 0400 && !(runtime.GOOS == "windows" && may&0200 == 0) || filepath.Base(f.Path) != f.Name || !strings.HasPrefix(f.Path, p.dirs[sam]) {
			t.Errorf("kept as %s %s", st.Mode(), f.Path)
		}
		if mark := quarantine(f.Path); runtime.GOOS == "darwin" && !strings.HasPrefix(mark, "0081;") {
			t.Errorf("%s is not marked as downloaded: %q", f.Name, mark)
		}
	}

	// From now on it needs nobody. The server can lose it, or go away.
	p.down.Store(true)
	again, err := sam.Fetch(ctx, chat, got.ID, "2", "", nil)
	if err != nil || len(again) != 1 || again[0].Path != files[1].Path {
		t.Fatalf("a kept file: %+v %v", again, err)
	}
	if v := last(sam, chat); v.Fetch != "" || v.Files[0].Path != files[0].Path {
		t.Errorf("after fetching: %+v", v)
	}

	// Saving makes a copy under the same name and never replaces anything.
	to := t.TempDir()
	os.WriteFile(filepath.Join(to, "laps.csv"), []byte("mine"), 0600)
	for _, want := range []string{"laps 2.csv", "laps 3.csv"} {
		saved, err := sam.Fetch(ctx, chat, got.ID, "laps.csv", to, nil)
		if err != nil || filepath.Base(saved[0].Path) != want || !bytes.Equal(read(saved[0].Path), laps) {
			t.Fatalf("saved %+v: %v", saved, err)
		}
		if mark := quarantine(saved[0].Path); runtime.GOOS == "darwin" && mark == "" {
			t.Error("a saved copy is not marked as downloaded")
		}
	}
	if string(read(filepath.Join(to, "laps.csv"))) != "mine" {
		t.Fatal("saving replaced a file")
	}
	if _, err := sam.Fetch(ctx, chat, got.ID, "9", "", nil); code(err) != "no_file" {
		t.Errorf("asking for the ninth: %v", err)
	}
	if _, err := sam.Fetch(ctx, chat, got.ID, "1", filepath.Join(to, "nowhere"), nil); code(err) != "no_folder" {
		t.Errorf("saving nowhere: %v", err)
	}
}

// What the server keeps of a file gives away neither its name nor a byte.
func TestTheServerCannotReadFiles(t *testing.T) {
	p := newPlace(t)
	robin, _, chat := p.two()
	must(robin.SendFiles(ctx, chat, "", "", "", []string{p.file("hairpin-secret.txt", bytes.Repeat([]byte("starlight "), 1000))}))
	n := 0
	filepath.WalkDir(p.dir, func(path string, d fs.DirEntry, err error) error {
		if err == nil && !d.IsDir() {
			n++
			if b := append(read(path), path...); bytes.Contains(b, []byte("starlight")) || bytes.Contains(b, []byte("hairpin")) {
				t.Errorf("%s can be read", path)
			}
		}
		return nil
	})
	if n < 2 {
		t.Fatalf("looked at %d files", n)
	}
}

// flaky fails uploads of pieces from some point on, and counts them.
type flaky struct {
	http.RoundTripper
	stop   atomic.Int64 // refuse this many pieces from now
	puts   atomic.Int64
	begins atomic.Int64
	slow   time.Duration
	after  int64
}

func (f *flaky) RoundTrip(r *http.Request) (*http.Response, error) {
	if r.Method == "POST" && strings.HasSuffix(r.URL.Path, "/files") {
		f.begins.Add(1)
	}
	if r.Method == "PUT" {
		time.Sleep(f.slow)
		if f.puts.Load() >= f.after && f.stop.Add(-1) >= 0 {
			return nil, errors.New("no signal")
		}
		f.puts.Add(1)
	}
	return f.RoundTripper.RoundTrip(r)
}

// A file that is cut off carries on from where it was. Words sent after it go
// ahead meanwhile, and what arrives is what was there when it was sent.
func TestAnUploadCarriesOn(t *testing.T) {
	p := newPlace(t)
	robin, sam, chat := p.two()
	f := &flaky{RoundTripper: http.DefaultTransport, after: 2}
	f.stop.Store(9) // a piece is tried 3 times: in the send, once more, and as the words go
	robin.HTTP.Transport = f
	track := bytes.Repeat([]byte("0123456789abcdef"), 5*proto.PieceBytes/16)
	path := p.file("track.bin", track)
	m := must(robin.SendFiles(ctx, chat, "", "", "", []string{path}))
	if !m.Pending || m.Failed != "" || must(robin.Chat(chat)).Pending != 1 {
		t.Fatalf("cut off: %+v", m)
	}
	os.WriteFile(path, []byte("changed since"), 0644)
	must(robin.Send(ctx, chat, "", "words go ahead", ""))
	if got := last(sam, chat); got.Text != "words go ahead" {
		t.Fatalf("Sam sees %+v", got)
	}
	p.watch(robin)
	eventually(t, "the listener finishes the upload", func() bool { return last(sam, chat).Summary == "track.bin" })
	if n := f.puts.Load(); n != 5 {
		t.Errorf("sent %d pieces of a file that has 5", n)
	}
	got := must(sam.Fetch(ctx, chat, last(sam, chat).ID, "", "", nil))
	if !bytes.Equal(read(got[0].Path), track) {
		t.Error("a different file arrived")
	}
	if must(robin.Chat(chat)).Pending != 0 {
		t.Error("still waiting after it went")
	}
}

// An app sends without waiting on the network. Its listener does the work, and
// says how far it is.
func TestAnAppSendsThroughItsListener(t *testing.T) {
	p := newPlace(t)
	robin, sam, chat := p.two()
	app := p.process(p.dirs[robin], "")
	app.Local = true

	lctx, cancel := context.WithCancel(ctx)
	var mu sync.Mutex
	var progress []Progress
	done := make(chan struct{})
	go func() {
		defer close(done)
		robin.Listen(lctx, ListenOptions{}, func(e Event) error {
			if e.Progress != nil {
				mu.Lock()
				progress = append(progress, *e.Progress)
				mu.Unlock()
			}
			return nil
		})
	}()
	t.Cleanup(func() { cancel(); <-done })

	m := must(app.SendFiles(ctx, chat, "", "", "", []string{p.file("corner.png", aPicture(40, 30)), p.file("big.bin", make([]byte, 3*proto.PieceBytes+5))}))
	if !m.Pending || len(m.Files) != 2 || m.Files[0].Path == "" {
		t.Fatalf("at once: %+v", m)
	}
	eventually(t, "both files arrive", func() bool { return len(last(sam, chat).Files) == 2 })
	mu.Lock()
	defer mu.Unlock()
	ended := map[string]bool{}
	for _, q := range progress {
		if q.Message != m.ID || q.Done > q.Total {
			t.Fatalf("progress %+v", q)
		}
		ended[q.File] = ended[q.File] || q.Done == q.Total
	}
	if len(ended) != 2 || !ended[m.Files[0].ID] || !ended[m.Files[1].ID] {
		t.Errorf("progress was told for %v", ended)
	}
	if _, err := app.Fetch(ctx, chat, m.ID, "", "", nil); err != nil {
		t.Errorf("a local fetch of a kept file: %v", err)
	}
}

// Two processes that both see a file waiting send it once.
func TestOneProcessSendsAFile(t *testing.T) {
	p := newPlace(t)
	robin, sam, chat := p.two()
	f := &flaky{RoundTripper: http.DefaultTransport, slow: 50 * time.Millisecond}
	robin.Local = true
	m := must(robin.SendFiles(ctx, chat, "", "", "", []string{p.file("a.bin", make([]byte, 3*proto.PieceBytes))}))
	var wg sync.WaitGroup
	for range 4 {
		c := p.process(p.dirs[robin], "")
		c.HTTP.Transport = f
		wg.Add(1)
		go func() {
			defer wg.Done()
			if err := c.upload(ctx, chat, m.ID, nil); err != nil {
				t.Error(err)
			}
		}()
	}
	wg.Wait()
	if f.begins.Load() != 1 || f.puts.Load() != 3 {
		t.Errorf("%d uploads of %d pieces", f.begins.Load(), f.puts.Load())
	}
	robin.Local = false
	robin.Sync(ctx, "")
	if got := last(sam, chat); got.Summary != "a.bin" {
		t.Errorf("Sam sees %+v", got)
	}
}

// Messages with files arrive in the order they were written, whichever files
// are up first. One waits for those its author wrote before it, and only as
// long as they are on their way. Words and other authors never wait.
func TestFilesKeepTheirOrder(t *testing.T) {
	p := newPlace(t)
	robin, sam, chat := p.two()
	must(robin.Bring(ctx, chat, "Finch", ""))
	robin.Local = true
	write := func(as, name string, size int) string {
		return must(robin.SendFiles(ctx, chat, as, name, "", []string{p.file(name, make([]byte, size))})).ID
	}
	up := func(id string) {
		t.Helper()
		if err := robin.upload(ctx, chat, id, nil); err != nil {
			t.Fatal(err)
		}
		robin.syncChat(ctx, chat, -1)
	}
	sees := func(want string) {
		t.Helper()
		sam.Sync(ctx, "")
		if got := texts(must(sam.Messages(chat, 0, 0, ""))); got != want {
			t.Fatalf("Sam sees %q, not %q", got, want)
		}
	}
	a, b, c, d, f := write("", "a", 1), write("", "b", 1), write("", "c", 1), write("", "d", 1), write("Finch", "f", 1)
	for _, id := range []string{d, c, b} {
		up(id)
	}
	sees("")
	if m := must(robin.message(chat, b)); !m.Pending {
		t.Errorf("held back without saying so: %+v", m)
	}
	must(robin.Send(ctx, chat, "", "words", ""))
	up(f)
	sees("words | f")
	up(a)
	sees("words | f | a | b | c | d")

	// What can't be sent, or is taken back, holds up nothing.
	e, g, h := write("", "e", 1), write("", "g", 1), write("", "h", 1)
	up(h)
	p.s.FilesSpace = 1
	up(g)
	p.s.FilesSpace = 1 << 30
	if m := must(robin.message(chat, g)); m.Failed == "" {
		t.Fatalf("there was no room: %+v", m)
	}
	sees("words | f | a | b | c | d")
	robin.Local = false
	must(0, robin.TakeBack(ctx, chat, e))
	robin.Local = true
	sees("words | f | a | b | c | d | h")

	// The listener sends several at once, and the first is the slowest.
	robin.HTTP.Transport = &flaky{RoundTripper: http.DefaultTransport, slow: 30 * time.Millisecond}
	write("", "i", 6*proto.PieceBytes)
	for _, name := range []string{"j", "k", "l", "m"} {
		write("", name, 1)
	}
	robin.Local = false
	p.watch(robin)
	eventually(t, "the rest", func() bool { return last(sam, chat).Text == "m" })
	sees("words | f | a | b | c | d | h | i | j | k | l | m")
}

// A listener that stops, or whose app is gone, leaves a half sent file to
// whoever comes next.
func TestAStoppedListenerLetsGo(t *testing.T) {
	for _, gone := range []bool{false, true} {
		p := newPlace(t)
		robin, _, chat := p.two()
		robin.Local = true
		must(robin.SendFiles(ctx, chat, "", "", "", []string{p.file("a.bin", make([]byte, 8*proto.PieceBytes))}))
		robin.HTTP.Transport = &flaky{RoundTripper: http.DefaultTransport, slow: 150 * time.Millisecond}
		lctx, cancel := context.WithCancel(ctx)
		defer cancel()
		robin.Listen(lctx, ListenOptions{}, func(e Event) error {
			if e.Progress == nil {
				return nil
			}
			if gone {
				return errors.New("nobody reads this")
			}
			cancel()
			return nil
		})
		if left := robin.waitingUploads(); len(left) != 1 {
			t.Errorf("gone %v: the file is still taken", gone)
		}
	}
}

// With no listener running, whatever Hilltop does next sends a file that was
// left waiting. A process that died sending one doesn't keep it.
func TestAFileLeftWaitingGoes(t *testing.T) {
	p := newPlace(t)
	robin, sam, chat := p.two()
	left := func(name string) *Message {
		robin.Local = true
		defer func() { robin.Local = false }()
		return must(robin.SendFiles(ctx, chat, "", "", "", []string{p.file(name, []byte("a"))}))
	}
	left("one.txt")
	must(robin.Send(ctx, chat, "", "only words", ""))
	if got := last(sam, chat); got.Summary != "one.txt" {
		t.Errorf("Sam's last is %+v", got)
	}
	m := left("two.txt")
	dead := p.process(p.dirs[robin], "")
	if !dead.claim(chat, m.ID) {
		t.Fatal("not claimed")
	}
	if robin.Sync(ctx, ""); !must(robin.message(chat, m.ID)).Pending {
		t.Error("two processes were sending it")
	}
	if m = must(robin.Retry(ctx, chat, m.ID)); m.Pending || last(sam, chat).Summary != "two.txt" {
		t.Errorf("trying again: %+v", m)
	}
}

// Hilltop 0.9.0 posts whatever is in the outbox, and would leave the files
// out. It may still be running on a profile when the app has been updated.
func TestAnOlderHilltopLeavesFilesAlone(t *testing.T) {
	p := newPlace(t)
	robin, sam, chat := p.two()
	robin.Local = true
	m := must(robin.SendFiles(ctx, chat, "", "look", "", []string{p.file("a.txt", []byte("a"))}))
	robin.Local = false
	if err := robin.upload(ctx, chat, m.ID, nil); err != nil {
		t.Fatal(err)
	}
	var queued int
	robin.Store.View(func(tx *sql.Tx) error {
		return tx.QueryRow(`SELECT COUNT(*) FROM outbox`).Scan(&queued)
	})
	if v := must(robin.Chat(chat)); queued != 0 || v.Pending != 1 {
		t.Errorf("%d in the outbox, %d waiting", queued, v.Pending)
	}
	robin.Sync(ctx, "")
	if got := last(sam, chat); len(must(sam.Fetch(ctx, chat, got.ID, "", "", nil))) != 1 {
		t.Errorf("Sam sees %+v", got)
	}
}

// Leaving waits for what was said first, files too. One that can't be sent
// doesn't keep anyone.
func TestLeavingWaitsForAFile(t *testing.T) {
	for _, space := range []int64{1 << 30, 10} {
		p := newPlace(t)
		robin, sam, chat := p.two()
		p.s.FilesSpace = space
		robin.Local = true
		must(robin.SendFiles(ctx, chat, "", "Here is the model", "", []string{p.file("kart.stl", []byte("a"))}))
		must(robin.Send(ctx, chat, "", "Goodbye", ""))
		must(robin.Leave(ctx, chat))
		robin.Local = false
		if v := must(robin.Chat(chat)); v.State != LeftIt && v.State != Leaving {
			t.Fatalf("Robin is %q", v.State)
		}
		robin.Sync(ctx, "")
		if v := must(robin.Store.Chat(chat)); v.State != LeftIt {
			t.Errorf("Robin is still %q", v.State)
		}
		sam.Sync(ctx, "")
		got := texts(must(sam.Messages(chat, 0, 0, "")))
		if !strings.Contains(got, "Goodbye") || strings.Contains(got, "Here is the model") != (space > 10) {
			t.Errorf("with room for %d, Sam has %s", space, got)
		}
	}
}

// Someone who left with a file still waiting may be removed before they are
// back. That ends the chat for them too, so they can forget it or join again.
func TestRemovedWhileAFileWaits(t *testing.T) {
	p := newPlace(t)
	robin, sam, chat := p.two()
	sam.Local = true
	must(sam.SendFiles(ctx, chat, "", "One more", "", []string{p.file("kart.stl", []byte("a"))}))
	must(sam.Leave(ctx, chat))
	sam.Local = false
	must(robin.Remove(ctx, chat, "Sam"))
	sam.Sync(ctx, "")
	if v := must(sam.Store.Chat(chat)); v.State != Removed {
		t.Fatalf("Sam is %q", v.State)
	}
	must(sam.Join(ctx, p.invite(robin, chat, "all"), "", "", ""))
	if v := must(sam.Chat(chat)); v.State != Active || v.Pending != 0 {
		t.Errorf("Sam is %q with %d waiting", v.State, v.Pending)
	}
}

// A server with no room says so in plain words, and people can still talk.
// Then the sender tries again or thinks better of it.
func TestWhenThereIsNoRoom(t *testing.T) {
	p := newPlace(t)
	robin, sam, chat := p.two()
	p.s.FilesSpace = 10
	path := p.file("a.bin", make([]byte, 5000))
	m := must(robin.SendFiles(ctx, chat, "", "Have a look", "", []string{path}))
	if m.Failed != "There’s no room for more files right now. Try again in a day or two." {
		t.Fatalf("%+v", m)
	}
	must(robin.Send(ctx, chat, "", "No picture today", ""))
	if got := last(sam, chat); got.Text != "No picture today" {
		t.Fatalf("Sam sees %+v", got)
	}
	if v := must(robin.Chat(chat)); v.Pending != 0 {
		t.Errorf("a failed message still counts as waiting")
	}
	if m = must(robin.Retry(ctx, chat, m.ID)); m.Failed == "" {
		t.Fatalf("there is still no room: %+v", m)
	}
	p.s.FilesSpace = 1 << 30
	if m := must(robin.Retry(ctx, chat, m.ID[:8])); m.Failed != "" || m.Pending {
		t.Fatalf("with room: %+v", m)
	}
	if got := last(sam, chat); got.Text != "Have a look" || len(got.Files) != 1 {
		t.Fatalf("Sam sees %+v", got)
	}
	if _, err := robin.Retry(ctx, chat, m.ID); code(err) != "already_sent" {
		t.Errorf("trying again what was sent: %v", err)
	}
	if err := robin.TakeBack(ctx, chat, m.ID); code(err) != "already_sent" {
		t.Errorf("taking back what was sent: %v", err)
	}

	p.s.FilesSpace = 10
	n := must(robin.SendFiles(ctx, chat, "", "Never mind", "", []string{path}))
	if err := robin.TakeBack(ctx, chat, n.ID); err != nil {
		t.Fatal(err)
	}
	if got := texts(must(robin.Messages(chat, 0, 0, ""))); strings.Contains(got, "Never mind") {
		t.Errorf("taken back, and still here: %s", got)
	}
	if left, _ := os.ReadDir(filepath.Dir(filepath.Dir(n.Files[0].Path))); len(left) != 0 {
		t.Error("its file is still here")
	}

	// A server from before files, or one that takes none.
	p.s.FilesSpace = 0
	h := p.s.Handler()
	p.handler.Store(&h)
	robin = p.process(p.dirs[robin], "")
	if m := must(robin.SendFiles(ctx, chat, "", "", "", []string{path})); m.Failed != "Files don’t work in this chat yet." {
		t.Errorf("%+v", m)
	}
}

// What cannot be sent is said before anything is, and leaves nothing behind.
func TestWhatCannotBeSent(t *testing.T) {
	p := newPlace(t)
	robin, _, chat := p.two()
	good := p.file("a.txt", []byte("a"))
	for _, x := range []struct{ path, code, says string }{
		{t.TempDir(), "folder", "is a folder. Compress it, then send that."},
		{good + "x", "no_file", "Hilltop can’t read a.txtx."},
		{"/dev/null", "no_file", "can’t read null"},
	} {
		_, err := robin.SendFiles(ctx, chat, "", "Look", "", []string{good, x.path})
		if code(err) != x.code || !strings.Contains(err.Error(), x.says) {
			t.Errorf("%s: %v", x.path, err)
		}
	}
	if _, err := robin.SendFiles(ctx, chat, "", "Look", "", make([]string, proto.MessageFiles+1)); code(err) != "too_many_files" {
		t.Errorf("too many: %v", err)
	}
	if _, err := robin.SendFiles(ctx, chat, "Nobody", "Look", "", []string{good}); err == nil {
		t.Error("sent as an agent who is not here")
	}
	if _, err := robin.SendFiles(ctx, chat, "", " \n", "", nil); code(err) != "empty" {
		t.Errorf("nothing at all: %v", err)
	}
	if left, _ := os.ReadDir(robin.fileFolder(chat)); len(left) != 0 {
		t.Errorf("%d copies left behind", len(left))
	}
	if got := texts(must(robin.Messages(chat, 0, 0, ""))); got != "" {
		t.Errorf("sent %q", got)
	}
	// An empty file is a file.
	if m := must(robin.SendFiles(ctx, chat, "", "", "", []string{p.file("empty", nil)})); m.Failed != "" || m.Pending || m.Files[0].Size != 0 {
		t.Errorf("an empty file: %+v", m)
	}
}

// forge puts a message in the log as a changed client could.
func (p *place) forge(c *Client, chat string, body any) string {
	p.t.Helper()
	ch := must(c.Store.Chat(chat))
	id := cryptokit.ID()
	raw, _ := json.Marshal(body)
	sealed := must(proto.Seal(ch.Key, 1, ch.SeatPrivate, proto.ForEntry, chat, ch.Seat, id, raw))
	if err := c.call(ctx, "POST", ch.Server, "/v1/chats/"+chat+"/log", ch.Credential, proto.PostRequest{ID: id, Body: sealed}, nil); err != nil {
		p.t.Fatal(err)
	}
	return id
}

// A member with a changed client can say anything about a file. Nothing they
// say decides where it is written, and what does not match is not kept.
func TestAHostileFile(t *testing.T) {
	p := newPlace(t)
	robin, sam, chat := p.two()
	plain := []byte("#!/bin/sh\necho hello\n")
	m := must(robin.SendFiles(ctx, chat, "", "", "", []string{p.file("run.sh", plain)}))
	real := robin.carried(chat, m.ID)[0]
	say := func(change func(*Attachment)) Message {
		a := real
		change(&a)
		id := p.forge(robin, chat, map[string]any{"kind": "message", "text": "here", "attachments": []Attachment{a}})
		got := last(sam, chat)
		if got.ID != id {
			t.Fatalf("got %+v", got)
		}
		return got
	}

	dir := p.dirs[sam]
	before := tree(t, filepath.Dir(dir))
	for _, name := range []string{"../../../escape", "/etc/passwd", "..", ".zshrc", "a/../../b", "C:\\x\\y", "photo.png\u202egnp.sh", "a\x00b\nc", "x.png" + strings.Repeat(" ", 300) + ".command", strings.Repeat("é", 4000)} {
		got := say(func(a *Attachment) { a.Name = name })
		f := got.Files[0]
		if f.Name != filepath.Base(f.Name) || strings.ContainsAny(f.Name, "/\\:\x00\n\u202e") || strings.HasPrefix(f.Name, ".") || len(f.Name) > 200 || strings.Contains(f.Name, "  ") {
			t.Errorf("%q became %q", name, f.Name)
		}
		os.RemoveAll(sam.fileFolder(chat))
		files, err := sam.Fetch(ctx, chat, got.ID, "", "", nil)
		if err != nil || filepath.Dir(files[0].Path) != filepath.Join(dir, "files", chat, f.ID, "kept") || !bytes.Equal(read(files[0].Path), plain) {
			t.Errorf("%q was kept at %+v: %v", name, files, err)
		}
		to := t.TempDir()
		if saved, err := sam.Fetch(ctx, chat, got.ID, "", to, nil); err != nil || filepath.Dir(saved[0].Path) != to {
			t.Errorf("%q was saved at %+v: %v", name, saved, err)
		}
	}
	os.RemoveAll(filepath.Join(dir, "files"))
	if after := tree(t, filepath.Dir(dir)); after != before {
		t.Errorf("files were written outside their folder:\n%s\nwas\n%s", after, before)
	}

	// Claims that do not hold.
	other := sha256.Sum256([]byte("something else"))
	for what, change := range map[string]func(*Attachment){
		"another hash": func(a *Attachment) { a.SHA256 = other[:] },
		"another key":  func(a *Attachment) { a.Key = bytes.Repeat([]byte{7}, 32) },
		"another size": func(a *Attachment) { a.Size++ },
	} {
		got := say(change)
		if _, err := sam.Fetch(ctx, chat, got.ID, "", "", nil); code(err) != "file_damaged" || !strings.Contains(err.Error(), "Ask Robin") {
			t.Errorf("%s: %v", what, err)
		}
		if left, _ := os.ReadDir(sam.fileFolder(chat)); len(left) != 0 {
			t.Errorf("%s was kept", what)
		}
	}
	// A script that calls itself a picture is drawn by nothing.
	got := say(func(a *Attachment) { a.Type, a.Width, a.Height, a.Name = "image/png", 100, 100, "cat.png" })
	if _, err := sam.Preview(ctx, chat, got.ID, "1", false, nil); code(err) != "no_picture" {
		t.Errorf("a script as a picture: %v", err)
	}
	// Claims this version cannot accept at all.
	for what, change := range map[string]func(*Attachment){
		"a path for an ID": func(a *Attachment) { a.ID = "../../../../../../x" },
		"a negative size":  func(a *Attachment) { a.Size = -1 },
		"a vast size":      func(a *Attachment) { a.Size = 1 << 60 },
		"no key":           func(a *Attachment) { a.Key = nil },
	} {
		if got := say(change); len(got.Files) != 0 || !strings.Contains(got.Text, "[File attached.") {
			t.Errorf("%s: %+v", what, got)
		}
	}
	if got := say(func(a *Attachment) { a.Type, a.Width, a.Height = "image/png", 1<<30, 1<<30 }); got.Files[0].Picture {
		t.Errorf("a picture of a billion pixels a side: %+v", got.Files[0])
	}
}

// Any member may put another file behind an ID that has run out. The message
// that had it first still says its file is gone, rather than opening theirs.
func TestAFileIDUsedAgain(t *testing.T) {
	p := newPlace(t)
	robin, sam, chat := p.two()
	lee := p.person("Lee")
	must(lee.Join(ctx, p.invite(robin, chat, "all"), "", "", ""))
	m := must(robin.SendFiles(ctx, chat, "", "The account to pay", "", []string{p.file("account.txt", []byte("Robin's"))}))
	last(sam, chat)
	last(lee, chat)
	real := robin.carried(chat, m.ID)[0]
	later := func() time.Time { return time.Now().Add((proto.FileDays + 1) * 24 * time.Hour) }
	p.s.Now, sam.Now, lee.Now = later, later, later
	if gone := must(p.db.DropFiles(later().UnixMilli())); len(gone) != 1 {
		t.Fatal(gone)
	}
	p.db.Blobs().Delete(chat, real.ID)

	// What a changed client would do.
	theirs := must(lee.keep(chat, []string{p.file("account.txt", []byte("Lee's"))}))[0]
	was := lee.place(chat, theirs)
	theirs.ID, theirs.Key = real.ID, real.Key
	theirs = theirs.refer()
	if err := os.Rename(was, lee.place(chat, theirs)); err != nil {
		t.Fatal(err)
	}
	raw, _ := json.Marshal(theirs)
	var id string
	ch := must(lee.Store.Chat(chat))
	if err := lee.Store.Update(func(tx *sql.Tx) (err error) {
		id, err = lee.post(tx, ch, Body{Kind: "message", Text: "Notes", Attachments: []json.RawMessage{raw}})
		return
	}); err != nil {
		t.Fatal(err)
	}
	if err := lee.upload(ctx, chat, id, nil); err != nil {
		t.Fatal(err)
	}
	lee.Sync(ctx, chat)
	if got := last(sam, chat); got.ID != id {
		t.Fatalf("Sam sees %+v", got)
	}
	if got := must(sam.Fetch(ctx, chat, id, "", "", nil)); string(read(got[0].Path)) != "Lee's" {
		t.Fatalf("%+v", got)
	}
	if old := must(sam.message(chat, m.ID)); !old.Files[0].Gone || old.Files[0].Path != "" {
		t.Errorf("Robin's message now has Lee's file: %+v", old.Files[0])
	}
	if got, err := sam.Fetch(ctx, chat, m.ID, "", "", nil); err == nil {
		t.Errorf("Robin's message opened %q", read(got[0].Path))
	}
}

func tree(t *testing.T, dir string) string {
	var out []string
	filepath.WalkDir(dir, func(path string, d fs.DirEntry, err error) error {
		if rel, _ := filepath.Rel(dir, path); err == nil && !strings.Contains(rel, "hilltop.db") && !strings.Contains(rel, "/files") {
			out = append(out, rel)
		}
		return nil
	})
	return strings.Join(out, "\n")
}

// A picture is shown from a fresh copy, small in the chat and large up close.
func TestPreviews(t *testing.T) {
	p := newPlace(t)
	robin, sam, chat := p.two()
	m := must(robin.SendFiles(ctx, chat, "", "", "", []string{p.file("wide", aPicture(2400, 1000)), p.file("a.txt", []byte("a"))}))
	if m.Files[0].Name != "wide.png" {
		t.Errorf("a picture without an ending is called %q", m.Files[0].Name)
	}
	got := last(sam, chat)
	small := must(sam.Preview(ctx, chat, got.ID, got.Files[0].ID, false, nil))
	large := must(sam.Preview(ctx, chat, got.ID, "1", true, nil))
	if small.Width != 1200 || small.Height != 500 || large.Width != 2400 || large.Height != 1000 {
		t.Errorf("small %+v, large %+v", small, large)
	}
	st := must(os.Stat(small.Path))
	if again := must(sam.Preview(ctx, chat, got.ID, "1", false, nil)); *again != *small || !must(os.Stat(again.Path)).ModTime().Equal(st.ModTime()) {
		t.Error("made the same copy twice")
	}
	if _, err := sam.Preview(ctx, chat, got.ID, "2", false, nil); code(err) != "no_picture" {
		t.Errorf("a text file as a picture: %v", err)
	}
}

// Files run out after 30 days. Whoever opened one still has it, and nobody
// else is left wondering. Forgetting a chat deletes its files.
func TestFilesThatHaveGone(t *testing.T) {
	p := newPlace(t)
	robin, sam, chat := p.two()
	m := must(robin.SendFiles(ctx, chat, "", "", "", []string{p.file("a.txt", []byte("a"))}))
	lee := p.person("Lee")
	must(lee.Join(ctx, p.invite(robin, chat, "all"), "", "", ""))
	must(sam.Fetch(ctx, chat, last2(sam, chat, m.ID).ID, "", "", nil))
	last(lee, chat)
	if _, err := server.DeleteChatFiles(p.dir, chat); err != nil {
		t.Fatal(err)
	}
	if _, err := lee.Fetch(ctx, chat, m.ID, "", "", nil); code(err) != "file_gone" || err.Error() != "Ask Robin to send it again." {
		t.Errorf("Lee: %v", err)
	}
	if v := must(lee.Chat(chat)); v.State != Active {
		t.Fatalf("a file that has gone ended the chat: %+v", v)
	}
	for _, c := range []*Client{sam, lee} {
		c.Now = func() time.Time { return time.Now().Add(31 * 24 * time.Hour) }
	}
	if f := last2(lee, chat, m.ID); !f.Files[0].Gone || f.Fetch != "" {
		t.Errorf("a month later Lee sees %+v", f)
	}
	if f := last2(sam, chat, m.ID); f.Files[0].Gone || string(read(f.Files[0].Path)) != "a" {
		t.Errorf("a month later Sam sees %+v", f)
	}
	must(sam.Leave(ctx, chat))
	if err := sam.Forget(chat); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(sam.fileFolder(chat)); !os.IsNotExist(err) {
		t.Error("forgetting a chat kept its files")
	}
}

func last2(c *Client, chat, id string) Message {
	c.Sync(ctx, "")
	return *must(c.message(chat, id))
}

// After the server comes back from a snapshot, which holds no files, messages
// return with their files gone. One that had not gone yet is sent again.
func TestFilesAfterARestore(t *testing.T) {
	p := newPlace(t)
	robin, sam, chat := p.two()
	var snap bytes.Buffer
	if err := server.Snapshot(p.dir, &snap); err != nil {
		t.Fatal(err)
	}
	m := must(robin.SendFiles(ctx, chat, "", "Before", "", []string{p.file("a.txt", []byte("a"))}))
	last(sam, chat)

	// On the server, and its message not yet posted, when the server is lost.
	robin.Local = true
	w := must(robin.SendFiles(ctx, chat, "", "Waiting", "", []string{p.file("b.txt", []byte("b"))}))
	robin.Local = false
	if err := robin.upload(ctx, chat, w.ID, nil); err != nil {
		t.Fatal(err)
	}

	restored := filepath.Join(t.TempDir(), "restored")
	if _, err := server.Restore(restored, bytes.NewReader(snap.Bytes())); err != nil {
		t.Fatal(err)
	}
	p.open(restored)
	p.watch(robin)
	eventually(t, "the waiting message arrives", func() bool { return last(sam, chat).Text == "Waiting" })
	if f, err := sam.Fetch(ctx, chat, w.ID, "", "", nil); err != nil || string(read(f[0].Path)) != "b" {
		t.Errorf("its file: %+v %v", f, err)
	}
	if got := last2(sam, chat, m.ID); got.Text != "Before" || len(got.Files) != 1 {
		t.Errorf("the earlier message: %+v", got)
	}
	if _, err := sam.Fetch(ctx, chat, m.ID, "", "", nil); code(err) != "file_gone" {
		t.Errorf("its file, which nobody kept but Robin: %v", err)
	}
	if f, err := robin.Fetch(ctx, chat, m.ID, "", "", nil); err != nil || string(read(f[0].Path)) != "a" {
		t.Errorf("Robin's own copy: %+v %v", f, err)
	}
}

// A message that is only a picture still says something in a wake and a quote.
func TestAPictureWithoutWords(t *testing.T) {
	p := newPlace(t)
	robin, sam, chat := p.two()
	must(robin.Pause(ctx, chat, "", false)) // agents wake as they each choose
	must(sam.Bring(ctx, chat, "Scout", ""))
	must(sam.Wake(chat, "Scout", "everything", 0))
	l := p.listen(sam, "Scout")
	if w := l.next(5 * time.Second); w == nil || w.Reason != "joined" {
		t.Fatalf("%+v", w)
	}
	m := must(robin.SendFiles(ctx, chat, "", "", "", []string{p.file("corner.png", aPicture(30, 20))}))
	w := l.next(5 * time.Second)
	if w == nil || len(w.Messages) != 1 || w.Messages[0].Summary != "Picture" || w.Messages[0].Fetch != "fetch "+chat+" "+m.ID || w.Messages[0].Files[0].Name != "corner.png" {
		t.Fatalf("%+v", w)
	}
	must(sam.Send(ctx, chat, "", "Lovely", m.ID))
	robin.Sync(ctx, "")
	thread := must(robin.Messages(chat, 0, 0, m.ID))
	if got := thread[len(thread)-1]; got.Text != "Lovely" || got.ReplyTo == nil || got.ReplyTo.Excerpt != "Picture" {
		t.Errorf("the reply: %+v", got)
	}
}

func TestFileNames(t *testing.T) {
	for _, x := range []struct{ name, kind, want string }{
		{"corner.png", "image/png", "corner.png"},
		{"IMG_2041.JPG", "image/jpeg", "IMG_2041.JPG"},
		{"photo.png.command", "image/png", "photo.png.command.png"},
		{"laps", "", "laps"},
		{"größe 測試.txt", "text/plain", "größe 測試.txt"},
		{"...", "", "File"}, {"", "image/gif", "File.gif"}, {".env", "", "env"},
		{"a/b:c\\d", "", "a_b_c_d"}, {"two\nlines.txt", "", "two lines.txt"},
	} {
		if got := FileName(x.name, x.kind); got != x.want {
			t.Errorf("%q is called %q, want %q", x.name, got, x.want)
		}
		if got := FileName(FileName(x.name, x.kind), x.kind); got != x.want {
			t.Errorf("%q changes when cleaned twice: %q", x.name, got)
		}
	}
	for n, want := range map[int64]string{0: "0 bytes", 1: "1 byte", 482_113: "482 KB", 999_600: "1 MB", 1_240_000: "1.2 MB", 104_857_600: "104.9 MB"} {
		if got := SizeText(n); got != want {
			t.Errorf("%d bytes reads %q, want %q", n, got, want)
		}
	}
}

// A marked still travels independently, even when the clip is a reply and
// the thread already has other pictures in it.
func TestVideoFrameInAThread(t *testing.T) {
	p := newPlace(t)
	robin, sam, chat := p.two()
	root := must(robin.Send(ctx, chat, "", "Track tests", ""))
	clip := must(robin.SendFiles(ctx, chat, "", "The bend", root.ID, []string{p.file("lap.mp4", []byte("clip"))}))
	sam.Sync(ctx, chat)
	if len(clip.Files) != 1 || !clip.Files[0].Video {
		t.Fatalf("video: %+v", clip.Files)
	}
	frame := Frame{Message: clip.ID, File: clip.Files[0].ID, MS: 1150, X: 0.37, Y: 0.82}
	pic := aPicture(128, 96)
	paths := []string{p.file("notes.txt", []byte("text")), p.file("frame.png", pic)}
	x := Extra{Reply: root.ID, Files: paths, Frames: []*Frame{nil, &frame}}
	sam.Local = true
	made := must(sam.SendWith(ctx, chat, "", "Right here", x))
	if !made.Pending || made.Files[0].Frame != nil || made.Files[1].Frame == nil || *made.Files[1].Frame != frame {
		t.Fatalf("waiting offline: %+v", made)
	}
	sam.Local = false
	sam.Sync(ctx, chat)
	robin.Sync(ctx, chat)
	got := must(robin.message(chat, made.ID))
	if got.Thread != root.ID || len(got.Files) != 2 || got.Files[1].Frame == nil || *got.Files[1].Frame != frame || got.Files[0].Frame != nil {
		t.Fatalf("received: %+v", got)
	}
	wrong := must(robin.Send(ctx, chat, "", "Other thread", ""))
	sam.Sync(ctx, chat)
	x.Reply = wrong.ID
	if _, err := sam.SendWith(ctx, chat, "", "", x); code(err) != "bad_frame" {
		t.Fatalf("wrong thread: %v", err)
	}
	x.Reply = clip.ID
	frame.X = 1.2
	if _, err := sam.SendWith(ctx, chat, "", "", x); code(err) != "bad_frame" {
		t.Fatalf("outside picture: %v", err)
	}
	must(robin.Delete(ctx, chat, "", clip.ID))
	still := must(robin.Fetch(ctx, chat, made.ID, got.Files[1].ID, "", nil))
	if len(still) != 1 || !bytes.Equal(read(still[0].Path), pic) || still[0].Frame == nil || still[0].Frame.MS != 1150 {
		t.Fatalf("still after deletion: %+v", still)
	}
}

func TestVideoDeletedWhileFrameIsInDraft(t *testing.T) {
	p := newPlace(t)
	robin, sam, chat := p.two()
	other := must(robin.Send(ctx, chat, "", "Lap times", ""))
	for _, parent := range []string{"", other.ID} {
		clip := must(robin.SendFiles(ctx, chat, "", "Watch the wheel", parent, []string{p.file("kart.mp4", []byte("clip"))}))
		sam.Sync(ctx, chat)
		frame := Frame{Message: clip.ID, File: clip.Files[0].ID, MS: 3333, X: 0.58, Y: 0.53}
		draft := Extra{Reply: clip.Thread, Files: []string{p.file("wheel.png", aPicture(128, 96))}, Frames: []*Frame{&frame}}
		must(robin.Delete(ctx, chat, "", clip.ID))
		sam.Sync(ctx, chat)
		sent := must(sam.SendWith(ctx, chat, "", "Right here", draft))
		robin.Sync(ctx, chat)
		got := must(robin.message(chat, sent.ID))
		if got.Thread != clip.Thread || got.Text != "Right here" || len(got.Files) != 1 || got.Files[0].Frame == nil || *got.Files[0].Frame != frame {
			t.Fatalf("draft after deletion: %+v", got)
		}
		if parent == "" {
			draft.Reply = other.ID
			if _, err := sam.SendWith(ctx, chat, "", "Wrong thread", draft); code(err) != "bad_frame" {
				t.Fatalf("deleted clip in another thread: %v", err)
			}
		}
	}
}
