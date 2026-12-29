package client

import (
	"context"
	"database/sql"

	"github.com/marcus/hilltop/internal/meet/proto"
)

// A guest can be let in to only chat: they read, write and enter open chats, and
// bring nobody in. The chat's server holds them to it, in every chat of the
// group. This says so before anything is tried, and keeps to it where the server
// can't see: an agent on their own seat, and whether agents wait for their name.
//
// A profile can have chats on servers that know of this and on ones that don't,
// so what a chat's own server says of itself decides, for each chat.

var (
	errOnlyChat        = fail(proto.ErrOnlyChat, "You can only chat here. To bring someone in, ask another member.")
	errOnlyChatOffline = fail("offline", "Hilltop has to reach the server to say who can only chat. Check your connection and try again.")
)

// onlyChatConfig and a server's address is set while that server knows of it, so
// that an app can tell what to offer without asking.
const onlyChatConfig = "only-chat:"

func (c *Client) learnOnlyChat(server string, h proto.Health) {
	now := ""
	if h.OnlyChat > 0 {
		now = "yes"
	}
	if c.Store.Config(onlyChatConfig+server) == now {
		return
	}
	c.Store.SetConfig(onlyChatConfig+server, now)
	// What an open app offers in its chats there is different from now on.
	c.Store.Update(func(tx *sql.Tx) error {
		_, err := tx.Exec(`UPDATE chats SET changed=changed+1 WHERE server=?`, server)
		return err
	})
}

func onlyChatThere(tx *sql.Tx, server string) bool {
	var said string
	tx.QueryRow(`SELECT value FROM config WHERE key=?`, onlyChatConfig+server).Scan(&said)
	return said != ""
}

// knowsOnlyChat asks a chat's server each time. An older one would leave it out
// of a link without a word, and the guest could do everything.
func (c *Client) knowsOnlyChat(ctx context.Context, server string) error {
	var h proto.Health
	if c.Local || c.call(ctx, "GET", server, "/v1/health", "", nil, &h) != nil {
		return errOnlyChatOffline
	}
	c.learnOnlyChat(server, h)
	if h.OnlyChat == 0 {
		return fail("old_server", "This chat's server can't let someone in to only chat yet. Whoever runs it has to update it.")
	}
	return nil
}

// sendOnlyChat sends a link whose guest can only chat, at once or not at all. It
// never waits in the outbox: an older version that shares the profile, or an
// older server by then, would make an ordinary link of it.
func (c *Client) sendOnlyChat(ctx context.Context, ch *chatRow, id string) error {
	err := c.send(ctx, ch, opLink, id)
	if err == nil {
		return nil
	}
	c.Store.Update(func(tx *sql.Tx) error {
		_, err := tx.Exec(`DELETE FROM links WHERE chat=? AND id=?`, ch.ID, id)
		return err
	})
	switch {
	case err == errOffline:
		return errOnlyChatOffline
	case refusal(err) == proto.ErrOnlyChat:
		return errOnlyChat
	}
	return fail("link_failed", "The link could not be made.")
}

// loadOnlyChat learns from the group's first chat who can only chat, and whether
// this seat may change that.
func (r *roster) loadOnlyChat(tx *sql.Tx) error {
	r.onlyChat = map[string]bool{}
	seats, err := idsOf(tx, `SELECT seat FROM members WHERE chat=? AND only_chat=1`, r.ch.first())
	for _, seat := range seats {
		r.onlyChat[seat] = true
	}
	if err != nil || r.ch.State != Active || !onlyChatThere(tx, r.ch.Server) {
		return err
	}
	tx.QueryRow(`SELECT eldest=seat FROM chats WHERE id=?`, r.ch.first()).Scan(&r.limits)
	return nil
}

// onlyChats says whether this seat can only chat, as last heard.
func (c *Client) onlyChats(ch *chatRow) (yes bool) {
	c.Store.View(func(tx *sql.Tx) error {
		return tx.QueryRow(`SELECT only_chat FROM members WHERE chat=? AND seat=?`, ch.first(), ch.Seat).Scan(&yes)
	})
	return
}

// mayBring refuses a seat that can only chat. Before that it looks again, since
// that may have changed.
func (c *Client) mayBring(ctx context.Context, ch *chatRow) error {
	if c.onlyChats(ch) {
		c.Sync(ctx, ch.first())
		if c.onlyChats(ch) {
			return errOnlyChat
		}
	}
	return nil
}

