package client

import (
	"bytes"
	"cmp"
	"context"
	"crypto/sha256"
	"database/sql"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"time"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/meet/picture"
	"github.com/marcus/hilltop/internal/meet/proto"
	"github.com/marcus/hilltop/internal/storage"
)

// A member can have a picture in place of their drawn icon. It is a file like
// any other, sealed for one chat, and the seat's card says how to open it. The
// server keeps it as long as the card names it. The drawn icon stays on the card
// too, for whoever can't show the picture.
//
// Everyone keeps one copy for all chats, under its hash:
//
//	<profile>/pictures/<hash>      as it was sent, to give to another chat
//	<profile>/pictures/<hash>.jpg  a fresh copy for apps to draw

// Picture is what a card says about a member's picture.
type Picture struct {
	ID     string `json:"id"`
	Key    []byte `json:"key"`
	Size   int64  `json:"size"`
	SHA256 []byte `json:"sha256"`
}

func (p *Picture) hash() string { return hex.EncodeToString(p.SHA256) }

func (p *Picture) valid() bool {
	return p != nil && proto.ValidID(p.ID, 16) && len(p.Key) == cryptokit.KeySize && len(p.SHA256) == sha256.Size && p.Size > 0 && p.Size <= proto.PictureBytes
}

// The pictures of those at this profile's own seats. file is what the card has,
// and coming is one that has still to be uploaded. dirty means this device chose
// it, or chose to have none, and the server's card doesn't say so yet.
const pictureSchema = `
CREATE TABLE IF NOT EXISTS pictures(chat TEXT NOT NULL, member TEXT NOT NULL COLLATE NOCASE, file TEXT NOT NULL DEFAULT '', coming TEXT NOT NULL DEFAULT '',
  dirty INTEGER NOT NULL DEFAULT 0, PRIMARY KEY(chat, member));
`

type worn struct {
	member       string
	raw          string // file as it is stored
	file, coming *Picture
	dirty        bool
}

// now is what the member looks like on this device, before others can see it.
func (w worn) now() *Picture { return cmp.Or(w.coming, w.file) }

func wornTx(tx *sql.Tx, chat string) (out []worn, err error) {
	rows, err := tx.Query(`SELECT member, file, coming, dirty FROM pictures WHERE chat=? ORDER BY rowid`, chat)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	read := func(s string) *Picture {
		var p Picture
		if s == "" || json.Unmarshal([]byte(s), &p) != nil {
			return nil
		}
		return &p
	}
	for rows.Next() {
		var w worn
		var coming string
		if err := rows.Scan(&w.member, &w.raw, &coming, &w.dirty); err != nil {
			return nil, err
		}
		w.file, w.coming = read(w.raw), read(coming)
		out = append(out, w)
	}
	return out, rows.Err()
}

func wornBy(all []worn, member string) (w worn) {
	for _, x := range all {
		if strings.EqualFold(x.member, member) {
			return x
		}
	}
	return
}

// carryPictures puts the pictures on this seat's card. The card always says who
// has one, even if nobody does. One that says nothing is from an app that
// doesn't know of them.
func carryPictures(tx *sql.Tx, chat string, card *Card) {
	card.Pictures = map[string]*Picture{}
	all, _ := wornTx(tx, chat)
	for _, w := range all {
		if w.file == nil {
			continue
		}
		if w.member == "" && card.Person != "" {
			card.Pictures[""] = w.file
		}
		for _, a := range card.Agents {
			if strings.EqualFold(a, w.member) {
				card.Pictures[a] = w.file
			}
		}
	}
}

