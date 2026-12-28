package client

import (
	"context"
	"database/sql"
	"encoding/json"
	"math"
	"slices"
	"sort"
	"strings"
)

// Every reply opens a thread or joins one. A thread keeps detail out of the
// chat, so a reply shows in its thread and not in the chat, unless whoever
// wrote it also sent it to the chat. It is still one message.
//
// docs/plans/active/threads.md says why each rule here is the way it is.

// opensSQL is true for an entry that opens its thread here: the thread's first
// message. Someone who joined later may not have that one. The first reply they
// can see then stands in for it, so that nothing is said out of their sight.
const opensSQL = `(thread IN ('', id) OR NOT EXISTS (SELECT 1 FROM entries o WHERE o.chat=entries.chat AND o.thread=entries.thread AND o.kind IN ('message','deleted')
	AND (o.id=o.thread OR o.kind='message' AND COALESCE(o.pos, 1e15)<COALESCE(entries.pos, 1e15))))`

// inChatSQL is true for an entry that shows in the chat.
const inChatSQL = `(also>0 OR ` + opensSQL + `)`

// partSQL is true for a message in a thread the member has written in or been
// mentioned in, by name or, for a person, with everyone. Writing its first message
// counts. The lists come from an index, once for each question asked.
const partSQL = `(thread<>'' AND thread IN (SELECT p.thread FROM entries p WHERE p.chat=@chat AND p.seat=@seat AND p.agent=@who AND p.kind='message'
	UNION ALL SELECT p.thread FROM entries p, json_each(p.body, '$.mentions') m WHERE p.chat=@chat AND p.kind='message' AND instr(p.body, '"mentions":')>0
		AND json_extract(m.value, '$.seat')=@seat AND COALESCE(json_extract(m.value, '$.agent'), '')=@who
	UNION ALL SELECT p.thread FROM entries p WHERE p.chat=@chat AND p.kind='message' AND instr(p.body, '"everyone":')>0 AND @who=''))`

// unreadSQL selects what a member has not read. After a restore, messages that
// came back are not unread again if they were read before.
const unreadSQL = quietSQL + `AND kind NOT IN ('unverified','deleted') AND pos>@read AND NOT (was_pos>0 AND was_pos<=@old_read)
	AND NOT ((pos<=@seen OR (was_pos>0 AND was_pos<=@old_seen)) AND ` + inChatSQL + `)
	AND NOT EXISTS (SELECT 1 FROM thread_markers k WHERE k.chat=entries.chat AND k.member=@who AND k.thread=entries.thread
		AND (entries.pos<=k.pos OR (entries.was_pos>0 AND entries.was_pos<=k.old_pos))) `

// theirsSQL leaves out what a member is not asked to read: replies in threads
// they have no part in, and replies from before they joined. Someone who is
// notified of everything has a part in every thread.
const theirsSQL = `AND (` + inChatSQL + ` OR (pos IS NULL OR pos>@joined) AND (@every OR ` + partSQL + `)) `

// othersSQL leaves out what a member wrote.
const othersSQL = `AND kind='message' AND NOT (seat=@seat AND agent=@who) `

// marks is how far one member has read. Read is everything up to a position.
// Seen is the chat up to a position, which says nothing about replies that show
// only in a thread. Threads is each thread up to a position. Replying is where
// they have said a reply is coming, only in a seat's marker on its way.
type marks struct {
	Read     int64            `json:"-"`
	Seen     int64            `json:"chat,omitempty"`
	Threads  map[string]int64 `json:"threads,omitempty"`
	Replying []replyingMark   `json:"replying,omitempty"`
}

// chat is how far a member has read the chat itself.
func (m marks) chat() int64 { return max(m.Read, m.Seen) }

func (m marks) has(e entryRow) bool {
	return e.pos.Int64 <= m.Read || e.inChat && e.pos.Int64 <= m.Seen || e.thread != "" && e.pos.Int64 <= m.Threads[e.thread]
}

// The positions every member has read everything to sit at the top of a marker,
// where versions before threads look. No name has an @, so the rest fits under one.
const marksKey = "@"

// markedThreads is the most threads a marker names, newest first. It keeps a
// marker small for someone who leaves many threads unread for years.
const markedThreads = 200

