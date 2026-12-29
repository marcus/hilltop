package server

import (
	"database/sql"
	"encoding/json"
	"net/http"
	"slices"
	"strings"
	"time"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/meet/proto"
)

// A group is a chat with other chats beside it, which name it in grp. Whoever
// has a seat in that first chat is in the group. In the others a seat has a
// place, which is a row in seats without a credential: member asks the first
// chat who is calling. So a seat that ends there has ended everywhere, and an
// account that takes over a seat, or changes its credential, does it once.

// GroupStore is what Store does for groups. Someone who isn't in an unlisted
// chat gets the same answers about it as about a chat that never was.
type GroupStore interface {
	StartChat(group, cred string, r proto.StartChat, now int64) (Change, error)
	GivePlaces(chat, cred string, places []proto.Place, now int64) (Change, error)
	PutAbout(chat, cred string, about proto.Sealed) (Change, error)
	GroupChats(group, cred string) (proto.GroupChats, error)
	// Read is Watch for someone who may also be only looking into an open chat.
	Read(chat, cred string) (seat string, c Change, err error)
}

func migrateGroups(db *sql.DB) error {
	for _, stmt := range []string{
		`ALTER TABLE chats ADD COLUMN grp TEXT NOT NULL DEFAULT ''`,
		`ALTER TABLE chats ADD COLUMN open INTEGER NOT NULL DEFAULT 0`,
		`ALTER TABLE chats ADD COLUMN starter TEXT NOT NULL DEFAULT ''`,
		`ALTER TABLE chats ADD COLUMN about BLOB`,
		`ALTER TABLE chats ADD COLUMN about_by TEXT NOT NULL DEFAULT ''`,
		`ALTER TABLE seats ADD COLUMN place TEXT NOT NULL DEFAULT ''`,
		`ALTER TABLE seats ADD COLUMN placed INTEGER NOT NULL DEFAULT 0`,
		`ALTER TABLE seats ADD COLUMN since INTEGER NOT NULL DEFAULT 0`,
		`ALTER TABLE seats ADD COLUMN box BLOB`,
		// Places given while it had one, so that asking again isn't giving another.
		`ALTER TABLE seats ADD COLUMN also TEXT NOT NULL DEFAULT ''`,
		// Goes up, in the group's first chat, when the chats this seat may know change.
		`ALTER TABLE seats ADD COLUMN chats INTEGER NOT NULL DEFAULT 0`,
		`ALTER TABLE log ADD COLUMN since INTEGER NOT NULL DEFAULT 0`,
		`ALTER TABLE log ADD COLUMN place TEXT NOT NULL DEFAULT ''`,
		`CREATE INDEX IF NOT EXISTS chats_grp ON chats(grp) WHERE grp<>''`,
		`CREATE INDEX IF NOT EXISTS log_place ON log(chat, place) WHERE place<>''`,
		`CREATE INDEX IF NOT EXISTS log_joined ON log(chat, seat) WHERE kind='joined'`,
	} {
		if _, err := db.Exec(stmt); err != nil && !strings.Contains(err.Error(), "duplicate column") {
			return err
		}
	}
	return nil
}

type groupChat struct {
	id, group, starter string
	open               bool
}

// inGroup finds what a chat is to a group. group is empty for a chat that has
// none, or is the first of one, or doesn't exist.
func inGroup(tx *sql.Tx, chat string) groupChat {
	x := groupChat{id: chat}
	tx.QueryRow(`SELECT grp, open, starter FROM chats WHERE id=?`, chat).Scan(&x.group, &x.open, &x.starter)
	return x
}

// reader finds the seat a credential proves, also one that may only look into
// an open chat of its group. Then in is false.
func reader(tx *sql.Tx, chat, cred string) (seat, error) {
	x := inGroup(tx, chat)
	if x.group == "" {
		s, err := proved(tx, chat, cred)
		s.in = err == nil
		return s, err
	}
	s, err := proved(tx, x.group, cred)
	var state, invited string
	var from, since, ver int64
	had := s.id != "" && tx.QueryRow(`SELECT state, invited_by, from_pos, since, ver FROM seats WHERE chat=? AND id=?`, chat, s.id).Scan(&state, &invited, &from, &since, &ver) == nil
	switch {
	case err != nil && s.id != "" && !had && !x.open:
		return seat{}, refuse(proto.ErrNotFound)
	case err != nil:
		return s, err
	case had && state == "in":
		s.in, s.invited, s.from, s.ver, s.state = true, invited, from, ver, state
		if !x.open {
			s.since = since
		}
		return s, nil
	case x.open:
		s.from, s.state, s.ver = firstSince(tx, chat, s.since), state, 0
		return s, nil
	case had:
		return s, refuse(state)
	}
	return seat{}, refuse(proto.ErrNotFound)
}

