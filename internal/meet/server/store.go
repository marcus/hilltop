package server

import (
	"context"
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strings"
	"time"

	_ "modernc.org/sqlite"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/meet/proto"
	"github.com/marcus/hilltop/internal/storage"
)

// Store is everything the server remembers. Each method is one transaction
// that checks the caller's seat itself, so a seat that has just left or been
// removed is refused by the very next call.
type Store interface {
	Epoch() (epoch, prev string, err error)
	CreateChat(r proto.CreateChat, now int64) (Change, error)
	AddLink(chat, cred string, l proto.CreateLink, now int64) (Change, error)
	RevokeLink(chat, cred, link string) (Change, error)
	Look(link, proofHash string, now int64) (proto.LookResponse, error)
	Join(link string, r proto.JoinRequest, now int64) (proto.JoinResponse, Change, error)
	Log(chat, cred string, after int64) (proto.LogResponse, error)
	Post(chat, cred string, r proto.PostRequest, now int64) (int64, Change, error)
	State(chat, cred string, now int64) (proto.StateResponse, error)
	PutSeat(chat, cred string, r proto.PutSeat) (ver int64, c Change, err error)
	EndSeat(chat, cred, target string, r proto.EndRequest, now int64) (Change, error)
	OnlyChat(chat, cred, target string, r proto.PutOnlyChat, now int64) (Change, error)
	Replay(chat, cred string, r proto.ReplayRequest, now int64) (Change, error)
	Watch(chat, cred string) (seat string, c Change, err error)
	Sweep(now int64) error
	AccountStore
	FileStore
	PushStore
	GroupStore
	InvitationStore
	Close() error
}

// Change is what a committed write tells open streams.
type Change struct {
	Chat            string
	Group           string // the first chat of the group that Chat is beside
	Head            int64
	Rev             int64
	Ended           []string     // seats whose place just ended
	Reason          string       // why, for Ended: left or removed
	Deleted         bool         // the last seat left and the chat is gone
	RotatedCred     string       // old single-device cred_hash invalidated by rotation
	RotatedSeat     string       // seat whose credential was rotated
	RotatedByDevice string       // device ID that performed the rotation (kept open)
	Push            []PushTarget // phones to tell, once this is committed
	// Chats is for the first chat of a group. Only the seats in it hear of the
	// change, each with its own count.
	Chats map[string]int64
	More  []Change // in other chats of the same group
}

type DB struct {
	db    *sql.DB
	blobs Blobs
}

const schema = `
CREATE TABLE IF NOT EXISTS meta(key TEXT PRIMARY KEY, value TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS chats(id TEXT PRIMARY KEY, head INTEGER NOT NULL, rev INTEGER NOT NULL, bytes INTEGER NOT NULL, base INTEGER NOT NULL DEFAULT 0, created INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS seats(chat TEXT NOT NULL, id TEXT NOT NULL, cred_hash TEXT NOT NULL, from_pos INTEGER NOT NULL, invited_by TEXT NOT NULL, joined INTEGER NOT NULL, card BLOB, marker BLOB, state TEXT NOT NULL, ended INTEGER NOT NULL DEFAULT 0, PRIMARY KEY(chat, id));
CREATE UNIQUE INDEX IF NOT EXISTS seats_cred ON seats(chat, cred_hash);
CREATE TABLE IF NOT EXISTS log(chat TEXT NOT NULL, pos INTEGER NOT NULL, id TEXT NOT NULL, kind TEXT NOT NULL, seat TEXT NOT NULL, by TEXT NOT NULL DEFAULT '', at INTEGER NOT NULL, body BLOB, sig BLOB, PRIMARY KEY(chat, pos));
CREATE UNIQUE INDEX IF NOT EXISTS log_id ON log(chat, id);
CREATE INDEX IF NOT EXISTS log_at ON log(chat, at);
CREATE TABLE IF NOT EXISTS links(id TEXT PRIMARY KEY, chat TEXT NOT NULL, proof_hash TEXT NOT NULL, note BLOB, made_by TEXT NOT NULL, history TEXT NOT NULL, expires INTEGER NOT NULL, state TEXT NOT NULL, used_by TEXT NOT NULL DEFAULT '');
CREATE INDEX IF NOT EXISTS links_chat ON links(chat);
`

func dsn(path string, readonly bool) string {
	mode := ""
	if readonly {
		mode = "&mode=ro"
	}
	return "file:" + path + "?_pragma=busy_timeout(10000)&_pragma=journal_mode(WAL)&_pragma=synchronous(FULL)&_txlock=immediate" + mode
}

// Open creates or opens the server's database in a private directory.
func Open(dir string) (*DB, error) {
	if err := storage.PrivateDir(dir); err != nil {
		return nil, err
	}
	path := filepath.Join(dir, "server.db")
	db, err := sql.Open("sqlite", dsn(path, false))
	if err != nil {
		return nil, errors.New("cannot open the server database")
	}
	db.SetMaxOpenConns(1)
	if _, err := db.Exec(schema + fileSchema + pushSchema); err != nil {
		db.Close()
		return nil, fmt.Errorf("cannot prepare the server database: %w", err)
	}
	if err := migrateAccounts(db); err != nil {
		db.Close()
		return nil, fmt.Errorf("cannot migrate accounts schema: %w", err)
	}
	if err := migrateGroups(db); err != nil {
		db.Close()
		return nil, fmt.Errorf("cannot prepare the server database: %w", err)
	}
	if err := migrateInvitations(db); err != nil {
		db.Close()
		return nil, fmt.Errorf("cannot prepare the server database: %w", err)
	}
	if err := migrateDeletes(db); err != nil {
		db.Close()
		return nil, fmt.Errorf("cannot prepare the server database: %w", err)
	}
	if err := migrateAgents(db); err != nil {
		db.Close()
		return nil, fmt.Errorf("cannot prepare the server database: %w", err)
	}
	if err := migrateOnlyChat(db); err != nil {
		db.Close()
		return nil, fmt.Errorf("cannot prepare the server database: %w", err)
	}
	if _, err := db.Exec(`INSERT OR IGNORE INTO meta VALUES('epoch', ?)`, cryptokit.ID()); err != nil {
		db.Close()
		return nil, err
	}
	_ = os.Chmod(path, 0600)
	// Files live beside the database. A snapshot copies only the database.
	blobs, err := newDisk(filepath.Join(dir, "files"))
	if err != nil {
		db.Close()
		return nil, err
	}
	return &DB{db, blobs}, nil
}

func (d *DB) Close() error { return d.db.Close() }

func refuse(code string) error { return &proto.Error{Code: code} }

func (d *DB) tx(fn func(*sql.Tx) error) error {
	tx, err := d.db.BeginTx(context.Background(), nil)
	if err != nil {
		return err
	}
	if err := fn(tx); err != nil {
		tx.Rollback()
		return err
	}
	return tx.Commit()
}

func (d *DB) Epoch() (epoch, prev string, err error) {
	err = d.tx(func(tx *sql.Tx) error { epoch, prev = epochs(tx); return nil })
	return
}

func epochs(tx *sql.Tx) (epoch, prev string) {
	tx.QueryRow(`SELECT value FROM meta WHERE key='epoch'`).Scan(&epoch)
	tx.QueryRow(`SELECT value FROM meta WHERE key='prev_epoch'`).Scan(&prev)
	return
}

