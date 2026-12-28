package server

// Who can put a file on the server, who can get one back, and when it goes.
// Like the other safety tests these drive the real handler over HTTP with only
// what a stranger or a misbehaving member could send.

import (
	"bytes"
	"database/sql"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/meet/proto"
)

func (w *world) begin(p *who, id string, size int64) (int, string) {
	var res proto.FileProgress
	_, code, _ := w.do("POST", "/v1/chats/"+p.chat+"/files", p.cred, proto.BeginFile{ID: id, Size: size}, &res)
	return res.Next, code
}

// raw sends bytes as they are, which pieces are.
func (w *world) raw(method, path, cred string, body []byte) (int, string, []byte) {
	w.t.Helper()
	req, _ := http.NewRequest(method, w.url+path, bytes.NewReader(body))
	req.Header.Set("Authorization", "Bearer "+cred)
	res, err := http.DefaultClient.Do(req)
	if err != nil {
		w.t.Fatal(err)
	}
	defer res.Body.Close()
	b, _ := io.ReadAll(res.Body)
	code := ""
	if res.StatusCode != 200 {
		code = strings.Trim(strings.TrimPrefix(strings.TrimSpace(string(b)), `{"error":`), `"}`)
	}
	return res.StatusCode, code, b
}

func piecePath(chat, id string, n int) string {
	return fmt.Sprintf("/v1/chats/%s/files/%s/%d", chat, id, n)
}

func (w *world) put(p *who, id string, n int, sealed []byte) string {
	_, code, _ := w.raw("PUT", piecePath(p.chat, id, n), p.cred, sealed)
	return code
}

func (w *world) get(p *who, id string, n int) ([]byte, string) {
	_, code, b := w.raw("GET", piecePath(p.chat, id, n), p.cred, nil)
	return b, code
}

// upload sends a whole file and returns its ID and its key.
func (w *world) upload(p *who, plain []byte) (string, []byte) {
	w.t.Helper()
	id, key, size := cryptokit.ID(), cryptokit.Random(32), int64(len(plain))
	if next, code := w.begin(p, id, size); next != 0 || code != "" {
		w.t.Fatalf("begin: %d %s", next, code)
	}
	for n := range proto.Pieces(size) {
		sealed, _ := proto.SealPiece(key, p.chat, id, n, size, plain[min(n*proto.PieceBytes, len(plain)):min((n+1)*proto.PieceBytes, len(plain))])
		if code := w.put(p, id, n, sealed); code != "" {
			w.t.Fatalf("piece %d: %s", n, code)
		}
	}
	return id, key
}

// carry posts a message with files.
func (w *world) carry(p *who, files ...string) string {
	id := cryptokit.ID()
	_, code, _ := w.do("POST", "/v1/chats/"+p.chat+"/log", p.cred, proto.PostRequest{ID: id, Body: p.seal(proto.ForEntry, id, "look"), Files: files}, nil)
	return code
}

func (w *world) share(p *who, plain []byte) (string, []byte) {
	w.t.Helper()
	id, key := w.upload(p, plain)
	if code := w.carry(p, id); code != "" {
		w.t.Fatalf("carry: %s", code)
	}
	return id, key
}

// onDisk counts the files the server holds.
func (w *world) onDisk() (n int) {
	w.s.Blobs.Each(func(string, string) { n++ })
	return
}

func (w *world) later(d time.Duration) { w.mu.Lock(); w.now = w.now.Add(d); w.mu.Unlock() }

