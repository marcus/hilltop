package client

import (
	"context"
	"database/sql"
	"encoding/json"
	"os"
	"slices"
	"strconv"
	"strings"

	"github.com/marcus/hilltop/internal/meet/proto"
)

// GroupView is a group as front ends show it. Its members are those of its
// first chat, since everyone in the group is in that one.
type GroupView struct {
	ID       string   `json:"id"`
	Title    string   `json:"title"`
	Server   string   `json:"server"`
	State    string   `json:"state"`
	Note     string   `json:"note,omitempty"`
	Me       string   `json:"me,omitempty"`
	Agents   []string `json:"agents"`
	Members  []Member `json:"members"`
	General  string   `json:"general"`
	Chats    []string `json:"chats"`              // those this installation is in, the first one first
	Joinable int      `json:"joinable,omitempty"` // how many open ones it isn't in
	// AutomaticTitle is true for a group nobody has named, which goes by who is in it.
	AutomaticTitle bool      `json:"automatic_title,omitempty"`
	Icon           *IconView `json:"icon,omitempty"` // in place of its letters
	Unread         int       `json:"unread"`
	PinnedAt       int64     `json:"pinned_at,omitempty"`
	Since          int64     `json:"since"` // when this installation came to be in it
	Pending        int       `json:"pending"`
	Changed        int64     `json:"changed"` // goes up like a chat's
	Offline        bool      `json:"offline,omitempty"`
}

// Open is the state of an open chat that someone reads without being in it.
const Open = "open"

// overAsGroup is the group_rev of a first chat that is over here and had others
// beside it, which nothing else shows any more.
const overAsGroup = -2

// firstSQL is true for a chat that has others beside it, as far as this seat may
// know, or had when it ended here. One whose other chats are all over is a chat
// on its own again.
const firstSQL = `(EXISTS(SELECT 1 FROM around a WHERE a.grp=chats.id) OR EXISTS(SELECT 1 FROM chats o WHERE o.grp=chats.id AND o.state IN ('active','leaving')) OR chats.group_rev=-2)`

func hasOthers(tx *sql.Tx, chat string) (yes bool) {
	tx.QueryRow(`SELECT `+firstSQL+` FROM chats WHERE id=?`, chat).Scan(&yes)
	return
}

// find resolves a chat or a group. A group comes as its first chat, with group
// true. The title of that chat is the group's, and it goes by General itself.
func (c *Client) find(ref string) (ch *chatRow, group bool, err error) {
	all, err := c.Store.Chats()
	if err != nil {
		return nil, false, err
	}
	var firsts []string
	if err := c.Store.View(func(tx *sql.Tx) (err error) {
		firsts, err = idsOf(tx, `SELECT id FROM chats WHERE grp='' AND `+firstSQL)
		return
	}); err != nil {
		return nil, false, err
	}
	type hit struct {
		ch    *chatRow
		group bool
	}
	var hits []hit
	start := func(id string) bool { return len(ref) >= 4 && strings.HasPrefix(id, ref) }
	for _, ch := range all {
		first := slices.Contains(firsts, ch.ID)
		titled := ch.Title != "" && strings.EqualFold(ch.Title, ref)
		switch {
		case ch.ID == ref:
			return ch, false, nil
		case groupID(ch.ID) == ref:
			return ch, first, nil
		case start(ch.ID) || !first && titled || first && strings.EqualFold(general, ref):
			hits = append(hits, hit{ch, false})
		case first && (titled || start(groupID(ch.ID))):
			hits = append(hits, hit{ch, true})
		}
	}
	if len(hits) > 1 { // prefer chats this installation is still in
		if live := slices.DeleteFunc(slices.Clone(hits), func(h hit) bool { return h.ch.State != Active }); len(live) == 1 {
			hits = live
		}
	}
	switch len(hits) {
	case 1:
		return hits[0].ch, hits[0].group, nil
	case 0:
		return nil, false, errNoChat
	}
	return nil, false, fail("ambiguous", "More than one chat matches. Use its ID from `chats`.")
}

// whole is find for what can be done to a group and not to its first chat alone.
// instead says what to do there.
func (c *Client) whole(ref, instead string) (*chatRow, bool, error) {
	ch, group, err := c.find(ref)
	if err != nil || group || ch.Group != "" {
		return ch, group, err
	}
	first := false
	c.Store.View(func(tx *sql.Tx) error { first = hasOthers(tx, ch.ID); return nil })
	if first {
		return nil, false, fail("group_only", "Everyone in the group is in this chat. "+instead)
	}
	return ch, false, nil
}

