package server

import (
	"database/sql"
	"errors"
	"io"
	"math"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"sync"
	"sync/atomic"
	"syscall"
	"time"

	"github.com/marcus/hilltop/internal/meet/proto"
)

// FileStore is what the database remembers about files: who sent each, how
// big it is, how much of it has arrived and which post carries it. The files
// themselves are in Blobs. Like the rest of Store, each method is one
// transaction that checks the caller's seat itself.
type FileStore interface {
	// BeginFile reserves room within the limits, or finds the same upload
	// again. space is for all files together. room says how much the disk can
	// still take. fresh reports a new reservation. When space or room is low,
	// it evicts the oldest finished files first and returns them so the
	// caller deletes their blobs.
	BeginFile(chat, cred string, r proto.BeginFile, space int64, room func() int64, now int64) (next int, fresh bool, evicted []fileRef, err error)
	// WantsPiece reports how long piece n must be, and whether it is needed.
	WantsPiece(chat, cred, id string, n int) (size int64, wanted bool, err error)
	// GotPiece records that piece n is safely held.
	GotPiece(chat, cred, id string, n int) (next int, err error)
	// MayFetch allows a seat a piece of a file carried by a post it can read.
	MayFetch(chat, cred, id string, n int, now int64) error
	// DropFiles forgets files that ran out or were never sent, and returns them.
	DropFiles(now int64) ([]fileRef, error)
	// Files lists every file remembered, and whether any of it has arrived.
	Files() (map[fileRef]bool, error)
	ForgetFile(f fileRef) error
	// Blobs is where the files themselves are kept, beside the database.
	Blobs() Blobs
}

type fileRef struct{ chat, id string }

// pos is the post that carries a file, and 0 until there is one. next counts
// the pieces held.
const fileSchema = `
CREATE TABLE IF NOT EXISTS files(chat TEXT NOT NULL, id TEXT NOT NULL, seat TEXT NOT NULL, size INTEGER NOT NULL, next INTEGER NOT NULL DEFAULT 0,
  pos INTEGER NOT NULL DEFAULT 0, expires INTEGER NOT NULL, PRIMARY KEY(chat, id));
CREATE INDEX IF NOT EXISTS files_expires ON files(expires);
`

// charge is what a file counts for: its sealed size, and never less than
// smallestFile, so that thousands of empty ones still add up.
func charge(size int64) int64 { return max(proto.SealedSize(size), smallestFile) }

// The same in SQL, and how much of it has not arrived yet.
const (
	chargeSQL = `MAX(65536, size + MAX(1, (size + 1048575) / 1048576) * 28)`
	owedSQL   = `MAX(0, ` + chargeSQL + ` - next * 1048604)`
)

type fileRow struct {
	seat      string
	size, pos int64
	expires   int64
	next      int
}

func findFile(tx *sql.Tx, chat, id string) (f fileRow, ok bool) {
	err := tx.QueryRow(`SELECT seat, size, next, pos, expires FROM files WHERE chat=? AND id=?`, chat, id).Scan(&f.seat, &f.size, &f.next, &f.pos, &f.expires)
	return f, err == nil
}