func TestAFileGoesToTheOthersWhole(t *testing.T) {
	w := newWorld(t)
	robin := w.start()
	sam := w.mustJoin(robin, "now")
	for _, size := range []int{0, 1, proto.PieceBytes - 1, proto.PieceBytes, 2*proto.PieceBytes + 5} {
		plain := cryptokit.Random(size)
		id, key := w.share(robin, plain)
		var got []byte
		for n := range proto.Pieces(int64(size)) {
			sealed, code := w.get(sam, id, n)
			if code != "" {
				t.Fatalf("%d bytes, piece %d: %s", size, n, code)
			}
			part, err := proto.OpenPiece(key, robin.chat, id, n, int64(size), sealed)
			if err != nil {
				t.Fatal(err)
			}
			got = append(got, part...)
		}
		if !bytes.Equal(got, plain) {
			t.Fatalf("%d bytes came back changed", size)
		}
	}
	// A piece does not open in another place, or as part of a shorter file.
	size := int64(3 * proto.PieceBytes)
	key, id := cryptokit.Random(32), cryptokit.ID()
	sealed, _ := proto.SealPiece(key, robin.chat, id, 1, size, make([]byte, proto.PieceBytes))
	for _, x := range []struct {
		n    int
		size int64
		id   string
	}{{0, size, id}, {2, size, id}, {1, size - proto.PieceBytes, id}, {1, size, cryptokit.ID()}} {
		if _, err := proto.OpenPiece(key, robin.chat, x.id, x.n, x.size, sealed); err == nil {
			t.Errorf("a piece opened as %+v", x)
		}
	}
}

// Only a seat in the chat can fetch a file, and knowing every ID helps nobody.
func TestOnlyASeatCanFetchAFile(t *testing.T) {
	w := newWorld(t)
	robin := w.start()
	id, _ := w.share(robin, []byte("track v2"))
	other := w.start()
	stranger := w.newSeat(robin.chat, cryptokit.Random(32))
	invented := cryptokit.ID()
	for _, cred := range []string{"", "nonsense", stranger.cred, other.cred, robin.id, cryptokit.Hash(robin.cred)} {
		for _, r := range []struct {
			method, path string
			body         []byte
		}{
			{"GET", "/files/" + id + "/0", nil},
			{"PUT", "/files/" + id + "/0", []byte("x")},
			{"POST", "/files", []byte(`{"id":"` + cryptokit.ID() + `","size":3}`)},
		} {
			status, code, real := w.raw(r.method, "/v1/chats/"+robin.chat+r.path, cred, r.body)
			_, _, fake := w.raw(r.method, "/v1/chats/"+invented+r.path, cred, r.body)
			if status != 404 || code != proto.ErrNotFound || !bytes.Equal(real, fake) {
				t.Errorf("%s %s with %q: %d %s, invented chat answered %s", r.method, r.path, cred, status, real, fake)
			}
		}
	}
	// A member of one chat cannot reach another chat's file through their own.
	if _, code := w.get(&who{chat: other.chat, cred: other.cred}, id, 0); code != proto.ErrFileGone {
		t.Errorf("another chat's file: %q", code)
	}
	// Leaving ends it at once.
	sam := w.mustJoin(robin, "all")
	if _, code := w.get(sam, id, 0); code != "" {
		t.Fatalf("Sam is in the chat: %s", code)
	}
	w.end(robin, sam.id)
	if _, code := w.get(sam, id, 0); code != proto.ErrRemoved {
		t.Errorf("after being removed: %q", code)
	}
}

// A file is as visible as the message that carries it, and no more.
func TestFilesFollowTheHistoryRule(t *testing.T) {
	w := newWorld(t)
	robin := w.start()
	before, _ := w.share(robin, []byte("from before"))
	sam := w.mustJoin(robin, "now")
	lee := w.mustJoin(robin, "all")
	after, _ := w.share(robin, []byte("from after"))
	unsent, _ := w.upload(robin, []byte("not sent yet"))
	_, missing := w.get(sam, cryptokit.ID(), 0)
	for _, x := range []struct {
		who  *who
		id   string
		want string
	}{{sam, before, proto.ErrFileGone}, {sam, after, ""}, {lee, before, ""}, {lee, after, ""}, {sam, unsent, proto.ErrFileGone}, {robin, unsent, proto.ErrFileGone}} {
		if _, code := w.get(x.who, x.id, 0); code != x.want {
			t.Errorf("got %q, want %q", code, x.want)
		}
	}
	if missing != proto.ErrFileGone {
		t.Errorf("a file that never was says %q, which gives the others away", missing)
	}
	// Sam cannot bring an earlier file into view by sending it again.
	if code := w.carry(sam, before); code != proto.ErrFileGone {
		t.Errorf("Sam carried a file they cannot see: %q", code)
	}
	if _, code := w.get(sam, before, 0); code != proto.ErrFileGone {
		t.Errorf("and can fetch it now: %q", code)
	}
}