func (c *Client) wholeActive(ref, instead string) (ch *chatRow, group bool, err error) {
	if ch, group, err = c.whole(ref, instead); err == nil && ch.State != Active {
		err = fail(ch.State, stateText(ch.State))
	}
	return
}

// Unheard says whether a name or an ID means nothing here yet. Others can start
// a chat with this person in it, so it may be news to this profile.
func (c *Client) Unheard(ref string) bool {
	_, _, err := c.find(ref)
	return err == errNoChat && c.nearby(ref) == nil
}

// IsGroup says whether this names a group and not one of its chats.
func (c *Client) IsGroup(ref string) bool {
	_, group, err := c.find(ref)
	return err == nil && group
}

// ofGroup is the first chat of the group a chat is in, or the chat itself.
func (c *Client) ofGroup(ch *chatRow) (*chatRow, error) {
	if ch.Group == "" {
		return ch, nil
	}
	return c.Store.Chat(ch.Group)
}

// first finds the first chat of a group by the group or any chat in it, also an
// open one this profile isn't in.
func (c *Client) first(ref string) (*chatRow, error) {
	ch, _, err := c.find(ref)
	if err == errNoChat {
		if o := c.nearby(ref); o != nil {
			return c.Store.Chat(o.Group)
		}
	}
	if err != nil {
		return nil, err
	}
	return c.ofGroup(ch)
}

// groupTitle is what a group is called, by its first chat.
func (c *Client) groupTitle(tx *sql.Tx, first string) string {
	ch, err := scanChat(tx.QueryRow(`SELECT `+chatCols+` FROM chats WHERE id=?`, first))
	if err != nil || ch.Title != "" {
		return ch.Title
	}
	r, err := c.loadRoster(tx, ch)
	if err != nil {
		return ""
	}
	return r.ownTitle()
}

// Group describes one group, by its ID, its title or any chat in it.
func (c *Client) Group(ref string) (*GroupView, error) {
	ch, err := c.first(ref)
	if err != nil {
		return nil, err
	}
	group := false
	c.Store.View(func(tx *sql.Tx) error { group = hasOthers(tx, ch.ID); return nil })
	if !group {
		return nil, fail("no_group", "This chat isn't in a group. Starting another one beside it makes them one.")
	}
	return c.groupView(ch.ID, false)
}

// Groups lists the groups this installation is in or was in, in the order it
// came to be in them.
func (c *Client) Groups() ([]GroupView, error) {
	var firsts []string
	if err := c.Store.View(func(tx *sql.Tx) (err error) {
		firsts, err = idsOf(tx, `SELECT id FROM chats WHERE grp='' AND `+firstSQL+` ORDER BY created, rowid`)
		return
	}); err != nil {
		return nil, err
	}
	out := []GroupView{}
	for _, id := range firsts {
		v, err := c.groupView(id, false)
		if err != nil {
			return nil, err
		}
		out = append(out, *v)
	}
	return out, nil
}

func (c *Client) groupView(first string, offline bool) (*GroupView, error) {
	g, err := c.chatView(first, offline)
	if err != nil {
		return nil, err
	}
	v := &GroupView{ID: groupID(first), Title: g.GroupTitle, Server: g.Server, State: g.State, Me: g.Me, Agents: g.Agents, Members: g.Members,
		General: first, Chats: []string{first}, Since: g.Since, Icon: g.Icon, Offline: offline}
	v.Note = strings.NewReplacer("this chat", "this group", "This chat", "This group").Replace(g.Note)
	var beside []string
	if err := c.Store.View(func(tx *sql.Tx) (err error) {
		if err := tx.QueryRow(`SELECT group_pinned, title='', (SELECT SUM(changed) FROM chats WHERE id=?1 OR grp=?1),
			(SELECT COUNT(*) FROM around WHERE grp=?1 AND state='active' AND chat NOT IN (SELECT id FROM chats WHERE state IN ('active','leaving'))) FROM chats WHERE id=?1`, first).Scan(&v.PinnedAt, &v.AutomaticTitle, &v.Changed, &v.Joinable); err != nil {
			return err
		}
		beside, err = idsOf(tx, `SELECT id FROM chats WHERE grp=? AND (state='active' OR ?) ORDER BY created, rowid`, first, v.State != Active)
		return
	}); err != nil {
		return nil, err
	}
	v.Unread, v.Pending = g.Unread, g.Pending
	for _, id := range beside {
		ch, err := c.chatView(id, offline)
		if err != nil {
			return nil, err
		}
		v.Chats, v.Unread, v.Pending = append(v.Chats, id), v.Unread+ch.Unread, v.Pending+ch.Pending
	}
	return v, nil
}