// settlePicturesTx takes over what this seat's card on the server says about
// pictures, except where something was chosen here since.
func settlePicturesTx(tx *sql.Tx, ch *chatRow, rc *Card) error {
	mine, err := wornTx(tx, ch.ID)
	if err != nil {
		return err
	}
	if rc.Pictures == nil {
		for _, w := range mine {
			if w.file != nil && ch.CardDirty == 0 {
				// An older app left them out. The rest of what it says holds.
				syncRemoteOwnCardTx(tx, ch.ID, ch.Seat, rc)
				ch.CardDirty++
				return enqueueCardSeat(tx, ch.ID)
			}
		}
		return nil
	}
	members := map[string]*Picture{}
	for _, w := range mine {
		members[strings.ToLower(w.member)] = nil
	}
	for m, p := range rc.Pictures {
		if p.valid() {
			members[strings.ToLower(m)] = p
		}
	}
	changed := false
	for m, p := range members {
		w := wornBy(mine, m)
		if w.dirty {
			// Another of this person's devices may have brought the very same one.
			if p == nil || w.coming == nil || p.ID == w.coming.ID || p.hash() != w.coming.hash() {
				continue
			}
		}
		file := ""
		if p != nil {
			b, _ := json.Marshal(p)
			file = string(b)
		}
		if file == w.raw && w.coming == nil {
			continue
		}
		if _, err := tx.Exec(`INSERT INTO pictures(chat, member, file) VALUES(?,?,?) ON CONFLICT(chat, member) DO UPDATE SET file=excluded.file, coming='', dirty=0`, ch.ID, m, file); err != nil {
			return err
		}
		changed = true
	}
	if changed {
		touch(tx, ch.ID)
	}
	return nil
}

// putOnTx gives a member at this seat a picture that is kept here. chosen is
// false for one that only counts if no other device has said anything.
func putOnTx(tx *sql.Tx, chat, member string, sum []byte, size int64, chosen bool) (changed bool, err error) {
	all, err := wornTx(tx, chat)
	if err != nil {
		return false, err
	}
	if has := wornBy(all, member).now(); has != nil && bytes.Equal(has.SHA256, sum) {
		return false, nil
	}
	b, _ := json.Marshal(Picture{ID: cryptokit.ID(), Key: cryptokit.Random(cryptokit.KeySize), Size: size, SHA256: sum})
	_, err = tx.Exec(`INSERT INTO pictures(chat, member, coming, dirty) VALUES(?,?,?,?) ON CONFLICT(chat, member) DO UPDATE SET coming=excluded.coming, dirty=excluded.dirty`, chat, member, string(b), chosen)
	touch(tx, chat)
	return true, err
}

// takeOffTx goes back to the drawn icon.
func takeOffTx(tx *sql.Tx, chat, member string) (changed bool, err error) {
	res, err := tx.Exec(`UPDATE pictures SET file='', coming='', dirty=1 WHERE chat=? AND member=? AND (file<>'' OR coming<>'')`, chat, member)
	if err != nil {
		return false, err
	}
	n, _ := res.RowsAffected()
	return n > 0, nil
}

func (c *Client) pictureFolder() string { return filepath.Join(c.Store.Dir(), "pictures") }

// heldPicture says how large a picture kept here is, and 0 without one.
func (c *Client) heldPicture(hash string) int64 {
	if !proto.ValidID(hash, sha256.Size) {
		return 0
	}
	st, err := os.Stat(filepath.Join(c.pictureFolder(), hash))
	if err != nil {
		return 0
	}
	return st.Size()
}

// shownPicture is the copy to draw, or empty until there is one.
func (c *Client) shownPicture(p *Picture) string {
	if p == nil || !proto.ValidID(p.hash(), sha256.Size) {
		return ""
	}
	path := filepath.Join(c.pictureFolder(), p.hash()+".jpg")
	if _, err := os.Stat(path); err != nil {
		return ""
	}
	return path
}

func (c *Client) keepPicture(sent []byte) (hash string, err error) {
	shown, err := picture.Square(sent)
	if err != nil {
		return "", err
	}
	sum := sha256.Sum256(sent)
	hash = hex.EncodeToString(sum[:])
	path := filepath.Join(c.pictureFolder(), hash)
	if err := storage.PrivateDir(c.pictureFolder()); err != nil {
		return "", err
	}
	if err := writeWhole(path, sent); err != nil {
		return "", err
	}
	return hash, writeWhole(path+".jpg", shown.Data)
}

// takePicture makes a member's picture of a file: its middle, small, and with
// nothing in it but the pixels.
func (c *Client) takePicture(path string) (hash string, err error) {
	return c.takeSquare(path, picture.Square)
}