func sealedMarks(all map[string]marks) []byte {
	out, more := map[string]any{}, map[string]marks{}
	for who, m := range all {
		out[who] = m.Read
		if m.Seen <= m.Read {
			m.Seen = 0
		}
		if len(m.Threads) > markedThreads {
			var at []int64
			for _, pos := range m.Threads {
				at = append(at, pos)
			}
			sort.Slice(at, func(i, j int) bool { return at[i] > at[j] })
			kept := map[string]int64{}
			for id, pos := range m.Threads {
				if pos > at[markedThreads] {
					kept[id] = pos
				}
			}
			m.Threads = kept
		}
		if m.Seen > 0 || len(m.Threads) > 0 || len(m.Replying) > 0 {
			more[who] = m
		}
	}
	if len(more) > 0 {
		out[marksKey] = more
	}
	b, _ := json.Marshal(out)
	return b
}

func openedMarks(marker []byte) map[string]marks {
	var raw map[string]json.RawMessage
	json.Unmarshal(marker, &raw)
	out := map[string]marks{}
	json.Unmarshal(raw[marksKey], &out)
	if out == nil { // it said null
		out = map[string]marks{}
	}
	for who, b := range raw {
		if who != marksKey {
			m := out[who]
			json.Unmarshal(b, &m.Read)
			out[who] = m
		}
	}
	return out
}

// ownMarks is how far each member of this seat has read.
func ownMarks(tx *sql.Tx, chat string) map[string]marks {
	out := map[string]marks{}
	if rows, err := tx.Query(`SELECT member, pos, seen FROM markers WHERE chat=?`, chat); err == nil {
		for rows.Next() {
			var who string
			var m marks
			rows.Scan(&who, &m.Read, &m.Seen)
			out[who] = m
		}
		rows.Close()
	}
	if rows, err := tx.Query(`SELECT member, thread, pos FROM thread_markers WHERE chat=?`, chat); err == nil {
		for rows.Next() {
			var who, thread string
			var pos int64
			rows.Scan(&who, &thread, &pos)
			m := out[who]
			if m.Threads == nil {
				m.Threads = map[string]int64{}
			}
			m.Threads[thread] = pos
			out[who] = m
		}
		rows.Close()
	}
	return out
}

// reader is one member of this seat, as the conditions above need them.
type reader struct {
	who  string
	args []any
}

func readerOf(tx *sql.Tx, r *roster, who string) reader {
	var m marks
	var oldRead, oldSeen, joined int64
	tx.QueryRow(`SELECT pos, seen, old_pos, old_seen FROM markers WHERE chat=? AND member=?`, r.ch.ID, who).Scan(&m.Read, &m.Seen, &oldRead, &oldSeen)
	tx.QueryRow(`SELECT joined FROM members WHERE chat=? AND seat=?`, r.ch.ID, r.ch.Seat).Scan(&joined)
	mode := "mentions"
	if who == "" {
		mode = "" // until they choose
	}
	tx.QueryRow(`SELECT mode FROM agents WHERE chat=? AND name=?`, r.ch.ID, who).Scan(&mode)
	return reader{who, []any{sql.Named("chat", r.ch.ID), sql.Named("who", who), sql.Named("seat", r.ch.Seat), sql.Named("read", m.Read), sql.Named("seen", m.Seen),
		sql.Named("old_read", oldRead), sql.Named("old_seen", oldSeen), sql.Named("joined", joined), sql.Named("every", r.wakeMode(mode) == "everything")}}
}

// with adds what one statement needs besides.
func (r reader) with(args ...any) []any { return append(args, r.args...) }

// markRead moves how far a member has read everything, the chat or one thread.
func (c *Client) markRead(tx *sql.Tx, ch *chatRow, who string, everything, chat int64, thread string, pos int64) (moved bool) {
	if who == "" {
		defer c.notePersonRead(tx, ch)()
	}
	do := func(q string, args ...any) {
		if res, err := tx.Exec(q, args...); err == nil {
			n, _ := res.RowsAffected()
			moved = moved || n > 0
		}
	}
	if everything > 0 || chat > 0 {
		do(`INSERT INTO markers(chat, member, pos, seen) VALUES(?1,?2,?3,?4) ON CONFLICT(chat, member)
			DO UPDATE SET pos=MAX(pos, excluded.pos), seen=MAX(seen, excluded.seen) WHERE excluded.pos>pos OR excluded.seen>MAX(pos, seen)`, ch.ID, who, everything, chat)
	}
	if thread != "" && pos > 0 {
		do(`INSERT INTO thread_markers(chat, member, thread, pos) SELECT ?1,?2,?3,?4 WHERE ?4>COALESCE((SELECT pos FROM markers WHERE chat=?1 AND member=?2), 0)
			ON CONFLICT(chat, member, thread) DO UPDATE SET pos=excluded.pos WHERE excluded.pos>pos`, ch.ID, who, thread, pos)
	}
	if !moved {
		return false
	}
	c.catchUpMarks(tx, ch, who)
	clearMark(tx, ch.ID, who)
	enqueue(tx, ch.ID, opSeat, "")
	return true
}

