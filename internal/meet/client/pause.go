package client

import (
	"context"
	"database/sql"
	"encoding/json"

	"github.com/marcus/hilltop/internal/meet/proto"
)

// Agents wait for their name: only a message that mentions one wakes it. The
// rest waits as unread, and never wakes anyone later. What notifies people does
// not change. It belongs to the chat, and a new one starts this way. Anyone in
// it can change that, and everyone sees who did.
//
// It was built as a pause that people turned on for a while. The entries, the
// commands and the JSON still call it that, so older versions obey it too.
//
// Each change is an entry in the log, and the latest one holds. Someone who
// joined afterwards may not see that entry, so every card repeats it, with the
// server's time for it. Clocks on members' computers differ.

// PauseMark is the latest change a seat knows of, as its card tells newcomers.
type PauseMark struct {
	On bool  `json:"on"`
	At int64 `json:"at"`
}

const paused, resumed = "paused", "resumed"

// fromTheStart is how a new chat begins. No entry says so, only the card of
// whoever started it. Its time is before any that a server could give a change.
var fromTheStart = PauseMark{On: true, At: 1}

// begin puts that on the card of whoever starts a chat.
func begin(tx *sql.Tx, ch *chatRow) error {
	card, _ := json.Marshal(Card{Pause: &fromTheStart})
	_, err := tx.Exec(`INSERT INTO members(chat, seat, card, state) VALUES(?,?,?,'in')`, ch.ID, ch.Seat, string(card))
	return err
}

type pauseChange struct {
	pos int64
	PauseMark
}

// pauses are the changes since this installation's place in the chat began, in
// order, with its own still on their way out last. Before the first of them, it
// goes by what the cards said. Copies kept from before a restore are older than
// the cards.
type pauses struct {
	seen []pauseChange
	told PauseMark
}

func loadPauses(tx *sql.Tx, chat string) (p pauses, err error) {
	rows, err := tx.Query(`SELECT COALESCE(pos,0), at, body FROM entries WHERE chat=?1 AND kind='pause' AND failed=''
		AND (pos IS NULL OR pos>=(SELECT from_pos FROM chats WHERE id=?1)) ORDER BY pos IS NULL, pos, at`, chat)
	if err != nil {
		return p, err
	}
	for rows.Next() {
		var x pauseChange
		var body string
		if err = rows.Scan(&x.pos, &x.At, &body); err != nil {
			break
		}
		var b Body
		json.Unmarshal([]byte(body), &b)
		x.On = b.Action == paused
		p.seen = append(p.seen, x)
	}
	rows.Close()
	if err != nil {
		return p, err
	}
	if len(p.seen) > 0 {
		var told string
		tx.QueryRow(`SELECT told FROM chats WHERE id=?`, chat).Scan(&told)
		json.Unmarshal([]byte(told), &p.told)
		return p, nil
	}
	if rows, err = tx.Query(`SELECT card FROM members WHERE chat=?`, chat); err != nil {
		return p, err
	}
	defer rows.Close()
	for rows.Next() {
		var card string
		if err := rows.Scan(&card); err != nil {
			return p, err
		}
		var c Card
		if json.Unmarshal([]byte(card), &c) == nil && c.Pause != nil && c.Pause.At > p.told.At {
			p.told = *c.Pause
		}
	}
	return p, rows.Err()
}

// latest is the change in force. Its time is 0 when there has never been one.
func (p pauses) latest() PauseMark {
	if n := len(p.seen); n > 0 {
		return p.seen[n-1].PauseMark
	}
	return p.told
}

// sent is the latest change that has reached the chat, which is what a card
// passes on.
func (p pauses) sent() PauseMark {
	for i := len(p.seen) - 1; i >= 0; i-- {
		if p.seen[i].pos > 0 {
			return p.seen[i].PauseMark
		}
	}
	return p.told
}

// holds reports whether a message at pos is kept from waking an agent: agents
// are paused now, or were when it was written. An agent's computer may only
// hear of it once they have been resumed.
func (p pauses) holds(pos int64) bool {
	on := p.told.On
	if len(p.seen) > 0 && (p.told.At == 0 || p.told.At >= p.seen[0].At) {
		on = !p.seen[0].On // nothing from before it, and a change is usually to the other way
	}
	for _, x := range p.seen {
		if x.pos == 0 || x.pos > pos {
			break
		}
		on = x.On
	}
	return on || p.latest().On
}

// passPauseOn puts the latest change this seat knows of on its card, if that has
// an older one. Whoever joins next may see neither the entry nor anyone who does.
// It also keeps what the cards say until there is an entry to go by.
func (c *Client) passPauseOn(ch *chatRow) error {
	return c.Store.Update(func(tx *sql.Tx) error {
		p, err := loadPauses(tx, ch.ID)
		if err != nil {
			return err
		}
		if len(p.seen) == 0 {
			told, _ := json.Marshal(p.told)
			tx.Exec(`UPDATE chats SET told=?1 WHERE id=?2 AND told<>?1`, string(told), ch.ID)
		}
		var raw string
		var card Card
		if err := tx.QueryRow(`SELECT card FROM members WHERE chat=? AND seat=?`, ch.ID, ch.Seat).Scan(&raw); err != nil && err != sql.ErrNoRows {
			return err
		}
		json.Unmarshal([]byte(raw), &card)
		if at := p.sent().At; at == 0 || card.Pause != nil && card.Pause.At >= at {
			return nil
		}
		if err := saveOwnCard(tx, ch); err != nil {
			return err
		}
		return enqueueCardSeat(tx, ch.ID)
	})
}