// firstSince is the first position from a time on.
func firstSince(tx *sql.Tx, chat string, since int64) (pos int64) {
	if tx.QueryRow(`SELECT pos FROM log WHERE chat=? AND at>=? ORDER BY pos LIMIT 1`, chat, since).Scan(&pos) != nil {
		pos = heads(tx, chat).Head + 1
	}
	return
}

// tell makes a change for the group's first chat that reaches only these seats,
// or everyone in the group when none are named.
func tell(tx *sql.Tx, group string, seats ...string) (Change, error) {
	c := heads(tx, group)
	c.Chats = map[string]int64{}
	rows, err := tx.Query(`UPDATE seats SET chats=chats+1 WHERE chat=? AND state='in' AND (?='' OR instr(?, id)>0) RETURNING id, chats`, group, strings.Join(seats, " "), strings.Join(seats, " "))
	if err != nil {
		return c, err
	}
	defer rows.Close()
	for rows.Next() {
		var id string
		var n int64
		if err := rows.Scan(&id, &n); err != nil {
			return c, err
		}
		c.Chats[id] = n
	}
	return c, rows.Err()
}

// placeGood checks what a place says of itself. from is the time its giver
// reads from. Nobody shares more than they can see.
func placeGood(x groupChat, p proto.Place, from int64) bool {
	if !proto.ValidID(p.ID, 16) || !proto.ValidID(p.Seat, 32) || p.Since < 0 || !proto.PlaceSigned(x.id, p) {
		return false
	}
	switch {
	case p.ID == x.id:
		return p.Seat == x.starter && p.By == x.starter && p.Since == 0
	case x.open:
		return p.Since == 0
	}
	return p.By != p.Seat && p.Since >= from
}

// place writes a place down and lets the seat in, if it is in the group, unless
// that place has ended or the seat has a newer one. After a restore the entry
// may be there already, and the seat only now.
func place(tx *sql.Tx, x groupChat, p proto.Place, at int64) (in bool, err error) {
	var pos int64
	if tx.QueryRow(`SELECT pos, at FROM log WHERE chat=? AND id=? AND kind='joined' AND seat=? AND by=?`, x.id, p.ID, p.Seat, p.By).Scan(&pos, &at) != nil {
		if taken(tx, x.id, p.ID) {
			return false, nil
		}
		if pos, err = appendLog(tx, x.id, proto.Entry{ID: p.ID, Kind: proto.Joined, Seat: p.Seat, By: p.By, At: at, Since: p.Since, Sig: p.Sig}, true); err != nil {
			return false, err
		}
	}
	var member, newer bool
	tx.QueryRow(`SELECT EXISTS(SELECT 1 FROM seats WHERE chat=? AND id=? AND state='in')`, x.group, p.Seat).Scan(&member)
	tx.QueryRow(`SELECT EXISTS(SELECT 1 FROM seats WHERE chat=? AND id=? AND (place=? OR placed>?))`, x.id, p.Seat, p.ID, at).Scan(&newer)
	if !member || newer || placeEnded(tx, x.id, p.ID) {
		return false, nil
	}
	since := p.Since
	if x.open {
		var from int64
		tx.QueryRow(`SELECT from_pos FROM seats WHERE chat=? AND id=?`, x.group, p.Seat).Scan(&from)
		since = sinceOf(tx, x.group, from)
	}
	if len(p.Box) == 0 {
		p.Box = nil
	}
	_, err = tx.Exec(`INSERT INTO seats(chat,id,cred_hash,from_pos,invited_by,joined,state,place,placed,since,box) VALUES(?1,?2,'in '||?2,?3,?4,?5,'in',?6,?7,?8,?9)
		ON CONFLICT(chat,id) DO UPDATE SET from_pos=?3, invited_by=?4, joined=?5, state='in', ended=0, place=?6, placed=?7, since=?8, box=COALESCE(?9, box), ver=ver+1`,
		x.id, p.Seat, firstSince(tx, x.id, since), p.By, pos, p.ID, at, p.Since, p.Box)
	return err == nil, err
}