func (d *DB) BeginFile(chat, cred string, r proto.BeginFile, space int64, room func() int64, now int64) (next int, fresh bool, evicted []fileRef, err error) {
	err = d.tx(func(tx *sql.Tx) error {
		s, err := member(tx, chat, cred)
		if err != nil {
			return err
		}
		if !proto.ValidID(r.ID, 16) || r.Size < 0 {
			return refuse(proto.ErrBadRequest)
		}
		if r.Size > FileBytes {
			return refuse(proto.ErrTooLarge)
		}
		if f, ok := findFile(tx, chat, r.ID); ok {
			if f.seat != s.id || f.size != r.Size {
				return refuse(proto.ErrConflict)
			}
			next = f.next
			return nil
		}
		need := charge(r.Size)
		var all, owed, here int64
		if err := tx.QueryRow(`SELECT COALESCE(SUM(`+chargeSQL+`), 0), COALESCE(SUM(`+owedSQL+`), 0), COALESCE(SUM(`+chargeSQL+`) FILTER (WHERE chat=?), 0) FROM files`, chat).Scan(&all, &owed, &here); err != nil {
			return err
		}
		if here+need > ChatFileBytes {
			return refuse(proto.ErrChatFilesFull)
		}
		if need > space {
			return refuse(proto.ErrFilesFull)
		}
		// Room already promised is not room. The disk is asked last, so that a
		// piece landing meanwhile counts twice rather than not at all.
		free := room()
		var victim []fileRef
		if all+need > space || owed+need > free {
			rows, err := tx.Query(`SELECT chat, id, size FROM files WHERE pos > 0 ORDER BY expires ASC, rowid ASC`)
			if err != nil {
				return err
			}
			type candidate struct {
				ref  fileRef
				size int64
			}
			var cands []candidate
			for rows.Next() {
				var c candidate
				if err := rows.Scan(&c.ref.chat, &c.ref.id, &c.size); err != nil {
					rows.Close()
					return err
				}
				cands = append(cands, c)
			}
			rows.Close()
			if err := rows.Err(); err != nil {
				return err
			}
			var reclaimedCharge, reclaimedDisk int64
			for _, c := range cands {
				if all-reclaimedCharge+need <= space && owed+need-reclaimedDisk <= free {
					break
				}
				victim = append(victim, c.ref)
				reclaimedCharge += charge(c.size)
				reclaimedDisk += proto.SealedSize(c.size)
			}
			if all-reclaimedCharge+need > space || owed+need-reclaimedDisk > free {
				return refuse(proto.ErrFilesFull)
			}
			for _, v := range victim {
				if _, err := tx.Exec(`DELETE FROM files WHERE chat=? AND id=?`, v.chat, v.id); err != nil {
					return err
				}
			}
		}
		fresh = true
		evicted = victim
		_, err = tx.Exec(`INSERT INTO files(chat, id, seat, size, expires) VALUES(?,?,?,?,?)`, chat, r.ID, s.id, r.Size, now+UnsentFileLife.Milliseconds())
		return err
	})
	if err != nil {
		evicted = nil
	}
	return
}

func (d *DB) WantsPiece(chat, cred, id string, n int) (size int64, wanted bool, err error) {
	err = d.tx(func(tx *sql.Tx) error {
		s, err := member(tx, chat, cred)
		if err != nil {
			return err
		}
		f, ok := findFile(tx, chat, id)
		if !ok || f.seat != s.id {
			return refuse(proto.ErrFileGone)
		}
		if n < 0 || n >= proto.Pieces(f.size) || n > f.next {
			return refuse(proto.ErrBadRequest)
		}
		// A piece already held is never written over.
		size, wanted = proto.PieceSize(f.size, n), n == f.next
		return nil
	})
	return
}

func (d *DB) GotPiece(chat, cred, id string, n int) (next int, err error) {
	err = d.tx(func(tx *sql.Tx) error {
		s, err := member(tx, chat, cred)
		if err != nil {
			return err
		}
		if _, err := tx.Exec(`UPDATE files SET next=next+1 WHERE chat=? AND id=? AND seat=? AND next=?`, chat, id, s.id, n); err != nil {
			return err
		}
		f, ok := findFile(tx, chat, id)
		if !ok {
			return refuse(proto.ErrFileGone)
		}
		next = f.next
		return nil
	})
	return
}

// attach ties files to the post that carries them, in the same transaction as
// the post. From then on they are as visible as the post is.
func attach(tx *sql.Tx, chat, seat string, pos, now int64, ids []string) error {
	if len(ids) > proto.MessageFiles {
		return refuse(proto.ErrBadRequest)
	}
	for _, id := range ids {
		f, ok := findFile(tx, chat, id)
		if !ok || f.seat != seat || f.pos != 0 || f.next != proto.Pieces(f.size) {
			return refuse(proto.ErrFileGone)
		}
		if _, err := tx.Exec(`UPDATE files SET pos=?, expires=? WHERE chat=? AND id=?`, pos, now+FileLife.Milliseconds(), chat, id); err != nil {
			return err
		}
	}
	return nil
}

func (d *DB) MayFetch(chat, cred, id string, n int, now int64) error {
	return d.tx(func(tx *sql.Tx) error {
		s, err := member(tx, chat, cred)
		if err != nil {
			return err
		}
		// A file from before this seat could read is the same as none.
		f, ok := findFile(tx, chat, id)
		if !ok || f.pos == 0 || f.pos < s.from || f.expires <= now || n < 0 || n >= proto.Pieces(f.size) {
			return refuse(proto.ErrFileGone)
		}
		return nil
	})
}

