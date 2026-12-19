package server

import (
	"crypto/hmac"
	"database/sql"
	"encoding/json"
	"errors"
	"net/http"
	"slices"
	"strconv"
	"time"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/meet/proto"
)

// Usernames. Each belongs to a set whose list this server keeps, and has a note
// that only the person can open. What the server keeps for one is sealed with
// its secret, so a copy of the database says nothing about a password. Which
// device is in is still decided in listed, and by nothing here.

// UserStore is the part of Store that keeps usernames and documents.
type UserStore interface {
	// Usernames says whether there can be any. Without its secret the server
	// can't open what it keeps.
	Usernames() bool
	// UserDevice returns the calling device if it is on the username's list.
	UserDevice(name, shown string) (device string)
	OpenUser(name, proof string) (proto.OpenUserResponse, error)
	// ChangeUser takes a statement and what belongs to the username, or neither.
	// mayStart allows a username nobody has. started reports one.
	ChangeUser(r proto.ChangeUser, mayStart bool, now int64) (res proto.ChangeUserResponse, set string, started bool, cs []Change, err error)
	// PutDocument replaces the calling device's document.
	PutDocument(set, shown string, r proto.PutDocument) (ver int64, err error)
	Documents(set, shown string, after int64) (proto.DocumentsResponse, error)
	// WatchSet tells a device where its set stands, and SetAt anybody inside.
	WatchSet(set, shown string) (proto.SetChange, error)
	SetAt(set string) (proto.SetChange, error)
}

// A row says what the last change of a set's username was. It has no name once
// the username was given up. n is the statement that change came with. When the
// list has gone on without it, after a restore, the username waits for a device
// that has the newer one. count is the number of the newest document.
const userSchema = `
CREATE TABLE IF NOT EXISTS users(set_id TEXT PRIMARY KEY, name TEXT UNIQUE, n INTEGER NOT NULL, kept BLOB NOT NULL, count INTEGER NOT NULL DEFAULT 0);
CREATE TABLE IF NOT EXISTS documents(set_id TEXT NOT NULL, device TEXT NOT NULL, ver INTEGER NOT NULL, body BLOB NOT NULL, PRIMARY KEY(set_id, device));
`

// record is what the server seals for a username, or for one that was given up.
// The proof is hashed, and Change names the request that brought all this.
type record struct {
	Proof  string                 `json:"proof,omitempty"`
	Change string                 `json:"change"`
	Notes  []proto.SealedUserNote `json:"notes,omitempty"`
}

// keptContext names the statement, and with it the set, by its hash. After two
// restores there can be two different ones with the same number.
func keptContext(name, statement string) string {
	return "hilltop/m1/kept\n" + name + "\n" + statement
}

func (d *DB) seal(name, statement string, r record) ([]byte, error) {
	key, err := cryptokit.Expand(d.secret, "hilltop/m1/kept")
	if err != nil {
		return nil, err
	}
	plain, err := json.Marshal(r)
	if err != nil {
		return nil, err
	}
	return cryptokit.Seal(key, plain, keptContext(name, statement))
}

func (d *DB) unseal(name, statement string, box []byte) (r record, err error) {
	key, err := cryptokit.Expand(d.secret, "hilltop/m1/kept")
	if err != nil {
		return r, err
	}
	plain, err := cryptokit.Open(key, box, keptContext(name, statement))
	if err == nil {
		err = json.Unmarshal(plain, &r)
	}
	return r, err
}

type user struct {
	set, name string // no name when it was given up
	n         int64
	kept      []byte
}

func (u user) given() *proto.UserKept {
	return &proto.UserKept{Username: u.name, N: u.n, Box: u.kept}
}

// userBy finds a username by its name or its set. At most one is there.
func userBy(tx *sql.Tx, column, value string) (u user, known bool, err error) {
	err = tx.QueryRow(`SELECT set_id, COALESCE(name, ''), n, kept FROM users WHERE `+column+`=?`, value).Scan(&u.set, &u.name, &u.n, &u.kept)
	if err == sql.ErrNoRows {
		return u, false, nil
	}
	return u, err == nil, err
}

