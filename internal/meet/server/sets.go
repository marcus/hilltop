package server

import (
	"crypto/hmac"
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"fmt"
	"maps"
	"net/http"
	"slices"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/meet/proto"
)

// Sets: whose a seat is, when one person has several devices. The server keeps
// each set's statements and goes by the newest. member asks it on every
// request, and that is the only place where a device is let in.

// SetStore is the part of Store that keeps sets.
type SetStore interface {
	// PutStatements takes what follows the newest statement it has. mayStart
	// allows a set it has never heard of. started reports one.
	PutStatements(set string, r proto.PutStatements, mayStart bool, now int64) (res proto.PutStatementsResponse, started bool, cs []Change, err error)
	// Statements returns those after a number, to a device that is or was listed.
	Statements(set, shown string, after int64) (proto.StatementsResponse, error)
	// Tie gives a seat to the caller's set.
	Tie(chat, seat, shown string, sig []byte) (Change, error)
	// Unlisted returns those of some devices that may not go on, if it is this
	// set's list that decides.
	Unlisted(set string, of []showing) (out []showing, err error)
}

// sets and devices say what the newest statement says, so that a request needs
// no reading of it. out is the statement that left a device out, and 0 until
// then. A set that becomes part of another takes its devices along, so its last
// statement leaves nobody out.
const setSchema = `
CREATE TABLE IF NOT EXISTS sets(id TEXT PRIMARY KEY, n INTEGER NOT NULL, hash TEXT NOT NULL, key TEXT NOT NULL, into_set TEXT NOT NULL, bytes INTEGER NOT NULL);
CREATE INDEX IF NOT EXISTS sets_into ON sets(into_set);
CREATE TABLE IF NOT EXISTS statements(set_id TEXT NOT NULL, n INTEGER NOT NULL, body BLOB NOT NULL, sig BLOB NOT NULL, PRIMARY KEY(set_id, n));
CREATE TABLE IF NOT EXISTS devices(set_id TEXT NOT NULL, id TEXT NOT NULL, out INTEGER NOT NULL DEFAULT 0, PRIMARY KEY(set_id, id));
`

// prepare makes the tables, and adds what a database from an older version lacks.
func prepare(db *sql.DB) error {
	if _, err := db.Exec(schema + fileSchema + setSchema + userSchema); err != nil {
		return err
	}
	for _, column := range []string{
		`seats ADD COLUMN owner TEXT NOT NULL DEFAULT ''`,   // Shown.Owner, once the seat belongs to a set
		`seats ADD COLUMN ver INTEGER NOT NULL DEFAULT 0`,   // counts writes to the card and marker
		`seats ADD COLUMN through TEXT NOT NULL DEFAULT ''`, // Shown.Mark of the device whose link let it in
		`links ADD COLUMN device TEXT NOT NULL DEFAULT ''`,  // Shown.Mark of the device that made it
	} {
		if _, err := db.Exec(`ALTER TABLE ` + column); err != nil && !strings.Contains(err.Error(), "duplicate column") {
			return err
		}
	}
	// word is the secret that the server signs its own word with. See hadWord.
	_, err := db.Exec(`INSERT OR IGNORE INTO meta VALUES('epoch', ?), ('word', ?)`, cryptokit.ID(), cryptokit.Token())
	return err
}

// shownCache remembers signatures that were good, since a stream shows the
// same one for every chat. It says nothing about who is on a list.
var shownCache = struct {
	sync.Mutex
	good map[string]proto.Shown
}{good: map[string]proto.Shown{}}

func readShown(s string) (proto.Shown, bool) {
	shownCache.Lock()
	x, ok := shownCache.good[s]
	shownCache.Unlock()
	if ok {
		return x, true
	}
	if x, ok = proto.ReadShown(s); ok {
		shownCache.Lock()
		if len(shownCache.good) >= 10000 {
			clear(shownCache.good)
		}
		shownCache.good[s] = x
		shownCache.Unlock()
	}
	return x, ok
}