func (d *DB) DropFiles(now int64) (gone []fileRef, err error) {
	err = d.tx(func(tx *sql.Tx) error {
		rows, err := tx.Query(`DELETE FROM files WHERE expires<=? RETURNING chat, id`, now)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var f fileRef
			if err := rows.Scan(&f.chat, &f.id); err != nil {
				return err
			}
			gone = append(gone, f)
		}
		return rows.Err()
	})
	return
}

func (d *DB) Files() (map[fileRef]bool, error) {
	out := map[fileRef]bool{}
	err := d.tx(func(tx *sql.Tx) error {
		rows, err := tx.Query(`SELECT chat, id, next>0 FROM files`)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var f fileRef
			var started bool
			if err := rows.Scan(&f.chat, &f.id, &started); err != nil {
				return err
			}
			out[f] = started
		}
		return rows.Err()
	})
	return out, err
}

func (d *DB) ForgetFile(f fileRef) error {
	_, err := d.db.Exec(`DELETE FROM files WHERE chat=? AND id=?`, f.chat, f.id)
	return err
}

func (d *DB) Blobs() Blobs { return d.blobs }

// DeleteChatFiles is what an operator can do about a report. The chat carries
// on, and its files read like any that ran out. The server may be running. It
// says how many files there were, and never makes a server out of a folder
// that isn't one.
func DeleteChatFiles(dir, chat string) (n int64, err error) {
	if !proto.ValidID(chat, 16) {
		return 0, errors.New("a chat's ID is 32 letters and digits, as `chats --json` shows it")
	}
	if _, err := os.Stat(filepath.Join(dir, "server.db")); err != nil {
		return 0, errors.New("there is no server in that folder")
	}
	db, err := Open(dir)
	if err != nil {
		return 0, err
	}
	defer db.Close()
	var known bool
	if err := db.db.QueryRow(`SELECT EXISTS(SELECT 1 FROM chats WHERE id=?)`, chat).Scan(&known); err != nil {
		return 0, err
	} else if !known {
		return 0, errors.New("that server has no chat with that ID")
	}
	res, err := db.db.Exec(`DELETE FROM files WHERE chat=?`, chat)
	if err != nil {
		return 0, err
	}
	n, _ = res.RowsAffected()
	return n, db.blobs.DeleteChat(chat)
}

// The handlers.

func (s *Server) beginFile(w http.ResponseWriter, r *http.Request) {
	var req proto.BeginFile
	if err := s.read(w, r, RequestBytes, &req); err != nil {
		s.reply(w, nil, err)
		return
	}
	chat, cred := r.PathValue("chat"), credential(r)
	if s.spent(r, "file bytes", 0, FileBytesPerHour, time.Hour) {
		// Only a seat is told to slow down. A stranger learns nothing new.
		if _, _, err := s.Store.Watch(chat, cred); err != nil {
			s.reply(w, nil, err)
			return
		}
		s.reply(w, nil, refuse(proto.ErrLimited))
		return
	}
	room := func() int64 {
		if n := s.Blobs.Room(); n >= 0 {
			return n - s.DiskReserve
		}
		return math.MaxInt64
	}
	next, fresh, evicted, err := s.Store.BeginFile(chat, cred, req, s.FilesSpace, room, s.now())
	for _, f := range evicted {
		s.Blobs.Delete(f.chat, f.id)
	}
	if fresh {
		s.spent(r, "file bytes", charge(req.Size), FileBytesPerHour, time.Hour)
	}
	s.reply(w, proto.FileProgress{Next: next}, err)
}

// pieceNumber reads {n}. Anything else is a piece no file has.
func pieceNumber(r *http.Request) int {
	n, err := strconv.Atoi(r.PathValue("n"))
	if err != nil {
		return -1
	}
	return n
}

var errTransferAborted = errors.New("transfer aborted")

// transfers tracks in-flight file uploads and downloads belonging to account
// devices so sign-out or removal aborts them immediately.
type activeTransfer struct {
	abort func()
}

type transfers struct {
	mu    sync.Mutex
	byDev map[string]map[*activeTransfer]struct{}
}

func (t *transfers) register(deviceID string, abort func()) *activeTransfer {
	if deviceID == "" {
		return nil
	}
	tr := &activeTransfer{abort: abort}
	t.mu.Lock()
	defer t.mu.Unlock()
	if t.byDev == nil {
		t.byDev = map[string]map[*activeTransfer]struct{}{}
	}
	if t.byDev[deviceID] == nil {
		t.byDev[deviceID] = map[*activeTransfer]struct{}{}
	}
	t.byDev[deviceID][tr] = struct{}{}
	return tr
}

