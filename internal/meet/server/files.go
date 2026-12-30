package server

import (
	"database/sql"
	"encoding/json"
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

// pos is the post that carries a file, onCard for one on a seat's card, onIcon
// for a group's icon, and 0 until there is any of them. next counts the pieces held.
const fileSchema = `
CREATE TABLE IF NOT EXISTS files(chat TEXT NOT NULL, id TEXT NOT NULL, seat TEXT NOT NULL, size INTEGER NOT NULL, next INTEGER NOT NULL DEFAULT 0,
  pos INTEGER NOT NULL DEFAULT 0, expires INTEGER NOT NULL, PRIMARY KEY(chat, id));
CREATE INDEX IF NOT EXISTS files_expires ON files(expires);
`

// A file on a card has no post and never runs out, so nothing makes room by
// deleting it either. The same goes for a group's icon.
const (
	onCard = -1
	onIcon = -2
)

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

// carry ties files to a seat's card and lets go of those it had before, which it
// returns. Whoever reads the chat can see them, as they can the card.
func carry(tx *sql.Tx, chat, seat string, ids []string) (gone []fileRef, err error) {
	if len(ids) > CardFiles {
		return nil, refuse(proto.ErrBadRequest)
	}
	for _, id := range ids {
		f, ok := findFile(tx, chat, id)
		if ok && f.size > PictureBytes {
			return nil, refuse(proto.ErrTooLarge)
		}
		if !ok || f.seat != seat || f.pos != 0 && f.pos != onCard || f.next != proto.Pieces(f.size) {
			return nil, refuse(proto.ErrFileGone)
		}
		if _, err := tx.Exec(`UPDATE files SET pos=?, expires=? WHERE chat=? AND id=?`, onCard, int64(math.MaxInt64), chat, id); err != nil {
			return nil, err
		}
	}
	keep, _ := json.Marshal(append([]string{}, ids...))
	return dropped(tx, `DELETE FROM files WHERE chat=? AND seat=? AND pos=? AND id NOT IN (SELECT value FROM json_each(?)) RETURNING chat, id`, chat, seat, onCard, string(keep))
}

// dropped are the files a statement deletes, which returns their chat and ID.
func dropped(tx *sql.Tx, delete string, args ...any) (gone []fileRef, err error) {
	rows, err := tx.Query(delete, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var f fileRef
		if err := rows.Scan(&f.chat, &f.id); err != nil {
			return nil, err
		}
		gone = append(gone, f)
	}
	return gone, rows.Err()
}

func (d *DB) MayFetch(chat, cred, id string, n int, now int64) error {
	return d.tx(func(tx *sql.Tx) error {
		s, err := reader(tx, chat, cred)
		if err != nil {
			return err
		}
		// A file from before this seat could read is the same as none.
		f, ok := findFile(tx, chat, id)
		if ok && f.pos > 0 {
			var at int64
			tx.QueryRow(`SELECT at FROM log WHERE chat=? AND pos=?`, chat, f.pos).Scan(&at)
			ok = f.pos >= s.from && at >= s.since
		}
		if !ok || f.pos == 0 || f.expires <= now || n < 0 || n >= proto.Pieces(f.size) {
			return refuse(proto.ErrFileGone)
		}
		return nil
	})
}

func (d *DB) DropFiles(now int64) (gone []fileRef, err error) {
	err = d.tx(func(tx *sql.Tx) (err error) {
		gone, err = dropped(tx, `DELETE FROM files WHERE expires<=? RETURNING chat, id`, now)
		return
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

// transfers are the pieces on their way in or out, so that they break off when
// their device is removed or their seat ends.
type activeTransfer struct {
	chat, group, seat, device string
	abort                     func()
}

type transfers struct {
	mu  sync.Mutex
	all map[*activeTransfer]struct{}
}

func (t *transfers) add(tr *activeTransfer) {
	t.mu.Lock()
	defer t.mu.Unlock()
	if t.all == nil {
		t.all = map[*activeTransfer]struct{}{}
	}
	t.all[tr] = struct{}{}
}

func (t *transfers) remove(tr *activeTransfer) {
	t.mu.Lock()
	defer t.mu.Unlock()
	delete(t.all, tr)
}

func (t *transfers) abort(which func(*activeTransfer) bool) {
	t.mu.Lock()
	var gone []*activeTransfer
	for tr := range t.all {
		if which(tr) {
			gone = append(gone, tr)
			delete(t.all, tr)
		}
	}
	t.mu.Unlock()
	for _, tr := range gone {
		tr.abort()
	}
}

func (t *transfers) abortDevice(deviceID string) {
	t.abort(func(tr *activeTransfer) bool { return deviceID != "" && tr.device == deviceID })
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

// piece is one piece on its way. It breaks off when its device is removed or
// its seat ends.
type piece struct {
	activeTransfer
	mu      sync.Mutex
	done    bool
	aborted atomic.Bool
}

// begin counts a piece as on its way. cut makes a read or write that waits for
// the other side give up. The caller checks its seat again after this, so that
// one which ended in between can't slip through.
func (s *Server) begin(chat, cred, seat, group string, cut func(time.Time) error) *piece {
	_, device, _, _ := proto.ParseBearer(cred)
	p := &piece{activeTransfer: activeTransfer{chat: chat, group: group, seat: seat, device: device}}
	p.abort = func() {
		p.aborted.Store(true)
		p.mu.Lock()
		defer p.mu.Unlock()
		if !p.done {
			_ = cut(time.Now())
		}
	}
	s.transfers.add(&p.activeTransfer)
	return p
}

// limit sets how long the piece may take, and reports whether it goes on.
func (p *piece) limit(cut func(time.Time) error, until time.Time) bool {
	p.mu.Lock()
	defer p.mu.Unlock()
	if p.aborted.Load() {
		return false
	}
	_ = cut(until)
	return true
}

func (s *Server) finish(p *piece) {
	s.transfers.remove(&p.activeTransfer)
	p.mu.Lock()
	p.done = true
	p.mu.Unlock()
}

// broken answers for a piece that was broken off.
func (s *Server) broken(w http.ResponseWriter, chat, cred string) {
	_, _, err := s.Store.Watch(chat, cred)
	if err == nil {
		err = refuse(proto.ErrBadRequest)
	}
	w.Header().Set("Connection", "close")
	s.reply(w, nil, err)
}

func (s *Server) putPiece(w http.ResponseWriter, r *http.Request) {
	chat, cred, id, n := r.PathValue("chat"), credential(r), r.PathValue("file"), pieceNumber(r)
	seat, c, err := s.Store.Watch(chat, cred)
	if err == nil {
		_, _, err = s.Store.WantsPiece(chat, cred, id, n)
	}
	if err != nil {
		s.reply(w, nil, err)
		return
	}
	if !s.pieces.enter(s.address(r), PiecesAtOnce, PiecesAtOncePerAddress) {
		s.reply(w, nil, refuse(proto.ErrLimited))
		return
	}
	defer s.pieces.leave(s.address(r))
	cut := http.NewResponseController(w).SetReadDeadline
	p := s.begin(chat, cred, seat, c.Group, cut)
	defer s.finish(p)
	size, wanted, err := s.Store.WantsPiece(chat, cred, id, n)
	if err != nil {
		if p.aborted.Load() {
			w.Header().Set("Connection", "close")
		}
		s.reply(w, nil, err)
		return
	}
	if !p.limit(cut, time.Now().Add(s.PieceTime)) {
		s.broken(w, chat, cred)
		return
	}
	body := abortReader{r: http.MaxBytesReader(w, r.Body, size+1), aborted: &p.aborted}
	if wanted {
		err = s.Blobs.Put(chat, id, n, body, size)
	} else {
		_, err = io.Copy(io.Discard, body)
	}
	if p.aborted.Load() || errors.Is(err, errTransferAborted) {
		s.broken(w, chat, cred)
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
	p.limit(cut, time.Time{})
	next, err := s.Store.GotPiece(chat, cred, id, n)
	if p.aborted.Load() {
		w.Header().Set("Connection", "close")
	}
	s.reply(w, proto.FileProgress{Next: next}, err)
}

func (s *Server) getPiece(w http.ResponseWriter, r *http.Request) {
	chat, cred, id, n := r.PathValue("chat"), credential(r), r.PathValue("file"), pieceNumber(r)
	seat, c, err := s.Store.Read(chat, cred)
	if err != nil {
		s.reply(w, nil, err)
		return
	}
	cut := http.NewResponseController(w).SetWriteDeadline
	p := s.begin(chat, cred, seat, c.Group, cut)
	defer s.finish(p)
	err = s.Store.MayFetch(chat, cred, id, n, s.now())
	var f io.ReadCloser
	var size int64
	if err == nil {
		f, size, err = s.Blobs.Get(chat, id, n)
	}
	if errors.Is(err, os.ErrNotExist) {
		err = refuse(proto.ErrFileGone) // lost with a disk, or deleted by the operator
	}
	if err != nil {
		if p.aborted.Load() {
			w.Header().Set("Connection", "close")
		}
		s.reply(w, nil, err)
		return
	}
	defer f.Close()
	if !p.limit(cut, time.Now().Add(s.PieceTime)) {
		s.broken(w, chat, cred)
		return
	}
	// Sealed bytes. Nothing on the way should guess at what they are.
	w.Header().Set("Content-Type", "application/octet-stream")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	w.Header().Set("Content-Length", strconv.FormatInt(size, 10))
	_, _ = io.Copy(w, abortReader{r: f, aborted: &p.aborted})
	p.limit(cut, time.Time{})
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