// hearOnlyChat keeps what a group's first chat says of who can only chat, and
// since when by the server's clock. The others follow it, so an app looks at them
// again too.
func hearOnlyChat(tx *sql.Tx, ch *chatRow, st *proto.StateResponse) error {
	if ch.Group != "" {
		return nil
	}
	changed := false
	for _, s := range st.Seats {
		res, err := tx.Exec(`UPDATE members SET only_chat=?1, only_chat_at=?4 WHERE chat=?2 AND seat=?3 AND (only_chat<>?1 OR only_chat_at<>?4)`, s.OnlyChat, ch.ID, s.ID, s.OnlyChatAt)
		if err != nil {
			return err
		}
		n, _ := res.RowsAffected()
		changed = changed || n > 0
	}
	if !changed {
		return nil
	}
	_, err := tx.Exec(`UPDATE chats SET changed=changed+1 WHERE id=?1 OR grp=?1`, ch.ID)
	return err
}

// OnlyChat says whether someone can only chat, in a chat or in every chat of the
// group it is in. The longest-standing member who can do more says so, and the
// server checks.
func (c *Client) OnlyChat(ctx context.Context, ref, member string, on bool) (*ChatView, error) {
	ch, err := c.group(ref)
	if err != nil {
		return nil, err
	}
	if err := c.knowsOnlyChat(ctx, ch.Server); err != nil {
		return nil, err
	}
	c.Sync(ctx, ch.ID)
	if ch, err = c.active(ch.ID); err != nil {
		return nil, err
	}
	if c.onlyChats(ch) {
		return nil, errOnlyChat
	}
	seat, err := c.seatOf(ch, member)
	if err != nil {
		return nil, err
	}
	if seat == ch.Seat {
		return nil, fail("not_yourself", "That is you. This is for someone else.")
	}
	switch err := c.in(ctx, ch, "PUT", "/seats/"+seat+"/only-chat", proto.PutOnlyChat{On: &on}, nil); {
	case err == errOffline:
		return nil, errOnlyChatOffline
	case refusal(err) == proto.ErrOnlyChat:
		return nil, errOnlyChat
	case refusal(err) == proto.ErrForbidden:
		return nil, fail("forbidden", "Only the longest-standing member who can do more than chat can say this.")
	case err != nil:
		return nil, fail("refused", "The server refused this. Run `members` to see who is here, and try again.")
	}
	return c.chatView(ch.ID, c.Sync(ctx, ch.ID))
}

// giveOnlyChat gives a restored server what was said of who can only chat, on or
// off, with the time the server gave it then. Whether that still counts is for the
// server to say, since another device may have come first, or someone may have
// said something new. The same word with a later time counts too: something older that said
// the opposite may still be on its way from another device.
func (c *Client) giveOnlyChat(ctx context.Context, ch *chatRow, st *proto.StateResponse) error {
	if ch.Group != "" || ch.Eldest != ch.Seat && st.Eldest != ch.Seat {
		return nil
	}
	there := map[string]int64{}
	for _, s := range st.Seats {
		if s.State == "in" && s.ID != ch.Seat {
			there[s.ID] = s.OnlyChatAt
		}
	}
	type word struct {
		seat string
		on   bool
		at   int64
	}
	var words []word
	if err := c.Store.View(func(tx *sql.Tx) error {
		// Lifting it from someone who was here before can make them the one who says
		// this, so that comes last.
		rows, err := tx.Query(`SELECT seat, only_chat, only_chat_at FROM members WHERE chat=? AND only_chat_at>0 ORDER BY only_chat DESC, only_chat_at`, ch.ID)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var w word
			if err := rows.Scan(&w.seat, &w.on, &w.at); err != nil {
				return err
			}
			if at, in := there[w.seat]; in && w.at > at {
				words = append(words, w)
			}
		}
		return rows.Err()
	}); err != nil || len(words) == 0 {
		return err
	}
	if err := c.knowsOnlyChat(ctx, ch.Server); err == errOnlyChatOffline {
		return errOffline
	} else if err != nil {
		return nil // an older server holds nobody to it
	}
	for _, w := range words {
		// A refusal means that someone else says this now.
		if err := c.call(ctx, "PUT", ch.Server, "/v1/chats/"+ch.ID+"/seats/"+w.seat+"/only-chat", c.chatBearer(ch), proto.PutOnlyChat{On: &w.on, At: &w.at}, nil); err == errOffline {
			return err
		}
	}
	return nil
}
