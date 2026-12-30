package server

import (
	"database/sql"
	"encoding/json"
	"math"
	"net/http"

	"github.com/marcus/hilltop/internal/meet/proto"
)

// A group's icon is beside its first chat, not on anyone's card, so it stays
// when whoever chose it leaves. Any member may replace it. icon_file is the file
// it names, which is kept for as long as it does.
var iconColumns = []string{
	`ALTER TABLE chats ADD COLUMN icon BLOB`,
	`ALTER TABLE chats ADD COLUMN icon_by TEXT NOT NULL DEFAULT ''`,
	`ALTER TABLE chats ADD COLUMN icon_file TEXT NOT NULL DEFAULT ''`,
	`ALTER TABLE chats ADD COLUMN icon_at INTEGER NOT NULL DEFAULT 0`,
}

func iconOf(tx *sql.Tx, chat string) (*proto.GroupIcon, error) {
	var note []byte
	var i proto.GroupIcon
	if err := tx.QueryRow(`SELECT icon, icon_by, icon_at, icon_file<>'' AND NOT EXISTS(SELECT 1 FROM files f WHERE f.chat=chats.id AND f.id=icon_file AND f.pos=?) FROM chats WHERE id=?`,
		onIcon, chat).Scan(&note, &i.By, &i.At, &i.Gone); err != nil || len(note) == 0 {
		return nil, err
	}
	return &i, json.Unmarshal(note, &i.Note)
}

func (d *DB) PutIcon(chat, cred string, r proto.PutIcon, now int64) (at int64, c Change, err error) {
	var gone []fileRef
	err = d.tx(func(tx *sql.Tx) error {
		s, err := member(tx, chat, cred)
		if err != nil {
			return err
		}
		if inGroup(tx, chat).group != "" || !validSealed(r.Note, CardBytes) || !proto.Signed(r.Note, proto.ForIcon, chat, s.id, "") {
			return refuse(proto.ErrBadRequest)
		}
		if err := tx.QueryRow(`SELECT icon_at FROM chats WHERE id=?`, chat).Scan(&at); err != nil {
			return err
		}
		if r.On != nil && *r.On != at {
			return refuse(proto.ErrStale)
		}
		if r.File != "" {
			f, ok := findFile(tx, chat, r.File)
			if ok && f.size > PictureBytes {
				return refuse(proto.ErrTooLarge)
			}
			if !ok || f.pos != onIcon && (f.pos != 0 || f.seat != s.id || f.next != proto.Pieces(f.size)) {
				return refuse(proto.ErrFileGone)
			}
			if _, err := tx.Exec(`UPDATE files SET pos=?, expires=? WHERE chat=? AND id=?`, onIcon, int64(math.MaxInt64), chat, r.File); err != nil {
				return err
			}
		}
		if gone, err = dropped(tx, `DELETE FROM files WHERE chat=? AND pos=? AND id<>? RETURNING chat, id`, chat, onIcon, r.File); err != nil {
			return err
		}
		note, _ := json.Marshal(r.Note)
		at = max(now, at+1)
		_, err = tx.Exec(`UPDATE chats SET icon=?, icon_by=?, icon_file=?, icon_at=?, rev=rev+1 WHERE id=?`, note, s.id, r.File, at, chat)
		c = heads(tx, chat)
		return err
	})
	d.dropBlobs(gone, err)
	return
}

func (s *Server) putIcon(w http.ResponseWriter, r *http.Request) {
	var req proto.PutIcon
	if err := s.read(w, r, RequestBytes, &req); err != nil {
		s.reply(w, nil, err)
		return
	}
	at, c, err := s.Store.PutIcon(r.PathValue("chat"), credential(r), req, s.now())
	s.reply(w, proto.PutIconResponse{At: at}, err)
	s.notify(c)
}