// catchUpMarks moves how far a member has read everything past whatever they
// have by now read in one place or another.
func (c *Client) catchUpMarks(tx *sql.Tx, ch *chatRow, who string) {
	r, err := c.loadRoster(tx, ch)
	if err != nil {
		return
	}
	var first int64
	to := int64(0)
	switch tx.QueryRow(`SELECT pos FROM entries WHERE chat=? `+othersSQL+unreadSQL+`ORDER BY pos LIMIT 1`, readerOf(tx, r, who).with(ch.ID)...).Scan(&first) {
	case nil:
		to = first - 1
	case sql.ErrNoRows:
		for _, m := range []string{`SELECT COALESCE(MAX(seen), 0) FROM markers WHERE chat=? AND member=?`, `SELECT COALESCE(MAX(pos), 0) FROM thread_markers WHERE chat=? AND member=?`} {
			var pos int64
			tx.QueryRow(m, ch.ID, who).Scan(&pos)
			to = max(to, pos)
		}
	}
	tx.Exec(`INSERT INTO markers(chat, member, pos) VALUES(?,?,?) ON CONFLICT(chat, member) DO UPDATE SET pos=excluded.pos WHERE excluded.pos>pos`, ch.ID, who, to)
	tx.Exec(`DELETE FROM thread_markers WHERE chat=?1 AND member=?2 AND pos<=(SELECT pos FROM markers WHERE chat=?1 AND member=?2)
		AND old_pos<=(SELECT old_pos FROM markers WHERE chat=?1 AND member=?2)`, ch.ID, who)
}

var errNoMessage = fail("no_message", "No message here has that ID. Use an ID from `messages` or `catch-up`.")

// findMessage finds a message by its ID or the start of it. The ID of a thread
// whose first message is not here finds the reply that stands in for it.
func findMessage(tx *sql.Tx, chat, ref string) (id, thread string, pos int64, err error) {
	rows, err := tx.Query(`SELECT id, thread, COALESCE(pos, 0) FROM entries WHERE chat=? AND kind IN ('message','deleted') AND (id=? OR id LIKE ? || '%')`, chat, ref, ref)
	if err != nil {
		return "", "", 0, err
	}
	defer rows.Close()
	n := 0
	for rows.Next() {
		rows.Scan(&id, &thread, &pos)
		n++
	}
	if n == 0 {
		if tx.QueryRow(`SELECT id, thread, COALESCE(pos, 0) FROM entries WHERE chat=? AND thread=? AND kind='message' ORDER BY pos IS NULL, pos LIMIT 1`, chat, ref).Scan(&id, &thread, &pos) == nil {
			return id, thread, pos, nil
		}
	}
	if n != 1 || len(ref) < 4 {
		return "", "", 0, errNoMessage
	}
	if thread == "" {
		thread = id
	}
	return id, thread, pos, rows.Err()
}

// ReadThread marks one thread read up to pos, or to its end when pos is 0. ref
// is the ID of any message in it.
func (c *Client) ReadThread(ctx context.Context, chat, as, ref string, pos int64) (*ChatView, error) {
	ch, err := c.active(chat)
	if err != nil {
		return nil, err
	}
	err = c.Store.Update(func(tx *sql.Tx) error {
		who, err := actor(tx, ch, as)
		if err != nil {
			return err
		}
		_, thread, _, err := findMessage(tx, ch.ID, ref)
		if err != nil {
			return err
		}
		if pos <= 0 || pos > ch.Cursor {
			pos = ch.Cursor
		}
		c.markRead(tx, ch, who, 0, 0, thread, pos)
		return nil
	})
	if err != nil {
		return nil, err
	}
	return c.chatView(ch.ID, c.Sync(ctx, ch.ID))
}

