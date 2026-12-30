package client

import (
	"context"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"os"
	"path/filepath"
	"slices"
	"strings"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/meet/proto"
)

// A group can have a picture in place of its letters, or its letters on another
// color. Anyone in it may choose, and the last choice holds. It belongs to the
// group's first chat, so a chat by itself has one too. The picture is a file like
// a member's, and kept here in the same place.

// TileColors are what a group's letters can stand on. An app draws them, and
// picks one by the group's ID until someone chooses.
var TileColors = []string{"orange", "purple", "teal", "blue", "pink", "brown", "green", "indigo"}

// groupIcon is what the group's note on the server says, sealed. With neither it
// is the letters on their usual color. The color is under a picture, too.
type groupIcon struct {
	Picture *Picture `json:"picture,omitempty"`
	Color   string   `json:"color,omitempty"`
}

func (g groupIcon) same(as groupIcon) bool {
	hash := func(p *Picture) string {
		if p == nil {
			return ""
		}
		return p.hash()
	}
	return g.Color == as.Color && hash(g.Picture) == hash(as.Picture)
}

// IconView is a group's icon as front ends show it.
type IconView struct {
	Color string `json:"color,omitempty"` // one of TileColors, or its usual one
	// Picture is where the one in place of the letters is on this computer. It is
	// empty while that is on its way.
	Picture *string `json:"picture,omitempty"`
}

// said is what the server has, and at is when that was chosen. coming is what it
// has yet to get. chosen means someone here chose that. Otherwise it is only
// given back after a restore, which again asks about. rev is how far the chat's
// state was read for this, since an older version on this profile reads it too
// and leaves the icon out.
const iconSchema = `
CREATE TABLE IF NOT EXISTS group_icons(chat TEXT PRIMARY KEY, rev INTEGER NOT NULL DEFAULT -1, at INTEGER NOT NULL DEFAULT 0, said TEXT NOT NULL DEFAULT '{}',
  coming TEXT NOT NULL DEFAULT '', chosen INTEGER NOT NULL DEFAULT 0, again INTEGER NOT NULL DEFAULT 0);
`

type iconRow struct {
	rev, at       int64
	said          groupIcon
	coming        *groupIcon
	raw           string // coming as it is stored
	chosen, again bool
}

// now is what the group looks like on this device, before others can see it.
func (r iconRow) now() groupIcon {
	if r.coming != nil {
		return *r.coming
	}
	return r.said
}

func iconTx(tx *sql.Tx, chat string) iconRow {
	r := iconRow{rev: -1}
	var said string
	if tx.QueryRow(`SELECT rev, at, said, coming, chosen, again FROM group_icons WHERE chat=?`, chat).Scan(&r.rev, &r.at, &said, &r.raw, &r.chosen, &r.again) != nil {
		return r
	}
	json.Unmarshal([]byte(said), &r.said)
	if r.raw != "" {
		r.coming = &groupIcon{}
		json.Unmarshal([]byte(r.raw), r.coming)
	}
	return r
}

func (r iconRow) save(tx *sql.Tx, chat string) error {
	said, _ := json.Marshal(r.said)
	coming := ""
	if r.coming != nil {
		b, _ := json.Marshal(r.coming)
		coming = string(b)
	}
	_, err := tx.Exec(`INSERT OR REPLACE INTO group_icons(chat, rev, at, said, coming, chosen, again) VALUES(?,?,?,?,?,?,?)`, chat, r.rev, r.at, string(said), coming, r.chosen, r.again)
	return err
}

// iconBehindSQL is true for a chat whose icon has yet to go out or be looked at.
const iconBehindSQL = `(grp='' AND NOT EXISTS(SELECT 1 FROM group_icons i WHERE i.chat=chats.id AND i.rev>=chats.rev AND i.coming=''))`

func (c *Client) iconView(tx *sql.Tx, chat string) *IconView {
	now := iconTx(tx, chat).now()
	if now.Picture == nil && now.Color == "" {
		return nil
	}
	v := &IconView{Color: now.Color}
	if now.Picture != nil {
		at := c.shownPicture(now.Picture)
		v.Picture = &at
	}
	return v
}

// SetGroupPicture gives a group a picture in place of its letters.
func (c *Client) SetGroupPicture(ctx context.Context, ref, as, path string) (*ChatView, error) {
	if _, err := c.group(ref); err != nil {
		return nil, err
	}
	hash, err := c.takePicture(path)
	if err != nil {
		return nil, err
	}
	sum, _ := hex.DecodeString(hash)
	return c.chooseIcon(ctx, ref, as, func(now groupIcon) groupIcon {
		return groupIcon{Color: now.Color, Picture: &Picture{Size: c.heldPicture(hash), SHA256: sum}}
	})
}

// SetGroupColor goes back to a group's letters, on one of TileColors or, with an
// empty color, on their usual one.
func (c *Client) SetGroupColor(ctx context.Context, ref, as, color string) (*ChatView, error) {
	if color = strings.ToLower(color); color != "" && !slices.Contains(TileColors, color) {
		return nil, fail("bad_color", "Choose one of these colors: "+strings.Join(TileColors, ", ")+".")
	}
	return c.chooseIcon(ctx, ref, as, func(groupIcon) groupIcon { return groupIcon{Color: color} })
}