func agentsPaused(tx *sql.Tx, chat string) bool {
	p, _ := loadPauses(tx, chat)
	return p.latest().On
}

// Pause has the agents in a chat wait for their name, or lets what each one
// chose wake it. Saying what is already so changes nothing.
func (c *Client) Pause(ctx context.Context, ref, as string, on bool) (*ChatView, error) {
	ch, err := c.active(ref)
	if err != nil {
		return nil, err
	}
	c.Sync(ctx, ch.ID) // someone else may have just done it
	if ch, err = c.active(ch.ID); err != nil {
		return nil, err
	}
	if err := c.mayBring(ctx, ch); err != nil {
		return nil, err
	}
	err = c.Store.Update(func(tx *sql.Tx) error {
		who, err := actor(tx, ch, as)
		if err != nil {
			return err
		}
		if agentsPaused(tx, ch.ID) == on {
			return nil
		}
		action := resumed
		if on {
			action = paused
		}
		_, err = c.post(tx, ch, Body{Kind: "pause", Agent: who, Action: action})
		return err
	})
	if err != nil {
		return nil, err
	}
	return c.chatView(ch.ID, c.Sync(ctx, ch.ID))
}

// reopen looks again at entries an earlier version did not know. It kept them
// as they came, so now they can be shown. That version may still be running
// beside this one, and can be the first to store an entry at any time.
func reopen(s Store) error {
	type entry struct {
		chat, wire, body string
		again            bool // it was read before, and may say no more now
	}
	var found []entry
	once := false
	err := s.View(func(tx *sql.Tx) error {
		// A question from before the update shows its words, which begin in bold.
		// Those are looked at once. After that an answer leads to its question.
		tx.QueryRow(`SELECT NOT EXISTS (SELECT 1 FROM config WHERE key=?)`, questionsReadConfig).Scan(&once)
		rows, err := tx.Query(`SELECT chat, wire, body, 0 FROM entries WHERE kind='unknown' AND wire<>'' AND json_extract(body,'$.kind') IN `+kindsSQL+`
			UNION ALL SELECT chat, wire, body, 0 FROM entries WHERE also<0 AND reply_to<>'' AND wire<>''
			UNION ALL SELECT chat, wire, body, 1 FROM entries WHERE `+halfReadSQL+`
			UNION ALL SELECT m.chat, m.wire, m.body, 1 FROM entries a JOIN entries m ON m.chat=a.chat AND m.id=a.reply_to
				WHERE a.kind='react' AND a.wire<>'' AND instr(a.body,'"emoji":')=0 AND instr(a.body,'"answer":')=0 AND instr(a.body,'"closes":')=0 AND m.kind='message' AND m.wire<>''
			UNION ALL SELECT chat, wire, body, 1 FROM entries WHERE ? AND kind='message' AND wire<>'' AND instr(body,'"text":"**')>0`, once)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var e entry
			rows.Scan(&e.chat, &e.wire, &e.body, &e.again)
			found = append(found, e)
		}
		return rows.Err()
	})
	if err != nil || len(found) == 0 && !once {
		return err
	}
	chats, err := s.Chats()
	if err != nil {
		return err
	}
	files := map[string][]Attachment{}
	err = s.Update(func(tx *sql.Tx) (err error) {
		if once {
			if _, err := tx.Exec(`INSERT OR REPLACE INTO config(key, value) VALUES(?, '1')`, questionsReadConfig); err != nil {
				return err
			}
		}
		for _, ch := range chats {
			opened := false
			for _, x := range found {
				var e proto.Entry
				if x.chat != ch.ID || json.Unmarshal([]byte(x.wire), &e) != nil {
					continue
				}
				b, kind := openBody(ch, e)
				if kind == "unknown" {
					continue
				}
				body, _ := json.Marshal(b)
				if x.again && string(body) == x.body {
					continue
				}
				if _, err := tx.Exec(`UPDATE entries SET kind=?, agent=?, thread=?, reply_to=?, also=?, body=? WHERE chat=? AND id=?`,
					kind, b.Agent, b.Thread, b.ReplyTo, b.AlsoToChat, string(body), ch.ID, e.ID); err != nil {
					return err
				}
				opened = true
			}
			if !opened {
				continue
			}
			if files[ch.ID], err = takeDeleted(tx, ch.ID); err != nil {
				return err
			}
			touch(tx, ch.ID)
			if ch.State == Active {
				if err := enqueueCardSeat(tx, ch.ID); err != nil {
					return err
				}
			}
		}
		return nil
	})
	if err == nil {
		c := &Client{Store: s}
		for chat, gone := range files {
			c.dropFiles(chat, gone)
		}
	}
	return err
}
