package client

import "encoding/json"

// Someone can change the words of a message after sending it. An edit travels as
// a reaction does: an entry in the log that names the message and has its new
// words. It is no message either, so it wakes and notifies nobody, is never
// unread and leaves the chat where it was in the list, also when it mentions
// someone. Files stay as they were sent.
//
// This version reads edits and has no way to make one. The next one offers it,
// once people have a version that reads them.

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
		b.Text, b.Mentions = now.Text, now.Mentions
	}
	return
}