// toldGroups is what a listener last said of each group, by its first chat.
type toldGroups map[string]struct {
	changed int64
	said    string // all but when it changed
}

// changedGroups are the groups that are not as they were told.
func (c *Client) changedGroups(told toldGroups, online map[string]bool) (out []GroupView, err error) {
	now := map[string]int64{}
	if err := c.Store.View(func(tx *sql.Tx) error {
		rows, err := tx.Query(`SELECT id, (SELECT SUM(o.changed) FROM chats o WHERE o.id=chats.id OR o.grp=chats.id) FROM chats WHERE grp='' AND ` + firstSQL + ` ORDER BY created, rowid`)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var id string
			var changed int64
			rows.Scan(&id, &changed)
			if was, known := told[id]; !known || was.changed != changed {
				out = append(out, GroupView{General: id})
			}
			now[id] = changed
		}
		return rows.Err()
	}); err != nil {
		return nil, err
	}
	for i := range out {
		v, err := c.groupView(out[i].General, false)
		if err != nil {
			return nil, err
		}
		v.Offline = v.State == Active && !online[v.Server]
		out[i] = *v
	}
	out = slices.DeleteFunc(out, func(v GroupView) bool {
		was, known := told[v.General]
		is := was
		is.changed = now[v.General]
		plain := v
		plain.Changed, plain.Offline = 0, false
		b, _ := json.Marshal(plain)
		is.said = string(b)
		told[v.General] = is
		return known && is.said == was.said
	})
	for id, was := range told {
		if _, still := now[id]; !still {
			delete(told, id)
			// Its other chats are over, or it was forgotten here.
			out = append(out, GroupView{ID: groupID(id), Changed: was.changed + 1, State: Gone, Note: "This is one chat again.", Agents: []string{}, Members: []Member{}, General: id, Chats: []string{}})
		}
	}
	return out, nil
}

// nearby is an open chat of a group this profile is in.
type nearby struct {
	ID, Group, Starter, Title string
	Key                       []byte
	Seats                     []string
	LastAt                    int64
}

func scanNearby(row interface{ Scan(...any) error }) (o nearby, err error) {
	var seats string
	err = row.Scan(&o.ID, &o.Group, &o.Starter, &o.Title, &o.Key, &seats, &o.LastAt)
	json.Unmarshal([]byte(seats), &o.Seats)
	return
}

const nearbyCols = `chat, grp, starter, title, key, seats, last_at`

// nearby finds an open chat by its ID, the start of that or its title. It finds
// none where this profile is in the chat.
func (c *Client) nearby(ref string) (hit *nearby) {
	if ch, _, err := c.find(ref); err == nil {
		if ch.State == Active || ch.State == Leaving {
			return nil
		}
		ref = ch.ID
	}
	n := 0
	c.Store.View(func(tx *sql.Tx) error {
		rows, err := tx.Query(`SELECT ` + nearbyCols + ` FROM around WHERE chat NOT IN (SELECT id FROM chats WHERE state IN ('active','leaving'))`)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			o, err := scanNearby(rows)
			if err != nil {
				return err
			}
			if o.ID == ref {
				hit, n = &o, 1
				return nil
			}
			if len(ref) >= 4 && strings.HasPrefix(o.ID, ref) || o.Title != "" && strings.EqualFold(o.Title, ref) {
				hit, n = &o, n+1
			}
		}
		return rows.Err()
	})
	if n != 1 {
		return nil
	}
	return hit
}

// OpenChat is an open chat as `browse` lists it.
type OpenChat struct {
	ID      string   `json:"id"`
	Title   string   `json:"title"`
	Members []Author `json:"members"` // the people, and agents with a seat of their own
	Count   int      `json:"count"`   // how many those are
	LastAt  int64    `json:"last_at,omitempty"`
	Joined  bool     `json:"joined,omitempty"`
}