// listed decides whether a device may use a set's seats. A set that became
// part of another is decided by that one's list.
func listed(tx *sql.Tx, set, device string) (path []string, err error) {
	was := false
	for range 8 { // two sets could each name the other
		path = append(path, set)
		var out int64
		var into string
		if tx.QueryRow(`SELECT into_set FROM sets WHERE id=?`, set).Scan(&into) != nil {
			return path, refuse(proto.ErrStatements)
		}
		known := tx.QueryRow(`SELECT out FROM devices WHERE set_id=? AND id=?`, set, device).Scan(&out) == nil
		if into == "" {
			switch {
			case known && out == 0:
				return path, nil
			case known || was:
				return path, refuse(proto.ErrDeviceRemoved)
			}
			return path, refuse(proto.ErrStatements)
		}
		was = was || (known && out > 0)
		set = into
	}
	return path, refuse(proto.ErrDeviceRemoved)
}

func (d *DB) Unlisted(set string, of []showing) (out []showing, err error) {
	err = d.tx(func(tx *sql.Tx) error {
		// The set and every one that became part of it.
		rows, err := tx.Query(`WITH RECURSIVE s(id) AS (SELECT ? UNION SELECT x.id FROM sets x JOIN s ON x.into_set=s.id) SELECT id FROM s`, set)
		if err != nil {
			return err
		}
		defer rows.Close()
		decides := map[string]bool{}
		for rows.Next() {
			var id string
			if err := rows.Scan(&id); err != nil {
				return err
			}
			decides[id] = true
		}
		if err := rows.Err(); err != nil {
			return err
		}
		for _, x := range of {
			if decides[x.set] {
				if _, err := listed(tx, x.set, x.device); err != nil {
					out = append(out, x)
				}
			}
		}
		return nil
	})
	return
}

// hadWord is the server's word that in an epoch it had followed a set up to
// statement n. A device keeps the newest and gives it back after a restore.
// Only the server can write one, since it ends seats on the strength of it.
func hadWord(tx *sql.Tx, set, epoch string, n int64) string {
	var secret string
	tx.QueryRow(`SELECT value FROM meta WHERE key='word'`).Scan(&secret)
	mac := hmac.New(sha256.New, []byte(secret))
	fmt.Fprintf(mac, "hilltop/m1/had\n%s\n%s\n%d", set, epoch, n)
	return fmt.Sprintf("%s.%d.%s", epoch, n, hex.EncodeToString(mac.Sum(nil)))
}

// readHad says how far the server had followed a set before it was restored, or
// 0 when the word isn't its own or is from after that.
func readHad(tx *sql.Tx, set, word string) int64 {
	p := strings.Split(word, ".")
	if len(p) != 3 {
		return 0
	}
	n, _ := strconv.ParseInt(p[1], 10, 64)
	if now, _ := epochs(tx); p[0] == now || !hmac.Equal([]byte(word), []byte(hadWord(tx, set, p[0], n))) {
		return 0
	}
	return n
}

// newcomer says what a seat is kept under when it is made: by the caller's set
// when the caller shows one, or else by the hash of a credential.
func newcomer(tx *sql.Tx, chat, seat, cred, credHash string) (hash, owner string, err error) {
	if credHash != "" {
		if !proto.ValidID(credHash, 32) {
			err = refuse(proto.ErrBadRequest)
		}
		return credHash, "", err
	}
	x, ok := readShown(cred)
	if !ok {
		return "", "", refuse(proto.ErrBadRequest)
	}
	if _, err := listed(tx, x.Set, x.Device); err != nil {
		return "", "", err
	}
	return "set:" + seat, x.Owner(chat), nil // no credential hashes to this
}

func (d *DB) PutStatements(set string, r proto.PutStatements, mayStart bool, now int64) (res proto.PutStatementsResponse, started bool, cs []Change, err error) {
	err = d.tx(func(tx *sql.Tx) (err error) {
		res, started, cs, err = d.putStatements(tx, set, r, mayStart, now)
		return
	})
	for _, c := range cs {
		d.ended(c, err)
	}
	return
}

