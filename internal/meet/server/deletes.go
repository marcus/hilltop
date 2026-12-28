package server

import (
	"database/sql"
	"strings"

	"github.com/marcus/hilltop/internal/meet/proto"
)

// Someone can delete what they posted. A post names the earlier ones from the
// same seat that it deletes. Those lose their body and files and keep their
// place in the log, so that positions stay whole. The server can't tell what
// they were.

func migrateDeletes(db *sql.DB) error {
	if _, err := db.Exec(`ALTER TABLE log ADD COLUMN deletes TEXT NOT NULL DEFAULT ''`); err != nil && !strings.Contains(err.Error(), "duplicate column") {
		return err
	}
	_, err := db.Exec(`CREATE INDEX IF NOT EXISTS log_deletes ON log(chat, seat) WHERE deletes<>''`)
	return err
}

// deletePosts empties the posts of a seat that its post by names, and returns
// their files for the caller to delete once this is committed.
func deletePosts(tx *sql.Tx, chat, seat, by string, ids []string) (gone []fileRef, err error) {
	if _, err := tx.Exec(`UPDATE log SET deletes=? WHERE chat=? AND id=? AND seat=?`, strings.Join(ids, " "), chat, by, seat); err != nil {
		return nil, err
	}
	for _, id := range ids {
		var pos, size int64
		if err := tx.QueryRow(`SELECT pos, LENGTH(body) FROM log WHERE chat=? AND id=? AND seat=? AND kind=? AND body IS NOT NULL`, chat, id, seat, proto.Post).Scan(&pos, &size); err == sql.ErrNoRows {
			continue
		} else if err != nil {
			return nil, err
		}
		if _, err := tx.Exec(`UPDATE log SET body=NULL WHERE chat=? AND pos=?`, chat, pos); err != nil {
			return nil, err
		}
		if _, err := tx.Exec(`UPDATE chats SET bytes=bytes-? WHERE id=?`, size, chat); err != nil {
			return nil, err
		}
		rows, err := tx.Query(`DELETE FROM files WHERE chat=? AND pos=? RETURNING id`, chat, pos)
		if err != nil {
			return nil, err
		}
		for rows.Next() {
			f := fileRef{chat: chat}
			if err := rows.Scan(&f.id); err != nil {
				rows.Close()
				return nil, err
			}
			gone = append(gone, f)
		}
		if err := rows.Close(); err != nil {
			return nil, err
		}
	}
	return gone, nil
}

// deletedAlready reports whether a post that only arrives now was deleted
// before. After a restore someone who hasn't heard of that gives it back, and a
// slow one can be overtaken.
func deletedAlready(tx *sql.Tx, chat, seat, id string) (yes bool) {
	tx.QueryRow(`SELECT EXISTS(SELECT 1 FROM log WHERE chat=? AND seat=? AND deletes<>'' AND instr(deletes, ?)>0)`, chat, seat, id).Scan(&yes)
	return
}

func validDeletes(ids []string) bool {
	for _, id := range ids {
		if !proto.ValidID(id, 16) {
			return false
		}
	}
	return true
}

func (d *DB) dropBlobs(gone []fileRef, err error) {
	if err != nil {
		return
	}
	for _, f := range gone {
		d.blobs.Delete(f.chat, f.id)
	}
}