func placeEnded(tx *sql.Tx, chat, place string) (yes bool) {
	tx.QueryRow(`SELECT EXISTS(SELECT 1 FROM log WHERE chat=? AND place=? AND place<>'')`, chat, place).Scan(&yes)
	return
}

func validBoxes(x groupChat, places []proto.Place) bool {
	return !slices.ContainsFunc(places, func(p proto.Place) bool {
		return len(p.Box) > NoteBytes || (!x.open && p.Seat != x.starter && len(p.Box) == 0)
	})
}

// newGroupChat makes the row for a chat of a group. Its ID is made of the rest,
// so nobody can claim to have started another's, or open one that isn't.
func newGroupChat(tx *sql.Tx, r proto.StartChat, by string, now int64) (x groupChat, err error) {
	if !proto.ValidID(r.Chat, 16) || !proto.ValidID(r.Starter, 32) || r.Chat != proto.ChatIn(r.Group, r.Starter, r.Open, r.KeyID) || r.Open != (r.About != nil) {
		return x, refuse(proto.ErrBadRequest)
	}
	var about []byte
	if r.Open {
		if !validSealed(*r.About, CardBytes) || !proto.Signed(*r.About, proto.ForAbout, r.Chat, by, "") {
			return x, refuse(proto.ErrBadRequest)
		}
		about, _ = json.Marshal(r.About)
	} else {
		by = ""
	}
	_, err = tx.Exec(`INSERT INTO chats(id,head,rev,bytes,created,grp,open,starter,about,about_by) VALUES(?,0,0,0,?,?,?,?,?,?)`, r.Chat, now, r.Group, r.Open, r.Starter, about, by)
	return groupChat{r.Chat, r.Group, r.Starter, r.Open}, err
}

func (d *DB) StartChat(group, cred string, r proto.StartChat, now int64) (c Change, err error) {
	err = d.tx(func(tx *sql.Tx) error {
		s, err := member(tx, group, cred)
		if err != nil {
			return err
		}
		if inGroup(tx, group).group != "" || r.Group != group || r.Starter != s.id || r.Place == nil || r.Place.ID != r.Chat ||
			r.Card == nil || !validSealed(*r.Card, CardBytes) || !proto.Signed(*r.Card, proto.ForCard, r.Chat, s.id, "") {
			return refuse(proto.ErrBadRequest)
		}
		if x := inGroup(tx, r.Chat); x.group == group && x.starter == s.id {
			c = heads(tx, r.Chat) // the same request again
			return nil
		}
		if err := mayBring(tx, group, s.id); err != nil {
			return err
		}
		x, err := newGroupChat(tx, r, s.id, now)
		if err != nil {
			return err
		}
		places := []proto.Place{*r.Place}
		if r.Human != nil && !x.open {
			places = append(places, *r.Human)
		}
		if err := give(tx, x, s.id, 0, places, nextAt(tx, group, now)); err != nil {
			return err
		}
		card, _ := json.Marshal(r.Card)
		if _, err := tx.Exec(`UPDATE seats SET card=? WHERE chat=? AND id=?`, card, x.id, s.id); err != nil {
			return err
		}
		c = heads(tx, x.id)
		if len(places) > 1 {
			if c.Push, err = chatTargets(tx, x.id, s, now); err != nil {
				return err
			}
		}
		whom := placed(places)
		if x.open {
			whom = nil // everyone can look inside
		}
		more, err := tell(tx, group, whom...)
		c.More = []Change{more}
		return err
	})
	return
}

func placed(places []proto.Place) (seats []string) {
	for _, p := range places {
		seats = append(seats, p.Seat)
	}
	return
}

