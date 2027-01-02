package client

import (
	"bytes"
	"context"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"image/jpeg"
	"os"
	"path/filepath"
	"strings"
	"unicode"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/meet/proto"
	"golang.org/x/text/cases"
	"golang.org/x/text/unicode/norm"
)

// The group's first chat keeps each square, independent of the message it
// came from. A null position waits for the server. The empty ID records how
// far we read state, since an older app can advance chats.rev without looking.
const artSchema = `
CREATE TABLE IF NOT EXISTS group_art(chat TEXT NOT NULL, id TEXT NOT NULL, name TEXT NOT NULL DEFAULT '',
 hash TEXT NOT NULL DEFAULT '', pos INTEGER, PRIMARY KEY(chat,id));
`
const artBehindSQL = `(grp='' AND (NOT EXISTS(SELECT 1 FROM group_art a WHERE a.chat=chats.id AND a.id='' AND a.pos>=chats.rev)
 OR EXISTS(SELECT 1 FROM group_art a WHERE a.chat=chats.id AND a.pos IS NULL)))`

// Artwork is a picture the whole group can use, shown from a local copy.
type Artwork struct {
	ID      string `json:"id"`
	Name    string `json:"name"`
	Picture string `json:"picture"`
	Pending bool   `json:"pending,omitempty"`
}

type reactionSquare struct {
	Name string `json:"name"`
	JPEG []byte `json:"jpeg"`
}

func foldedName(s string) string { return cases.Fold().String(s) }

func artName(s string) string {
	s = norm.NFC.String(strings.Join(strings.Fields(s), " "))
	// A name of 32 characters can acquire a suffix such as "-512".
	if len([]rune(s)) > 36 || oneEmoji(s) || !strings.ContainsFunc(s, unicode.IsLetter) {
		return ""
	}
	for _, r := range s {
		if !unicode.IsLetter(r) && !unicode.IsNumber(r) && !unicode.IsMark(r) && !strings.ContainsRune(" -_'’", r) {
			return ""
		}
	}
	return s
}

// A retry on another device can bring the same crop. Its ID is the same
// within this group, without giving the server a public fingerprint.
func artID(first *chatRow, name, hash string) string {
	id, _ := cryptokit.Expand(first.Key, "hilltop/reaction-art/"+hash+"/"+foldedName(name))
	return hex.EncodeToString(id[:16])
}

// Normally a name is unique when chosen. If two people chose it offline,
// the first to arrive keeps it and the other gets a number. Entries on
// messages refer to the ID so neither can change into the other picture.
func (c *Client) artwork(tx *sql.Tx, first string) (all []Artwork, err error) {
	rows, err := tx.Query(`SELECT id,name,hash,pos IS NULL FROM group_art WHERE chat=? AND name<>'' ORDER BY pos IS NULL,pos,rowid`, first)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	used := map[string]bool{}
	for rows.Next() {
		var a Artwork
		var hash string
		if err := rows.Scan(&a.ID, &a.Name, &hash, &a.Pending); err != nil {
			return nil, err
		}
		for base, n := a.Name, 2; used[foldedName(a.Name)]; n++ {
			a.Name = fmt.Sprintf("%s-%d", base, n)
		}
		used[foldedName(a.Name)] = true
		a.Picture = filepath.Join(c.pictureFolder(), hash+".jpg")
		all = append(all, a)
	}
	return all, rows.Err()
}

func (c *Client) Reactions(ctx context.Context, ref string) ([]Artwork, error) {
	first, err := c.first(ref)
	if err != nil {
		return nil, err
	}
	c.Sync(ctx, first.ID)
	v, err := c.Chat(first.ID)
	if err != nil {
		return nil, err
	}
	if v.Art == nil {
		return []Artwork{}, nil
	}
	return v.Art, nil
}

func changeArt(tx *sql.Tx, first string) error {
	_, err := tx.Exec(`UPDATE chats SET changed=changed+1 WHERE id=?1 OR grp=?1`, first)
	return err
}

func (c *Client) chooseArt(tx *sql.Tx, ch *chatRow, who, name, hash string, on []onMessage) (Artwork, error) {
	first, err := scanChat(tx.QueryRow(`SELECT `+chatCols+` FROM chats WHERE id=?`, ch.first()))
	if err != nil {
		return Artwork{}, err
	}
	if first.State != Active {
		return Artwork{}, fail(first.State, stateText(first.State))
	}
	if _, err := actor(tx, first, who); err != nil {
		return Artwork{}, err
	}
	a, err := c.resolveArt(tx, first, name, hash, on)
	if err != nil || hash == "" || a.Picture != "" {
		return a, err
	}
	if _, err := tx.Exec(`INSERT INTO group_art(chat,id,name,hash) VALUES(?,?,?,?)`, first.ID, a.ID, a.Name, hash); err != nil {
		return Artwork{}, err
	}
	return a, changeArt(tx, first.ID)
}