func (u user) put(tx *sql.Tx) error {
	_, err := tx.Exec(`INSERT INTO users(set_id, name, n, kept) VALUES(?,NULLIF(?,''),?,?) ON CONFLICT(set_id) DO UPDATE SET name=excluded.name, n=excluded.n, kept=excluded.kept`, u.set, u.name, u.n, u.kept)
	return err
}

func forgetDocuments(tx *sql.Tx, set string) error {
	_, err := tx.Exec(`DELETE FROM documents WHERE set_id=?`, set)
	return err
}

// forgetUser is for a set that became part of another.
func forgetUser(tx *sql.Tx, set string) error {
	if _, err := tx.Exec(`DELETE FROM users WHERE set_id=?`, set); err != nil {
		return err
	}
	return forgetDocuments(tx, set)
}

// giveBack takes what this server once kept for a username, from before it was
// restored, also when that says it was given up. Only the server could have
// sealed it. It counts when it belongs to the very statement that is the newest
// here, so nothing older and nothing from another history ever comes back.
func (d *DB) giveBack(tx *sql.Tx, set string, at proto.SetHead, k *proto.UserKept) error {
	if k == nil || d.secret == nil {
		return nil
	}
	if _, err := d.unseal(k.Username, at.Hash, k.Box); err != nil {
		return nil // another server's, or not for this
	}
	if u, known, err := userBy(tx, "set_id", set); err != nil || (known && u.n == at.N) {
		return err // it's here
	}
	if k.Username == "" {
		if err := forgetDocuments(tx, set); err != nil {
			return err
		}
	} else if u, taken, err := userBy(tx, "name", k.Username); err != nil || (taken && u.set != set) {
		return err // someone chose the same one since
	}
	return user{set, k.Username, at.N, k.Box}.put(tx)
}

// headOf returns the number and the hash of a set's newest statement.
func headOf(tx *sql.Tx, set string) (h proto.SetHead) {
	tx.QueryRow(`SELECT n, hash FROM sets WHERE id=?`, set).Scan(&h.N, &h.Hash)
	return
}

func (d *DB) Usernames() bool { return d.secret != nil }

func (d *DB) UserDevice(name, shown string) (device string) {
	x, ok := readShown(shown)
	if !ok {
		return ""
	}
	d.tx(func(tx *sql.Tx) error {
		if u, known, err := userBy(tx, "name", name); err == nil && known && u.set == x.Set {
			if _, err := listed(tx, x.Set, x.Device); err == nil {
				device = x.Device
			}
		}
		return nil
	})
	return
}

func (d *DB) OpenUser(name, proof string) (res proto.OpenUserResponse, err error) {
	if d.secret == nil {
		return res, refuse(proto.ErrNoUsernames)
	}
	err = d.tx(func(tx *sql.Tx) error {
		u, known, err := userBy(tx, "name", name)
		if err != nil {
			return err
		}
		// A note from before the newest statement has ended, and so has its password.
		at := headOf(tx, u.set)
		current := known && u.n == at.N
		if !current {
			u, at.Hash = d.nobody() // does the same work, so the time it takes says nothing
		}
		r, err := d.unseal(u.name, at.Hash, u.kept)
		if err != nil {
			return err
		}
		if !hmac.Equal([]byte(cryptokit.Hash(proof)), []byte(r.Proof)) || !current {
			return refuse(proto.ErrNoMatch)
		}
		epoch, _ := epochs(tx)
		res = proto.OpenUserResponse{Set: u.set, Had: hadWord(tx, u.set, epoch, at.N), Kept: u.given()}
		for _, x := range r.Notes {
			if x.Way == proto.ByPassword {
				res.Note = x.Note
			}
		}
		res.Statements, err = statements(tx, u.set, 0, at.N)
		return err
	})
	return
}