func TestMembersCannotTouchEachOthersUploads(t *testing.T) {
	w := newWorld(t)
	robin := w.start()
	sam := w.mustJoin(robin, "now")
	id, key, size := cryptokit.ID(), cryptokit.Random(32), int64(2*proto.PieceBytes)
	w.begin(robin, id, size)
	first, _ := proto.SealPiece(key, robin.chat, id, 0, size, make([]byte, proto.PieceBytes))
	if code := w.put(sam, id, 0, first); code != proto.ErrFileGone {
		t.Errorf("Sam wrote into Robin's file: %q", code)
	}
	if _, code := w.begin(sam, id, size); code != proto.ErrConflict {
		t.Errorf("Sam took over Robin's ID: %q", code)
	}
	if code := w.put(robin, id, 0, first); code != "" {
		t.Fatal(code)
	}
	// An unfinished file cannot be sent, and pieces go in order, once each.
	if code := w.carry(robin, id); code != proto.ErrFileGone {
		t.Errorf("half a file was sent: %q", code)
	}
	junk := bytes.Repeat([]byte{7}, len(first))
	if code := w.put(robin, id, 0, junk); code != "" {
		t.Errorf("repeating a piece is fine: %q", code)
	}
	if b, _, err := w.s.Blobs.Get(robin.chat, id, 0); err != nil {
		t.Fatal(err)
	} else if got, _ := io.ReadAll(b); !bytes.Equal(got, first) {
		t.Error("a repeated piece replaced the first")
	}
	for _, n := range []string{"2", "-1", "x", "99999999999999999999"} {
		if _, code, _ := w.raw("PUT", "/v1/chats/"+robin.chat+"/files/"+id+"/"+n, robin.cred, first); code != proto.ErrBadRequest {
			t.Errorf("piece %s: %q", n, code)
		}
	}
	for _, b := range [][]byte{first[1:], append(bytes.Clone(first), 1), nil} {
		if code := w.put(robin, id, 1, b); code != proto.ErrBadRequest {
			t.Errorf("a piece of %d bytes: %q", len(b), code)
		}
	}
	if next, code := w.begin(robin, id, size); next != 1 || code != "" {
		t.Errorf("an interrupted upload carries on from %d %q", next, code)
	}
	second, _ := proto.SealPiece(key, robin.chat, id, 1, size, make([]byte, proto.PieceBytes))
	w.put(robin, id, 1, second)
	if code := w.carry(sam, id); code != proto.ErrFileGone {
		t.Errorf("Sam sent Robin's file as their own: %q", code)
	}
	if code := w.carry(robin, id); code != "" {
		t.Error(code)
	}
	if code := w.carry(robin, id); code != proto.ErrFileGone {
		t.Errorf("one file, two messages: %q", code)
	}
}

// Nothing in a request chooses a place on the disk.
func TestAFileCannotLeaveItsFolder(t *testing.T) {
	w := newWorld(t)
	robin := w.start()
	for _, id := range []string{"", "..", "../../server.db", strings.Repeat("A", 32), strings.Repeat("a", 31) + "/", strings.Repeat(".", 32)} {
		if _, code := w.begin(robin, id, 1); code != proto.ErrBadRequest {
			t.Errorf("begin %q: %q", id, code)
		}
		if err := w.s.Blobs.Put(robin.chat, id, 0, strings.NewReader("x"), 1); err == nil {
			t.Errorf("%q was written", id)
		}
		if err := w.s.Blobs.Put(id, cryptokit.ID(), 0, strings.NewReader("x"), 1); err == nil {
			t.Errorf("chat %q was written", id)
		}
		path := "/v1/chats/" + robin.chat + "/files/" + url.PathEscape(id) + "/0"
		if status, _, b := w.raw("GET", path, robin.cred, nil); status == 200 {
			t.Errorf("%s answered %q", path, b)
		}
	}
	if n := w.onDisk(); n != 0 {
		t.Errorf("%d files on the disk", n)
	}
}