func (d *DB) putStatements(tx *sql.Tx, set string, r proto.PutStatements, mayStart bool, now int64) (res proto.PutStatementsResponse, started bool, cs []Change, err error) {
	if !proto.ValidID(set, 32) || len(r.Shows) > ShowsPerRequest {
		return res, false, nil, refuse(proto.ErrBadRequest)
	}
	if len(r.Statements) > StatementsPerRequest {
		return res, false, nil, refuse(proto.ErrTooLarge)
	}
	var shows []proto.Shown
	for _, s := range r.Shows {
		x, ok := readShown(s)
		if !ok {
			return res, false, nil, refuse(proto.ErrBadRequest)
		}
		shows = append(shows, x)
	}
	// A device that signs itself out is on the list until this request, and
	// may be the last one that can say which links were its own.
	able := make([]bool, len(shows))
	ask := func() {
		for i, x := range shows {
			if _, err := listed(tx, x.Set, x.Device); err == nil {
				able[i] = true
			}
		}
	}
	ask()
	h := proto.SetHead{Set: set}
	var bytes int64
	known := tx.QueryRow(`SELECT n, hash, key, into_set, bytes FROM sets WHERE id=?`, set).Scan(&h.N, &h.Hash, &h.Key, &h.Into, &bytes) == nil
	if !known {
		h = proto.SetHead{}
	}
	was, err := devices(tx, set)
	if err != nil {
		return res, false, nil, err
	}
	for _, signed := range r.Statements {
		s, err := proto.ReadStatement(signed.B)
		if err != nil || s.Set != set {
			return res, false, nil, refuse(proto.ErrBadRequest)
		}
		if s.N <= h.N {
			var body []byte
			if tx.QueryRow(`SELECT body FROM statements WHERE set_id=? AND n=?`, set, s.N).Scan(&body); string(body) != string(signed.B) {
				return res, false, nil, refuse(proto.ErrConflict) // another history. The first one heard stays.
			}
			continue
		}
		if s.N > h.N+1 {
			return res, false, nil, refuse(proto.ErrStatements)
		}
		if _, h, err = h.Follow(set, signed); err != nil {
			return res, false, nil, refuse(proto.ErrConflict)
		}
		if !known && !mayStart {
			// Another set this server has became part of it. That one's seats
			// wait for this list.
			var named bool
			if tx.QueryRow(`SELECT EXISTS(SELECT 1 FROM sets WHERE into_set=?)`, set).Scan(&named); !named {
				return res, false, nil, refuse(proto.ErrLimited)
			}
		}
		started, known = started || !known, true
		bytes += int64(len(signed.B) + len(signed.S))
		if err := take(tx, s, signed, h, bytes, was); err != nil {
			return res, false, nil, err
		}
	}
	if !known {
		return res, false, nil, refuse(proto.ErrStatements)
	}
	if err := d.giveBack(tx, set, h, r.Kept); err != nil {
		return res, false, nil, err
	}
	epoch, _ := epochs(tx)
	res = proto.PutStatementsResponse{N: h.N, Had: hadWord(tx, set, epoch, h.N)}
	ask()
	var ours []proto.Shown
	for i, x := range shows {
		if able[i] {
			ours = append(ours, x)
		}
	}
	cs, err = shutOut(tx, set, ours, readHad(tx, set, r.Had), now)
	return res, started, cs, err
}