func (t *transfers) unregister(deviceID string, tr *activeTransfer) {
	if deviceID == "" || tr == nil {
		return
	}
	t.mu.Lock()
	defer t.mu.Unlock()
	if set := t.byDev[deviceID]; set != nil {
		delete(set, tr)
		if len(set) == 0 {
			delete(t.byDev, deviceID)
		}
	}
}

func (t *transfers) abortDevice(deviceID string) {
	if deviceID == "" {
		return
	}
	t.mu.Lock()
	set := t.byDev[deviceID]
	delete(t.byDev, deviceID)
	t.mu.Unlock()
	for tr := range set {
		tr.abort()
	}
}

type abortReader struct {
	r       io.Reader
	aborted *atomic.Bool
}

func (a abortReader) Read(p []byte) (int, error) {
	if a.aborted.Load() {
		return 0, errTransferAborted
	}
	n, err := a.r.Read(p)
	if a.aborted.Load() {
		return 0, errTransferAborted
	}
	return n, err
}

func (s *Server) putPiece(w http.ResponseWriter, r *http.Request) {
	chat, cred, id, n := r.PathValue("chat"), credential(r), r.PathValue("file"), pieceNumber(r)
	size, wanted, err := s.Store.WantsPiece(chat, cred, id, n)
	if err != nil {
		s.reply(w, nil, err)
		return
	}
	if !s.pieces.enter(s.address(r), PiecesAtOnce, PiecesAtOncePerAddress) {
		s.reply(w, nil, refuse(proto.ErrLimited))
		return
	}
	defer s.pieces.leave(s.address(r))
	rc := http.NewResponseController(w)
	var deadlineMu sync.Mutex
	var done bool
	var aborted atomic.Bool
	_, deviceID, _, _ := proto.ParseBearer(cred)
	if deviceID != "" {
		tr := s.transfers.register(deviceID, func() {
			aborted.Store(true)
			deadlineMu.Lock()
			if !done {
				_ = rc.SetReadDeadline(time.Now())
			}
			deadlineMu.Unlock()
		})
		defer func() {
			s.transfers.unregister(deviceID, tr)
			deadlineMu.Lock()
			done = true
			deadlineMu.Unlock()
		}()
		// Re-check after registering so a revocation between WantsPiece and
		// registration cannot slip through.
		size, wanted, err = s.Store.WantsPiece(chat, cred, id, n)
		if err != nil {
			if aborted.Load() {
				w.Header().Set("Connection", "close")
			}
			s.reply(w, nil, err)
			return
		}
	}
	deadlineMu.Lock()
	if aborted.Load() {
		deadlineMu.Unlock()
		w.Header().Set("Connection", "close")
		s.reply(w, nil, refuse(proto.ErrDeviceRemoved))
		return
	}
	_ = rc.SetReadDeadline(time.Now().Add(s.PieceTime))
	deadlineMu.Unlock()
	var body io.Reader = http.MaxBytesReader(w, r.Body, size+1)
	if deviceID != "" {
		body = abortReader{r: body, aborted: &aborted}
	}
	if wanted {
		err = s.Blobs.Put(chat, id, n, body, size)
	} else {
		_, err = io.Copy(io.Discard, body)
	}
	if aborted.Load() || errors.Is(err, errTransferAborted) {
		w.Header().Set("Connection", "close")
		s.reply(w, nil, refuse(proto.ErrDeviceRemoved))
		return
	}
	if err != nil {
		// Cut short, too slow, too long or no room. Close the connection
		// instead of waiting for the rest.
		w.Header().Set("Connection", "close")
		code := proto.ErrBadRequest
		if errors.Is(err, syscall.ENOSPC) || errors.Is(err, syscall.EDQUOT) {
			code = proto.ErrFilesFull
		}
		s.reply(w, nil, refuse(code))
		return
	}
	deadlineMu.Lock()
	if !aborted.Load() {
		_ = rc.SetReadDeadline(time.Time{})
	}
	deadlineMu.Unlock()
	next, err := s.Store.GotPiece(chat, cred, id, n)
	if aborted.Load() {
		w.Header().Set("Connection", "close")
	}
	s.reply(w, proto.FileProgress{Next: next}, err)
}