type seat struct {
	id        string
	from      int64
	state     string
	invited   string
	ver       int64
	deviceID  string
	accountID string
	since     int64 // the time it reads from, and 0 for everything
	in        bool  // false for one that only looks into an open chat
}

// member finds the seat a credential proves, if it is in the chat.
func member(tx *sql.Tx, chat, cred string) (seat, error) {
	s, err := reader(tx, chat, cred)
	if err == nil && !s.in {
		if s.state != "" {
			return s, refuse(s.state)
		}
		return s, refuse(proto.ErrForbidden)
	}
	return s, err
}

// sinceOf is the time a seat reads from. The position says it as long as
// nothing comes later than it was written, and after a restore things do.
func sinceOf(tx *sql.Tx, chat string, from int64) (at int64) {
	if from > 1 {
		tx.QueryRow(`SELECT at FROM log WHERE chat=? AND pos=?`, chat, from).Scan(&at)
	}
	return
}

// proved finds the seat a credential proves in a chat outside any group, or in
// the first chat of one. It accepts either a single-device
// seat credential ("<64 hex>") for unclaimed seats, or an account device
// credential bound to a seat ("<device_id>.<secret>.<seat_id>"). Single-device
// credentials are rejected once a seat belongs to an account so device
// revocation cannot be bypassed. Every refusal for a chat the caller has no
// seat in is the same not_found, whether or not the chat exists; a valid
// revoked device receives device_removed.
func proved(tx *sql.Tx, chat, cred string) (seat, error) {
	var s seat
	if !proto.ValidID(chat, 16) {
		return s, refuse(proto.ErrNotFound)
	}
	seatCred, deviceID, _, seatID := proto.ParseBearer(cred)
	if seatCred != "" {
		var accountID string
		err := tx.QueryRow(`SELECT id, from_pos, state, invited_by, ver, account_id FROM seats WHERE chat=? AND cred_hash=?`, chat, cryptokit.Hash(seatCred)).Scan(&s.id, &s.from, &s.state, &s.invited, &s.ver, &accountID)
		if err != nil || accountID != "" {
			return seat{}, refuse(proto.ErrNotFound)
		}
		if s.state != "in" {
			return s, refuse(s.state)
		}
		s.since = sinceOf(tx, chat, s.from)
		return s, nil
	}
	if deviceID == "" || seatID == "" {
		return s, refuse(proto.ErrNotFound)
	}
	dev, err := authDevice(tx, cred)
	if err != nil {
		return s, err
	}
	var seatAccount string
	err = tx.QueryRow(`SELECT id, from_pos, state, invited_by, ver, account_id FROM seats WHERE chat=? AND id=?`, chat, seatID).Scan(&s.id, &s.from, &s.state, &s.invited, &s.ver, &seatAccount)
	if err != nil || seatAccount == "" || seatAccount != dev.accountID {
		return seat{}, refuse(proto.ErrNotFound)
	}
	if s.state != "in" {
		return s, refuse(s.state)
	}
	touchDevice(tx, dev, time.Now().UnixMilli())
	s.deviceID = dev.id
	s.accountID = dev.accountID
	s.since = sinceOf(tx, chat, s.from)
	return s, nil
}

func heads(tx *sql.Tx, chat string) (c Change) {
	c.Chat = chat
	tx.QueryRow(`SELECT head, rev, grp FROM chats WHERE id=?`, chat).Scan(&c.Head, &c.Rev, &c.Group)
	return
}

// appendLog adds one entry and returns its position.
func appendLog(tx *sql.Tx, chat string, e proto.Entry, bumpRev bool) (int64, error) {
	var body []byte
	if e.Body != nil {
		body, _ = json.Marshal(e.Body)
	}
	rev := 0
	if bumpRev {
		rev = 1
	}
	var pos int64
	err := tx.QueryRow(`UPDATE chats SET head=head+1, rev=rev+?, bytes=bytes+? WHERE id=? RETURNING head`, rev, len(body), chat).Scan(&pos)
	if err != nil {
		return 0, err
	}
	_, err = tx.Exec(`INSERT INTO log(chat,pos,id,kind,seat,by,at,body,sig,since,place,after) VALUES(?,?,?,?,?,?,?,?,?,?,?,?)`, chat, pos, e.ID, e.Kind, e.Seat, e.By, e.At, body, e.Sig, e.Since, e.Place, e.After)
	return pos, err
}

// nextAt is the time for what happens in a chat now. It is later than all that
// has happened in the chat and in those of the same group, whatever the clock
// says, because "from now on" is a time and holds in all of them.
func nextAt(tx *sql.Tx, chat string, now int64) int64 {
	var last int64
	tx.QueryRow(`WITH g(first) AS (SELECT CASE WHEN grp<>'' THEN grp ELSE id END FROM chats WHERE id=?)
		SELECT COALESCE(MAX((SELECT MAX(at) FROM log WHERE chat=x.id)), 0) FROM (SELECT first AS id FROM g UNION ALL SELECT c.id FROM g JOIN chats c ON c.grp=first AND c.grp<>'') x`, chat).Scan(&last)
	return max(now, last+1)
}

func validSealed(s proto.Sealed, max int) bool {
	return s.K > 0 && len(s.C) > 0 && len(s.C) <= max && len(s.S) == 64
}

func (d *DB) CreateChat(r proto.CreateChat, now int64) (c Change, err error) {
	return d.createChat(r, "", now)
}

func (d *DB) createChat(r proto.CreateChat, bearer string, now int64) (c Change, err error) {
	if !proto.ValidID(r.Chat, 16) || !proto.ValidID(r.Seat, 32) || !proto.ValidID(r.CredentialHash, 32) || !validSealed(r.Card, CardBytes) || !proto.Signed(r.Card, proto.ForCard, r.Chat, r.Seat, "") {
		return c, refuse(proto.ErrBadRequest)
	}
	err = d.tx(func(tx *sql.Tx) error {
		var accountID string
		if bearer != "" {
			dev, err := authDevice(tx, bearer)
			if err != nil {
				return err
			}
			touchDevice(tx, dev, now)
			accountID = dev.accountID
		}
		var hash string
		switch e := tx.QueryRow(`SELECT cred_hash FROM seats WHERE chat=? AND id=?`, r.Chat, r.Seat).Scan(&hash); {
		case e == nil && hash == r.CredentialHash:
			c = heads(tx, r.Chat) // the same request again
			return nil
		case e == nil:
			return refuse(proto.ErrConflict)
		}
		var n int
		if tx.QueryRow(`SELECT COUNT(*) FROM chats WHERE id=?`, r.Chat).Scan(&n); n > 0 {
			return refuse(proto.ErrConflict)
		}
		card, _ := json.Marshal(r.Card)
		if _, err := tx.Exec(`INSERT INTO chats(id,head,rev,bytes,created) VALUES(?,0,0,0,?)`, r.Chat, now); err != nil {
			return err
		}
		pos, err := appendLog(tx, r.Chat, proto.Entry{ID: cryptokit.ID(), Kind: proto.Joined, Seat: r.Seat, At: now}, true)
		if err != nil {
			return err
		}
		_, err = tx.Exec(`INSERT INTO seats(chat,id,cred_hash,from_pos,invited_by,joined,card,state,account_id) VALUES(?,?,?,?,'',?,?,'in',?)`, r.Chat, r.Seat, r.CredentialHash, pos, pos, card, accountID)
		c = heads(tx, r.Chat)
		return err
	})
	return
}