// nobody is a username that nobody has, with a proof that nothing matches.
func (d *DB) nobody() (u user, statement string) {
	const none = "no statement"
	d.decoy.Do(func() {
		u := user{set: cryptokit.Token(), name: "nobody", n: 1}
		u.kept, _ = d.seal(u.name, none, record{Proof: cryptokit.Token(), Change: cryptokit.Token(), Notes: []proto.SealedUserNote{{Way: proto.ByPassword, Note: cryptokit.Random(1 << 10)}}})
		d.noUser = u
	})
	return d.noUser, none
}

func (d *DB) ChangeUser(r proto.ChangeUser, mayStart bool, now int64) (res proto.ChangeUserResponse, set string, started bool, cs []Change, err error) {
	if d.secret == nil {
		return res, "", false, nil, refuse(proto.ErrNoUsernames)
	}
	s, c, err := r.Read()
	if err != nil {
		return res, "", false, nil, refuse(proto.ErrBadRequest)
	}
	set = s.Set
	change := cryptokit.Hash(string(r.Change))
	err = d.tx(func(tx *sql.Tx) error {
		head := headOf(tx, set)
		u, known, err := userBy(tx, "set_id", set)
		if err != nil {
			return err
		}
		// A key signs one statement and one change for it. Someone who had the
		// password before could still sign with that key, so a change that isn't
		// the same one as before is refused, even when the statement is the same.
		again := false
		if s.N <= head.N {
			if known && u.n == head.N && s.N == head.N {
				was, err := d.unseal(u.name, head.Hash, u.kept)
				again = err == nil && was.Change == change
			}
			if !again {
				return refuse(proto.ErrStale)
			}
		}
		// It comes from a device of the set, which is on the list before or after.
		// Only with what that one shows can the server tell which links belong to
		// a device that goes, and a removal that leaves them open is none.
		// When a device that signed out asks again, it is on neither.
		if !again && !slices.ContainsFunc(r.Shows, func(shown string) bool {
			x, ok := readShown(shown)
			if !ok || x.Set != set {
				return false
			}
			_, err := listed(tx, set, x.Device)
			return err == nil || slices.ContainsFunc(s.Devices, func(d proto.Device) bool { return d.ID == x.Device })
		}) {
			return refuse(proto.ErrBadRequest)
		}
		put, _, changes, err := d.putStatements(tx, set, proto.PutStatements{Statements: []proto.SignedStatement{r.Statement}, Shows: r.Shows}, false, now)
		if err != nil {
			return err
		}
		cs = changes
		res = proto.ChangeUserResponse{N: put.N, Had: put.Had}
		if again {
			res.Kept = u.given()
			return nil
		}
		was, next := u.name, record{Change: change}
		u = user{set: set, n: s.N}
		if c.Remove {
			if was == "" {
				return refuse(proto.ErrBadRequest)
			}
			if err := forgetDocuments(tx, set); err != nil {
				return err
			}
		} else {
			if was == "" && !mayStart {
				return refuse(proto.ErrLimited)
			}
			if other, taken, err := userBy(tx, "name", c.Username); err != nil {
				return err
			} else if taken && other.set != set {
				return refuse(proto.ErrTaken)
			}
			started = was == ""
			u.name, next.Proof, next.Notes = c.Username, cryptokit.Hash(c.Proof), c.Notes
		}
		if u.kept, err = d.seal(u.name, c.Statement, next); err != nil {
			return err
		}
		res.Kept = u.given()
		return u.put(tx)
	})
	for _, c := range cs {
		d.ended(c, err)
	}
	return
}

// inside lets a device of a set that has a username here at its documents.
func inside(tx *sql.Tx, set, shown string) (device string, err error) {
	x, ok := readShown(shown)
	if !ok || x.Set != set {
		return "", refuse(proto.ErrNotFound)
	}
	if _, err := listed(tx, set, x.Device); err != nil {
		return "", err
	}
	if u, _, err := userBy(tx, "set_id", set); err != nil {
		return "", err
	} else if u.name == "" {
		return "", refuse(proto.ErrNotFound)
	}
	return x.Device, nil
}

// counted is the set's newest number, which a restore moves far ahead.
const counted = `MAX(count, COALESCE((SELECT value FROM meta WHERE key='count'), 0)+0)`

