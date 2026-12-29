package client

import (
	"context"
	"database/sql"
	"encoding/json"
	"strings"

	"github.com/marcus/hilltop/internal/meet/proto"
)

// Someone can change the words of a message after sending it. An edit travels as
// a reaction does: an entry in the log that names the message and has its new
// words. It is no message either, so it wakes and notifies nobody, is never
// unread and leaves the chat where it was in the list, also when it mentions
// someone. Files stay as they were sent.

// Edit changes the words of a message, for whoever wrote it. One that has not
// gone yet goes first, and its new words right after.
func (c *Client) Edit(ctx context.Context, ref, as, message, text string) (*Message, error) {
	if strings.TrimSpace(text) == "" {
		return nil, fail("empty", "A message needs words. It stays as it was.")
	}
	if len(text) > maxText {
		return nil, fail("too_long", "This message is longer than 512 KB. It stays as it was.")
	}
	return c.say(ctx, ref, as, message, func(tx *sql.Tx, ch *chatRow, who, id string) (*Body, error) {
		e, err := scanEntry(tx.QueryRow(`SELECT `+entryCols+` FROM entries WHERE chat=? AND id=?`, ch.ID, id))
		if err != nil {
			return nil, err
		}
		if e.seat != ch.Seat || e.agent != who {
			return nil, fail("not_yours", "Only whoever wrote a message can edit it.")
		}
		if e.said().question() != nil {
			return nil, fail("is_question", "A question can't be edited, because answers refer to it. Delete it and ask again.")
		}
		if e.said().news() != nil {
			return nil, fail("is_announcement", "An announcement can't be edited. Delete it and make it again.")
		}
		if e.said().Text == text {
			return nil, nil
		}
		mentions, _ := c.mentions(tx, ch, text)
		return &Body{Kind: "edit", Text: text, Mentions: mentions, Everyone: forEveryone(text)}, nil
	})
}

// Someone can also delete a message they wrote. That is an entry of kind delete,
// which travels as an edit does, and the server lets go of what the message and
// its edits said and of its files. Once it is here the message is of kind
// deleted: it is never unread, found or counted, and shows only where someone
// answered it, without its words.
const deletedKind = "deleted"

// deletesConfig and a server's address is set once that server was seen to be
// able to delete messages, so that it can be told later while out of reach.
const deletesConfig = "deletes:"

func (c *Client) learnDeletes(server string, h proto.Health) {
	if h.Deletes > 0 && c.Store.Config(deletesConfig+server) == "" {
		c.Store.SetConfig(deletesConfig+server, "yes")
	}
}

// Delete deletes a message, for whoever wrote it, wherever it shows. One that
// has not gone yet doesn't go.
func (c *Client) Delete(ctx context.Context, ref, as, message string) (*Message, error) {
	ch, err := c.writable(ctx, ref, as)
	if err != nil {
		return nil, err
	}
	if h, err := c.health(ctx, ch.Server); err == nil && h.Deletes == 0 {
		return nil, fail("old_server", "This chat's server can't delete messages yet. Whoever runs it has to update it.")
	}
	able := c.Store.Config(deletesConfig+ch.Server) != ""
	var files []Attachment
	m, err := c.say(ctx, ch.ID, as, message, func(tx *sql.Tx, ch *chatRow, who, id string) (*Body, error) {
		e, err := scanEntry(tx.QueryRow(`SELECT `+entryCols+` FROM entries WHERE chat=? AND id=?`, ch.ID, id))
		if err != nil {
			return nil, err
		}
		if e.seat != ch.Seat || e.agent != who {
			return nil, fail("not_yours", "Only whoever wrote a message can delete it.")
		}
		held := false // the server can't have it
		if !e.pos.Valid {
			tx.QueryRow(`SELECT ?3<>'' OR EXISTS (SELECT 1 FROM uploads WHERE chat=?1 AND entry=?2 AND state='waiting')`, ch.ID, id, e.failed).Scan(&held)
			if err := dropWaiting(tx, ch.ID, id); err != nil {
				return nil, err
			}
		}
		if !held && !able {
			return nil, fail("offline", "Hilltop has to reach the server to know whether it can delete messages. Check your connection and try again.")
		}
		if _, err := tx.Exec(`UPDATE entries SET kind='deleted', failed='' WHERE chat=? AND id=?`, ch.ID, id); err != nil {
			return nil, err
		}
		if files, err = takeDeleted(tx, ch.ID); err != nil || held {
			return nil, err
		}
		// It may be on its way at this very moment, so the server hears of it
		// also when nothing here says that it went.
		return &Body{Kind: "delete"}, nil
	})
	c.dropFiles(ch.ID, files)
	return m, err
}