func (d *DB) AddLink(chat, cred string, l proto.CreateLink, now int64) (c Change, err error) {
	if !proto.ValidID(l.ID, 16) || !proto.ValidID(l.ProofHash, 32) || len(l.Note) == 0 || len(l.Note) > NoteBytes || (l.History != "now" && l.History != "all" && l.History != "seat") || (l.OnlyChat && l.History == "seat") {
		return c, refuse(proto.ErrBadRequest)
	}
	err = d.tx(func(tx *sql.Tx) error {
		s, err := member(tx, chat, cred)
		if err != nil {
			return err
		}
		if inGroup(tx, chat).group != "" {
			return refuse(proto.ErrBadRequest) // a link leads to the group
		}
		if err := mayBring(tx, chat, s.id); err != nil {
			return err
		}
		if l.History == "seat" && s.accountID != "" {
			return refuse(proto.ErrForbidden)
		}
		var by, in, proof string
		var only bool
		if tx.QueryRow(`SELECT made_by, chat, proof_hash, only_chat FROM links WHERE id=?`, l.ID).Scan(&by, &in, &proof, &only) == nil {
			if by == s.id && in == chat && proof == l.ProofHash && only == l.OnlyChat {
				c = heads(tx, chat)
				return nil
			}
			return refuse(proto.ErrConflict)
		}
		var used int64
		if tx.QueryRow(`SELECT bytes FROM chats WHERE id=?`, chat).Scan(&used); used+int64(len(l.Note)) > ChatBytes {
			return refuse(proto.ErrFull)
		}
		life := LinkLife
		if l.History == "seat" {
			life = DeviceLinkLife
		}
		if _, err := tx.Exec(`INSERT INTO links(id,chat,proof_hash,note,made_by,history,expires,state,device_id,only_chat) VALUES(?,?,?,?,?,?,?,'open',?,?)`, l.ID, chat, l.ProofHash, l.Note, s.id, l.History, now+life.Milliseconds(), s.deviceID, l.OnlyChat); err != nil {
			return err
		}
		_, err = tx.Exec(`UPDATE chats SET rev=rev+1, bytes=bytes+? WHERE id=?`, len(l.Note), chat)
		c = heads(tx, chat)
		return err
	})
	return
}

func (d *DB) RevokeLink(chat, cred, link string) (c Change, err error) {
	err = d.tx(func(tx *sql.Tx) error {
		s, err := member(tx, chat, cred)
		if err != nil {
			return err
		}
		var by string
		if tx.QueryRow(`SELECT made_by FROM links WHERE id=? AND chat=?`, link, chat).Scan(&by) != nil {
			return refuse(proto.ErrBadRequest) // not_found would mean the caller has no seat
		}
		if by != s.id {
			return refuse(proto.ErrForbidden)
		}
		// Only an open link changes. Revoking twice, or after use, is not an error.
		if _, err := tx.Exec(`UPDATE links SET state='revoked', note=NULL WHERE id=? AND state='open'`, link); err != nil {
			return err
		}
		_, err = tx.Exec(`UPDATE chats SET rev=rev+1 WHERE id=?`, chat)
		c = heads(tx, chat)
		return err
	})
	return
}

type link struct {
	chat, proof, madeBy, history, state, usedBy, retryHash string
	note                                                   []byte
	expires                                                int64
	onlyChat                                               bool
}

// openLink finds a link and settles whether it has expired, or was made by a
// seat that can only chat by now. A wrong proof looks exactly like a link that
// never existed.
func openLink(tx *sql.Tx, id, proofHash string, now int64) (link, error) {
	var l link
	if !proto.ValidID(id, 16) || tx.QueryRow(`SELECT chat, proof_hash, note, made_by, history, expires, state, used_by, retry_hash, only_chat FROM links WHERE id=?`, id).Scan(&l.chat, &l.proof, &l.note, &l.madeBy, &l.history, &l.expires, &l.state, &l.usedBy, &l.retryHash, &l.onlyChat) != nil || l.proof != proofHash {
		return l, refuse(proto.ErrNotFound)
	}
	if l.state != "open" {
		return l, nil
	}
	switch {
	case now >= l.expires:
		l.state = "expired"
	case !brings(tx, l.chat, l.madeBy):
		l.state = "revoked"
	default:
		return l, nil
	}
	l.note = nil
	_, err := tx.Exec(`UPDATE links SET state=?, note=NULL WHERE id=?`, l.state, id)
	return l, err
}

func linkRefusal(state string) error {
	switch state {
	case "used":
		return refuse(proto.ErrLinkUsed)
	case "revoked":
		return refuse(proto.ErrLinkRevoked)
	default:
		return refuse(proto.ErrLinkExpired)
	}
}

func (d *DB) Look(id, proofHash string, now int64) (r proto.LookResponse, err error) {
	var l link
	// The expiry update must commit even though the look is then refused.
	err = d.tx(func(tx *sql.Tx) (e error) { l, e = openLink(tx, id, proofHash, now); return })
	if err != nil {
		return r, err
	}
	if l.state != "open" {
		return r, linkRefusal(l.state)
	}
	return proto.LookResponse{Chat: l.chat, Note: l.note, Expires: l.expires}, nil
}

func (d *DB) Join(id string, r proto.JoinRequest, now int64) (res proto.JoinResponse, c Change, err error) {
	return d.join(id, r, "", now)
}