func TestAFullStoreStopsFilesAndNotMessages(t *testing.T) {
	w := newWorld(t)
	robin := w.start()
	// Reserved room for unfinished uploads counts before anything is written
	// and is not evicted by another upload.
	w.s.FilesSpace = 100 * proto.PieceBytes
	if _, code := w.begin(robin, cryptokit.ID(), 60*proto.PieceBytes); code != "" {
		t.Fatal(code)
	}
	if _, code := w.begin(robin, cryptokit.ID(), 60*proto.PieceBytes); code != proto.ErrFilesFull {
		t.Errorf("room was promised twice: %q", code)
	}
	kept, _ := w.share(robin, make([]byte, 2*proto.PieceBytes))
	// However much the flag allows, files never take the room messages need.
	// When evicting finished files still cannot free enough, nothing is evicted.
	w.s.FilesSpace, w.s.DiskReserve = 1<<60, 1<<60
	if _, code := w.begin(robin, cryptokit.ID(), 1); code != proto.ErrFilesFull {
		t.Errorf("the disk is nearly full: %q", code)
	}
	if _, code := w.post(robin, "still talking"); code != "" {
		t.Errorf("a message was stopped: %s", code)
	}
	if _, code := w.get(robin, kept, 0); code != "" {
		t.Errorf("a file already here was stopped: %s", code)
	}
	if _, code := w.begin(robin, cryptokit.ID(), FileBytes+1); code != proto.ErrTooLarge {
		t.Errorf("too large: %q", code)
	}
}

func TestFullStoreEvictsOldestFinishedFiles(t *testing.T) {
	w := newWorld(t)
	robin := w.start()
	// Enough room for 3 single-piece files (plus a bit for piece overhead).
	w.s.FilesSpace = 3 * proto.SealedSize(proto.PieceBytes)
	w.s.DiskReserve = 0

	first, _ := w.share(robin, make([]byte, proto.PieceBytes))
	w.later(time.Minute)
	second, _ := w.share(robin, make([]byte, proto.PieceBytes))
	w.later(time.Minute)
	// Leave a third upload in progress; eviction must not touch unfinished uploads.
	pending := cryptokit.ID()
	if _, code := w.begin(robin, pending, proto.PieceBytes); code != "" {
		t.Fatal(code)
	}
	// A fourth upload evicts the oldest finished file (first), keeping second and pending.
	fourth, _ := w.share(robin, make([]byte, proto.PieceBytes))
	if _, code := w.get(robin, first, 0); code != proto.ErrFileGone {
		t.Errorf("oldest file stayed: %q", code)
	}
	if _, code := w.get(robin, second, 0); code != "" {
		t.Errorf("newer file was evicted: %q", code)
	}
	if _, code := w.get(robin, fourth, 0); code != "" {
		t.Errorf("new file missing: %q", code)
	}
	if n := w.onDisk(); n != 2 {
		t.Errorf("%d files on disk, want 2", n)
	}
	// A file larger than FilesSpace fails immediately without evicting anything.
	if _, code := w.begin(robin, cryptokit.ID(), 4*proto.PieceBytes); code != proto.ErrFilesFull {
		t.Errorf("oversized for store: %q", code)
	}
	if _, code := w.get(robin, second, 0); code != "" {
		t.Errorf("second was evicted on impossible upload: %q", code)
	}
	// Reserve pressure also evicts oldest finished files to keep messages safe.
	const piece = proto.PieceBytes + proto.PieceExtra
	disk := &almostFull{w.s.Blobs, 11 * piece}
	w.s.Blobs = disk
	w.s.FilesSpace = 1 << 60
	w.s.DiskReserve = 10 * piece
	// Only 1 piece above reserve, and 1 piece already owed to pending.
	// Uploading a new 1-piece file must evict second (the oldest finished file).
	if _, code := w.begin(robin, cryptokit.ID(), proto.PieceBytes); code != "" {
		t.Fatalf("eviction for disk reserve failed: %q", code)
	}
	if _, code := w.get(robin, second, 0); code != proto.ErrFileGone {
		t.Errorf("second should have been evicted for disk reserve: %q", code)
	}
	if _, code := w.get(robin, fourth, 0); code != "" {
		t.Errorf("fourth should remain after reserve eviction: %q", code)
	}
}

