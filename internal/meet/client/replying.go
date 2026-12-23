package client

import (
	"context"
	"database/sql"
	"time"
)

// A member that has read and decided to answer can say that a reply is coming,
// so the others see it before the reply is there. It travels in the seat's
// marker and never in the log: it is not a message, wakes and notifies nobody
// and is never unread.
//
// It holds until that member's next message in the same place, or for a short
// while. Nothing takes it back, so nothing is left behind by an agent that
// stops halfway. One that needs longer says it again.

// replyingFor is how long it holds without being said again.
const replyingFor = 75 * time.Second

// replyingMark is one such sign as a marker carries it. Thread is the ID of the
// thread's first message, or empty for the chat. AfterPos is how far the member
// had read there, and At is when they said it, by their own clock.
type replyingMark struct {
	Thread   string `json:"thread,omitempty"`
	AfterPos int64  `json:"after_pos"`
	At       int64  `json:"at"`
}

// Replying says that a member is writing a reply, in a thread or, without one,
// in the chat. It is over at Until by this computer's clock, and no event says
// so when that comes.
type Replying struct {
	Thread string `json:"thread,omitempty"`
	Until  int64  `json:"until"`
	// Pending is true for one from here that is still waiting to be sent.
	Pending bool `json:"pending,omitempty"`
}

// placeSQL is true for an entry in one place, a thread or the chat. It goes by
// where the author put it, which is not always where a newcomer sees it.
func placeSQL(in string) string {
	return `CASE WHEN ` + in + `='' THEN also>0 OR thread IN ('', id) ELSE thread=` + in + ` END`
}

// comingSQL is true for a sign that still holds, where answered says which of
// that member's messages come after it. Clocks on members' computers differ, so
// one also ends when it has been known here for as long as it may last, and one
// from further ahead than that is not believed. Messages that were already
// waiting to go when it was said, which it stands behind, are not the answer.
func comingSQL(answered string) string {
	return `chat=@chat AND after_pos>=0 AND at>@now-@for AND at<=@now+@for AND got>@now-@for
		AND NOT EXISTS (SELECT 1 FROM entries e WHERE e.chat=replying.chat AND e.seat=replying.seat AND e.agent=replying.member AND e.kind='message'
			AND (` + answered + `) AND e.id NOT IN (SELECT value FROM json_each(replying.behind)) AND ` + placeSQL(`replying.thread`) + `)`
}

// A message still waiting to go has answered it for whoever looks here. The
// others go on seeing the sign until that message reaches them.
const (
	sentSQL    = `e.pos>replying.after_pos`
	writtenSQL = sentSQL + ` OR (e.pos IS NULL AND e.failed='')`
)

func (c *Client) comingArgs(chat string) []any {
	return []any{sql.Named("chat", chat), sql.Named("now", c.now()), sql.Named("for", replyingFor.Milliseconds())}
}