func (d *DB) join(id string, r proto.JoinRequest, bearer string, now int64) (res proto.JoinResponse, c Change, err error) {
	if !proto.ValidID(r.Seat, 32) || !proto.ValidID(r.CredentialHash, 32) || !validSealed(r.Card, CardBytes) {
		return res, c, refuse(proto.ErrBadRequest)
	}
	var l link
	err = d.tx(func(tx *sql.Tx) (e error) { l, e = openLink(tx, id, cryptokit.Hash(r.Proof), now); return })
	if err != nil {
		return res, c, err
	}
	if !proto.Signed(r.Card, proto.ForCard, l.chat, r.Seat, "") {
		return res, c, refuse(proto.ErrBadRequest)
	}
	// Spending the link and taking the seat happen together or not at all.
	err = d.tx(func(tx *sql.Tx) error {
		var accountID string
		if bearer != "" {
			dev, err := authDevice(tx, bearer)
			if err != nil {
				return err
			}
			touchDevice(tx, dev, now)
			accountID = dev.accountID
		}
		l, err := openLink(tx, id, cryptokit.Hash(r.Proof), now)
		if err != nil {
			return err
		}
		if l.history == "seat" {
			if accountID != "" {
				return refuse(proto.ErrForbidden)
			}
			retryHash := cryptokit.Hash(string(r.Card.S))
			if l.state == "used" {
				if l.usedBy == r.Seat && l.retryHash != "" && cryptokit.EqualHash(l.retryHash, retryHash) {
					var hash, state, seatAccount, invitedBy string
					var from int64
					if tx.QueryRow(`SELECT cred_hash, from_pos, invited_by, state, account_id FROM seats WHERE chat=? AND id=?`, l.chat, l.madeBy).Scan(&hash, &from, &invitedBy, &state, &seatAccount) == nil &&
						state == "in" && seatAccount == "" && cryptokit.EqualHash(hash, r.CredentialHash) {
						res = proto.JoinResponse{Chat: l.chat, From: from, InvitedBy: invitedBy}
						return nil // the same join again, after a lost response
					}
				}
				return linkRefusal(l.state)
			}
			if l.state != "open" {
				return linkRefusal(l.state)
			}
			if r.Seat != l.madeBy {
				return refuse(proto.ErrBadRequest)
			}
			var hash, state, seatAccount, invitedBy string
			var from int64
			if tx.QueryRow(`SELECT cred_hash, from_pos, invited_by, state, account_id FROM seats WHERE chat=? AND id=?`, l.chat, l.madeBy).Scan(&hash, &from, &invitedBy, &state, &seatAccount) != nil {
				return refuse(proto.ErrNotFound)
			}
			if seatAccount != "" {
				return refuse(proto.ErrForbidden)
			}
			if state != "in" {
				return refuse(state)
			}
			if !cryptokit.EqualHash(hash, r.CredentialHash) {
				return refuse(proto.ErrForbidden)
			}
			if _, err := tx.Exec(`UPDATE links SET state='used', used_by=?, retry_hash=?, note=NULL WHERE id=?`, l.madeBy, retryHash, id); err != nil {
				return err
			}
			if _, err := tx.Exec(`UPDATE chats SET rev=rev+1 WHERE id=?`, l.chat); err != nil {
				return err
			}
			res = proto.JoinResponse{Chat: l.chat, From: from, InvitedBy: invitedBy}
			c = heads(tx, l.chat)
			return nil
		}
		if l.state == "used" && l.usedBy == r.Seat {
			var hash, state string
			if tx.QueryRow(`SELECT cred_hash, from_pos, state FROM seats WHERE chat=? AND id=?`, l.chat, r.Seat).Scan(&hash, &res.From, &state) == nil && hash == r.CredentialHash && state == "in" {
				res.Chat, res.InvitedBy = l.chat, l.madeBy
				return nil // the same join again, after a lost response
			}
		}
		if l.state != "open" {
			return linkRefusal(l.state)
		}
		var n int
		if tx.QueryRow(`SELECT COUNT(*) FROM seats WHERE chat=? AND (id=? OR cred_hash=?)`, l.chat, r.Seat, r.CredentialHash).Scan(&n); n > 0 {
			return refuse(proto.ErrConflict)
		}
		at, saidAt, saidIn := nextAt(tx, l.chat, now), int64(0), ""
		if l.onlyChat {
			saidAt = at
			saidIn, _ = epochs(tx)
		}
		pos, err := appendLog(tx, l.chat, proto.Entry{ID: cryptokit.ID(), Kind: proto.Joined, Seat: r.Seat, By: l.madeBy, At: at}, true)
		if err != nil {
			return err
		}
		from := pos
		if l.history == "all" {
			// Never further back than the inviter could see when they made the link.
			if err := tx.QueryRow(`SELECT from_pos FROM seats WHERE chat=? AND id=?`, l.chat, l.madeBy).Scan(&from); err != nil {
				return err
			}
		}
		card, _ := json.Marshal(r.Card)
		if _, err := tx.Exec(`INSERT INTO seats(chat,id,cred_hash,from_pos,invited_by,joined,card,state,account_id,agent,only_chat,only_chat_at,only_chat_epoch,chats) VALUES(?1,?,?,?,?,?,?,'in',?,?,?,?,?,EXISTS(SELECT 1 FROM chats WHERE grp=?1 AND open=1))`, l.chat, r.Seat, r.CredentialHash, from, l.madeBy, pos, card, accountID, r.Agent, l.onlyChat, saidAt, saidIn); err != nil {
			return err
		}
		if _, err := tx.Exec(`UPDATE links SET state='used', used_by=?, note=NULL WHERE id=?`, r.Seat, id); err != nil {
			return err
		}
		res = proto.JoinResponse{Chat: l.chat, From: from, InvitedBy: l.madeBy}
		c = heads(tx, l.chat)
		c.Push, err = chatTargets(tx, l.chat, seat{id: r.Seat}, now)
		return err
	})
	return
}

const entryCols = `pos,id,kind,seat,by,at,body,sig,since,place,deletes,after,goes_on`

func scanEntries(rows *sql.Rows) (out []proto.Entry, size int, err error) {
	defer rows.Close()
	for rows.Next() {
		var e proto.Entry
		var body []byte
		var deletes string
		if err := rows.Scan(&e.Pos, &e.ID, &e.Kind, &e.Seat, &e.By, &e.At, &body, &e.Sig, &e.Since, &e.Place, &deletes, &e.After, &e.GoesOn); err != nil {
			return nil, 0, err
		}
		e.Deletes = strings.Fields(deletes)
		if len(body) > 0 {
			e.Body = new(proto.Sealed)
			if json.Unmarshal(body, e.Body) != nil {
				return nil, 0, errors.New("damaged entry")
			}
		}
		size += len(body)
		out = append(out, e)
		if size > LogPageBytes {
			break
		}
	}
	return out, size, rows.Err()
}

func (d *DB) Log(chat, cred string, after int64) (r proto.LogResponse, err error) {
	r.Entries = []proto.Entry{}
	err = d.tx(func(tx *sql.Tx) error {
		s, err := reader(tx, chat, cred)
		if err != nil {
			return err
		}
		// A seat reads from where it was let in, whatever position it asks for.
		// What came before then can have a later position after a restore.
		after = max(after, s.from-1)
		r.Head = heads(tx, chat).Head
		rows, err := tx.Query(`SELECT `+entryCols+` FROM log WHERE chat=? AND pos>? AND at>=? ORDER BY pos LIMIT ?`, chat, after, s.since, LogPageEntries)
		if err != nil {
			return err
		}
		if out, _, err := scanEntries(rows); err != nil {
			return err
		} else if out != nil {
			r.Entries = out
		}
		return nil
	})
	return
}

func (d *DB) Post(chat, cred string, r proto.PostRequest, now int64) (pos int64, c Change, err error) {
	if !proto.ValidID(r.ID, 16) || !validSealed(r.Body, EntryBytes) || !validDeletes(r.Deletes) {
		return 0, c, refuse(proto.ErrBadRequest)
	}
	var gone []fileRef
	err = d.tx(func(tx *sql.Tx) error {
		s, err := member(tx, chat, cred)
		if err != nil {
			return err
		}
		if !proto.Signed(r.Body, proto.ForEntry, chat, s.id, r.ID) {
			return refuse(proto.ErrForbidden)
		}
		var by string
		if tx.QueryRow(`SELECT seat, pos FROM log WHERE chat=? AND id=?`, chat, r.ID).Scan(&by, &pos) == nil {
			if by != s.id {
				return refuse(proto.ErrConflict)
			}
			return nil // already posted
		}
		if endings, err := endingIDs(tx, chat); err != nil {
			return err
		} else if endings[r.ID] {
			return refuse(proto.ErrConflict)
		}
		var used int64
		if tx.QueryRow(`SELECT bytes FROM chats WHERE id=?`, chat).Scan(&used); used+int64(len(r.Body.C)) > ChatBytes && len(r.Deletes) == 0 {
			return refuse(proto.ErrFull)
		}
		if deletedAlready(tx, chat, s.id, r.ID) {
			pos, err = appendLog(tx, chat, proto.Entry{ID: r.ID, Kind: proto.Post, Seat: s.id, At: nextAt(tx, chat, now)}, false)
			c = heads(tx, chat)
			return err
		}
		pos, err = appendLog(tx, chat, proto.Entry{ID: r.ID, Kind: proto.Post, Seat: s.id, At: nextAt(tx, chat, now), Body: &r.Body}, false)
		if err == nil {
			err = attach(tx, chat, s.id, pos, now, r.Files)
		}
		if err == nil && len(r.Deletes) > 0 {
			gone, err = deletePosts(tx, chat, s.id, r.ID, r.Deletes)
		}
		c = heads(tx, chat)
		if err == nil && !r.Silent {
			c.Push, err = chatTargets(tx, chat, s, now)
		} else if err == nil && len(r.Deletes) > 0 {
			c.Push, err = chatTargets(tx, chat, s, now)
			for i := range c.Push {
				c.Push[i].Background = true
			}
		}
		return err
	})
	d.dropBlobs(gone, err)
	return
}