// almostFull is a disk with this much left.
type almostFull struct {
	Blobs
	left int64
}

func (b *almostFull) Room() int64 { return b.left }
func (b *almostFull) Put(chat, file string, n int, r io.Reader, size int64) error {
	b.left -= size
	return b.Blobs.Put(chat, file, n, r, size)
}

// Room promised to files that are still on their way is not promised again, so
// many at once cannot use up what messages need.
func TestTheReserveHolds(t *testing.T) {
	w := newWorld(t)
	const piece = proto.PieceBytes + proto.PieceExtra
	disk := &almostFull{w.s.Blobs, 13 * piece}
	w.s.Blobs, w.s.DiskReserve = disk, 10*piece
	robin := w.start()
	var begun []string
	for range 8 {
		id := cryptokit.ID()
		if _, code := w.begin(robin, id, proto.PieceBytes); code == "" {
			begun = append(begun, id)
		} else if code != proto.ErrFilesFull {
			t.Fatal(code)
		}
	}
	if len(begun) != 3 {
		t.Errorf("%d files were promised room for 3", len(begun))
	}
	for _, id := range begun {
		sealed, _ := proto.SealPiece(cryptokit.Random(32), robin.chat, id, 0, proto.PieceBytes, make([]byte, proto.PieceBytes))
		if code := w.put(robin, id, 0, sealed); code != "" {
			t.Errorf("a promise was broken: %s", code)
		}
	}
	if disk.left < w.s.DiskReserve {
		t.Errorf("files took %d bytes that were kept for messages", w.s.DiskReserve-disk.left)
	}
}

// Empty files take a row and a folder each, so they count for something.
func TestEmptyFilesCount(t *testing.T) {
	w := newWorld(t)
	w.s.FilesSpace, w.s.DiskReserve = 10*smallestFile, 0
	robin := w.start()
	n, code := 0, ""
	for ; n < 100 && code == ""; n++ {
		_, code = w.begin(robin, cryptokit.ID(), 0)
	}
	if n != 11 || code != proto.ErrFilesFull {
		t.Errorf("%d empty files, then %q", n-1, code)
	}
}

func TestFileLimitsForAbuse(t *testing.T) {
	w := newWorld(t)
	w.s.FilesSpace, w.s.DiskReserve = 1<<60, 0
	robin := w.start()
	fill := func(p *who) (n int, code string) {
		for ; n < 100; n++ {
			if _, code = w.begin(p, cryptokit.ID(), FileBytes); code != "" {
				return
			}
		}
		return
	}
	if n, code := fill(robin); code != proto.ErrChatFilesFull || n != 20 {
		t.Errorf("one chat: %d files, then %q", n, code)
	}
	// Another chat does not help, because the address has had its share.
	other := w.start()
	if n, code := fill(other); code != proto.ErrLimited || n != 1 {
		t.Errorf("one address: %d more, then %q", n, code)
	}
	stranger := w.newSeat(robin.chat, cryptokit.Random(32))
	if _, code := w.begin(stranger, cryptokit.ID(), 1); code != proto.ErrNotFound {
		t.Errorf("a stranger at that address learns %q", code)
	}
	w.later(2 * time.Hour)
	if _, code := w.begin(other, cryptokit.ID(), FileBytes); code != "" {
		t.Errorf("an hour later: %q", code)
	}
}