// give lets seats in as by, who reads from the given time. Someone who is in
// already stays as they are. An agent runs on its human's computer, so it is in
// an unlisted chat only with them, and reads from no earlier.
func give(tx *sql.Tx, x groupChat, by string, from int64, places []proto.Place, now int64) error {
	if !validBoxes(x, places) {
		return refuse(proto.ErrBadRequest)
	}
	var let []string
	for _, p := range places {
		if p.By != by || p.Since > now || !placeGood(x, p, from) {
			return refuse(proto.ErrBadRequest)
		}
		var member, in, given bool
		tx.QueryRow(`SELECT EXISTS(SELECT 1 FROM seats WHERE chat=? AND id=? AND state='in')`, x.group, p.Seat).Scan(&member)
		tx.QueryRow(`SELECT state='in', instr(also, ?)>0 FROM seats WHERE chat=? AND id=?`, p.ID, x.id, p.Seat).Scan(&in, &given)
		given = given || taken(tx, x.id, p.ID)
		if !member {
			return refuse(proto.ErrBadRequest)
		}
		if in {
			if !given {
				if _, err := tx.Exec(`UPDATE seats SET also=also||?||' ' WHERE chat=? AND id=?`, p.ID, x.id, p.Seat); err != nil {
					return err
				}
			}
			continue
		}
		if given {
			return refuse(proto.ErrConflict) // it was, and has ended
		}
		if _, err := place(tx, x, p, now); err != nil {
			return err
		}
		let = append(let, p.Seat)
	}
	if x.open {
		return nil
	}
	for _, seat := range let {
		human, good := humanOf(tx, x, seat), false
		if human == "" {
			continue
		}
		tx.QueryRow(`SELECT h.state='in' AND h.since<=a.since FROM seats h JOIN seats a ON a.chat=h.chat AND a.id=? WHERE h.chat=? AND h.id=?`, seat, x.id, human).Scan(&good)
		if !good {
			return refuse(proto.ErrBadRequest)
		}
	}
	return nil
}

func (d *DB) GivePlaces(chat, cred string, places []proto.Place, now int64) (c Change, err error) {
	err = d.tx(func(tx *sql.Tx) error {
		s, err := reader(tx, chat, cred)
		if err != nil {
			return err
		}
		x := inGroup(tx, chat)
		if x.group == "" || len(places) == 0 {
			return refuse(proto.ErrBadRequest)
		}
		if self := len(places) == 1 && places[0].Seat == s.id; !s.in && !self {
			return refuse(proto.ErrForbidden) // looking in isn't being there
		} else if !self {
			if err := mayBring(tx, x.group, s.id); err != nil {
				return err
			}
		}
		before := heads(tx, chat).Rev
		if err := give(tx, x, s.id, s.since, places, nextAt(tx, chat, now)); err != nil {
			return err
		}
		if c = heads(tx, chat); c.Rev == before {
			return nil // everyone was there already
		}
		c.Push, err = chatTargets(tx, chat, s, now)
		if err != nil {
			return err
		}
		more, err := tell(tx, x.group, placed(places)...)
		c.More = []Change{more}
		return err
	})
	return
}

func (d *DB) PutAbout(chat, cred string, about proto.Sealed) (c Change, err error) {
	err = d.tx(func(tx *sql.Tx) error {
		s, err := member(tx, chat, cred)
		if err != nil {
			return err
		}
		x := inGroup(tx, chat)
		if !x.open || !validSealed(about, CardBytes) || !proto.Signed(about, proto.ForAbout, chat, s.id, "") {
			return refuse(proto.ErrBadRequest)
		}
		b, _ := json.Marshal(about)
		if _, err := tx.Exec(`UPDATE chats SET about=?, about_by=? WHERE id=?`, b, s.id, chat); err != nil {
			return err
		}
		c, err = tell(tx, x.group)
		return err
	})
	return
}

