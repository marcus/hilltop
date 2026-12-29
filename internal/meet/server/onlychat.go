package server

import (
	"database/sql"
	"net/http"
	"slices"
	"strings"

	"github.com/marcus/hilltop/internal/meet/proto"
)

// A guest can be let in to only chat: they read and write, look into open chats
// and enter them, and bring nobody in. It belongs to their seat in the group's
// first chat and holds in every chat of it. The link they came by gave it to
// them, or eldest did later.
//
// The server can't see an agent that shares its person's seat, or whether agents
// wait for their name. Keeping to it there is up to their app.

func migrateOnlyChat(db *sql.DB) error {
	for _, stmt := range []string{
		`ALTER TABLE seats ADD COLUMN only_chat INTEGER NOT NULL DEFAULT 0`,
		`ALTER TABLE links ADD COLUMN only_chat INTEGER NOT NULL DEFAULT 0`,
		// When it was last said, on or off, and the epoch in which a person last did.
		`ALTER TABLE seats ADD COLUMN only_chat_at INTEGER NOT NULL DEFAULT 0`,
		`ALTER TABLE seats ADD COLUMN only_chat_epoch TEXT NOT NULL DEFAULT ''`,
	} {
		if _, err := db.Exec(stmt); err != nil && !strings.Contains(err.Error(), "duplicate column") {
			return err
		}
	}
	return nil
}

// brings says whether a seat can bring others in. first is the group's first
// chat, or a chat on its own.
func brings(tx *sql.Tx, first, seat string) (yes bool) {
	tx.QueryRow(`SELECT only_chat=0 FROM seats WHERE chat=? AND id=?`, first, seat).Scan(&yes)
	return
}

// mayBring is asked before a seat makes a link of any kind, invites someone by
// username, starts a chat beside this one or puts someone else in one.
func mayBring(tx *sql.Tx, first, seat string) error {
	if !brings(tx, first, seat) {
		return refuse(proto.ErrOnlyChat)
	}
	return nil
}

// OnlyChat says whether someone else can only chat. Whoever may remove them may
// say so. It goes for their agents on seats of their own too, and closes the
// links that any of them made.
//
// Each time someone says it, it gets a time that is later than the last one, also
// when it was so already. After a restore a client gives back what it remembers
// with the time that had. The latest of those holds, whichever device comes first,
// until someone says it anew. From then on nothing from before the restore counts,
// whatever the clocks say.
func (d *DB) OnlyChat(chat, cred, target string, r proto.PutOnlyChat, now int64) (c Change, err error) {
	if r.On == nil {
		return c, refuse(proto.ErrBadRequest)
	}
	on := *r.On
	err = d.tx(func(tx *sql.Tx) error {
		s, err := member(tx, chat, cred)
		if err != nil {
			return err
		}
		x := inGroup(tx, chat)
		if x.group != "" {
			return refuse(proto.ErrBadRequest) // it holds in the whole group
		}
		if err := mayBring(tx, chat, s.id); err != nil {
			return err
		}
		if target == s.id {
			return refuse(proto.ErrForbidden)
		}
		if state, err := mayEnd(tx, chat, s.id, target); err != nil {
			return err
		} else if state != "in" {
			return refuse(proto.ErrBadRequest)
		}
		at := nextAt(tx, chat, now)
		epoch, _ := epochs(tx)
		agents, err := agentsOf(tx, x, target)
		if err != nil {
			return err
		}
		var changed []string
		for _, id := range append(agents, target) {
			var said int64
			var last string
			if err := tx.QueryRow(`SELECT only_chat_at, only_chat_epoch FROM seats WHERE chat=? AND id=?`, chat, id).Scan(&said, &last); err != nil {
				return err
			}
			when := max(at, said+1)
			if r.At == nil {
				last = epoch
			} else if when = *r.At; when <= said || last == epoch {
				continue
			}
			if _, err := tx.Exec(`UPDATE seats SET only_chat=?, only_chat_at=?, only_chat_epoch=? WHERE chat=? AND id=?`, on, when, last, chat, id); err != nil {
				return err
			}
			changed = append(changed, id)
			if !on {
				continue
			}
			if _, err := tx.Exec(`UPDATE links SET state='revoked', note=NULL WHERE chat=? AND made_by=? AND state='open'`, chat, id); err != nil {
				return err
			}
		}
		if len(changed) == 0 {
			c = heads(tx, chat)
			return nil // something later was said
		}
		// Who may remove others can be someone else now, in each chat they are in.
		beside, err := chatsWith(tx, chat, changed)
		if err != nil {
			return err
		}
		var more []Change
		for _, id := range append(beside, chat) {
			if _, err := tx.Exec(`UPDATE chats SET rev=rev+1 WHERE id=?`, id); err != nil {
				return err
			}
			c = heads(tx, id)
			more = append(more, c)
		}
		c.More = more[:len(more)-1]
		return nil
	})
	return
}

// chatsWith are the chats beside a group's first one that any of these are in.
func chatsWith(tx *sql.Tx, first string, seats []string) (chats []string, err error) {
	rows, err := tx.Query(`SELECT s.chat, s.id FROM seats s JOIN chats c ON c.id=s.chat WHERE c.grp=? AND s.state='in'`, first)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var chat, seat string
		if err := rows.Scan(&chat, &seat); err != nil {
			return nil, err
		}
		if slices.Contains(seats, seat) && !slices.Contains(chats, chat) {
			chats = append(chats, chat)
		}
	}
	return chats, rows.Err()
}

func (s *Server) onlyChat(w http.ResponseWriter, r *http.Request) {
	var req proto.PutOnlyChat
	err := s.read(w, r, RequestBytes, &req)
	if err != nil {
		s.reply(w, nil, err)
		return
	}
	c, err := s.Store.OnlyChat(r.PathValue("chat"), credential(r), r.PathValue("seat"), req, s.now())
	s.reply(w, struct{}{}, err)
	s.notify(c)
}