func TestFilesRunOut(t *testing.T) {
	w := newWorld(t)
	robin := w.start()
	sent, _ := w.share(robin, []byte("sent"))
	unsent, _ := w.upload(robin, []byte("never sent"))
	w.s.sweepFiles()
	if n := w.onDisk(); n != 2 {
		t.Fatalf("%d files", n)
	}
	w.later(UnsentFileLife + time.Minute)
	w.s.sweepFiles()
	if n := w.onDisk(); n != 1 {
		t.Errorf("%d files once the unsent one is swept", n)
	}
	if code := w.carry(robin, unsent); code != proto.ErrFileGone {
		t.Errorf("a swept upload was sent: %q", code)
	}
	w.later(FileLife)
	// It is over on time, even before the next sweep.
	if _, code := w.get(robin, sent, 0); code != proto.ErrFileGone {
		t.Errorf("after 30 days: %q", code)
	}
	w.s.sweepFiles()
	if n := w.onDisk(); n != 0 {
		t.Errorf("%d files left", n)
	}
}

func TestFilesGoWhenTheChatDoes(t *testing.T) {
	w := newWorld(t)
	robin := w.start()
	sam := w.mustJoin(robin, "now")
	w.share(robin, []byte("one"))
	w.share(sam, []byte("two"))
	other := w.start()
	w.share(other, []byte("someone else's"))
	w.end(robin, robin.id)
	if n := w.onDisk(); n != 3 {
		t.Fatalf("%d files while Sam is still here", n)
	}
	w.end(sam, sam.id)
	if n := w.onDisk(); n != 1 {
		t.Errorf("%d files after everyone left", n)
	}
}

// What a database leaves beside it would be written over the restored one.
func TestARestoreWantsAnEmptyPlace(t *testing.T) {
	w := newWorld(t)
	w.start()
	var snap bytes.Buffer
	if err := Snapshot(w.dir(), &snap); err != nil {
		t.Fatal(err)
	}
	for _, left := range []string{"server.db", "server.db-wal", "server.db-shm", "server.db-journal"} {
		to := filepath.Join(t.TempDir(), "again")
		if err := errors.Join(os.Mkdir(to, 0700), os.WriteFile(filepath.Join(to, left), []byte("x"), 0600)); err != nil {
			t.Fatal(err)
		}
		if _, err := Restore(to, bytes.NewReader(snap.Bytes())); err == nil || !strings.Contains(err.Error(), "already holds") {
			t.Errorf("restoring beside %s: %v", left, err)
		}
	}
	if _, err := Restore(filepath.Join(t.TempDir(), "again"), &snap); err != nil {
		t.Error(err)
	}
}

// A backup holds no files. After a restore the database may remember some
// that are not on the disk, and the disk may hold some it has never heard of.
func TestSnapshotsHoldNoFilesAndARestoreForgetsThem(t *testing.T) {
	w := newWorld(t)
	robin := w.start()
	plain := bytes.Repeat([]byte("ghost lap "), 40000) // more than an empty database
	id, _ := w.share(robin, plain)
	db := w.s.Store.(*DB)
	dir := filepath.Dir(db.blobs.(disk).dir)
	sealed, _, _ := w.s.Blobs.Get(robin.chat, id, 0)
	piece, _ := io.ReadAll(sealed)
	sealed.Close()
	var snap bytes.Buffer
	if err := Snapshot(dir, &snap); err != nil {
		t.Fatal(err)
	}
	if bytes.Contains(snap.Bytes(), piece[:64]) || snap.Len() > len(plain) {
		t.Fatal("the snapshot holds a file")
	}
	to := filepath.Join(t.TempDir(), "again")
	if _, err := Restore(to, &snap); err != nil {
		t.Fatal(err)
	}
	again, err := Open(to)
	if err != nil {
		t.Fatal(err)
	}
	defer again.Close()
	s, _ := New(again)
	again.blobs.Put(robin.chat, cryptokit.ID(), 0, strings.NewReader("x"), 1) // nothing remembers this one
	if err := again.MayFetch(robin.chat, robin.cred, id, 0, s.now()); err != nil {
		t.Fatalf("the database remembers it: %v", err)
	}
	s.sweepFiles()
	if err := again.MayFetch(robin.chat, robin.cred, id, 0, s.now()); err == nil || err.(*proto.Error).Code != proto.ErrFileGone {
		t.Errorf("a file that is not there: %v", err)
	}
	n := 0
	again.blobs.Each(func(string, string) { n++ })
	if n != 0 {
		t.Errorf("%d strays left", n)
	}
}