// Replies is what the chat shows under a message that opened a thread.
type Replies struct {
	Count  int      `json:"count"`
	Failed int      `json:"failed,omitempty"` // could not be sent, and not counted
	LastAt int64    `json:"last_at"`
	From   []Author `json:"from"` // who wrote them, the latest first, at most three
	// Unread is how many the member asking has not read, in a thread they have a
	// part in. ReadTo is the position before the first of those.
	Unread int   `json:"unread,omitempty"`
	ReadTo int64 `json:"read_to,omitempty"`
}

// replies adds that to each message that opens a thread.
func (r *roster) replies(tx *sql.Tx, who string, ms []Message) error {
	reader := readerOf(tx, r, who)
	for i := range ms {
		m := &ms[i]
		if m.Kind != "message" || !m.opens {
			continue
		}
		rows, err := tx.Query(`SELECT seat, agent, at, failed<>'' FROM entries INDEXED BY entries_thread WHERE chat=? AND thread=? AND id<>? AND kind='message' ORDER BY pos IS NULL DESC, pos DESC, at DESC`, r.ch.ID, m.Thread, m.ID)
		if err != nil {
			return err
		}
		re := Replies{From: []Author{}}
		seen := map[Ref]bool{}
		for rows.Next() {
			var who Ref
			var at int64
			var failed bool
			if err := rows.Scan(&who.Seat, &who.Agent, &at, &failed); err != nil {
				rows.Close()
				return err
			}
			if failed {
				if re.Failed++; re.LastAt == 0 {
					re.LastAt = at
				}
				continue
			}
			if re.Count++; re.Count == 1 {
				re.LastAt = at
			}
			if !seen[who] && len(re.From) < 3 {
				seen[who] = true
				re.From = append(re.From, *r.author(who.Seat, who.Agent))
			}
		}
		rows.Close()
		if re.Count+re.Failed == 0 {
			continue
		}
		m.Replies = &re
		if r.ch.State != Active {
			continue // nobody can read on in a chat they have left
		}
		var first int64
		if err := tx.QueryRow(`SELECT COUNT(*), COALESCE(MIN(pos), 1) FROM entries INDEXED BY entries_thread WHERE chat=? AND thread=? AND id<>? `+othersSQL+unreadSQL+theirsSQL,
			reader.with(r.ch.ID, m.Thread, m.ID)...).Scan(&re.Unread, &first); err != nil {
			return err
		}
		if re.Unread > 0 {
			re.ReadTo = first - 1
		}
	}
	return nil
}

// Threads lists the first message of each thread, those with unread replies
// first and then the latest. It chooses them before it works out what each one
// shows, which takes much longer.
func (c *Client) Threads(ref, as string, limit int) ([]Message, error) {
	if limit <= 0 {
		limit = 50
	}
	ch, err := c.Find(ref)
	if err != nil {
		return nil, err
	}
	var reader reader
	if err := c.Store.View(func(tx *sql.Tx) error {
		r, err := c.loadRoster(tx, ch)
		if err == nil {
			who, _ := actor(tx, ch, strings.TrimSpace(as))
			reader = readerOf(tx, r, who)
		}
		return err
	}); err != nil {
		return nil, err
	}
	ms, err := c.list(ch.ID, as, quietSQL+`AND kind IN ('message','deleted') AND `+opensSQL+` AND thread IN (
		SELECT thread FROM entries WHERE chat=@chat AND (kind='message' OR kind='deleted' AND id=thread) AND thread<>'' GROUP BY thread HAVING COUNT(*)>1
		ORDER BY thread IN (SELECT thread FROM entries WHERE chat=@chat AND NOT `+opensSQL+` `+othersSQL+unreadSQL+theirsSQL+`) DESC, MAX(COALESCE(pos, 1e15)) DESC LIMIT @limit)`,
		reader.with(sql.Named("limit", limit))...)
	if err != nil {
		return nil, err
	}
	sort.SliceStable(ms, func(i, j int) bool {
		a, b := ms[i].Replies, ms[j].Replies
		if (a.Unread > 0) != (b.Unread > 0) {
			return a.Unread > 0
		}
		return a.LastAt > b.LastAt
	})
	return ms, nil
}

// Messages returns up to limit messages as the person sees them.
func (c *Client) Messages(ref string, before int64, limit int, thread string) ([]Message, error) {
	return c.MessagesAs(ref, "", before, limit, thread)
}