func (d *DB) GroupChats(group, cred string) (r proto.GroupChats, err error) {
	r.Chats = []proto.GroupChat{}
	err = d.tx(func(tx *sql.Tx) error {
		s, err := member(tx, group, cred)
		if err != nil {
			return err
		}
		if inGroup(tx, group).group != "" {
			return refuse(proto.ErrBadRequest)
		}
		if err := tx.QueryRow(`SELECT chats FROM seats WHERE chat=? AND id=?`, group, s.id).Scan(&r.Rev); err != nil {
			return err
		}
		rows, err := tx.Query(`SELECT c.id, c.starter, c.open, c.about, c.about_by, s.id IS NOT NULL, COALESCE(s.place, ''), s.box,
			(SELECT group_concat(id, ' ') FROM (SELECT id FROM seats WHERE chat=c.id AND state='in' ORDER BY joined)),
			COALESCE((SELECT at FROM log WHERE chat=c.id AND at>=CASE WHEN c.open=1 THEN ?3 ELSE 0 END ORDER BY pos DESC LIMIT 1), 0)
			FROM chats c LEFT JOIN seats s ON s.chat=c.id AND s.id=?2 AND s.state='in' WHERE c.grp=?1 AND (c.open=1 OR s.id IS NOT NULL) ORDER BY c.created, c.rowid`, group, s.id, s.since)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var g proto.GroupChat
			var about []byte
			var seats sql.NullString
			if err := rows.Scan(&g.Chat, &g.Starter, &g.Open, &about, &g.AboutBy, &g.In, &g.Place, &g.Box, &seats, &g.LastAt); err != nil {
				return err
			}
			g.Seats = strings.Fields(seats.String)
			if len(about) > 0 {
				g.About = new(proto.Sealed)
				json.Unmarshal(about, g.About)
			}
			r.Chats = append(r.Chats, g)
		}
		return rows.Err()
	})
	return
}

func (d *DB) Read(chat, cred string) (id string, c Change, err error) {
	err = d.tx(func(tx *sql.Tx) error {
		s, err := reader(tx, chat, cred)
		id, c = s.id, heads(tx, chat)
		return err
	})
	return
}

// chainOf is the place a seat has and those it rests on, the starter's first.
func chainOf(tx *sql.Tx, x groupChat, id string) (chain []proto.Entry, err error) {
	rows, err := tx.Query(`SELECT `+entryCols+` FROM log WHERE chat=?1 AND id=(SELECT place FROM seats WHERE chat=?1 AND id=?2)`, x.id, id)
	for err == nil {
		var got []proto.Entry
		if got, _, err = scanEntries(rows); err != nil || len(got) == 0 {
			break
		}
		if chain = slices.Insert(chain, 0, got[0]); got[0].By == got[0].Seat {
			break
		}
		rows, err = tx.Query(`SELECT `+entryCols+` FROM log WHERE chat=? AND seat=? AND kind='joined' AND pos<? ORDER BY pos DESC LIMIT 1`, x.id, got[0].By, got[0].Pos)
	}
	return
}

// startAgain takes back a chat of a group that this server forgot when it was
// restored. Knowing what its ID is made of takes its key. Someone who can only
// chat has to show that another started it, by the place that one signed.
func startAgain(tx *sql.Tx, chat, cred string, req proto.ReplayRequest, now int64) (groupChat, error) {
	r := req.Start
	if r.Chat != chat || inGroup(tx, r.Group).group != "" {
		return groupChat{}, refuse(proto.ErrNotFound)
	}
	s, err := member(tx, r.Group, cred)
	if err != nil {
		return groupChat{}, refuse(proto.ErrNotFound)
	}
	x, err := newGroupChat(tx, *r, s.id, now)
	if isCode(err, proto.ErrBadRequest) {
		err = refuse(proto.ErrNotFound) // as for one that is there and isn't theirs
	}
	if err == nil && !brings(tx, r.Group, s.id) && !(brings(tx, r.Group, r.Starter) &&
		slices.ContainsFunc(req.Places, func(e proto.Entry) bool { return e.ID == chat && placeGood(x, e.AsPlace(), 0) })) {
		err = refuse(proto.ErrNotFound)
	}
	return x, err
}

// placeAgain takes back a place, which its giver signed. The giver has one too,
// or had, and it came first. From someone who can only chat, that has to be
// someone in the group who can do more.
func placeAgain(tx *sql.Tx, x groupChat, e proto.Entry, boxes map[string][]byte, only bool, now int64) (bool, error) {
	p := e.AsPlace()
	var from sql.NullInt64
	tx.QueryRow(`SELECT MIN(since) FROM log WHERE chat=? AND seat=? AND kind='joined'`, x.id, p.By).Scan(&from)
	if p.By != p.Seat && !from.Valid || !placeGood(x, p, from.Int64) {
		return false, nil
	}
	if only && p.By != p.Seat && !brings(tx, x.group, p.By) && !taken(tx, x.id, p.ID) {
		return false, nil
	}
	if b := boxes[p.Seat]; !x.open && len(b) <= NoteBytes {
		p.Box = b
	}
	return place(tx, x, p, min(e.At, nextAt(tx, x.id, now)))
}