// take keeps a statement that follows, and puts its list in force. was holds
// the devices as the statement before left them, and is brought up to date.
// Reading them again for each statement would let one request stop the server.
func take(tx *sql.Tx, s proto.Statement, signed proto.SignedStatement, h proto.SetHead, bytes int64, was map[string]int64) error {
	if _, err := tx.Exec(`INSERT INTO statements(set_id, n, body, sig) VALUES(?,?,?,?)`, s.Set, s.N, signed.B, signed.S); err != nil {
		return err
	}
	if _, err := tx.Exec(`INSERT OR REPLACE INTO sets(id, n, hash, key, into_set, bytes) VALUES(?,?,?,?,?,?)`, s.Set, h.N, h.Hash, h.Key, h.Into, bytes); err != nil {
		return err
	}
	if s.Into != "" {
		return forgetUser(tx, s.Set) // the other set has one, or none
	}
	ever, before, in := len(was), 0, map[string]bool{}
	for _, out := range was {
		if out == 0 {
			before++
		}
	}
	for _, dev := range s.Devices {
		in[dev.ID] = true
		if out, known := was[dev.ID]; known && out > 0 {
			return refuse(proto.ErrBadRequest) // a device that was out comes back as a new one
		} else if known {
			continue
		}
		ever++
		if _, err := tx.Exec(`INSERT INTO devices(set_id, id) VALUES(?,?)`, s.Set, dev.ID); err != nil {
			return err
		}
		was[dev.ID] = 0
	}
	// A shorter list always fits, so a device can be removed at any limit.
	if (bytes > SetBytes || ever > SetDevicesEver) && len(s.Devices) >= before {
		return refuse(proto.ErrTooLarge)
	}
	for id, out := range was {
		if out == 0 && !in[id] {
			if _, err := tx.Exec(`UPDATE devices SET out=? WHERE set_id=? AND id=?`, s.N, s.Set, id); err != nil {
				return err
			}
			was[id] = s.N
			// The last one to sign out leaves its document for the next to sign in.
			if len(s.Devices) > 0 {
				if _, err := tx.Exec(`DELETE FROM documents WHERE set_id=? AND device=?`, s.Set, id); err != nil {
					return err
				}
			}
		}
	}
	return nil
}

// devices lists every device a set has had, with the statement that left it out.
func devices(tx *sql.Tx, set string) (map[string]int64, error) {
	rows, err := tx.Query(`SELECT id, out FROM devices WHERE set_id=?`, set)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	all := map[string]int64{}
	for rows.Next() {
		var id string
		var out int64
		if err := rows.Scan(&id, &out); err != nil {
			return nil, err
		}
		all[id] = out
	}
	return all, rows.Err()
}

// shutOut ends what the devices that are out have left behind. What a device of
// the set shows tells which links and seats those are. It closes the links. When
// the server was restored, a device out by statement had was out before that, so
// whoever it let in since leaves too, with everyone they let in, whether or not
// they are still there themselves.
func shutOut(tx *sql.Tx, set string, shows []proto.Shown, had, now int64) (cs []Change, err error) {
	for _, x := range shows {
		path, _ := listed(tx, x.Set, x.Device)
		last := path[len(path)-1]
		var over bool
		if !slices.Contains(path, set) || tx.QueryRow(`SELECT into_set<>'' FROM sets WHERE id=?`, last).Scan(&over) != nil || over {
			continue // not this set's, or the list that decides is not known here yet
		}
		in, err := devices(tx, last)
		if err != nil {
			return nil, err
		}
		var gone, before []string
		for _, s := range path {
			ever, err := devices(tx, s)
			if err != nil {
				return nil, err
			}
			for id, out := range ever {
				if still, known := in[id]; out == 0 || (known && still == 0) {
					continue
				}
				gone = append(gone, id)
				if s == set && out <= had {
					before = append(before, id)
				}
			}
		}
		links, err := leftBy(tx, x, gone, `SELECT l.chat, l.id, l.device, l.made_by, s.owner FROM links l JOIN seats s ON s.chat=l.chat AND s.id=l.made_by WHERE l.state='open' AND l.device<>''`)
		if err != nil {
			return nil, err
		}
		for _, l := range links {
			if _, err := tx.Exec(`UPDATE links SET state='revoked', note=NULL WHERE id=?`, l.id); err != nil {
				return nil, err
			}
			if _, err := tx.Exec(`UPDATE chats SET rev=rev+1 WHERE id=?`, l.chat); err != nil {
				return nil, err
			}
			cs = append(cs, heads(tx, l.chat))
		}
		guests, err := leftBy(tx, x, before, `SELECT g.chat, g.id, g.through, g.invited_by, s.owner FROM seats g JOIN chats c ON c.id=g.chat JOIN seats s ON s.chat=g.chat AND s.id=g.invited_by WHERE g.through<>'' AND g.joined>c.base`)
		if err != nil {
			return nil, err
		}
		for _, g := range guests {
			c, err := endGuest(tx, g.chat, g.id, g.by, now)
			if err != nil {
				return nil, err
			}
			if len(c.Ended) > 0 {
				cs = append(cs, c)
			}
		}
	}
	return cs, nil
}