func (d *DB) PutDocument(set, shown string, r proto.PutDocument) (ver int64, err error) {
	if len(r.Body.C) > DocumentBytes {
		return 0, refuse(proto.ErrTooLarge)
	}
	err = d.tx(func(tx *sql.Tx) error {
		device, err := inside(tx, set, shown)
		if err != nil {
			return err
		}
		if !validSealed(r.Body, DocumentBytes) || !proto.Signed(r.Body, proto.ForDocument, set, device, "") {
			return refuse(proto.ErrBadRequest)
		}
		if err := tx.QueryRow(`SELECT ver FROM documents WHERE set_id=? AND device=?`, set, device).Scan(&ver); err != nil && err != sql.ErrNoRows {
			return err
		}
		if r.On != nil && *r.On != ver {
			return refuse(proto.ErrStale)
		}
		if err := tx.QueryRow(`UPDATE users SET count=`+counted+`+1 WHERE set_id=? RETURNING count`, set).Scan(&ver); err != nil {
			return err
		}
		body, _ := json.Marshal(r.Body)
		if _, err := tx.Exec(`INSERT OR REPLACE INTO documents(set_id, device, ver, body) VALUES(?,?,?,?)`, set, device, ver, body); err != nil {
			return err
		}
		// What the last device to sign out left is there for the next one to
		// sign in. That one has now written its own.
		_, err = tx.Exec(`DELETE FROM documents WHERE set_id=?1 AND device IN (SELECT id FROM devices WHERE set_id=?1 AND out>0)`, set)
		return err
	})
	return
}

func (d *DB) Documents(set, shown string, after int64) (res proto.DocumentsResponse, err error) {
	res.Documents = []proto.Document{}
	err = d.tx(func(tx *sql.Tx) error {
		if _, err := inside(tx, set, shown); err != nil {
			return err
		}
		if err := tx.QueryRow(`SELECT `+counted+` FROM users WHERE set_id=?`, set).Scan(&res.Count); err != nil {
			return err
		}
		rows, err := tx.Query(`SELECT device, ver, body FROM documents WHERE set_id=? AND ver>? ORDER BY ver`, set, after)
		if err != nil {
			return err
		}
		defer rows.Close()
		for size := 0; rows.Next(); {
			var x proto.Document
			var body []byte
			if err := rows.Scan(&x.Device, &x.Ver, &body); err != nil {
				return err
			}
			if size += len(body); size > LogPageBytes && len(res.Documents) > 0 {
				res.More = true
				break
			}
			if err := json.Unmarshal(body, &x.Body); err != nil {
				return err
			}
			res.Documents = append(res.Documents, x)
		}
		return rows.Err()
	})
	return
}

func setAt(tx *sql.Tx, set string) (c proto.SetChange, err error) {
	err = tx.QueryRow(`SELECT s.n, `+counted+` FROM users u JOIN sets s ON s.id=u.set_id WHERE u.set_id=? AND u.name IS NOT NULL`, set).Scan(&c.N, &c.Docs)
	if err == sql.ErrNoRows {
		err = refuse(proto.ErrNotFound)
	}
	return
}

func (d *DB) WatchSet(set, shown string) (c proto.SetChange, err error) {
	err = d.tx(func(tx *sql.Tx) (err error) {
		if _, err = inside(tx, set, shown); err == nil {
			c, err = setAt(tx, set)
		}
		return
	})
	return
}

func (d *DB) SetAt(set string) (c proto.SetChange, err error) {
	err = d.tx(func(tx *sql.Tx) (err error) { c, err = setAt(tx, set); return })
	return
}

// counts is one limit and who it counts.
type counts struct {
	who    string
	limit  int
	window time.Duration
}

