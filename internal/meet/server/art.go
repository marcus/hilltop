package server

import (
	"database/sql"
	"encoding/json"
	"net/http"

	"github.com/marcus/hilltop/internal/meet/proto"
)

// Each addition stands alone. In particular, replacing the icon from an app
// that predates group reactions cannot replace the group's artwork.
func (d *DB) AddArt(chat, cred string, a proto.Artwork) (c Change, err error) {
	err = d.tx(func(tx *sql.Tx) error {
		s, err := member(tx, chat, cred)
		if err != nil {
			return err
		}
		if inGroup(tx, chat).group != "" || !proto.ValidID(a.ID, 16) || !validSealed(a.Note, 16<<10) || !proto.Signed(a.Note, proto.ForArt, chat, s.id, a.ID) {
			return refuse(proto.ErrBadRequest)
		}
		a.By, a.Pos = s.id, 0
		b, _ := json.Marshal(a)
		res, err := tx.Exec(`INSERT OR IGNORE INTO group_art(chat,id,body,pos) SELECT ?1,?2,?3,COUNT(*)+1 FROM group_art WHERE chat=?1`, chat, a.ID, b)
		if err != nil {
			return err
		}
		if n, _ := res.RowsAffected(); n == 0 {
			return nil
		}
		var count int
		if err := tx.QueryRow(`SELECT COUNT(*) FROM group_art WHERE chat=?`, chat).Scan(&count); err != nil {
			return err
		}
		if count > proto.MaxArt {
			return refuse(proto.ErrFull)
		}
		_, err = tx.Exec(`UPDATE chats SET rev=rev+1 WHERE id=?`, chat)
		c = heads(tx, chat)
		return err
	})
	return
}

func artSince(tx *sql.Tx, chat string, after int64) ([]proto.Artwork, error) {
	rows, err := tx.Query(`SELECT pos,body FROM group_art WHERE chat=? AND pos>? ORDER BY pos`, chat, after)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var all []proto.Artwork
	for rows.Next() {
		var a proto.Artwork
		var b []byte
		if err := rows.Scan(&a.Pos, &b); err != nil {
			return nil, err
		}
		if err := json.Unmarshal(b, &a); err != nil {
			return nil, err
		}
		all = append(all, a)
	}
	return all, rows.Err()
}

func (s *Server) addArt(w http.ResponseWriter, r *http.Request) {
	var a proto.Artwork
	if err := s.read(w, r, RequestBytes, &a); err != nil {
		s.reply(w, nil, err)
		return
	}
	c, err := s.Store.AddArt(r.PathValue("chat"), credential(r), a)
	s.reply(w, nil, err)
	s.notify(c)
}