// eldest is the seat that may remove others and say who can only chat: the
// longest-standing one that can itself do more than chat. When nobody can, it is
// empty.
func eldest(tx *sql.Tx, chat string) (id string) {
	tx.QueryRow(`SELECT s.id FROM seats s JOIN chats c ON c.id=s.chat JOIN seats f ON f.id=s.id AND f.chat=CASE WHEN c.grp<>'' THEN c.grp ELSE c.id END
		WHERE s.chat=? AND s.state='in' AND f.only_chat=0 ORDER BY s.joined LIMIT 1`, chat).Scan(&id)
	return
}

// mayEnd checks that a seat may end another's, and says what state that is in.
func mayEnd(tx *sql.Tx, chat, by, target string) (state string, err error) {
	if tx.QueryRow(`SELECT state FROM seats WHERE chat=? AND id=?`, chat, target).Scan(&state) != nil {
		return "", refuse(proto.ErrBadRequest)
	}
	if eldest(tx, chat) != by {
		return "", refuse(proto.ErrForbidden)
	}
	return state, nil
}

func (d *DB) State(chat, cred string, now int64) (r proto.StateResponse, err error) {
	r.Seats, r.Links = []proto.Seat{}, []proto.Link{}
	err = d.tx(func(tx *sql.Tx) error {
		s, err := reader(tx, chat, cred)
		if err != nil {
			return err
		}
		r.Epoch, r.PrevEpoch = epochs(tx)
		// A link that has just run out is a change like any other.
		if res, err := tx.Exec(`UPDATE links SET state='expired', note=NULL WHERE chat=? AND state='open' AND expires<=?`, chat, now); err != nil {
			return err
		} else if n, _ := res.RowsAffected(); n > 0 {
			if _, err := tx.Exec(`UPDATE chats SET rev=rev+1 WHERE id=?`, chat); err != nil {
				return err
			}
		}
		if err := tx.QueryRow(`SELECT head, rev, base FROM chats WHERE id=?`, chat).Scan(&r.Head, &r.Rev, &r.Base); err != nil {
			return err
		}
		r.Seat, r.SeatVer, r.From, r.Eldest = s.id, s.ver, s.from, eldest(tx, chat)
		if x := inGroup(tx, chat); x.group != "" {
			r.Group, r.Starter, r.Open, r.In, r.Now = x.group, x.starter, x.open, s.in, nextAt(tx, chat, now)
			if s.in {
				var err error
				if r.Places, err = chainOf(tx, x, s.id); err != nil {
					return err
				}
			}
		} else {
			tx.QueryRow(`SELECT chats, agent FROM seats WHERE chat=? AND id=?`, chat, s.id).Scan(&r.Chats, &r.Agent)
		}
		// Seats that ended before this one could see are none of its business.
		rows, err := tx.Query(`SELECT id, card, marker, invited_by, joined, state, ver, place, since, only_chat, only_chat_at FROM seats WHERE chat=? AND (state='in' OR ended>=?) ORDER BY joined`, chat, s.from)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var x proto.Seat
			var card, marker []byte
			if err := rows.Scan(&x.ID, &card, &marker, &x.InvitedBy, &x.Joined, &x.State, &x.Ver, &x.Place, &x.Since, &x.OnlyChat, &x.OnlyChatAt); err != nil {
				return err
			}
			if len(card) > 0 {
				x.Card = new(proto.Sealed)
				json.Unmarshal(card, x.Card)
			}
			if len(marker) > 0 {
				x.Marker = new(proto.Sealed)
				json.Unmarshal(marker, x.Marker)
			}
			r.Seats = append(r.Seats, x)
		}
		if err := rows.Err(); err != nil {
			return err
		}
		// Open links belong to the chat's details. Finished links and seat-copy
		// links belong only to their maker.
		lr, err := tx.Query(`SELECT id, made_by, history, expires, state, used_by, only_chat FROM links WHERE chat=? AND ((state='open' AND history<>'seat') OR made_by=?) ORDER BY expires`, chat, s.id)
		if err != nil {
			return err
		}
		defer lr.Close()
		for lr.Next() {
			var l proto.Link
			if err := lr.Scan(&l.ID, &l.MadeBy, &l.History, &l.Expires, &l.State, &l.UsedBy, &l.OnlyChat); err != nil {
				return err
			}
			r.Links = append(r.Links, l)
		}
		return lr.Err()
	})
	return
}

func (d *DB) PutSeat(chat, cred string, r proto.PutSeat) (ver int64, c Change, err error) {
	err = d.tx(func(tx *sql.Tx) error {
		s, err := member(tx, chat, cred)
		if err != nil {
			return err
		}
		if r.On != nil && s.ver != *r.On {
			return refuse(proto.ErrStale)
		}
		if r.Card != nil {
			if !validSealed(*r.Card, CardBytes) || !proto.Signed(*r.Card, proto.ForCard, chat, s.id, "") {
				return refuse(proto.ErrBadRequest)
			}
			b, _ := json.Marshal(r.Card)
			if _, err := tx.Exec(`UPDATE seats SET card=? WHERE chat=? AND id=?`, b, chat, s.id); err != nil {
				return err
			}
		}
		if r.Agent != nil {
			if _, err := tx.Exec(`UPDATE seats SET agent=? WHERE chat=? AND id=?`, *r.Agent, chat, s.id); err != nil {
				return err
			}
		}
		if r.Marker != nil {
			if !validSealed(*r.Marker, MarkerBytes) || !proto.Signed(*r.Marker, proto.ForMarker, chat, s.id, "") {
				return refuse(proto.ErrBadRequest)
			}
			b, _ := json.Marshal(r.Marker)
			if _, err := tx.Exec(`UPDATE seats SET marker=? WHERE chat=? AND id=?`, b, chat, s.id); err != nil {
				return err
			}
		}
		if err := tx.QueryRow(`UPDATE seats SET ver=ver+1 WHERE chat=? AND id=? RETURNING ver`, chat, s.id).Scan(&ver); err != nil {
			return err
		}
		_, err = tx.Exec(`UPDATE chats SET rev=rev+1 WHERE id=?`, chat)
		c = heads(tx, chat)
		return err
	})
	return
}

// taken reports whether an entry of the chat has this ID.
func taken(tx *sql.Tx, chat, id string) (yes bool) {
	tx.QueryRow(`SELECT EXISTS(SELECT 1 FROM log WHERE chat=? AND id=?)`, chat, id).Scan(&yes)
	return
}

// endingIDs are the IDs for the entries that end the chat's seats. Anyone can
// work them out, so a post may not have one.
func endingIDs(tx *sql.Tx, chat string) (map[string]bool, error) {
	rows, err := tx.Query(`SELECT id FROM seats WHERE chat=?`, chat)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	ids := map[string]bool{}
	for rows.Next() {
		var seat string
		if err := rows.Scan(&seat); err != nil {
			return nil, err
		}
		ids[proto.EndID(chat, seat)] = true
	}
	return ids, rows.Err()
}