// left is a link, or a seat that came in through one.
type left struct{ chat, id, mark, by string }

// leftBy finds what some of the set's devices left behind. Each chat's hashes
// are worked out once, and only for chats the set has a seat in.
func leftBy(tx *sql.Tx, x proto.Shown, ids []string, query string) (out []left, err error) {
	if len(ids) == 0 {
		return nil, nil
	}
	rows, err := tx.Query(query)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	owners, marks := map[string]string{}, map[string]map[string]bool{}
	for rows.Next() {
		var l left
		var owner string
		if err := rows.Scan(&l.chat, &l.id, &l.mark, &l.by, &owner); err != nil {
			return nil, err
		}
		if owners[l.chat] == "" {
			owners[l.chat] = x.Owner(l.chat)
		}
		if owner != owners[l.chat] {
			continue
		}
		if marks[l.chat] == nil {
			marks[l.chat] = map[string]bool{}
			for _, id := range ids {
				marks[l.chat][x.Mark(id, l.chat)] = true
			}
		}
		if marks[l.chat][l.mark] {
			out = append(out, l)
		}
	}
	return out, rows.Err()
}

// endGuest ends a seat that was let in since the server was restored, if it is
// still in, and those it let in since. Nobody signs this, because it is the
// server that learned it.
func endGuest(tx *sql.Tx, chat, guest, host string, now int64) (c Change, err error) {
	rows, err := tx.Query(`WITH RECURSIVE g(id, by) AS (
		SELECT id, invited_by FROM seats WHERE chat=?1 AND id=?2
		UNION SELECT s.id, s.invited_by FROM seats s JOIN g ON s.invited_by=g.id WHERE s.chat=?1 AND s.joined>(SELECT base FROM chats WHERE id=?1)
	) SELECT g.id, g.by FROM g JOIN seats s ON s.chat=?1 AND s.id=g.id WHERE s.state='in'`, chat, guest)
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
	var ended []string
	for _, x := range all {
		if c, err = end(tx, chat, x[0], x[1], nil, now); err != nil {
			return c, err
		}
		if c.Deleted {
			return c, nil
		}
		ended = append(ended, x[0])
	}
	c = heads(tx, chat)
	c.Ended, c.Reason = ended, proto.Removed
	return c, nil
}

// statements lists a set's from after a number up to another.
func statements(tx *sql.Tx, set string, after, upto int64) ([]proto.SignedStatement, error) {
	rows, err := tx.Query(`SELECT body, sig FROM statements WHERE set_id=? AND n>? AND n<=? ORDER BY n`, set, after, upto)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []proto.SignedStatement{}
	for rows.Next() {
		var s proto.SignedStatement
		if err := rows.Scan(&s.B, &s.S); err != nil {
			return nil, err
		}
		out = append(out, s)
	}
	return out, rows.Err()
}

func (d *DB) Statements(set, shown string, after int64) (res proto.StatementsResponse, err error) {
	x, ok := readShown(shown)
	if !ok || x.Set != set {
		return res, refuse(proto.ErrNotFound)
	}
	err = d.tx(func(tx *sql.Tx) error {
		upto := int64(1) << 62
		if _, err := listed(tx, set, x.Device); err == nil {
			// What to keep for this server, in case it is restored.
			epoch, _ := epochs(tx)
			res.Had = hadWord(tx, set, epoch, headOf(tx, set).N)
			if u, known, err := userBy(tx, "set_id", set); err != nil {
				return err
			} else if known {
				res.Kept = u.given()
			}
		} else {
			// A device that is out may read how that came about, and no more.
			var out int64
			if tx.QueryRow(`SELECT out FROM devices WHERE set_id=? AND id=?`, set, x.Device).Scan(&out) != nil {
				return refuse(proto.ErrStatements)
			}
			if out > 0 {
				upto = out
			}
		}
		res.Statements, err = statements(tx, set, after, upto)
		return err
	})
	return
}