func (s *Server) getPiece(w http.ResponseWriter, r *http.Request) {
	chat, cred, id, n := r.PathValue("chat"), credential(r), r.PathValue("file"), pieceNumber(r)
	if err := s.Store.MayFetch(chat, cred, id, n, s.now()); err != nil {
		s.reply(w, nil, err)
		return
	}
	rc := http.NewResponseController(w)
	var deadlineMu sync.Mutex
	var done bool
	var aborted atomic.Bool
	_, deviceID, _, _ := proto.ParseBearer(cred)
	if deviceID != "" {
		tr := s.transfers.register(deviceID, func() {
			aborted.Store(true)
			deadlineMu.Lock()
			if !done {
				_ = rc.SetWriteDeadline(time.Now())
			}
			deadlineMu.Unlock()
		})
		defer func() {
			s.transfers.unregister(deviceID, tr)
			deadlineMu.Lock()
			done = true
			deadlineMu.Unlock()
		}()
		if err := s.Store.MayFetch(chat, cred, id, n, s.now()); err != nil {
			if aborted.Load() {
				w.Header().Set("Connection", "close")
			}
			s.reply(w, nil, err)
			return
		}
	}
	f, size, err := s.Blobs.Get(chat, id, n)
	if errors.Is(err, os.ErrNotExist) {
		err = refuse(proto.ErrFileGone) // lost with a disk, or deleted by the operator
	}
	if err != nil {
		if aborted.Load() {
			w.Header().Set("Connection", "close")
		}
		s.reply(w, nil, err)
		return
	}
	defer f.Close()
	deadlineMu.Lock()
	if aborted.Load() {
		deadlineMu.Unlock()
		w.Header().Set("Connection", "close")
		s.reply(w, nil, refuse(proto.ErrDeviceRemoved))
		return
	}
	_ = rc.SetWriteDeadline(time.Now().Add(s.PieceTime))
	deadlineMu.Unlock()
	// Sealed bytes. Nothing on the way should guess at what they are.
	w.Header().Set("Content-Type", "application/octet-stream")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	w.Header().Set("Content-Length", strconv.FormatInt(size, 10))
	var src io.Reader = f
	if deviceID != "" {
		src = abortReader{r: f, aborted: &aborted}
	}
	_, _ = io.Copy(w, src)
	deadlineMu.Lock()
	if !aborted.Load() {
		_ = rc.SetWriteDeadline(time.Time{})
	}
	deadlineMu.Unlock()
}

// sweepFiles deletes what ran out, then puts the disk and the database in step.
// They part when a chat is deleted as the server stops, or after a restore,
// when the database remembers files that were not in its backup.
func (s *Server) sweepFiles() {
	gone, err := s.Store.DropFiles(s.now())
	if err != nil {
		return
	}
	for _, f := range gone {
		s.Blobs.Delete(f.chat, f.id)
	}
	// The disk is read first. Every file on it was in the database before its
	// first piece was written, so one the database no longer knows is over.
	held := map[fileRef]bool{}
	if s.Blobs.Each(func(chat, id string) { held[fileRef{chat, id}] = true }) != nil {
		return
	}
	known, err := s.Store.Files()
	if err != nil {
		return
	}
	for f := range held {
		if _, ok := known[f]; !ok {
			s.Blobs.Delete(f.chat, f.id)
		}
	}
	for f, started := range known {
		if held[f] || !started {
			continue
		}
		// It may have begun since the disk was read, so look once more.
		if p, _, err := s.Blobs.Get(f.chat, f.id, 0); err == nil {
			p.Close()
		} else if errors.Is(err, os.ErrNotExist) {
			s.Store.ForgetFile(f)
		}
	}
}

// spent counts bytes against an address and reports whether it has used up
// its share.
func (s *Server) spent(r *http.Request, what string, n, limit int64, window time.Duration) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	x := s.rate(what+" "+s.address(r), window)
	x.n += int(n)
	return int64(x.n) >= limit
}

// gate counts what is going on at once, in all and by address.
type gate struct {
	mu        sync.Mutex
	open      int
	addresses map[string]int
}

func (g *gate) enter(address string, most, each int) bool {
	g.mu.Lock()
	defer g.mu.Unlock()
	if g.open >= most || g.addresses[address] >= each {
		return false
	}
	if g.addresses == nil {
		g.addresses = map[string]int{}
	}
	g.open++
	g.addresses[address]++
	return true
}

func (g *gate) leave(address string) {
	g.mu.Lock()
	defer g.mu.Unlock()
	g.open--
	if g.addresses[address]--; g.addresses[address] <= 0 {
		delete(g.addresses, address)
	}
}