// MessagesAs returns up to limit messages, oldest first: what shows in the
// chat, or one thread, up to the newest or to just before a position. thread is
// the ID of any message in it. Its first message always comes along, unless
// before asks for what is in between.
func (c *Client) MessagesAs(ref, as string, before int64, limit int, thread string) ([]Message, error) {
	if limit <= 0 || limit > 1000 {
		limit = 50
	}
	if thread != "" {
		ch, err := c.Find(ref)
		if err != nil {
			return nil, err
		}
		if err := c.Store.View(func(tx *sql.Tx) (err error) { _, thread, _, err = findMessage(tx, ch.ID, thread); return }); err != nil {
			return nil, err
		}
	}
	if before <= 0 {
		before = math.MaxInt64
	}
	place := func(shows string) (string, []any) {
		if thread != "" {
			return quietSQL + `AND kind IN ('message','deleted') AND thread=? `, []any{thread}
		}
		return shows, nil
	}
	where, args := place(quietSQL + `AND ` + inChatSQL + ` `)
	// Those still waiting to go come after the ones sent, in order.
	var ms []Message
	if before == math.MaxInt64 {
		waiting, err := c.list(ref, as, where+`AND pos IS NULL ORDER BY at DESC LIMIT ?`, append(args, limit)...)
		if err != nil {
			return nil, err
		}
		ms = waiting
	}
	sent, err := c.list(ref, as, where+`AND pos IS NOT NULL AND pos<? ORDER BY pos DESC LIMIT ?`, append(args, before, limit-len(ms))...)
	if err != nil {
		return nil, err
	}
	if slices.ContainsFunc(ms, func(w Message) bool { return has(sent, w.ID) }) {
		// One went out between the two reads, and now it has a place.
		return c.MessagesAs(ref, as, before, limit, thread)
	}
	ms = append(ms, sent...)
	if thread != "" && before == math.MaxInt64 && len(ms) == limit {
		first, err := c.list(ref, as, where+`AND `+opensSQL, args...)
		if err != nil {
			return nil, err
		}
		if len(first) > 0 && ms[len(ms)-1].ID != first[0].ID {
			ms[len(ms)-1] = first[0]
		}
	}
	for i, j := 0, len(ms)-1; i < j; i, j = i+1, j-1 {
		ms[i], ms[j] = ms[j], ms[i]
	}
	return ms, nil
}

// MessagesAfter returns up to limit messages that come after a position, oldest
// first, and then those still waiting to go. Fewer than limit means that these
// are the last. A thread's first message comes only in its own place.
func (c *Client) MessagesAfter(ref, as string, after int64, limit int, thread string) ([]Message, error) {
	if limit <= 0 || limit > 1000 {
		limit = 50
	}
	where, args := quietSQL+`AND `+inChatSQL+` `, []any{}
	if thread != "" {
		ch, err := c.Find(ref)
		if err != nil {
			return nil, err
		}
		if err := c.Store.View(func(tx *sql.Tx) (err error) { _, thread, _, err = findMessage(tx, ch.ID, thread); return }); err != nil {
			return nil, err
		}
		where, args = quietSQL+`AND kind IN ('message','deleted') AND thread=? `, []any{thread}
	}
	// Those still waiting are read first. One that goes out meanwhile is then in both, and its place counts.
	waiting, err := c.list(ref, as, where+`AND pos IS NULL ORDER BY at LIMIT ?`, append(args[:len(args):len(args)], limit)...)
	if err != nil {
		return nil, err
	}
	ms, err := c.list(ref, as, where+`AND pos>? ORDER BY pos LIMIT ?`, append(args, after, limit)...)
	if err != nil {
		return nil, err
	}
	waiting = slices.DeleteFunc(waiting, func(w Message) bool { return has(ms, w.ID) })
	return append(ms, waiting[:min(len(waiting), limit-len(ms))]...), nil
}

func has(ms []Message, id string) bool {
	return slices.ContainsFunc(ms, func(m Message) bool { return m.ID == id })
}

// list is query for one member, with the replies to each message.
func (c *Client) list(ref, as, where string, args ...any) ([]Message, error) {
	ch, err := c.Find(ref)
	if err != nil {
		return nil, err
	}
	ms, err := c.queryAs(ch, strings.TrimSpace(as), where, args...)
	if err != nil || len(ms) == 0 {
		return ms, err
	}
	return ms, c.Store.View(func(tx *sql.Tx) error {
		r, err := c.loadRoster(tx, ch)
		if err != nil {
			return err
		}
		who := strings.TrimSpace(as)
		if who != "" || ch.Person == "" {
			if who, err = actor(tx, ch, who); err != nil && as != "" {
				return err
			}
		}
		return r.replies(tx, who, ms)
	})
}