// Replying tells the others that a reply is coming. message is the ID of any
// message in the thread it will be in, as for Send, or empty for the chat.
func (c *Client) Replying(ctx context.Context, ref, as, message string) (*ChatView, error) {
	ch, err := c.active(ref)
	if err != nil {
		return nil, err
	}
	// What this member has already written goes first, if it can.
	c.Sync(ctx, ch.ID)
	if ch, err = c.active(ch.ID); err != nil {
		return nil, err
	}
	err = c.Store.Update(func(tx *sql.Tx) error {
		who, err := actor(tx, ch, as)
		if err != nil {
			return err
		}
		thread := ""
		if message != "" {
			if _, thread, _, err = findMessage(tx, ch.ID, message); err != nil {
				return err
			}
		}
		m := ownMarks(tx, ch.ID)[who]
		after := m.chat()
		if thread != "" {
			after = max(m.Read, m.Threads[thread])
		}
		// They know what they wrote themselves, also where they have not read
		// what is around it. What still waits to go has no position yet, and
		// passBehind moves the sign past it once it has.
		var wrote int64
		var behind string
		if err := tx.QueryRow(`SELECT COALESCE(MAX(pos), 0), json_group_array(id) FILTER (WHERE pos IS NULL) FROM entries WHERE chat=@chat AND seat=@seat AND agent=@who AND kind='message' AND `+placeSQL(`@thread`),
			sql.Named("chat", ch.ID), sql.Named("seat", ch.Seat), sql.Named("who", who), sql.Named("thread", thread)).Scan(&wrote, &behind); err != nil {
			return err
		}
		// Said again, it starts over. One from here or another of the account's
		// devices can be stamped later than this computer's clock says now. The
		// new one goes just after it, or that one would come back in its place.
		// One too far ahead for anyone to believe is not followed.
		at := c.now()
		var last int64
		tx.QueryRow(`SELECT at FROM replying WHERE chat=? AND seat=? AND member=? AND thread=?`, ch.ID, ch.Seat, who, thread).Scan(&last)
		if last > at && last < at+replyingFor.Milliseconds() {
			at = last + 1
		}
		if _, err := tx.Exec(`DELETE FROM replying WHERE chat=? AND seat=? AND member=? AND thread=?`, ch.ID, ch.Seat, who, thread); err != nil {
			return err
		}
		if err := keepReplying(tx, ch.ID, ch.Seat, who, replyingMark{thread, max(after, wrote), at}, c.now()); err != nil {
			return err
		}
		if _, err := tx.Exec(`UPDATE replying SET behind=?, sent=0 WHERE chat=? AND seat=? AND member=? AND thread=?`, behind, ch.ID, ch.Seat, who, thread); err != nil {
			return err
		}
		return enqueue(tx, ch.ID, opSeat, "")
	})
	if err != nil {
		return nil, err
	}
	return c.chatView(ch.ID, c.Sync(ctx, ch.ID))
}

// passBehind moves this seat's signs past the messages they stand behind that
// have now reached the chat, and sends the marker again so that the others don't
// take one of those for the reply. One already answered stays as it is.
func (c *Client) passBehind(tx *sql.Tx, ch *chatRow) error {
	const last = `(SELECT MAX(b.pos) FROM entries b WHERE b.chat=replying.chat AND b.id IN (SELECT value FROM json_each(replying.behind)))`
	res, err := tx.Exec(`UPDATE replying SET after_pos=`+last+` WHERE seat=@seat AND behind<>'[]' AND `+last+`>after_pos AND `+comingSQL(sentSQL),
		append(c.comingArgs(ch.ID), sql.Named("seat", ch.Seat))...)
	if err != nil {
		return err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return nil
	}
	return enqueue(tx, ch.ID, opSeat, "")
}

// markReplyingSent notes which signs the marker that just went carried.
func markReplyingSent(tx *sql.Tx, ch *chatRow, sealed map[string]marks) error {
	for who, m := range sealed {
		for _, x := range m.Replying {
			if _, err := tx.Exec(`UPDATE replying SET sent=1 WHERE chat=? AND seat=? AND member=? AND thread=? AND at=?`, ch.ID, ch.Seat, who, x.Thread, x.At); err != nil {
				return err
			}
		}
	}
	return nil
}

// keepReplying stores one sign, with when it was first heard of here. Hearing
// the same one again changes nothing, and an older one never replaces a newer.
//
// An older one can come back from a restored server, and its time alone does
// not tell that from a new one by a clock that was set back. So a member whose
// clock is corrected backwards may not be seen replying by those who heard the
// later time, until a still later one comes or their clocks have passed it by as
// long as a sign may last.
//
// Of two from the same moment, the one further along holds, and it lasts no
// longer for that.
func keepReplying(tx *sql.Tx, chat, seat, who string, m replyingMark, now int64) error {
	_, err := tx.Exec(`INSERT INTO replying(chat, seat, member, thread, after_pos, at, got) VALUES(?,?,?,?,?,?,?)
		ON CONFLICT(chat, seat, member, thread) DO UPDATE SET after_pos=excluded.after_pos, at=excluded.at,
			got=CASE WHEN excluded.at>at THEN excluded.got ELSE got END, behind=CASE WHEN excluded.at>at THEN '[]' ELSE behind END,
			sent=CASE WHEN excluded.at>at THEN 1 ELSE sent END
		WHERE excluded.at>at OR (excluded.at=at AND excluded.after_pos>after_pos)`,
		chat, seat, who, m.Thread, m.AfterPos, m.At, now)
	return err
}