// Browse lists the open chats of a group, the ones this profile is in too. It
// asks the server who is in them. Without a connection it is as last heard.
func (c *Client) Browse(ctx context.Context, ref string) ([]OpenChat, error) {
	first, err := c.group(ref)
	if err != nil {
		return nil, err
	}
	if !c.Local && c.syncChat(ctx, first.ID, -1) == nil {
		c.syncGroup(ctx, first.ID, true)
	}
	out := []OpenChat{}
	return out, c.Store.View(func(tx *sql.Tx) error {
		r, err := c.loadRoster(tx, first)
		if err != nil {
			return err
		}
		rows, err := tx.Query(`SELECT `+nearbyCols+`, EXISTS(SELECT 1 FROM chats WHERE id=around.chat AND state='active') FROM around WHERE grp=? ORDER BY n`, first.ID)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var joined bool
			o, err := scanNearby(scanMore{rows, []any{&joined}})
			if err != nil {
				return err
			}
			x := OpenChat{ID: o.ID, Title: o.Title, Members: []Author{}, LastAt: o.LastAt, Joined: joined}
			for _, seat := range o.Seats {
				card := r.cards[seat]
				if card.Person != "" {
					x.Members = append(x.Members, *r.author(seat, ""))
					continue
				}
				for _, a := range card.Agents {
					x.Members = append(x.Members, *r.author(seat, a))
				}
			}
			x.Count = len(x.Members)
			out = append(out, x)
		}
		return rows.Err()
	})
}

// Reading returns a client to read a chat with, and what to run when done. For
// a chat this profile is in it is this one, brought up to date. Anyone in a
// group can also read its open chats without being in them. Then it is a client
// that has only that chat, as the server has it now, in memory.
func (c *Client) Reading(ctx context.Context, ref string) (*Client, func(), error) {
	o := c.nearby(ref)
	if o == nil {
		if ch, err := c.Find(ref); err == nil {
			c.Sync(ctx, ch.ID)
		}
		return c, func() {}, nil
	}
	in, err := c.lookInside(ctx, o)
	if err == errOffline {
		if _, err := c.Store.Chat(o.ID); err == nil {
			return c, func() {}, nil // what is here from when they were in it
		}
		return nil, nil, fail("offline", "You aren't in this chat, so Hilltop reads it from the server. Check your connection and try again.")
	}
	if err != nil {
		return nil, nil, err
	}
	return in, func() { in.Store.Close() }, nil
}