func (d *DB) Tie(chat, seat, shown string, sig []byte) (c Change, err error) {
	x, ok := readShown(shown)
	// The signature comes first. Whoever can't make it learns nothing about a seat.
	if !ok || !proto.ValidID(chat, 16) || !proto.ValidID(seat, 32) || !proto.TieSigned(sig, x, chat, seat) {
		return c, refuse(proto.ErrBadRequest)
	}
	err = d.tx(func(tx *sql.Tx) error {
		if _, err := listed(tx, x.Set, x.Device); err != nil {
			return err
		}
		var owner, state string
		if tx.QueryRow(`SELECT owner, state FROM seats WHERE chat=? AND id=?`, chat, seat).Scan(&owner, &state) != nil {
			return refuse(proto.ErrNotFound)
		}
		switch {
		case state != "in":
			return refuse(state)
		case owner == x.Owner(chat):
			return nil // the same request again
		case owner != "":
			return refuse(proto.ErrConflict)
		}
		if _, err := tx.Exec(`UPDATE seats SET owner=? WHERE chat=? AND id=?`, x.Owner(chat), chat, seat); err != nil {
			return err
		}
		// Until now the seat was this one device's, and so were its links.
		mark := x.Mark(x.Device, chat)
		if _, err := tx.Exec(`UPDATE links SET device=? WHERE chat=? AND made_by=?`, mark, chat, seat); err != nil {
			return err
		}
		if _, err := tx.Exec(`UPDATE seats SET through=? WHERE chat=? AND invited_by=?`, mark, chat, seat); err != nil {
			return err
		}
		// A stream that showed the credential is over.
		c = heads(tx, chat)
		c.Ended, c.Reason = []string{seat}, proto.ErrReplaced
		return nil
	})
	return
}

func (s *Server) putStatements(w http.ResponseWriter, r *http.Request) {
	var req proto.PutStatements
	if err := s.read(w, r, StatementsBytes, &req); err != nil {
		s.reply(w, nil, err)
		return
	}
	// Only new sets are counted by address. Nobody can use up what someone else
	// needs to take a device off a list this server has.
	mayStart := !s.over(r, "sets", NewSetsPerHour, time.Hour, false)
	res, started, cs, err := s.Store.PutStatements(r.PathValue("set"), req, mayStart, s.now())
	if started && err == nil {
		s.over(r, "sets", NewSetsPerHour, time.Hour, true)
	}
	if err == nil {
		s.moved(r.PathValue("set"), cs)
	}
	s.reply(w, res, err)
}

func (s *Server) getStatements(w http.ResponseWriter, r *http.Request) {
	after, _ := strconv.ParseInt(r.URL.Query().Get("after"), 10, 64)
	res, err := s.Store.Statements(r.PathValue("set"), credential(r), after)
	s.reply(w, res, err)
}

func (s *Server) tie(w http.ResponseWriter, r *http.Request) {
	var req proto.Tie
	if err := s.read(w, r, RequestBytes, &req); err != nil {
		s.reply(w, nil, err)
		return
	}
	c, err := s.Store.Tie(r.PathValue("chat"), r.PathValue("seat"), credential(r), req.Sig)
	s.hub.notify(c)
	s.reply(w, struct{}{}, err)
}

// showing is a device and the set whose seats it uses.
type showing struct{ set, device string }

// recheck closes the streams of devices that a set no longer lists. Theirs may
// be another set that became part of this one.
func (s *Server) recheck(set string) {
	open := map[showing]bool{}
	s.hub.mu.Lock()
	for l := range s.hub.listeners() {
		for x := range l.shows {
			open[x] = true
		}
	}
	s.hub.mu.Unlock()
	if len(open) == 0 {
		return
	}
	out, err := s.Store.Unlisted(set, slices.Collect(maps.Keys(open)))
	s.hub.mu.Lock()
	defer s.hub.mu.Unlock()
	for l := range s.hub.listeners() {
		if err != nil || slices.ContainsFunc(out, func(x showing) bool { return l.shows[x] }) {
			s.hub.drop(l) // without an answer, every stream asks again
		}
	}
}