// deleteLate deletes this seat's edits that reached the server after what
// deletes their message, from a device that hadn't heard of that.
func (c *Client) deleteLate(tx *sql.Tx, ch *chatRow) error {
	const of = `SELECT 1 FROM entries d WHERE d.chat=e.chat AND d.kind='delete' AND d.reply_to=e.reply_to AND d.seat=e.seat AND d.agent=e.agent AND d.failed=''`
	rows, err := tx.Query(`SELECT DISTINCT e.agent, e.reply_to FROM entries e WHERE e.chat=? AND e.kind='edit' AND e.seat=? AND e.pos IS NOT NULL AND instr(e.wire, '"body":')>0
		AND EXISTS(`+of+`) AND NOT EXISTS(`+of+` AND (d.pos IS NULL OR instr(d.wire, e.id)>0))`, ch.ID, ch.Seat)
	if err != nil {
		return err
	}
	var again []Body
	for rows.Next() {
		b := Body{Kind: "delete"}
		if err := rows.Scan(&b.Agent, &b.ReplyTo); err != nil {
			rows.Close()
			return err
		}
		again = append(again, b)
	}
	if err := rows.Close(); err != nil {
		return err
	}
	for _, b := range again {
		if _, err := c.post(tx, ch, b); err != nil {
			return err
		}
	}
	return nil
}

// dropWaiting takes a message out of what is waiting to be sent, with the
// reactions and edits that waited for it.
func dropWaiting(tx *sql.Tx, chat, id string) error {
	for _, q := range []string{
		`DELETE FROM outbox WHERE chat=?1 AND ref IN (SELECT id FROM entries WHERE chat=?1 AND reply_to=?2 AND kind IN ` + silentKinds + `)`,
		`DELETE FROM entries WHERE chat=?1 AND reply_to=?2 AND kind IN ` + silentKinds + ` AND pos IS NULL`,
		`DELETE FROM uploads WHERE chat=?1 AND entry=?2`,
		`DELETE FROM outbox WHERE chat=?1 AND ref=?2 AND op='post'`,
	} {
		if _, err := tx.Exec(q, chat, id); err != nil {
			return err
		}
	}
	touch(tx, chat)
	return nil
}