// endingID is the ID for the entry that ends a seat. A post can have the usual
// one if it came before the seat did, or before servers refused that. Then the
// ending has one of its own, since apps keep one entry for each ID.
func endingID(tx *sql.Tx, chat, target string) string {
	if id := proto.EndID(chat, target); !taken(tx, chat, id) {
		return id
	}
	return cryptokit.ID()
}

// end closes target's seat. Its open links close with it, since nobody could
// revoke them afterwards. When no seat is left the chat's data is deleted. In
// the first chat of a group it closes the seat's place in each of the others.
// Agents on seats of their own leave with their human.
func end(tx *sql.Tx, chat, target, by string, sig []byte, at int64) (c Change, err error) {
	x := inGroup(tx, chat)
	if c, err = endOne(tx, x, target, by, "", sig, at); err != nil {
		return c, err
	}
	return endAgents(tx, x, target, by, at, c)
}

// endOne ends one seat. after is the one it leaves with, if it is an agent's.
func endOne(tx *sql.Tx, x groupChat, target, by, after string, sig []byte, at int64) (c Change, err error) {
	chat := x.id
	var more []Change
	e := proto.Entry{Kind: proto.Left, Seat: target, At: at, Sig: sig, After: after}
	if x.group != "" {
		e.ID = cryptokit.ID() // it can come back, so an ending goes by its place
		tx.QueryRow(`SELECT place FROM seats WHERE chat=? AND id=?`, chat, target).Scan(&e.Place)
	} else {
		e.ID = endingID(tx, chat, target)
		rows, err := tx.Query(`SELECT c.id FROM chats c JOIN seats s ON s.chat=c.id AND s.id=? WHERE c.grp=? AND s.state='in'`, target, chat)
		if err != nil {
			return c, err
		}
		var chats []string
		for rows.Next() {
			var id string
			if err := rows.Scan(&id); err != nil {
				rows.Close()
				return c, err
			}
			chats = append(chats, id)
		}
		if err := rows.Close(); err != nil {
			return c, err
		}
		for _, id := range chats {
			ch, err := endOne(tx, inGroup(tx, id), target, by, after, sig, at)
			if err != nil {
				return c, err
			}
			more = append(more, ch)
		}
	}
	if by != target {
		e.Kind, e.By = proto.Removed, by
	}
	pos, err := appendLog(tx, chat, e, true)
	if err != nil {
		return c, err
	}
	if _, err = tx.Exec(`UPDATE seats SET state=?, ended=?, box=NULL WHERE chat=? AND id=?`, e.Kind, pos, chat, target); err != nil {
		return c, err
	}
	if _, err = tx.Exec(`UPDATE links SET state='revoked', note=NULL WHERE chat=? AND made_by=? AND state='open'`, chat, target); err != nil {
		return c, err
	}
	if _, err = tx.Exec(`DELETE FROM chat_push WHERE chat=? AND seat=?`, chat, target); err != nil {
		return c, err
	}
	c = heads(tx, chat)
	c.Ended, c.Reason = []string{target}, e.Kind
	var n int
	if tx.QueryRow(`SELECT COUNT(*) FROM seats WHERE chat=? AND state='in'`, chat).Scan(&n); n == 0 {
		rows, err := tx.Query(`SELECT id FROM seats WHERE chat=?`, chat)
		if err != nil {
			return c, err
		}
		c.Ended = nil
		for rows.Next() {
			var id string
			rows.Scan(&id)
			c.Ended = append(c.Ended, id)
		}
		rows.Close()
		for _, q := range []string{`DELETE FROM log WHERE chat=?`, `DELETE FROM seats WHERE chat=?`, `DELETE FROM links WHERE chat=?`, `DELETE FROM files WHERE chat=?`, `DELETE FROM chat_push WHERE chat=?`, `DELETE FROM chats WHERE id=?`} {
			if _, err := tx.Exec(q, chat); err != nil {
				return c, err
			}
		}
		c.Deleted, c.Reason = true, proto.ErrNotFound
		if x.open {
			gone, err := tell(tx, x.group) // it is on nobody's list any more
			if err != nil {
				return c, err
			}
			more = append(more, gone)
		}
	}
	c.More = more
	return c, nil
}

func (d *DB) EndSeat(chat, cred, target string, r proto.EndRequest, now int64) (c Change, err error) {
	err = d.tx(func(tx *sql.Tx) error {
		s, err := member(tx, chat, cred)
		if err != nil {
			return err
		}
		if target != s.id {
			state, err := mayEnd(tx, chat, s.id, target)
			if err != nil {
				return err
			}
			if state != "in" {
				c = heads(tx, chat)
				return nil // already gone
			}
		}
		if inGroup(tx, chat).group != "" {
			var has string
			tx.QueryRow(`SELECT place FROM seats WHERE chat=? AND id=?`, chat, target).Scan(&has)
			if has != r.Place || !proto.EndPlaceSigned(r.Sig, chat, s.id, target, r.Place) {
				return refuse(proto.ErrBadRequest)
			}
		} else if !proto.EndSigned(r.Sig, chat, s.id, target) {
			return refuse(proto.ErrBadRequest)
		}
		if r.GoesOn != "" && target == s.id && inGroup(tx, chat).group == "" {
			c, err = giveUp(tx, chat, target, r.GoesOn, r.Sig, nextAt(tx, chat, now))
			return err
		}
		c, err = end(tx, chat, target, s.id, r.Sig, nextAt(tx, chat, now))
		return err
	})
	d.ended(c, err)
	return
}

// ended deletes the files of a chat that has just ended. If the server stops
// before it can, the next sweep does.
func (d *DB) ended(c Change, err error) {
	if err != nil {
		return
	}
	if c.Deleted {
		d.blobs.DeleteChat(c.Chat)
	}
	for _, m := range c.More {
		d.ended(m, nil)
	}
}