// hearReplying takes over what another seat's marker says now. What the marker
// no longer has is over, also where it has an older one instead. It is kept
// without a position, so that if the same sign comes back, it lasts no longer
// than from when it was first heard.
func hearReplying(tx *sql.Tx, chat, seat string, all map[string]marks, now int64) error {
	rows, err := tx.Query(`SELECT member, thread, at FROM replying WHERE chat=? AND seat=?`, chat, seat)
	if err != nil {
		return err
	}
	type key struct{ who, thread string }
	old := map[key]int64{}
	for rows.Next() {
		var k key
		var at int64
		rows.Scan(&k.who, &k.thread, &at)
		old[k] = at
	}
	rows.Close()
	for who, m := range all {
		for _, x := range m.Replying {
			k := key{who, x.Thread}
			if at, had := old[k]; had && at <= x.At {
				delete(old, k)
			}
		}
	}
	for k := range old {
		if _, err := tx.Exec(`UPDATE replying SET after_pos=-1 WHERE chat=? AND seat=? AND member=? AND thread=?`, chat, seat, k.who, k.thread); err != nil {
			return err
		}
	}
	for who, m := range all {
		for _, x := range m.Replying {
			if err := keepReplying(tx, chat, seat, who, x, now); err != nil {
				return err
			}
		}
	}
	return nil
}

// unplaceReplying hides every sign in a chat whose messages are about to be read
// from the start, until it is heard again. When each was first heard stays.
const unplaceReplying = `UPDATE replying SET after_pos=-1, behind='[]', sent=1 WHERE chat=?`

// forgetReplying drops the signs in a chat that were said too long ago to show
// again, whoever they are from. Dropping one sooner, also one that is spent,
// would lose when it was first heard.
func (c *Client) forgetReplying(tx *sql.Tx, chat string) error {
	_, err := tx.Exec(`DELETE FROM replying WHERE chat=? AND at<=?`, chat, c.now()-replyingFor.Milliseconds())
	return err
}

// addReplying puts this seat's own signs that still hold into the marks about to
// be sealed, so that a marker never carries a spent one on. It only reads.
func (c *Client) addReplying(tx *sql.Tx, ch *chatRow, all map[string]marks) error {
	rows, err := tx.Query(`SELECT member, thread, after_pos, at FROM replying WHERE seat=@seat AND `+comingSQL(sentSQL)+` ORDER BY at, thread`,
		append(c.comingArgs(ch.ID), sql.Named("seat", ch.Seat))...)
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		var who string
		var x replyingMark
		if err := rows.Scan(&who, &x.Thread, &x.AfterPos, &x.At); err != nil {
			return err
		}
		m := all[who]
		m.Replying = append(m.Replying, x)
		all[who] = m
	}
	return rows.Err()
}

// coming is who is replying in a chat now, and where.
func (c *Client) coming(tx *sql.Tx, chat string) (map[Ref][]Replying, error) {
	rows, err := tx.Query(`SELECT seat, member, thread, MIN(at, got)+@for, sent=0 FROM replying WHERE `+comingSQL(writtenSQL)+` ORDER BY at, thread`, c.comingArgs(chat)...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := map[Ref][]Replying{}
	for rows.Next() {
		var who Ref
		var x Replying
		if err := rows.Scan(&who.Seat, &who.Agent, &x.Thread, &x.Until, &x.Pending); err != nil {
			return nil, err
		}
		out[who] = append(out[who], x)
	}
	return out, rows.Err()
}

// mergeOwnReplyingTx adds what this seat's agents said on another of the
// account's devices, which this one would otherwise drop from the marker.
func mergeOwnReplyingTx(tx *sql.Tx, ch *chatRow, remote map[string]marks, now int64) error {
	for who, m := range remote {
		for _, x := range m.Replying {
			if err := keepReplying(tx, ch.ID, ch.Seat, who, x, now); err != nil {
				return err
			}
		}
	}
	return nil
}