func (c *Client) takeSquare(path string, makeCopy func([]byte) (picture.Copy, error)) (hash string, err error) {
	name := FileName(filepath.Base(path), "")
	noFile := fail("no_file", "Hilltop can’t read "+name+".")
	if st, err := os.Stat(path); err != nil || !st.Mode().IsRegular() {
		return "", noFile
	} else if st.Size() > proto.FileBytes {
		return "", fail("too_large", name+" is too large for a picture.")
	}
	b, err := os.ReadFile(path)
	if err != nil {
		return "", noFile
	}
	small, err := makeCopy(b)
	if err != nil {
		return "", fail("no_picture", "Hilltop can’t show "+name+". Choose a JPEG, PNG, WebP or GIF.")
	}
	if hash, err = c.keepPicture(small.Data); err != nil {
		return "", errNoRoomHere
	}
	return hash, nil
}

// SetUsualPicture gives the person a picture in every chat they are in and in
// those they start or join from now on. Choosing a drawn icon takes it off.
func (c *Client) SetUsualPicture(path string) error {
	hash, err := c.takePicture(path)
	if err != nil {
		return err
	}
	return c.everywhere("picture", hash, func(tx *sql.Tx, ch *chatRow) (bool, error) {
		sum, _ := hex.DecodeString(hash)
		return putOnTx(tx, ch.ID, "", sum, c.heldPicture(hash), true)
	})
}

// SetPicture gives a member a picture in one chat, or in every chat of a group
// where they are.
func (c *Client) SetPicture(ctx context.Context, ref, as, path string) (*ChatView, error) {
	if _, _, err := c.find(ref); err != nil {
		return nil, err
	}
	hash, err := c.takePicture(path)
	if err != nil {
		return nil, err
	}
	return c.dress(ctx, ref, as, func(tx *sql.Tx, ch *chatRow, who string) error {
		sum, _ := hex.DecodeString(hash)
		_, err := putOnTx(tx, ch.ID, who, sum, c.heldPicture(hash), true)
		return err
	})
}

// wearUsual gives the person their usual picture in a chat they just came to.
func (c *Client) wearUsual(tx *sql.Tx, chat string) error {
	var hash string
	tx.QueryRow(`SELECT value FROM config WHERE key='picture'`).Scan(&hash)
	size := c.heldPicture(hash)
	if size == 0 {
		return nil // this device hasn't got it yet
	}
	sum, _ := hex.DecodeString(hash)
	_, err := putOnTx(tx, chat, "", sum, size, true)
	return err
}

// wearAsElsewhere gives an agent of this computer the picture it has in another
// chat, when it has the same icon there.
func (c *Client) wearAsElsewhere(tx *sql.Tx, chat, agent, icon, device string) error {
	var raw string
	var p Picture
	if tx.QueryRow(`SELECT CASE WHEN coming<>'' THEN coming ELSE file END FROM pictures p JOIN agents a ON a.chat=p.chat AND a.name=p.member COLLATE NOCASE
		WHERE p.member=?1 AND p.chat<>?2 AND (file<>'' OR coming<>'') AND a.device_id IN ('', ?3) AND (?4='' OR a.icon=?4) ORDER BY p.rowid DESC LIMIT 1`, agent, chat, device, icon).Scan(&raw) != nil || json.Unmarshal([]byte(raw), &p) != nil {
		return nil
	}
	size := c.heldPicture(p.hash())
	if size == 0 {
		return nil
	}
	_, err := putOnTx(tx, chat, agent, p.SHA256, size, true)
	return err
}

// wearFromGroup takes the pictures at this seat along from the group into one
// of its chats.
func (c *Client) wearFromGroup(tx *sql.Tx, ch *chatRow, chosen bool) error {
	all, err := wornTx(tx, ch.Group)
	if err != nil {
		return err
	}
	here := localAgents(tx, ch.ID)
	for _, w := range all {
		p := w.now()
		if p == nil {
			continue
		}
		is := w.member == "" && ch.Person != ""
		for _, a := range here {
			is = is || strings.EqualFold(a, w.member)
		}
		if size := c.heldPicture(p.hash()); is && size > 0 {
			if _, err := putOnTx(tx, ch.ID, w.member, p.SHA256, size, chosen); err != nil {
				return err
			}
		}
	}
	return nil
}