func (c *Client) chooseIcon(ctx context.Context, ref, as string, choose func(now groupIcon) groupIcon) (*ChatView, error) {
	first, err := c.group(ref)
	if err != nil {
		return nil, err
	}
	if err := c.Store.Update(func(tx *sql.Tx) error {
		if _, err := actor(tx, first, as); err != nil {
			return err
		}
		r := iconTx(tx, first.ID)
		next := choose(r.now())
		if next.same(r.now()) && (r.coming == nil || r.chosen) {
			return nil
		}
		r.send(next)
		r.chosen = true
		touch(tx, first.ID)
		return r.save(tx, first.ID)
	}); err != nil {
		return nil, err
	}
	return c.chatView(first.ID, c.Sync(ctx, first.ID))
}

// send makes g the one to go out, with a file of its own.
func (r *iconRow) send(g groupIcon) {
	if g.Picture != nil {
		g.Picture = &Picture{ID: cryptokit.ID(), Key: cryptokit.Random(cryptokit.KeySize), Size: g.Picture.Size, SHA256: g.Picture.SHA256}
	}
	r.coming = &g
}

// hearIcon takes over what the server says of the group's icon. rev is how far
// this profile knew the chat until now.
func (c *Client) hearIcon(tx *sql.Tx, ch *chatRow, st *proto.StateResponse, rev int64) error {
	r := iconTx(tx, ch.ID)
	if ch.Group != "" || st.Rev < rev || st.Rev <= r.rev && !r.again {
		return nil
	}
	var on groupIcon
	var at int64
	gone := false
	if i := st.Icon; i != nil {
		at, gone = i.At, i.Gone
		if b, err := proto.Open(ch.Key, i.Note, proto.ForIcon, ch.ID, i.By, ""); err == nil {
			json.Unmarshal(b, &on)
		}
		if !on.Picture.valid() {
			on.Picture = nil
		}
	}
	r.rev = st.Rev
	if at < r.at && !r.again {
		return r.save(tx, ch.ID) // asked before the last choice got there
	}
	held := func(g groupIcon) bool { return g.Picture == nil || c.heldPicture(g.Picture.hash()) > 0 }
	was := r.now()
	// A restored server may have an older icon, or not the file. Whoever knows
	// better says so, and the first of them is enough.
	var better *groupIcon
	if r.again && at < r.at && held(r.said) {
		better = &r.said
	} else if gone && on.Picture != nil && held(on) {
		better = &on
	}
	if !r.chosen {
		if better == nil {
			r.coming = nil
		} else if r.coming == nil || !r.coming.same(*better) {
			r.send(*better)
		}
	}
	r.said, r.at, r.again = on, at, false
	if !r.now().same(was) {
		touch(tx, ch.ID)
	}
	return r.save(tx, ch.ID)
}

// sendIcon gives the server an icon that was chosen here. One it has no room or
// no way for waits, and holds nothing up.
func (c *Client) sendIcon(ctx context.Context, ch *chatRow) error {
	if ch.Group != "" {
		return nil
	}
	for range 2 {
		var r iconRow
		if err := c.Store.View(func(tx *sql.Tx) error { r = iconTx(tx, ch.ID); return nil }); err != nil || r.coming == nil {
			return err
		}
		if h, err := c.health(ctx, ch.Server); err != nil {
			return err
		} else if h.Icons == 0 {
			return nil
		}
		var res proto.PutIconResponse
		err := func() error {
			var req proto.PutIcon
			if p := r.coming.Picture; p != nil {
				plain, err := os.ReadFile(filepath.Join(c.pictureFolder(), p.hash()))
				if err != nil {
					return &proto.Error{Code: proto.ErrStale} // nothing to send any more
				}
				if err := c.uploadPicture(ctx, ch, p, plain); err != nil {
					return err
				}
				req.File = p.ID
			}
			if !r.chosen {
				req.On = &r.at
			}
			var err error
			if req.Note, err = c.seal(ch, proto.ForIcon, "", []byte(r.raw)); err != nil {
				return err
			}
			return c.in(ctx, ch, "PUT", "/icon", req, &res)
		}()
		// Someone may have chosen another one here meanwhile, which goes next.
		after := func(do func(now *iconRow)) error {
			return c.Store.Update(func(tx *sql.Tx) error {
				now := iconTx(tx, ch.ID)
				if now.raw != r.raw {
					return nil
				}
				do(&now)
				touch(tx, ch.ID)
				return now.save(tx, ch.ID)
			})
		}
		switch refusal(err) {
		case "":
			if err != nil {
				return err
			}
			return after(func(now *iconRow) {
				now.said, now.at, now.coming, now.chosen = *r.coming, max(now.at, res.At), nil, false
			})
		case proto.ErrStale:
			return after(func(now *iconRow) { now.coming, now.chosen, now.rev = nil, false, -1 })
		case proto.ErrFileGone:
			if err := after(func(now *iconRow) { now.send(*now.coming) }); err != nil {
				return err
			}
		case proto.ErrLimited, proto.ErrFilesFull, proto.ErrChatFilesFull, proto.ErrTooLarge, proto.ErrBadRequest, proto.ErrConflict, proto.ErrForbidden:
			return nil
		default:
			return err
		}
	}
	return nil
}