// An operator answers a report by deleting a chat's files while the server runs.
func TestAnOperatorDeletesAChatsFiles(t *testing.T) {
	w := newWorld(t)
	robin := w.start()
	id, _ := w.share(robin, []byte("reported"))
	dir := filepath.Dir(w.s.Store.(*DB).blobs.(disk).dir)
	if _, err := DeleteChatFiles(dir, "../"+robin.chat); err == nil {
		t.Error("that is not a chat's ID")
	}
	if n, err := DeleteChatFiles(dir, robin.chat); err != nil || n != 1 {
		t.Fatal(n, err)
	}
	if _, code := w.get(robin, id, 0); code != proto.ErrFileGone || w.onDisk() != 0 {
		t.Errorf("%q, and %d on the disk", code, w.onDisk())
	}
	if _, code := w.post(robin, "carrying on"); code != "" {
		t.Error(code)
	}
}

// A piece sent a byte at a time, or cut off, is dropped and leaves nothing.
func TestSlowPiecesAreCutOff(t *testing.T) {
	w := newWorld(t)
	w.s.PieceTime = 300 * time.Millisecond
	robin := w.start()
	id := cryptokit.ID()
	w.begin(robin, id, 1000)
	u, _ := url.Parse(w.url)
	c, err := net.Dial("tcp", u.Host)
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	fmt.Fprintf(c, "PUT %s HTTP/1.1\r\nHost: x\r\nAuthorization: Bearer %s\r\nContent-Length: %d\r\n\r\nabc", piecePath(robin.chat, id, 0), robin.cred, proto.PieceSize(1000, 0))
	c.SetReadDeadline(time.Now().Add(5 * time.Second))
	start := time.Now()
	io.ReadAll(c)
	if time.Since(start) > 4*time.Second {
		t.Error("the connection was held open")
	}
	dir, _ := w.s.Blobs.(disk).path(robin.chat, id)
	if left, _ := os.ReadDir(dir); len(left) != 0 {
		t.Errorf("%d pieces left behind", len(left))
	}
	if next, _ := w.begin(robin, id, 1000); next != 0 {
		t.Errorf("the piece counted")
	}
}

// A server from before files gains them when it is opened.
func TestAnOlderServerGainsFiles(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "server")
	os.MkdirAll(dir, 0700)
	old, _ := sql.Open("sqlite", dsn(filepath.Join(dir, "server.db"), false))
	if _, err := old.Exec(schema); err != nil {
		t.Fatal(err)
	}
	old.Close()
	db, err := Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	if known, err := db.Files(); err != nil || len(known) != 0 {
		t.Fatal(known, err)
	}
}

func TestChargesAgree(t *testing.T) {
	db, err := Open(filepath.Join(t.TempDir(), "server"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	for _, size := range []int64{0, 1, proto.PieceBytes, proto.PieceBytes + 1, FileBytes} {
		db.db.Exec(`DELETE FROM files`)
		db.db.Exec(`INSERT INTO files(chat, id, seat, size, expires) VALUES('c','f','s',?,0)`, size)
		var got, owed, pieces int64
		for n := range proto.Pieces(size) {
			db.db.QueryRow(`SELECT `+chargeSQL+`, `+owedSQL+` FROM files`).Scan(&got, &owed)
			if got != charge(size) || owed != charge(size)-pieces {
				t.Errorf("%d: %d in SQL, %d in Go. After %d pieces %d is owed", size, got, charge(size), n, owed)
			}
			pieces += proto.PieceSize(size, n)
			db.db.Exec(`UPDATE files SET next=next+1`)
		}
		db.db.QueryRow(`SELECT ` + owedSQL + ` FROM files`).Scan(&owed)
		if owed != 0 || pieces != proto.SealedSize(size) {
			t.Errorf("%d: %d is owed for a whole file of %d", size, owed, pieces)
		}
	}
}