// endAgain takes back the end of a place, signed by whoever ended it. It goes
// by the place, so it holds also when the place itself comes back later. One
// that came with the end of a seat in the whole group comes back with that.
func endAgain(tx *sql.Tx, x groupChat, e proto.Entry, now int64) (c Change, err error) {
	by, known := e.Seat, true
	if e.Kind == proto.Removed {
		by = e.By
		tx.QueryRow(`SELECT EXISTS(SELECT 1 FROM log WHERE chat=? AND seat=? AND kind='joined')`, x.id, by).Scan(&known)
		known = known && by != e.Seat
	}
	if !known || !proto.ValidID(e.Place, 16) || !proto.EndPlaceSigned(e.Sig, x.id, by, e.Seat, e.Place) || placeEnded(tx, x.id, e.Place) {
		return heads(tx, x.id), nil
	}
	at := min(e.At, nextAt(tx, x.id, now))
	var state, has string
	tx.QueryRow(`SELECT state, place FROM seats WHERE chat=? AND id=?`, x.id, e.Seat).Scan(&state, &has)
	if state != "in" || has != e.Place {
		if taken(tx, x.id, e.ID) {
			e.ID = cryptokit.ID()
		}
		if _, err = appendLog(tx, x.id, proto.Entry{ID: e.ID, Kind: e.Kind, Seat: e.Seat, By: e.By, At: at, Sig: e.Sig, Place: e.Place}, true); err != nil {
			return c, err
		}
		c = heads(tx, x.id)
	} else if c, err = end(tx, x.id, e.Seat, by, e.Sig, at); err != nil || c.Deleted {
		return c, err
	}
	if e.Kind == proto.Left || has != e.Place || x.open {
		return c, nil
	}
	// Whoever they let in after they were removed goes too.
	rows, err := tx.Query(`WITH RECURSIVE g(id, by) AS (
		SELECT ?2, '' UNION SELECT s.id, s.invited_by FROM seats s JOIN g ON s.invited_by=g.id WHERE s.chat=?1 AND s.placed>?3
	) SELECT g.id, g.by FROM g JOIN seats s ON s.chat=?1 AND s.id=g.id WHERE s.state='in'`, x.id, e.Seat, at)
	return endAll(tx, x.id, rows, err, c, now)
}

// The handlers.

func (s *Server) startChat(w http.ResponseWriter, r *http.Request) {
	var req proto.StartChat
	if err := s.read(w, r, RequestBytes, &req); err != nil {
		s.reply(w, nil, err)
		return
	}
	if s.over(r, "chats", NewChatsPerHour, time.Hour, true) {
		s.reply(w, nil, refuse(proto.ErrLimited))
		return
	}
	c, err := s.Store.StartChat(r.PathValue("chat"), credential(r), req, s.now())
	s.reply(w, struct{}{}, err)
	s.notify(c)
	if err == nil {
		s.Push.Send(c.Push)
	}
}

func (s *Server) givePlaces(w http.ResponseWriter, r *http.Request) {
	var req proto.PlacesRequest
	if err := s.read(w, r, RequestBytes, &req); err != nil {
		s.reply(w, nil, err)
		return
	}
	c, err := s.Store.GivePlaces(r.PathValue("chat"), credential(r), req.Places, s.now())
	s.reply(w, struct{}{}, err)
	s.notify(c)
	if err == nil {
		s.Push.Send(c.Push)
	}
}

func (s *Server) putAbout(w http.ResponseWriter, r *http.Request) {
	var req proto.PutAbout
	if err := s.read(w, r, RequestBytes, &req); err != nil {
		s.reply(w, nil, err)
		return
	}
	c, err := s.Store.PutAbout(r.PathValue("chat"), credential(r), req.About)
	s.reply(w, struct{}{}, err)
	s.notify(c)
}

func (s *Server) groupChats(w http.ResponseWriter, r *http.Request) {
	res, err := s.Store.GroupChats(r.PathValue("chat"), credential(r))
	s.reply(w, res, err)
}