// resolveArt checks a name without adding a picture or changing membership.
// A new square has no picture path in the group's list yet.
func (c *Client) resolveArt(tx *sql.Tx, first *chatRow, name, hash string, on []onMessage) (Artwork, error) {
	all, err := c.artwork(tx, first.ID)
	if err != nil {
		return Artwork{}, err
	}
	if hash == "" {
		name = norm.NFC.String(strings.Join(strings.Fields(name), " "))
		for _, a := range all {
			if foldedName(a.Name) == foldedName(name) || ":"+a.ID == name {
				return a, nil
			}
		}
		// The message can arrive before the group picture, or via an
		// older server. Its text pill still works on this message.
		for _, x := range on {
			if x.art != "" && (":"+x.art == name || foldedName(x.emoji) == foldedName(name)) {
				return Artwork{ID: x.art, Name: x.emoji}, nil
			}
		}
		return Artwork{}, fail("bad_emoji", "Choose one emoji or a reaction from this group.")
	}
	id := artID(first, name, hash)
	for _, a := range all {
		if a.ID == id {
			return a, nil
		}
	}
	for _, a := range all {
		if foldedName(a.Name) == foldedName(name) {
			return Artwork{}, fail("reaction_taken", "That name is already in use. Choose another one.")
		}
	}
	if len(all) >= proto.MaxArt {
		return Artwork{}, fail("art_full", "This group has no room for another reaction.")
	}
	return Artwork{ID: id, Name: name}, nil
}

// Send additions independently. A server without this feature still carries
// reactions by name. Keep the pictures until it can take them.
func (c *Client) sendArt(ctx context.Context, ch *chatRow) (bool, error) {
	if ch.Group != "" {
		return false, nil
	}
	type addition struct{ id, name, hash string }
	var waiting []addition
	err := c.Store.View(func(tx *sql.Tx) error {
		rows, err := tx.Query(`SELECT id,name,hash FROM group_art WHERE chat=? AND pos IS NULL ORDER BY rowid`, ch.ID)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var a addition
			if err := rows.Scan(&a.id, &a.name, &a.hash); err != nil {
				return err
			}
			waiting = append(waiting, a)
		}
		return rows.Err()
	})
	if err != nil || len(waiting) == 0 {
		return false, err
	}
	if h, err := c.health(ctx, ch.Server); err != nil || h.Art == 0 {
		return false, err
	}
	for _, a := range waiting {
		b, err := os.ReadFile(filepath.Join(c.pictureFolder(), a.hash))
		if err != nil {
			continue
		}
		raw, _ := json.Marshal(reactionSquare{a.name, b})
		note, err := c.seal(ch, proto.ForArt, a.id, raw)
		if err != nil {
			return false, err
		}
		err = c.in(ctx, ch, "PUT", "/art", proto.Artwork{ID: a.id, Note: note}, nil)
		if err != nil && refusal(err) != proto.ErrFull {
			return false, err
		}
	}
	return true, nil
}

func (c *Client) hearArt(tx *sql.Tx, ch *chatRow, st *proto.StateResponse, rev int64) error {
	if ch.Group != "" || st.Rev < rev {
		return nil
	}
	for _, a := range st.Art {
		var s reactionSquare
		b, err := proto.Open(ch.Key, a.Note, proto.ForArt, ch.ID, a.By, a.ID)
		if err != nil || json.Unmarshal(b, &s) != nil || artName(s.Name) != s.Name || s.Name == "" {
			continue
		}
		info, err := jpeg.DecodeConfig(bytes.NewReader(s.JPEG))
		if err != nil || info.Width != info.Height || info.Width > 96 {
			continue
		}
		hash := cryptokit.Hash(string(s.JPEG))
		if a.ID != artID(ch, s.Name, hash) {
			continue
		}
		if c.heldPicture(hash) == 0 {
			if _, err := c.keepPicture(s.JPEG); err != nil {
				return err
			}
		}
		if _, err := tx.Exec(`INSERT OR REPLACE INTO group_art(chat,id,name,hash,pos) VALUES(?,?,?,?,?)`, ch.ID, a.ID, s.Name, hash, a.Pos); err != nil {
			return err
		}
	}
	if len(st.Art) > 0 {
		if err := changeArt(tx, ch.ID); err != nil {
			return err
		}
	}
	_, err := tx.Exec(`INSERT INTO group_art(chat,id,pos) VALUES(?,'',?) ON CONFLICT(chat,id) DO UPDATE SET pos=excluded.pos WHERE pos<excluded.pos`, ch.ID, st.Rev)
	return err
}

func (c *Client) hasPendingArt(id string) bool {
	var pending bool
	c.Store.View(func(tx *sql.Tx) error {
		return tx.QueryRow(`SELECT EXISTS(SELECT 1 FROM group_art WHERE chat=? AND pos IS NULL)`, id).Scan(&pending)
	})
	return pending
}

// Writing can join an open chat, or bring an agent into one. Only in
// those cases do we need to check the name before the write transaction.
// Read the message too: an older server can carry a name on the message
// without having the picture in group state.
func (c *Client) prepareArt(ctx context.Context, ref, as, message, name, hash string) error {
	if ch, _, err := c.find(ref); err == nil && ch.State == Active {
		if ch.Group == "" {
			return nil
		}
		c.Sync(ctx, ch.Group)
		if !ch.Open || as == "" || c.Store.View(func(tx *sql.Tx) error { _, err := actor(tx, ch, as); return err }) == nil {
			return nil
		}
	}
	read, done, err := c.Reading(ctx, ref)
	if err != nil {
		return err
	}
	defer done()
	ch, err := read.Find(ref)
	if err != nil {
		return err
	}
	first, err := read.ofGroup(ch)
	if err != nil {
		return err
	}
	return read.Store.View(func(tx *sql.Tx) error {
		id, _, _, err := findMessage(tx, ch.ID, message)
		if err != nil {
			return err
		}
		on, _, err := reactionsOn(tx, ch.ID, id)
		if err != nil {
			return err
		}
		_, err = read.resolveArt(tx, first, name, hash, on)
		return err
	})
}