// sendPictures uploads what a chat has yet to get and reports whether its card
// has something new to say. One the server has no room or no way for waits, and
// holds nothing up.
func (c *Client) sendPictures(ctx context.Context, ch *chatRow) (any bool, err error) {
	var all []worn
	if err := c.Store.View(func(tx *sql.Tx) (err error) { all, err = wornTx(tx, ch.ID); return }); err != nil {
		return false, err
	}
	for _, w := range all {
		if w.coming == nil {
			continue
		}
		if h, err := c.health(ctx, ch.Server); err != nil {
			return any, err
		} else if h.Pictures == 0 {
			return any, nil
		}
		p := w.coming
		plain, err := os.ReadFile(filepath.Join(c.pictureFolder(), p.hash()))
		done := `UPDATE pictures SET file=coming, coming='', dirty=1 WHERE chat=? AND member=? AND json_extract(NULLIF(coming,''), '$.id')=?`
		if err != nil {
			done = `UPDATE pictures SET coming='' WHERE chat=? AND member=? AND json_extract(NULLIF(coming,''), '$.id')=?`
		} else if err := c.uploadPicture(ctx, ch, p, plain); err != nil {
			switch refusal(err) {
			case proto.ErrLimited, proto.ErrFilesFull, proto.ErrChatFilesFull, proto.ErrTooLarge, proto.ErrBadRequest, proto.ErrConflict, proto.ErrForbidden, proto.ErrFileGone:
				continue
			}
			return any, err
		}
		if err := c.Store.Update(func(tx *sql.Tx) error { _, err := tx.Exec(done, ch.ID, w.member, p.ID); return err }); err != nil {
			return any, err
		}
		any = true
	}
	return any, nil
}

func (c *Client) uploadPicture(ctx context.Context, ch *chatRow, p *Picture, plain []byte) error {
	var at proto.FileProgress
	if err := c.in(ctx, ch, "POST", "/files", proto.BeginFile{ID: p.ID, Size: p.Size}, &at); err != nil {
		return err
	}
	if at.Next > 0 {
		return nil // it is one piece, and the server has it
	}
	sealed, err := proto.SealPiece(p.Key, ch.ID, p.ID, 0, p.Size, plain)
	if err != nil {
		return err
	}
	_, err = c.piece(ctx, ch, "PUT", "/files/"+p.ID, 0, sealed, func(int64) {})
	return err
}

// pictureAgain is for when the server turns out not to have what the card names,
// after a restore. What is kept here goes up again. The rest is someone else's
// to send.
func (c *Client) pictureAgain(tx *sql.Tx, chat string, drop bool) error {
	all, err := wornTx(tx, chat)
	if err != nil {
		return err
	}
	for _, w := range all {
		if w.file == nil || w.coming != nil {
			continue
		}
		q := `UPDATE pictures SET coming=file, dirty=1 WHERE chat=? AND member=?`
		if c.heldPicture(w.file.hash()) == 0 {
			if !drop {
				continue
			}
			q = `UPDATE pictures SET file='' WHERE chat=? AND member=?`
		} else if drop {
			q = `UPDATE pictures SET coming=file, file='', dirty=1 WHERE chat=? AND member=?`
		}
		if _, err := tx.Exec(q, chat, w.member); err != nil {
			return err
		}
	}
	return nil
}

// wanted is a picture on someone's card, or a group's, that isn't here yet.
type wanted struct {
	chat *chatRow
	p    *Picture
}

// wantedPictures lists them once each, for one chat or all.
func (c *Client) wantedPictures(only string) (out []wanted) {
	chats, _ := c.Store.Chats()
	byID, seen := map[string]*chatRow{}, map[string]bool{}
	for _, ch := range chats {
		if ch.State == Active && (only == "" || ch.ID == only) {
			byID[ch.ID] = ch
		}
	}
	c.eachPicture(`AND state='in'`, func(chat string, p *Picture) {
		if ch := byID[chat]; ch != nil && !seen[p.hash()] && c.shownPicture(p) == "" {
			seen[p.hash()] = true
			out = append(out, wanted{ch, p})
		}
	})
	return
}