// Replay takes back entries this server forgot when it was restored from an
// older snapshot. Each lands once, in the order given. A post goes by its ID
// and needs its author's signature. An ending goes by its seat, whatever ID it
// comes with, so nothing else can stand in for it. A leaving needs the leaver's
// signature, and a removal that of whoever eldest names at that point in the
// replay, so nobody can use a restore to remove someone they could not have
// removed before. A removal also ends whoever that seat let in since
// the restore. A join cannot be proved again and is skipped. In a chat beside
// others a place can be, so it comes back.
//
// A post that was deleted has no words to sign. It comes back empty, to keep its
// place, and whatever deleted it deletes it again.
func (d *DB) Replay(chat, cred string, r proto.ReplayRequest, now int64) (c Change, err error) {
	var gone []fileRef
	err = d.tx(func(tx *sql.Tx) error {
		_, prev := epochs(tx)
		x := inGroup(tx, chat)
		var ended []string // in chat, by all that was given back
		var more []Change
		add := func(ch Change) {
			ended, more = append(ended, ch.Ended...), append(more, ch.More...)
			if ch.Reason != "" {
				c.Reason = ch.Reason
			}
		}
		var let []string
		only := false // the caller can only chat
		letIn := func(e proto.Entry) error {
			in, err := placeAgain(tx, x, e, r.Boxes, only, now)
			if in {
				let = append(let, e.Seat)
			}
			return err
		}
		started := false
		if prev != "" {
			var err error
			if r.Start != nil && !known(tx, chat) {
				if x, err = startAgain(tx, chat, cred, r, now); err != nil {
					return err
				}
				started = true
			}
			if x.group != "" {
				if s, err := proved(tx, x.group, cred); err == nil {
					only = !brings(tx, x.group, s.id)
				}
			}
			for _, e := range r.Places {
				if x.group != "" && e.Kind == proto.Joined {
					if err := letIn(e); err != nil {
						return err
					}
				}
			}
		}
		// Whatever was given back up to here is only kept if it let the caller in.
		if _, err := member(tx, chat, cred); err != nil {
			return err
		}
		if prev == "" {
			return refuse(proto.ErrForbidden) // this server has never been restored
		}
		endings, err := endingIDs(tx, chat) // nobody joins in a replay, so once will do
		if err != nil {
			return err
		}
		for _, e := range r.Entries {
			if !proto.ValidID(e.ID, 16) || !proto.ValidID(e.Seat, 32) {
				continue
			}
			at := min(e.At, nextAt(tx, chat, now))
			var ch Change
			switch {
			case e.Kind == proto.Post:
				if e.Body != nil && (!validSealed(*e.Body, EntryBytes) || !proto.Signed(*e.Body, proto.ForEntry, chat, e.Seat, e.ID)) || endings[e.ID] {
					continue
				}
				if !taken(tx, chat, e.ID) {
					body := e.Body
					if body != nil && deletedAlready(tx, chat, e.Seat, e.ID) {
						body = nil
					}
					var used int64
					if tx.QueryRow(`SELECT bytes FROM chats WHERE id=?`, chat).Scan(&used); body != nil && used+int64(len(body.C)) > ChatBytes {
						return refuse(proto.ErrFull)
					}
					if _, err := appendLog(tx, chat, proto.Entry{ID: e.ID, Kind: proto.Post, Seat: e.Seat, At: at, Body: body}, false); err != nil {
						return err
					}
				}
				if e.Body != nil && len(e.Deletes) > 0 && validDeletes(e.Deletes) {
					files, err := deletePosts(tx, chat, e.Seat, e.ID, e.Deletes)
					if err != nil {
						return err
					}
					gone = append(gone, files...)
				}
			case x.group != "" && e.Kind == proto.Joined:
				if err := letIn(e); err != nil {
					return err
				}
			case x.group != "" && (e.Kind == proto.Left || e.Kind == proto.Removed):
				if ch, err = endAgain(tx, x, e, now); err != nil {
					return err
				}
			case e.Kind == proto.Left || e.Kind == proto.Removed:
				by := e.Seat
				if e.Kind == proto.Removed {
					if by = e.By; by == e.Seat {
						continue // a leaving, signed with the same words
					}
				}
				var state string
				if tx.QueryRow(`SELECT state FROM seats WHERE chat=? AND id=?`, chat, e.Seat).Scan(&state) != nil {
					continue
				}
				// Someone who was removed may have left again since the restore.
				if state != "in" && (e.Kind != proto.Removed || state != proto.Left) {
					continue
				}
				if !proto.EndSigned(e.Sig, chat, by, e.Seat) || (e.Kind == proto.Removed && eldest(tx, chat) != by) {
					continue
				}
				if state == "in" && e.GoesOn != "" && by == e.Seat {
					if ch, err = giveUp(tx, chat, e.Seat, e.GoesOn, e.Sig, at); err != nil {
						return err
					}
				} else if state == "in" {
					if ch, err = end(tx, chat, e.Seat, by, e.Sig, at); err != nil {
						return err
					}
				}
				if e.Kind == proto.Removed && !ch.Deleted {
					if ch, err = endGuest(tx, chat, e.Seat, ch, now); err != nil {
						return err
					}
				}
			}
			add(ch)
			if ch.Deleted {
				c.Deleted, c.Chat, c.Ended, c.More = true, chat, ended, more
				return nil
			}
		}
		reason := c.Reason
		c = heads(tx, chat)
		if len(let) > 0 {
			if started && x.open {
				let = nil // everyone can look inside
			}
			ch, err := tell(tx, x.group, let...)
			if err != nil {
				return err
			}
			more = append(more, ch)
		}
		c.Ended, c.Reason, c.More = ended, reason, more
		return nil
	})
	d.ended(c, err)
	d.dropBlobs(gone, err)
	return
}

func known(tx *sql.Tx, chat string) (yes bool) {
	tx.QueryRow(`SELECT EXISTS(SELECT 1 FROM chats WHERE id=?)`, chat).Scan(&yes)
	return
}

// endGuest ends a seat that was let in since the server was restored, if it is
// still in, and those it let in since. It adds them to c.
func endGuest(tx *sql.Tx, chat, guest string, c Change, now int64) (Change, error) {
	rows, err := tx.Query(`WITH RECURSIVE g(id, by) AS (
		SELECT id, invited_by FROM seats WHERE chat=?1 AND id=?2
		UNION SELECT s.id, s.invited_by FROM seats s JOIN g ON s.invited_by=g.id WHERE s.chat=?1 AND s.joined>(SELECT base FROM chats WHERE id=?1)
	) SELECT g.id, g.by FROM g JOIN seats s ON s.chat=?1 AND s.id=g.id WHERE s.state='in'`, chat, guest)
	return endAll(tx, chat, rows, err, c, now)
}

// endAll ends each seat in rows, which name it and who let it in, and adds them
// to c. Nobody signs this, because it is the server that learned it.
func endAll(tx *sql.Tx, chat string, rows *sql.Rows, err error, c Change, now int64) (Change, error) {
	if err != nil {
		return c, err
	}
	var all [][2]string
	for rows.Next() {
		var x [2]string
		if err := rows.Scan(&x[0], &x[1]); err != nil {
			rows.Close()
			return c, err
		}
		all = append(all, x)
	}
	if err := rows.Close(); err != nil {
		return c, err
	}
	ended, more := c.Ended, c.More
	for _, x := range all {
		var in bool // an agent may have gone with its human by now
		if tx.QueryRow(`SELECT state='in' FROM seats WHERE chat=? AND id=?`, chat, x[0]).Scan(&in); !in {
			continue
		}
		if c, err = end(tx, chat, x[0], x[1], nil, nextAt(tx, chat, now)); err != nil {
			return c, err
		}
		if c.Ended, c.More = append(ended, c.Ended...), append(more, c.More...); c.Deleted {
			return c, nil
		}
		ended, more = c.Ended, c.More
	}
	c = heads(tx, chat)
	c.Ended, c.Reason, c.More = ended, proto.Removed, more
	return c, nil
}

func (d *DB) Watch(chat, cred string) (id string, c Change, err error) {
	err = d.tx(func(tx *sql.Tx) error {
		s, err := member(tx, chat, cred)
		id, c = s.id, heads(tx, chat)
		if err == nil {
			var n int64
			err = tx.QueryRow(`SELECT chats FROM seats WHERE chat=? AND id=?`, chat, s.id).Scan(&n)
			c.Chats = map[string]int64{s.id: n}
		}
		return err
	})
	return
}

// Sweep deletes the notes of links that have expired unvisited, drops expired
// QR pairing sessions, and removes expired email verification/reset records.
func (d *DB) Sweep(now int64) error {
	if _, err := d.db.Exec(`UPDATE links SET state='expired', note=NULL WHERE state='open' AND expires<=?`, now); err != nil {
		return err
	}
	if _, err := d.db.Exec(`DELETE FROM pairings WHERE expires_at<=?`, now); err != nil {
		return err
	}
	_, err := d.db.Exec(`DELETE FROM email_codes WHERE expires_at<=?`, now)
	return err
}