func (c *Client) lookInside(ctx context.Context, o *nearby) (*Client, error) {
	if c.Local {
		return nil, errOffline
	}
	// First the group, so that a restored server knows who is asking.
	if err := c.syncChat(ctx, o.Group, -1); err != nil {
		return nil, err
	}
	first, err := c.active(o.Group)
	if err != nil {
		return nil, err
	}
	mem, err := memoryStore(c.Store.Dir())
	if err != nil {
		return nil, err
	}
	first.Credential = c.chatBearer(first)
	ch := beside(first, about{Key: o.Key, Title: o.Title}, o.ID, o.Starter, true, c.now())
	in := New(mem)
	in.HTTP, in.Now = c.HTTP, c.Now
	err = func() error {
		type member struct{ seat, card, by, state string }
		var members []member
		type artRow struct {
			id, name, hash string
			pos            sql.NullInt64
		}
		var art []artRow
		if err := c.Store.View(func(tx *sql.Tx) error {
			// The pictures are already in the shared profile directory. Copy
			// their names and order too, including local additions on the way.
			images, err := tx.Query(`SELECT id,name,hash,pos FROM group_art WHERE chat=? AND id<>'' ORDER BY rowid`, first.ID)
			if err != nil {
				return err
			}
			defer images.Close()
			for images.Next() {
				var a artRow
				if err := images.Scan(&a.id, &a.name, &a.hash, &a.pos); err != nil {
					return err
				}
				art = append(art, a)
			}
			if err := images.Err(); err != nil {
				return err
			}
			rows, err := tx.Query(`SELECT seat, card, invited_by, state FROM members WHERE chat=? ORDER BY joined, rowid`, first.ID)
			if err != nil {
				return err
			}
			defer rows.Close()
			for rows.Next() {
				var m member
				rows.Scan(&m.seat, &m.card, &m.by, &m.state)
				members = append(members, m)
			}
			return rows.Err()
		}); err != nil {
			return err
		}
		if err := mem.Update(func(tx *sql.Tx) error {
			for _, a := range art {
				if _, err := tx.Exec(`INSERT INTO group_art(chat,id,name,hash,pos) VALUES(?,?,?,?,?)`, first.ID, a.id, a.name, a.hash, a.pos); err != nil {
					return err
				}
			}
			for i, m := range members {
				if _, err := tx.Exec(`INSERT INTO members(chat, seat, card, invited_by, joined, state) VALUES(?,?,?,?,?,?)`, first.ID, m.seat, m.card, m.by, i, m.state); err != nil {
					return err
				}
			}
			if err := insertChat(tx, first); err != nil {
				return err
			}
			return insertChat(tx, ch)
		}); err != nil {
			return err
		}
		for {
			var res proto.LogResponse
			if err := in.in(ctx, ch, "GET", "/log?after="+strconv.FormatInt(ch.Cursor, 10), nil, &res); err != nil {
				return err
			}
			if len(res.Entries) == 0 {
				break
			}
			if err := in.apply(ch, res.Entries); err != nil {
				return err
			}
			if ch.Cursor = res.Entries[len(res.Entries)-1].Pos; ch.Cursor >= res.Head {
				break
			}
		}
		var st proto.StateResponse
		if err := in.in(ctx, ch, "GET", "/state", nil, &st); err != nil {
			return err
		}
		if err := in.applyState(ch, &st); err != nil {
			return err
		}
		return mem.Update(func(tx *sql.Tx) error {
			_, err := tx.Exec(`UPDATE chats SET state=? WHERE id=?`, Open, ch.ID)
			return err
		})
	}()
	if err == nil {
		return in, nil
	}
	mem.Close()
	if refusal(err) == proto.ErrNotFound {
		return nil, fail("not_open", "This chat has ended.")
	} else if refusal(err) != "" {
		return nil, errOffline
	}
	return nil, err
}

// writable is active for whoever is about to write. Writing in an open chat
// joins it first, also for an agent whose person is in it already.
func (c *Client) writable(ctx context.Context, ref, as string) (*chatRow, error) {
	if o := c.nearby(ref); o != nil {
		if _, err := c.Enter(ctx, o.ID, as); err != nil {
			return nil, err
		}
		ref = o.ID
	}
	ch, err := c.active(ref)
	if err == nil && ch.Open && as != "" {
		if _, err := c.withAgent(ctx, ch, as); err != nil {
			return nil, err
		}
	}
	return ch, err
}

// flushBeside sends what waits in the chats of a group before the group is left.
func (c *Client) flushBeside(ctx context.Context, first *chatRow) error {
	var ids []string
	c.Store.View(func(tx *sql.Tx) (err error) {
		ids, err = idsOf(tx, `SELECT DISTINCT o.chat FROM outbox o JOIN chats ON chats.id=o.chat WHERE chats.grp=?`, first.ID)
		return
	})
	for _, id := range ids {
		if err := c.flush(ctx, id); err != nil {
			return err
		}
	}
	return nil
}

// forgetFiles deletes the folders of chats that are gone from this profile.
func forgetFiles(folders []string) {
	for _, f := range folders {
		os.RemoveAll(f)
	}
}

// direct finds the unlisted chat without a title that has just this profile and
// one other seat's person in it.
func (c *Client) direct(tx *sql.Tx, first *chatRow, seat string) (id string, err error) {
	ids, err := idsOf(tx, `SELECT id FROM chats WHERE grp=? AND open=0 AND title='' AND state='active' ORDER BY created, rowid`, first.ID)
	for _, id := range ids {
		ch, err := scanChat(tx.QueryRow(`SELECT `+chatCols+` FROM chats WHERE id=?`, id))
		if err != nil {
			return "", err
		}
		r, err := c.loadRoster(tx, ch)
		if err != nil {
			return "", err
		}
		var in []string
		for _, m := range r.rows {
			if m.state == "in" && (m.card.Person != "" || m.seat == seat || m.seat == ch.Seat) {
				in = append(in, m.seat)
			}
		}
		if len(in) == 2 && slices.Contains(in, seat) {
			return id, nil
		}
	}
	return "", err
}
