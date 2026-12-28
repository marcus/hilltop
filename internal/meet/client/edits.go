package client

import (
	"context"
	"database/sql"
	"encoding/json"
	"strings"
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
		if e.said().Text == text {
			return nil, nil
		}
		mentions, _ := c.mentions(tx, ch, text)
		return &Body{Kind: "edit", Text: text, Mentions: mentions, Everyone: forEveryone(text)}, nil
	})
}

// A message can also be taken back by whoever wrote it. That is an entry of kind
// delete, which travels as an edit does. Once it is here the message is of kind
// deleted: it is never unread, found or counted, and shows only where someone
// answered it, without its words.
const deletedKind = "deleted"

// takeDeleted marks the messages whose writer has deleted them.
func takeDeleted(tx *sql.Tx, chat string) error {
	_, err := tx.Exec(`UPDATE entries SET kind='deleted' WHERE chat=?1 AND kind='message' AND id IN (SELECT reply_to FROM entries WHERE chat=?1 AND kind='delete')
		AND EXISTS (SELECT 1 FROM entries d WHERE d.chat=?1 AND d.kind='delete' AND d.reply_to=entries.id AND d.seat=entries.seat AND d.agent=entries.agent AND d.failed='')`, chat)
	return err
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