// Snapshot writes a consistent copy of the database to w while the server
// keeps running. It holds only what the server holds: nothing readable.
func Snapshot(dir string, w io.Writer) error {
	db, err := sql.Open("sqlite", dsn(filepath.Join(dir, "server.db"), true))
	if err != nil {
		return errors.New("cannot open the server database")
	}
	defer db.Close()
	tmp, err := os.MkdirTemp(dir, ".snapshot-")
	if err != nil {
		return errors.New("cannot stage a snapshot")
	}
	defer os.RemoveAll(tmp)
	path := filepath.Join(tmp, "snapshot.db")
	if _, err := db.Exec(`VACUUM INTO ?`, path); err != nil {
		return fmt.Errorf("cannot write a snapshot: %w", err)
	}
	f, err := os.Open(path)
	if err != nil {
		return err
	}
	defer f.Close()
	_, err = io.Copy(w, f)
	return err
}

// Report is what Check says about a snapshot or a live database.
type Report struct {
	OK       bool   `json:"ok"`
	Problem  string `json:"problem,omitempty"`
	Epoch    string `json:"epoch,omitempty"`
	Chats    int64  `json:"chats"`
	Seats    int64  `json:"seats"`
	Entries  int64  `json:"entries"`
	Links    int64  `json:"links"`
	Accounts int64  `json:"accounts,omitempty"`
	Devices  int64  `json:"devices,omitempty"`
	Bytes    int64  `json:"bytes"`
	Newest   int64  `json:"newest_entry_at"` // Unix milliseconds, 0 when empty
	SHA256   string `json:"sha256"`
}

// Check proves a snapshot file opens, is whole and has the expected tables.
func Check(path string) Report {
	var r Report
	fail := func(s string) Report { r.OK, r.Problem = false, s; return r }
	st, err := os.Stat(path)
	if err != nil || !st.Mode().IsRegular() {
		return fail("no such snapshot file")
	}
	r.Bytes = st.Size()
	if f, err := os.Open(path); err == nil {
		h := sha256.New()
		io.Copy(h, f)
		f.Close()
		r.SHA256 = hex.EncodeToString(h.Sum(nil))
	}
	db, err := sql.Open("sqlite", "file:"+path+"?mode=ro&immutable=1")
	if err != nil {
		return fail("cannot open")
	}
	defer db.Close()
	var ok string
	if err := db.QueryRow(`PRAGMA integrity_check`).Scan(&ok); err != nil || ok != "ok" {
		return fail("the file is not a whole SQLite database")
	}
	if db.QueryRow(`SELECT value FROM meta WHERE key='epoch'`).Scan(&r.Epoch) != nil || r.Epoch == "" {
		return fail("this is not a Hilltop server snapshot")
	}
	for q, dst := range map[string]*int64{`SELECT COUNT(*) FROM chats`: &r.Chats, `SELECT COUNT(*) FROM seats`: &r.Seats, `SELECT COUNT(*) FROM log`: &r.Entries, `SELECT COUNT(*) FROM links`: &r.Links, `SELECT COALESCE(MAX(at),0) FROM log`: &r.Newest} {
		if db.QueryRow(q).Scan(dst) != nil {
			return fail("this is not a Hilltop server snapshot")
		}
	}
	if hasAcc, err := hasColumn(db, "accounts", "id"); err != nil {
		return fail("cannot inspect snapshot")
	} else if hasAcc {
		_ = db.QueryRow(`SELECT COUNT(*) FROM accounts`).Scan(&r.Accounts)
	}
	if hasDev, err := hasColumn(db, "devices", "account_id"); err != nil {
		return fail("cannot inspect snapshot")
	} else if hasDev {
		_ = db.QueryRow(`SELECT COUNT(*) FROM devices WHERE revoked_at=0`).Scan(&r.Devices)
	}
	r.OK = true
	return r
}

// Restore turns a snapshot into the database of a fresh server. The snapshot
// is older than what clients have seen, so the restored server starts a new
// epoch: every link it knew is closed, because any of them may have been used
// or revoked since, and each chat records where its trusted history ends so
// clients can give back what came after.
func Restore(dir string, snapshot io.Reader) (Report, error) {
	if err := storage.PrivateDir(dir); err != nil {
		return Report{}, err
	}
	path := filepath.Join(dir, "server.db")
	// SQLite keeps the latest changes beside the database. Left over from
	// another one, they would be written over what is restored.
	for _, left := range []string{"", "-wal", "-shm", "-journal"} {
		if _, err := os.Lstat(path + left); err == nil {
			return Report{}, errors.New("this directory already holds a server database; restore into an empty one")
		}
	}
	tmp := path + ".restoring"
	f, err := os.OpenFile(tmp, os.O_WRONLY|os.O_CREATE|os.O_TRUNC, 0600)
	if err != nil {
		return Report{}, errors.New("cannot write into the data directory")
	}
	_, err = io.Copy(f, snapshot)
	if e := f.Sync(); err == nil {
		err = e
	}
	f.Close()
	defer os.Remove(tmp)
	if err != nil {
		return Report{}, errors.New("cannot read the snapshot")
	}
	if r := Check(tmp); !r.OK {
		return r, errors.New("the snapshot failed its check: " + r.Problem)
	}
	db, err := sql.Open("sqlite", "file:"+tmp+"?_pragma=synchronous(FULL)&_txlock=immediate")
	if err != nil {
		return Report{}, err
	}
	tx, err := db.Begin()
	if err == nil {
		for _, q := range []string{
			`INSERT OR REPLACE INTO meta SELECT 'prev_epoch', value FROM meta WHERE key='epoch'`,
			`UPDATE meta SET value='` + cryptokit.ID() + `' WHERE key='epoch'`,
			`UPDATE chats SET base=head, rev=rev+1`,
			`UPDATE links SET state='expired', note=NULL WHERE state='open'`,
		} {
			if _, err = tx.Exec(q); err != nil {
				break
			}
		}
		if err == nil {
			var hasPairings bool
			if hasPairings, err = hasColumn(tx, "pairings", "id"); err == nil && hasPairings {
				_, err = tx.Exec(`DELETE FROM pairings`)
			}
		}
		if err == nil {
			var hasEmailCodes bool
			if hasEmailCodes, err = hasColumn(tx, "email_codes", "id"); err == nil && hasEmailCodes {
				_, err = tx.Exec(`DELETE FROM email_codes`)
			}
		}
		if err == nil {
			// Positions may mean something else from here on.
			var hasReadMarks bool
			if hasReadMarks, err = hasColumn(tx, "read_marks", "device_id"); err == nil && hasReadMarks {
				_, err = tx.Exec(`DELETE FROM read_marks`)
			}
		}
		if err == nil {
			// What a device saw since the snapshot may have had the same number.
			var hasInvitations bool
			if hasInvitations, err = hasColumn(tx, "accounts", "invitations_rev"); err == nil && hasInvitations {
				_, err = tx.Exec(`UPDATE accounts SET invitations_rev=invitations_rev+?`, proto.RestoredInvitations)
			}
		}
		if err == nil {
			err = tx.Commit()
		} else {
			tx.Rollback()
		}
	}
	db.Close()
	if err != nil {
		return Report{}, fmt.Errorf("cannot prepare the restored database: %w", err)
	}
	r := Check(tmp)
	if err := os.Rename(tmp, path); err != nil {
		return r, errors.New("cannot put the restored database in place")
	}
	return r, nil
}