// takeDeleted marks the messages whose writer has deleted them, and forgets
// what they and their edits said. It returns their files, whose copies here go
// too. A message the server had already emptied says no more than its seat, so
// what deleted it says whose it was.
func takeDeleted(tx *sql.Tx, chat string) (files []Attachment, err error) {
	if _, err := tx.Exec(`UPDATE entries SET kind='deleted' WHERE chat=?1 AND kind='message' AND id IN (SELECT reply_to FROM entries WHERE chat=?1 AND kind='delete')
		AND EXISTS (SELECT 1 FROM entries d WHERE d.chat=?1 AND d.kind='delete' AND d.reply_to=entries.id AND d.seat=entries.seat AND d.agent=entries.agent AND d.failed='')`, chat); err != nil {
		return nil, err
	}
	if _, err := tx.Exec(`UPDATE entries SET agent=d.agent FROM entries d WHERE entries.chat=?1 AND entries.kind='deleted' AND entries.agent=''
		AND d.chat=?1 AND d.kind='delete' AND d.reply_to=entries.id AND d.seat=entries.seat AND d.agent<>''`, chat); err != nil {
		return nil, err
	}
	const says = ` AND (json_extract(body, '$.text') IS NOT NULL OR json_extract(body, '$.attachments') IS NOT NULL OR instr(wire, '"body":')>0)`
	rows, err := tx.Query(`SELECT id, body, wire FROM entries WHERE chat=?1 AND kind='deleted'`+says+`
		UNION ALL SELECT id, body, wire FROM entries WHERE chat=?1 AND kind='edit' AND reply_to IN (SELECT id FROM entries m WHERE m.chat=?1 AND m.kind='deleted' AND m.seat=entries.seat AND m.agent=entries.agent)`+says, chat)
	if err != nil {
		return nil, err
	}
	var all [][3]string
	for rows.Next() {
		var x [3]string
		if err := rows.Scan(&x[0], &x[1], &x[2]); err != nil {
			rows.Close()
			return nil, err
		}
		all = append(all, x)
	}
	if err := rows.Close(); err != nil {
		return nil, err
	}
	for _, x := range all {
		var b Body
		json.Unmarshal([]byte(x[1]), &b)
		its, _ := b.files()
		files = append(files, its...)
		if p := b.card(); p != nil && p.Picture != nil {
			files = append(files, Attachment{ref: p.ref()})
		}
		body, _ := json.Marshal(Body{Kind: b.Kind, Agent: b.Agent, ReplyTo: b.ReplyTo, Thread: b.Thread, AlsoToChat: b.AlsoToChat})
		var e proto.Entry
		if json.Unmarshal([]byte(x[2]), &e) == nil {
			e.Body = nil
			w, _ := json.Marshal(e)
			x[2] = string(w)
		}
		if _, err := tx.Exec(`UPDATE entries SET body=?, wire=? WHERE chat=? AND id=?`, string(body), x[2], chat, x[0]); err != nil {
			return nil, err
		}
	}
	return files, nil
}

// deletes are the entries that go from the server when a message does: it and
// its writer's edits of it.
func (c *Client) deletes(ch *chatRow, b Body) (ids []string, err error) {
	ids = []string{b.ReplyTo}
	err = c.Store.View(func(tx *sql.Tx) error {
		rows, err := tx.Query(`SELECT id FROM entries WHERE chat=? AND reply_to=? AND kind='edit' AND seat=? AND agent=? AND failed=''`, ch.ID, b.ReplyTo, ch.Seat, b.Agent)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var id string
			if err := rows.Scan(&id); err != nil {
				return err
			}
			ids = append(ids, id)
		}
		return rows.Err()
	})
	return
}

// editSQL is the entry with a message's latest words, or NULL. Only its writer's
// own edits count, and the last of those in the log's order holds, with this
// installation's own still on their way out after the rest.
const editSQL = `(SELECT x.body FROM entries x WHERE x.chat=entries.chat AND x.reply_to=entries.id AND x.kind='edit' AND entries.kind='message'
	AND x.seat=entries.seat AND x.agent=entries.agent AND x.failed='' AND trim(COALESCE(json_extract(x.body, '$.text'), ''), char(9, 10, 13, 32))<>''
	ORDER BY x.pos IS NULL DESC, x.pos DESC, x.was_pos=0 DESC, x.was_pos DESC, x.rowid DESC LIMIT 1)`

// said is what a message says now.
func (e entryRow) said() (b Body) {
	json.Unmarshal([]byte(e.body), &b)
	if e.edit != "" {
		var now Body
		json.Unmarshal([]byte(e.edit), &now)
		b.Text, b.Mentions, b.Everyone = now.Text, now.Mentions, now.Everyone
	}
	return
}