func (c *Client) eachPicture(where string, do func(chat string, p *Picture)) error {
	return c.Store.View(func(tx *sql.Tx) error {
		icons, err := tx.Query(`SELECT chat, said FROM group_icons WHERE instr(said, '"sha256"')>0`)
		if err != nil {
			return err
		}
		defer icons.Close()
		for icons.Next() {
			var chat, raw string
			var icon groupIcon
			if err := icons.Scan(&chat, &raw); err != nil {
				return err
			}
			if json.Unmarshal([]byte(raw), &icon); icon.Picture.valid() {
				do(chat, icon.Picture)
			}
		}
		if err := icons.Err(); err != nil {
			return err
		}
		rows, err := tx.Query(`SELECT chat, card FROM members WHERE instr(card, '"sha256"')>0 ` + where)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var chat, raw string
			var card Card
			if err := rows.Scan(&chat, &raw); err != nil {
				return err
			}
			json.Unmarshal([]byte(raw), &card)
			for _, p := range card.Pictures {
				if p.valid() {
					do(chat, p)
				}
			}
		}
		return rows.Err()
	})
}

// fetchPicture brings one here, and tells apps to look at every chat it is in.
func (c *Client) fetchPicture(ctx context.Context, w wanted) error {
	sealed, err := c.piece(ctx, w.chat, "GET", "/files/"+w.p.ID, 0, nil, func(int64) {})
	if err != nil {
		return err
	}
	plain, err := proto.OpenPiece(w.p.Key, w.chat.ID, w.p.ID, 0, w.p.Size, sealed)
	if err != nil {
		return errDamaged
	}
	if sum := sha256.Sum256(plain); !bytes.Equal(sum[:], w.p.SHA256) {
		return errDamaged
	}
	if _, err := c.keepPicture(plain); err != nil {
		return err
	}
	return c.Store.Update(func(tx *sql.Tx) error {
		_, err := tx.Exec(`UPDATE chats SET changed=changed+1 WHERE id IN (SELECT chat FROM members WHERE instr(card, ?1)>0 UNION SELECT chat FROM group_icons WHERE instr(said, ?1)>0)`, base64.StdEncoding.EncodeToString(w.p.SHA256))
		return err
	})
}

// FetchPictures brings the members' pictures of a chat here, for a command that
// shows them where no app listens. What can't be had now is left out.
func (c *Client) FetchPictures(ctx context.Context, ref string) {
	ch, err := c.Find(ref)
	if err != nil || c.Local {
		return
	}
	for _, w := range c.wantedPictures(ch.ID) {
		if c.fetchPicture(ctx, w) == errOffline {
			return
		}
	}
}

// dropPictures deletes the copies that nobody here has any more.
func (c *Client) dropPictures() {
	found, _ := os.ReadDir(c.pictureFolder())
	if len(found) == 0 {
		return
	}
	needed := map[string]bool{c.Store.Config("picture"): true}
	if c.eachPicture("", func(_ string, p *Picture) { needed[p.hash()] = true }) != nil ||
		c.Store.View(func(tx *sql.Tx) error {
			art, err := idsOf(tx, `SELECT hash FROM group_art`)
			if err != nil {
				return err
			}
			for _, hash := range art {
				needed[hash] = true
			}
			coming, err := idsOf(tx, `SELECT coming FROM group_icons WHERE coming<>''`)
			if err != nil {
				return err
			}
			for _, raw := range coming {
				var icon groupIcon
				if json.Unmarshal([]byte(raw), &icon); icon.Picture != nil {
					needed[icon.Picture.hash()] = true
				}
			}
			chats, err := idsOf(tx, `SELECT DISTINCT chat FROM pictures`)
			for _, id := range chats {
				var all []worn
				if all, err = wornTx(tx, id); err != nil {
					return err
				}
				for _, w := range all {
					for _, p := range []*Picture{w.file, w.coming} {
						if p != nil {
							needed[p.hash()] = true
						}
					}
				}
			}
			return err
		}) != nil {
		return
	}
	for _, f := range found {
		// One that was just made may not be on any card yet.
		if st, err := f.Info(); err == nil && time.Since(st.ModTime()) > time.Hour && !needed[strings.TrimSuffix(f.Name(), ".jpg")] {
			os.Remove(filepath.Join(c.pictureFolder(), f.Name()))
		}
	}
}