// guess counts a try at a password before it is looked at, so that many at once
// count as many. back takes it off again when it was right. A device on the list
// has a count of its own. So a stranger can use up neither its tries nor the
// network's, and can't stop anyone from removing a device.
func (s *Server) guess(r *http.Request, name string) (ok bool, back func()) {
	of := []counts{{"guesses by " + s.address(r), GuessesPerNetwork, time.Hour}, {"guesses at " + name, GuessesPerUsername, time.Hour}}
	if device := s.Store.UserDevice(name, credential(r)); device != "" {
		of = []counts{{"guesses on " + device, GuessesPerDevice, time.Hour}}
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	var used []*rate
	back = func() {
		s.mu.Lock()
		defer s.mu.Unlock()
		for _, x := range used {
			x.n--
		}
	}
	for _, c := range of {
		x := s.rate(c.who, c.window)
		if x.n >= c.limit {
			for _, x := range used {
				x.n--
			}
			used = nil
			return false, func() {}
		}
		x.n++
		used = append(used, x)
	}
	return true, back
}

func (s *Server) openUser(w http.ResponseWriter, r *http.Request) {
	var req proto.OpenUser
	if err := s.read(w, r, RequestBytes, &req); err != nil {
		s.reply(w, nil, err)
		return
	}
	name, err := proto.Username(req.Username)
	if err != nil || !proto.ValidID(req.Proof, 32) {
		s.reply(w, nil, refuse(proto.ErrBadRequest))
		return
	}
	ok, back := s.guess(r, name)
	if !ok {
		s.reply(w, nil, refuse(proto.ErrLimited))
		return
	}
	res, err := s.Store.OpenUser(name, req.Proof)
	var pe *proto.Error
	if !errors.As(err, &pe) || pe.Code != proto.ErrNoMatch {
		back()
	}
	s.reply(w, res, err)
}

func (s *Server) changeUser(w http.ResponseWriter, r *http.Request) {
	var req proto.ChangeUser
	if err := s.read(w, r, RequestBytes, &req); err != nil {
		s.reply(w, nil, err)
		return
	}
	mayStart := !s.over(r, "usernames", NewUsernamesPerHour, time.Hour, false)
	res, set, started, cs, err := s.Store.ChangeUser(req, mayStart, s.now())
	var pe *proto.Error
	if (started && err == nil) || (errors.As(err, &pe) && pe.Code == proto.ErrTaken) {
		s.over(r, "usernames", NewUsernamesPerHour, time.Hour, true)
	}
	if err == nil {
		s.moved(set, cs)
	}
	s.reply(w, res, err)
}

func (s *Server) putDocument(w http.ResponseWriter, r *http.Request) {
	var req proto.PutDocument
	if err := s.read(w, r, DocumentBytes*2, &req); err != nil {
		s.reply(w, nil, err)
		return
	}
	ver, err := s.Store.PutDocument(r.PathValue("set"), credential(r), req)
	s.reply(w, proto.PutDocumentResponse{Ver: ver}, err)
	if err == nil {
		s.tellSet(r.PathValue("set"))
	}
}

func (s *Server) documents(w http.ResponseWriter, r *http.Request) {
	after, _ := strconv.ParseInt(r.URL.Query().Get("after"), 10, 64)
	res, err := s.Store.Documents(r.PathValue("set"), credential(r), after)
	s.reply(w, res, err)
}

// moved is what follows a change of a set's list. Streams of devices that are
// out close before the request is answered, so "removed" means removed.
func (s *Server) moved(set string, cs []Change) {
	s.recheck(set)
	for _, c := range cs {
		s.hub.notify(c)
	}
	s.tellSet(set)
}

// tellSet says to the set's open streams where it stands now.
func (s *Server) tellSet(set string) {
	s.hub.mu.Lock()
	watched := len(s.hub.sets[set]) > 0
	s.hub.mu.Unlock()
	if !watched {
		return
	}
	c, err := s.Store.SetAt(set)
	if err != nil {
		c = proto.SetChange{Gone: goneCode(err)}
	}
	s.hub.mu.Lock()
	defer s.hub.mu.Unlock()
	for l := range s.hub.sets[set] {
		if c.Gone != "" {
			s.hub.unwatch(set, l)
		}
		s.hub.send(l, proto.StreamEvent{Set: &c})
	}
}

func goneCode(err error) string {
	var pe *proto.Error
	if errors.As(err, &pe) {
		return pe.Code
	}
	return proto.ErrNotFound
}
