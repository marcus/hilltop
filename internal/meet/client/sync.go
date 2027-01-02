package client

import (
	"bytes"
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"slices"
	"strconv"
	"strings"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/meet/proto"
)

// errOffline means the server could not be reached. Nothing is lost: what
// was waiting still waits.
var errOffline = errors.New("offline")

func (c *Client) epoch(server string) string {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.epochs[server]
}

// call makes one request. A refusal comes back as *proto.Error, an
// unreachable server as errOffline.
func (c *Client) call(ctx context.Context, method, server, path, credential string, in, out any) error {
	return c.callAt(ctx, "", method, server, path, credential, in, out)
}

// in makes a request about a chat, naming the epoch the chat was last in
// step with. A restored server refuses it, untouched, so that recovery
// always comes before anything new.
func (c *Client) in(ctx context.Context, ch *chatRow, method, path string, in, out any) error {
	return c.callAt(ctx, ch.Epoch, method, ch.Server, "/v1/chats/"+ch.ID+path, c.chatBearer(ch), in, out)
}

func (c *Client) callAt(ctx context.Context, epoch, method, server, path, credential string, in, out any) error {
	return c.callRaw(ctx, epoch, method, server, path, credential, in, out, true)
}

func (c *Client) callRaw(ctx context.Context, epoch, method, server, path, credential string, in, out any, wipeOnRemoved bool) error {
	var body io.Reader
	if in != nil {
		b, err := json.Marshal(in)
		if err != nil {
			return err
		}
		body = bytes.NewReader(b)
	}
	req, err := http.NewRequestWithContext(ctx, method, server+path, body)
	if err != nil {
		return errOffline
	}
	if in != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	if credential != "" {
		req.Header.Set("Authorization", "Bearer "+credential)
	}
	if epoch != "" {
		req.Header.Set(proto.EpochHeader, epoch)
	}
	res, err := c.HTTP.Do(req)
	if err != nil {
		return errOffline
	}
	defer res.Body.Close()
	b, err := io.ReadAll(io.LimitReader(res.Body, 64<<20))
	if err != nil {
		return errOffline
	}
	if e := res.Header.Get(proto.EpochHeader); e != "" {
		c.mu.Lock()
		c.epochs[server] = e
		c.mu.Unlock()
	}
	if res.StatusCode != 200 {
		var pe proto.Error
		json.Unmarshal(b, &pe)
		// What a server says about its email is an answer, though it is the one at fault.
		aboutEmail := pe.Code == proto.ErrEmailUnavailable || pe.Code == proto.ErrEmailFailed
		if pe.Code == "" || res.StatusCode >= 500 && !aboutEmail {
			return errOffline // a proxy or a failing server, not an answer
		}
		if wipeOnRemoved && pe.Code == proto.ErrDeviceRemoved && c.isCurrentDeviceBearer(server, credential) {
			_ = c.wipeLocal(nil)
		}
		return &pe
	}
	if out != nil && json.Unmarshal(b, out) != nil {
		return errOffline
	}
	return nil
}

func refusal(err error) string {
	var pe *proto.Error
	if errors.As(err, &pe) {
		return pe.Code
	}
	return ""
}

// Sync sends what is waiting and fetches what is new, for one chat or, with
// an empty ID, all of them. It reports whether a server could not be reached.
func (c *Client) Sync(ctx context.Context, chat string) (offline bool) {
	if c.Local {
		return false
	}
	c.flushPendingRevocations(ctx)
	if acc := c.loadAccount(); acc != nil {
		c.mergeSeats(ctx)
		if _, err := c.SyncVault(ctx); err == errOffline {
			offline = true
		} else if refusal(err) == proto.ErrDeviceRemoved {
			return false
		}
		c.Store.Update(seatPersonTx)
		c.claimUnclaimedChats(ctx)
		if _, err := c.rotatePendingCredentials(ctx); refusal(err) == proto.ErrDeviceRemoved {
			return false
		}
	}
	chats, err := c.Store.Chats()
	if err != nil {
		return true
	}
	down := map[string]bool{}
	for _, ch := range chats {
		if (chat != "" && ch.ID != chat) || down[ch.Server] {
			offline = offline || down[ch.Server]
			continue
		}
		if c.syncChat(ctx, ch.ID, -1) == errOffline {
			down[ch.Server], offline = true, true
		}
	}
	// Words first. Then files that were left waiting, since no listener may be
	// running to send them. Cut short, they go on from there next time.
	for _, ch := range chats {
		if (chat == "" || ch.ID == chat) && !down[ch.Server] && c.carryOn(ctx, ch.ID) {
			c.syncChat(ctx, ch.ID, -1)
		}
	}
	// Starting, joining, signing in and choosing what notifies you all end here.
	c.reconcilePush(ctx, chat, func(server string) bool { return !down[server] })
	return
}

// end records that this seat's place is over and drops what was waiting.
func (c *Client) end(chat, state string) error {
	return c.Store.Update(func(tx *sql.Tx) error { return endTx(tx, chat, state) })
}

// endTx is end, and with a group's first chat the others end too.
func endTx(tx *sql.Tx, chat, state string) error {
	ids, err := idsOf(tx, `SELECT id FROM chats WHERE id=?1 OR (grp=?1 AND state IN ('active','leaving'))`, chat)
	if err != nil {
		return err
	}
	tx.Exec(`UPDATE chats SET group_rev=? WHERE id=? AND `+firstSQL, overAsGroup, chat) // before nothing shows that it was one
	tx.Exec(`DELETE FROM around WHERE grp=?`, chat)
	tx.Exec(`UPDATE chats SET changed=changed+1 WHERE id=(SELECT grp FROM chats WHERE id=?)`, chat)
	for _, id := range ids {
		tx.Exec(`DELETE FROM outbox WHERE chat=?`, id)
		tx.Exec(`DELETE FROM uploads WHERE chat=?`, id)
		if _, err := tx.Exec(dropReactions, id); err != nil {
			return err
		}
		tx.Exec(`UPDATE links SET state='revoked', secret=NULL WHERE chat=? AND state='open'`, id)
		if _, err := tx.Exec(`UPDATE chats SET state=?, push_sent='', changed=changed+1 WHERE id=?`, state, id); err != nil {
			return err
		}
	}
	return nil
}

// refused handles a chat-level refusal and reports whether it was one.
func (c *Client) refused(ctx context.Context, ch *chatRow, err error) bool {
	switch refusal(err) {
	case proto.ErrDeviceRemoved:
		// callRaw already wiped local state when the current device token was used.
		return true
	case proto.ErrRemoved:
		c.end(ch.ID, Removed)
		c.markVaultDirty(func(a *AccountState, ts int64) {
			m := a.ChatMeta[ch.ID]
			m.UpdatedAt = ts
			a.ChatMeta[ch.ID] = m
		})
	case proto.ErrLeft:
		c.end(ch.ID, LeftIt)
		c.markVaultDirty(func(a *AccountState, ts int64) {
			m := a.ChatMeta[ch.ID]
			m.UpdatedAt = ts
			a.ChatMeta[ch.ID] = m
		})
	case proto.ErrNotFound:
		switch {
		case ch.State == Leaving:
			c.end(ch.ID, LeftIt)
		case ch.Epoch != "" && ch.Epoch != c.epoch(ch.Server):
			c.end(ch.ID, Lost)
		case c.changingKeys(ctx, ch):
			return false
		default:
			c.end(ch.ID, Gone)
		}
	default:
		return false
	}
	return true
}

// changingKeys says whether a chat only looked ended. While an account takes
// over a chat's seat, the server refuses the chat's own key or the account's,
// whichever it is too late or too early for. The chat's own is asked about
// first, so that a change in between can't hide both.
func (c *Client) changingKeys(ctx context.Context, ch *chatRow) bool {
	acc := c.loadAccount()
	if acc == nil || acc.HomeServer != ch.Server || ch.Seat == "" {
		return false
	}
	for _, key := range []string{ch.Credential, bearerFor(&AccountState{HomeServer: acc.HomeServer, DeviceToken: acc.DeviceToken}, ch)} {
		if key == "" {
			continue
		}
		if at := c.probeSeat(ctx, ch.Server, ch.ID, ch.Seat, key); at.alive || !at.reached {
			return true
		}
	}
	return false
}

// syncChat brings one chat up to date. rev is the server's revision when a
// stream has just reported it, or -1.
func (c *Client) syncChat(ctx context.Context, id string, rev int64) (err error) {
	for range 3 {
		if err = c.syncOnce(ctx, id, rev); refusal(err) != proto.ErrRestored {
			break
		}
	}
	if refusal(err) == proto.ErrDeviceRemoved {
		return err
	}
	if refusal(err) != "" {
		return errOffline // a refusal nothing here knows how to act on
	}
	return err
}

func (c *Client) syncOnce(ctx context.Context, id string, rev int64) error {
	ch, err := c.Store.Chat(id)
	if err != nil || (ch.State != Active && ch.State != Leaving) {
		return err
	}
	if c.epoch(ch.Server) == "" {
		if _, err := c.pushesTo(ctx, ch.Server); err != nil {
			return err
		}
	}
	starting := func(id string) (yes bool) {
		c.Store.View(func(tx *sql.Tx) error {
			return tx.QueryRow(`SELECT EXISTS(SELECT 1 FROM outbox WHERE chat=? AND op=?)`, id, opCreate).Scan(&yes)
		})
		return
	}
	// The group itself comes before the chats in it, and so does what a restored
	// server forgot of it.
	if ch.Group != "" {
		if first, err := c.Store.Chat(ch.Group); err == nil && (first.Epoch != c.epoch(ch.Server) || starting(first.ID) || c.hasPendingArt(first.ID)) {
			if err := c.syncChat(ctx, first.ID, -1); err != nil {
				return err
			}
			if ch, err = c.Store.Chat(id); err != nil || (ch.State != Active && ch.State != Leaving) {
				return err
			}
		}
	}
	recovering, base := false, int64(0)
	if now := c.epoch(ch.Server); ch.Epoch == "" || starting(id) {
		ch.Epoch = now
		c.Store.Update(func(tx *sql.Tx) error { _, err := tx.Exec(`UPDATE chats SET epoch=? WHERE id=?`, now, id); return err })
	} else if ch.Epoch != now {
		// The server was restored from a snapshot. Give back what it forgot
		// before sending anything new, so the order still makes sense.
		if base, err = c.recover(ctx, ch); err != nil {
			if c.refused(ctx, ch, err) {
				return nil
			}
			return err
		}
		recovering = true
		if ch, err = c.Store.Chat(id); err != nil {
			return err
		}
	}
	if err := c.flush(ctx, id); err != nil {
		return err
	}
	if ch, err = c.Store.Chat(id); err != nil || ch.State != Active {
		return err
	}
	news := false
	for {
		var res proto.LogResponse
		if err := c.in(ctx, ch, "GET", "/log?after="+strconv.FormatInt(ch.Cursor, 10), nil, &res); err != nil {
			if refusal(err) == proto.ErrDeviceRemoved {
				return err
			}
			if c.refusedThirdPartyRotated(ctx, ch, err) {
				return errOffline
			}
			if c.refused(ctx, ch, err) {
				return nil
			}
			return err
		}
		if len(res.Entries) == 0 {
			break
		}
		if err := c.apply(ch, res.Entries); err != nil {
			return err
		}
		news = true
		ch.Cursor = res.Entries[len(res.Entries)-1].Pos
		rev = -1 // entries may be joins or leavings
		if ch.Cursor >= res.Head {
			break
		}
	}
	if recovering {
		c.settle(ch, base)
	}
	if ch, err = c.Store.Chat(id); err != nil || ch.State != Active {
		return err
	}
	if sent, err := c.sendArt(ctx, ch); err != nil {
		return err
	} else if sent {
		rev = -1
	}
	looked := true
	state := "/state"
	if ch.Group == "" {
		if err := c.Store.View(func(tx *sql.Tx) error {
			var pos int64
			if err := tx.QueryRow(`SELECT COALESCE(MAX(pos),0) FROM group_art WHERE chat=? AND id<>''`, ch.ID).Scan(&pos); err != nil {
				return err
			}
			state += "?art=" + strconv.FormatInt(pos, 10)
			return tx.QueryRow(`SELECT NOT (`+iconBehindSQL+` OR `+artBehindSQL+`) FROM chats WHERE id=?`, ch.ID).Scan(&looked)
		}); err != nil {
			return err
		}
	}
	if rev < 0 || rev != ch.Rev || !looked || (ch.Person == "" && c.loadAccount() != nil) {
		var st proto.StateResponse
		if err := c.in(ctx, ch, "GET", state, nil, &st); err != nil {
			if refusal(err) == proto.ErrDeviceRemoved {
				return err
			}
			if c.refusedThirdPartyRotated(ctx, ch, err) {
				return errOffline
			}
			if c.refused(ctx, ch, err) {
				return nil
			}
			return err
		}
		if ch.Group != "" && !st.In {
			return c.end(ch.ID, notIn(ch, &st))
		}
		if err := c.applyState(ch, &st); err != nil {
			return err
		}
		known := ch.Rev >= 0 || recovering
		news = true
		if ch, err = c.Store.Chat(id); err != nil {
			return err
		}
		if ch.Group == "" && st.Chats != ch.GroupRev {
			if err := c.syncGroup(ctx, id, known); err != nil {
				return err
			}
		}
	}
	if news {
		if err := c.passPauseOn(ch); err != nil {
			return err
		}
		if err := c.answerAdded(ctx, ch); err != nil {
			return err
		}
		if err := c.keepAgents(ctx, ch); err != nil {
			return err
		}
	}
	// A picture that a server had no room or no way for may go now.
	if any, err := c.sendPictures(ctx, ch); err != nil {
		return err
	} else if any {
		if err := c.Store.Update(func(tx *sql.Tx) error { return enqueueCardSeat(tx, id) }); err != nil {
			return err
		}
	}
	if err := c.sendIcon(ctx, ch); err != nil {
		return err
	}
	// What arrived can call for an answer, such as passing on a pause or
	// moving a replying sign past a message that just landed.
	return c.flush(ctx, id)
}

// open decrypts one post. An entry that fails is kept as "unverified" so
// positions stay whole, and shown as such.
func openBody(ch *chatRow, e proto.Entry) (Body, string) {
	var b Body
	if e.Body == nil {
		// It was deleted, and what did that follows. It matters now only where
		// someone answered it, which is a thread of its own.
		b.Thread = e.ID
		return b, deletedKind
	}
	plain, err := proto.Open(ch.Key, *e.Body, proto.ForEntry, ch.ID, e.Seat, e.ID)
	if err != nil || json.Unmarshal(plain, &b) != nil {
		return Body{}, "unverified"
	}
	if slices.Contains(kinds, b.Kind) {
		return b, b.Kind
	}
	return Body{Kind: b.Kind}, "unknown"
}

// apply stores a page of the log and moves the cursor, in one transaction.
func (c *Client) apply(ch *chatRow, entries []proto.Entry) error {
	type row struct {
		e          proto.Entry
		kind, body string
		b          Body
		wire       []byte
	}
	rows := make([]row, 0, len(entries))
	for _, e := range entries {
		r := row{e: e, kind: e.Kind}
		if e.Kind == proto.Post {
			r.b, r.kind = openBody(ch, e)
			plain, _ := json.Marshal(r.b)
			r.body = string(plain)
		} else if !ch.vouched(e) {
			r.kind = "unverified"
		}
		r.wire, _ = json.Marshal(e)
		rows = append(rows, r)
	}
	var files []Attachment
	err := c.Store.Update(func(tx *sql.Tx) (err error) {
		var cursor int64
		if err := tx.QueryRow(`SELECT cursor FROM chats WHERE id=?`, ch.ID).Scan(&cursor); err != nil {
			return err
		}
		for _, r := range rows {
			if r.e.Pos <= cursor {
				continue // another process got here first
			}
			if r.kind == "unverified" && r.e.After != "" && r.e.Kind != proto.Post && onlyAgentsIn(tx, ch, r.e.Seat) {
				r.kind = r.e.Kind // it left with its human, who signed
			}
			if _, err := tx.Exec(`INSERT INTO entries(chat, id, pos, kind, seat, agent, by, at, thread, reply_to, also, body, wire) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)
				ON CONFLICT(chat, id) DO UPDATE SET pos=excluded.pos, at=excluded.at, wire=excluded.wire, kind=excluded.kind, failed=''`,
				ch.ID, r.e.ID, r.e.Pos, r.kind, r.e.Seat, r.b.Agent, r.e.By, r.e.At, r.b.Thread, r.b.ReplyTo, r.b.AlsoToChat, r.body, string(r.wire)); err != nil {
				return err
			}
			if r.kind == "title" && r.b.Title != "" {
				tx.Exec(`UPDATE chats SET title=? WHERE id=?`, r.b.Title, ch.ID)
				c.markVaultDirtyTx(tx, func(a *AccountState, ts int64) {
					m := a.ChatMeta[ch.ID]
					m.UpdatedAt = ts
					a.ChatMeta[ch.ID] = m
				})
			}
			cursor = r.e.Pos
		}
		if err := c.deleteLate(tx, ch); err != nil {
			return err
		}
		if files, err = takeDeleted(tx, ch.ID); err != nil {
			return err
		}
		if _, err := tx.Exec(`UPDATE chats SET cursor=?, changed=changed+1 WHERE id=?`, cursor, ch.ID); err != nil {
			return err
		}
		return c.passBehind(tx, ch)
	})
	if err == nil {
		c.dropFiles(ch.ID, files)
	}
	return err
}

func (c *Client) applyState(ch *chatRow, st *proto.StateResponse) error {
	type seat struct {
		proto.Seat
		card, marker string
	}
	seats := make([]seat, 0, len(st.Seats))
	for _, s := range st.Seats {
		x := seat{Seat: s}
		if s.Card != nil {
			if b, err := proto.Open(ch.Key, *s.Card, proto.ForCard, ch.ID, s.ID, ""); err == nil {
				x.card = string(b)
			}
		}
		if s.Marker != nil {
			if b, err := proto.Open(ch.Key, *s.Marker, proto.ForMarker, ch.ID, s.ID, ""); err == nil {
				x.marker = string(b)
			}
		}
		seats = append(seats, x)
	}
	return c.Store.Update(func(tx *sql.Tx) error {
		// Several processes fetch state and may apply their answers in any
		// order. An answer older than one already applied would undo what
		// the newer one said, so it is dropped.
		var rev, cardDirty, seatVer int64
		var epoch string
		if err := tx.QueryRow(`SELECT rev, epoch, card_dirty, seat_ver FROM chats WHERE id=?`, ch.ID).Scan(&rev, &epoch, &cardDirty, &seatVer); err != nil {
			return err
		}
		if epoch == "" || st.Epoch == epoch {
			if err := c.hearArt(tx, ch, st, rev); err != nil {
				return err
			}
			if err := c.hearIcon(tx, ch, st, rev); err != nil {
				return err
			}
		}
		// Whether a person sits at this seat is settled even by an answer that
		// says nothing new, since this version may be the first to look. An
		// answer from before this seat was last sent has an old card, which
		// would take back a name or icon just chosen.
		var own *Card
		if st.Rev >= rev && st.SeatVer >= seatVer && (epoch == "" || st.Epoch == epoch) {
			for _, s := range seats {
				var rc Card
				if s.ID == ch.Seat && s.Card == nil && cardDirty == 0 && ch.Group != "" {
					// Someone put this seat here. Now it says who sits there.
					if err := enqueueCardSeat(tx, ch.ID); err != nil {
						return err
					}
				}
				if s.ID == ch.Seat && s.card != "" && json.Unmarshal([]byte(s.card), &rc) == nil {
					if err := c.settlePersonTx(tx, ch.ID, ch.Seat, &rc); err != nil {
						return err
					}
					own = &rc
				}
			}
			if st.Agent != nil && *st.Agent != (ch.Person == "") && cardDirty == 0 {
				if err := enqueueCardSeat(tx, ch.ID); err != nil { // says whether only agents sit here
					return err
				}
			}
			tx.QueryRow(`SELECT card_dirty FROM chats WHERE id=?`, ch.ID).Scan(&cardDirty)
		}
		// One that says nothing new is dropped too, so that a chat where
		// nothing happens writes nothing and tells no app to look again.
		// If an earlier version already recorded this rev without adopting our
		// own seat's card from another device, catch up once.
		if st.Rev < rev || (epoch != "" && st.Epoch != epoch) {
			return nil
		}
		if st.Rev == rev {
			// On upgrade the roster may be current but missing dates.
			var missing bool
			if err := tx.QueryRow(`SELECT EXISTS(SELECT 1 FROM members WHERE chat=? AND joined_at=0 AND state='in')`, ch.ID).Scan(&missing); err != nil {
				return err
			}
			if missing {
				for _, s := range seats {
					if s.JoinedAt == 0 {
						continue
					}
					res, err := tx.Exec(`UPDATE members SET joined_at=? WHERE chat=? AND seat=? AND joined_at=0`, s.JoinedAt, ch.ID, s.ID)
					if err != nil {
						return err
					}
					if n, _ := res.RowsAffected(); n > 0 {
						touch(tx, ch.ID)
					}
				}
			}
			if cardDirty == 0 && own != nil && syncRemoteOwnCardTx(tx, ch.ID, ch.Seat, own) {
				touch(tx, ch.ID)
			}
			return nil
		}
		tx.Exec(`UPDATE members SET state='lost' WHERE chat=? AND state='in' AND seat<>?`, ch.ID, ch.Seat)
		for _, s := range seats {
			if s.ID == ch.Seat {
				// Multiple devices can share a seat (via an account or a
				// seat-copy link). Always merge read and replying marks
				// (further read position wins per member and thread), and
				// adopt the remote card (person, icon and remote agents) when
				// this device has no pending card edits.
				tx.Exec(`UPDATE members SET invited_by=?, joined=?, joined_at=?, state=? WHERE chat=? AND seat=?`, s.InvitedBy, s.Joined, s.JoinedAt, s.State, ch.ID, s.ID)
				if s.marker != "" {
					own := openedMarks([]byte(s.marker))
					mergeOwnMarksTx(tx, ch.ID, own)
					if err := mergeOwnReplyingTx(tx, ch, own, c.now()); err != nil {
						return err
					}
				}
				if own != nil && cardDirty == 0 {
					syncRemoteOwnCardTx(tx, ch.ID, ch.Seat, own)
				} else if own != nil {
					// The card about to go out replaces this one, so it has to
					// name the agents another device brought.
					mergeRemoteCardAgentsTx(tx, ch.ID, ch.Seat, own)
				}
				continue
			}
			if err := hearReplying(tx, ch.ID, s.ID, openedMarks([]byte(s.marker)), c.now()); err != nil {
				return err
			}
			if _, err := tx.Exec(`INSERT INTO members(chat, seat, card, marker, invited_by, joined, joined_at, state, place) VALUES(?,?,?,?,?,?,?,?,?)
				ON CONFLICT(chat, seat) DO UPDATE SET card=CASE WHEN excluded.card='' THEN members.card ELSE excluded.card END,
				marker=excluded.marker, invited_by=excluded.invited_by, joined=excluded.joined, joined_at=excluded.joined_at, state=excluded.state, place=excluded.place`,
				ch.ID, s.ID, s.card, s.marker, s.InvitedBy, s.Joined, s.JoinedAt, s.State, s.Place); err != nil {
				return err
			}
		}
		if err := c.forgetReplying(tx, ch.ID); err != nil {
			return err
		}
		// A link the server once listed as open and no longer lists is
		// finished, whatever this installation last heard. After a restore
		// that is all of them. A link the server has never yet listed proves
		// nothing by its absence: this answer may have been fetched before
		// another process posted it.
		listed := map[string]bool{}
		for _, l := range st.Links {
			listed[l.ID] = true
			secret := `secret`
			if l.State != "open" {
				secret = `NULL`
			}
			if _, err := tx.Exec(`INSERT INTO links(chat, id, history, expires, state, used_by, made_by, seen) VALUES(?,?,?,?,?,?,?,1)
				ON CONFLICT(chat, id) DO UPDATE SET expires=excluded.expires, state=excluded.state, used_by=excluded.used_by, seen=1, secret=`+secret,
				ch.ID, l.ID, l.History, l.Expires, l.State, l.UsedBy, l.MadeBy); err != nil {
				return err
			}
		}
		rows, err := tx.Query(`SELECT id FROM links WHERE chat=? AND state='open' AND seen=1`, ch.ID)
		if err != nil {
			return err
		}
		var stale []string
		for rows.Next() {
			var id string
			rows.Scan(&id)
			if !listed[id] {
				stale = append(stale, id)
			}
		}
		rows.Close()
		for _, id := range stale {
			tx.Exec(`UPDATE links SET state='expired', secret=NULL WHERE chat=? AND id=?`, ch.ID, id)
		}
		if n := len(st.Places); n > 0 {
			chain, _ := json.Marshal(st.Places)
			tx.Exec(`UPDATE chats SET place=?, places=? WHERE id=?`, st.Places[n-1].ID, string(chain), ch.ID)
		}
		_, err = tx.Exec(`UPDATE chats SET rev=?, eldest=?, from_pos=?, seat_ver=MAX(seat_ver, ?), changed=changed+1 WHERE id=?`, st.Rev, st.Eldest, st.From, st.SeatVer, ch.ID)
		return err
	})
}

// nextToSend finds what goes next: the outbox in order, then messages whose
// files are up, as they were written. One whose author has files from before it
// still on their way waits for those, and a reaction waits for its message.
// Leaving comes last, once no file is still on its way, because nothing can be
// sent after it. One that waits a moment for its preview holds up what was written
// after it, so that nothing overtakes it. n is 0 for a message with files.
func (c *Client) nextToSend(chat string) (n int64, op, ref string, ok bool) {
	ok = c.Store.View(func(tx *sql.Tx) error {
		return tx.QueryRow(`SELECT n, op, ref FROM (
			SELECT 1 AS turn, n AS place, n, op, ref FROM outbox x WHERE chat=?1 AND op<>'leave' AND NOT `+heldSQL+` AND NOT EXISTS (SELECT 1 FROM outbox w WHERE w.chat=?1 AND w.n<=x.n AND `+previewHeldSQL+`)
			UNION ALL SELECT 2, u.rowid, 0, 'post', u.entry FROM uploads u JOIN entries e ON e.chat=u.chat AND e.id=u.entry WHERE u.chat=?1 AND u.state='sent'
				AND NOT EXISTS(SELECT 1 FROM uploads w JOIN entries b ON b.chat=w.chat AND b.id=w.entry WHERE w.chat=?1 AND w.state='waiting' AND w.rowid<u.rowid AND b.agent=e.agent)
				AND NOT EXISTS (SELECT 1 FROM outbox w WHERE w.chat=?1 AND `+previewHeldSQL+`)
			UNION ALL SELECT 3, n, n, op, ref FROM outbox WHERE chat=?1 AND op='leave' AND NOT EXISTS (SELECT 1 FROM outbox w WHERE w.chat=?1 AND `+previewHeldSQL+`) AND NOT EXISTS(SELECT 1 FROM uploads WHERE state='waiting' AND (chat=?1 OR chat IN (SELECT id FROM chats WHERE grp=?1)))
		) ORDER BY turn, place LIMIT 1`, chat, c.now()).Scan(&n, &op, &ref)
	}) == nil
	return
}

// flush sends what is waiting for one chat, oldest first, and stops at the
// first thing the server cannot be reached for. Another process can change the
// chat at any moment, so it is read again for each.
func (c *Client) flush(ctx context.Context, id string) error {
	for {
		ch, err := c.Store.Chat(id)
		if err != nil {
			return err
		}
		n, op, ref, ok := c.nextToSend(ch.ID)
		if !ok {
			return nil
		}
		err = c.send(ctx, ch, op, ref)
		if err == errOffline || refusal(err) == proto.ErrLimited {
			return errOffline
		}
		if refusal(err) == proto.ErrRestored {
			return err
		}
		if refusal(err) == proto.ErrDeviceRemoved {
			return err
		}
		if op == opCreate && refusal(err) == proto.ErrForbidden {
			// Start asks about this right after, while the reason is still known.
			c.mu.Lock()
			if _, starting := c.closed[ch.ID]; starting {
				c.closed[ch.ID] = true
			}
			c.mu.Unlock()
		}
		if err != nil && c.refusedThirdPartyRotated(ctx, ch, err) {
			return errOffline
		}
		if err != nil && c.refused(ctx, ch, err) {
			return nil
		}
		if refusal(err) == proto.ErrNotFound {
			return errOffline // an account is taking over the chat's seat, so this goes in a moment
		}
		if op == opLeave && (err == nil || refusal(err) != "") {
			c.markVaultDirty(func(a *AccountState, ts int64) {
				m := a.ChatMeta[ch.ID]
				m.UpdatedAt = ts
				a.ChatMeta[ch.ID] = m
			})
			return c.end(ch.ID, LeftIt)
		}
		problem, again := "", false
		switch refusal(err) {
		case "":
			if err != nil {
				return err
			}
		case proto.ErrFileGone:
			again = true
		case proto.ErrFull:
			problem = "This chat has reached the server's storage ceiling."
		case proto.ErrTooLarge:
			problem = "This is too large for the server."
		default:
			problem = "The server refused this."
		}
		if err := c.Store.Update(func(tx *sql.Tx) error {
			if problem != "" && op == opPost {
				failUpload(tx, ch.ID, ref, problem)
			}
			if again {
				uploadAgain(tx, ch.ID, ref)
			} else if problem == "" && op == opPost {
				tx.Exec(`DELETE FROM uploads WHERE chat=? AND entry=?`, ch.ID, ref)
			}
			if problem != "" && op == opPlace {
				tx.Exec(`UPDATE chats SET rev=-1 WHERE id=?`, ch.ID) // so look who is there after all
			}
			if problem != "" && op == opLink {
				tx.Exec(`UPDATE links SET state='expired', secret=NULL WHERE chat=? AND id=?`, ch.ID, ref)
			}
			// A seat that changed while it was sent has another ref by now, and goes again.
			_, err := tx.Exec(`DELETE FROM outbox WHERE n=? AND ref=?`, n, ref)
			touch(tx, ch.ID)
			return err
		}); err != nil {
			return err
		}
	}
}

func (c *Client) seal(ch *chatRow, purpose, id string, plain []byte) (proto.Sealed, error) {
	return proto.Seal(ch.Key, ch.KeyNumber, ch.SeatPrivate, purpose, ch.ID, ch.Seat, id, plain)
}

func (c *Client) send(ctx context.Context, ch *chatRow, op, ref string) error {
	switch op {
	case opCreate:
		if ch.Group != "" {
			return c.sendStart(ctx, ch)
		}
		var card []byte
		c.Store.View(func(tx *sql.Tx) error { card, _ = json.Marshal(ownCard(tx, ch)); return nil })
		sealed, err := c.seal(ch, proto.ForCard, "", card)
		if err != nil {
			return err
		}
		return c.call(ctx, "POST", ch.Server, "/v1/chats", c.homeBearer(ch.Server), proto.CreateChat{Chat: ch.ID, Seat: ch.Seat, CredentialHash: cryptokit.Hash(ch.Credential), Card: sealed}, nil)
	case opPost:
		var body string
		if c.Store.View(func(tx *sql.Tx) error {
			return tx.QueryRow(`SELECT body FROM entries WHERE chat=? AND id=?`, ch.ID, ref).Scan(&body)
		}) != nil {
			return nil
		}
		sealed, err := c.seal(ch, proto.ForEntry, ref, []byte(body))
		if err != nil {
			return err
		}
		// The server has to know which post a file belongs to, to show it to
		// the same people. It learns nothing else about it.
		var b Body
		json.Unmarshal([]byte(body), &b)
		var ids []string
		files, _ := b.files()
		for _, a := range files {
			if !a.straight() {
				ids = append(ids, a.ID)
			}
		}
		var deletes []string
		if b.Kind == "delete" {
			if deletes, err = c.deletes(ch, b); err != nil {
				return err
			}
		}
		return c.in(ctx, ch, "POST", "/log", proto.PostRequest{ID: ref, Body: sealed, Files: ids, Silent: b.Kind == "react" || b.Kind == "edit" || b.Kind == "delete", Deletes: deletes}, nil)
	case opSeat:
		return c.sendSeat(ctx, ch)
	case opPlace:
		var who placing
		if json.Unmarshal([]byte(ref), &who) != nil {
			return nil
		}
		var sealed []byte
		c.Store.View(func(tx *sql.Tx) error { sealed = box(tx, ch, who.Seat); return nil })
		return c.sendPlace(ctx, ch, who, sealed)
	case opAbout:
		return c.sendAbout(ctx, ch)
	case opLink:
		var secret []byte
		var history, enter string
		var group bool // only where whoever joins sees another chat
		if c.Store.View(func(tx *sql.Tx) error {
			return tx.QueryRow(`SELECT secret, history, enter, EXISTS(SELECT 1 FROM around WHERE grp=?1) FROM links WHERE chat=?1 AND id=?2 AND state='open'`, ch.ID, ref).Scan(&secret, &history, &enter, &group)
		}) != nil || secret == nil {
			return nil
		}
		_, proof, noteKey, err := proto.LinkParts(secret)
		if err != nil {
			return nil
		}
		n := proto.Note{Key: ch.Key, KeyNumber: ch.KeyNumber, Title: c.title(ch.ID), Inviter: inviterName(c, ch), InviterIcon: ch.Icon, InviterSeat: ch.Seat, Group: group, Enter: enter}
		if history == "seat" {
			n.Device = true
			n.SeatPrivate = ch.SeatPrivate
			n.Credential = ch.Credential
			n.Person = ch.Person
		} else if ms, err := c.Members(ch.ID); err == nil {
			for _, m := range ms {
				if m.Icon != "" && m.State == "in" {
					n.Icons = append(n.Icons, m.Icon)
				}
			}
		}
		note, _ := json.Marshal(n)
		sealed, err := proto.SealNote(noteKey, ref, note)
		if err != nil {
			return err
		}
		return c.in(ctx, ch, "POST", "/links", proto.CreateLink{ID: ref, ProofHash: cryptokit.Hash(proof), Note: sealed, History: history}, nil)
	case opRevoke:
		return c.in(ctx, ch, "DELETE", "/links/"+ref, nil, nil)
	case opLeave, opRemove:
		target := ch.Seat
		if op == opRemove {
			target = ref
		}
		if ch.Group != "" {
			return c.sendEndPlace(ctx, ch, target)
		}
		if op == opLeave {
			if err := c.flushBeside(ctx, ch); err != nil {
				return err
			}
		}
		sig, err := proto.SignEnd(ch.SeatPrivate, ch.ID, ch.Seat, target)
		if err != nil {
			return err
		}
		return c.in(ctx, ch, "POST", "/seats/"+target+"/end", proto.EndRequest{Sig: sig}, nil)
	}
	return nil
}

// sendSeat pushes this seat's read markers (and card when changed locally) using
// optimistic concurrency (on: seat_ver). When seat_ver is unknown (< 0), it
// fetches state first so On is always populated instead of overwriting another
// device's update. On 409 stale, it merges remote markers (further read
// position wins) and reconciles remote card state and agents without clobbering
// another device's newer card on marker-only updates.
func (c *Client) sendSeat(ctx context.Context, ch *chatRow) error {
	reconcileRemote := func(row *chatRow, st *proto.StateResponse) error {
		var remoteMarker map[string]marks
		var remoteCard *Card
		for _, s := range st.Seats {
			if s.ID != row.Seat {
				continue
			}
			if s.Marker != nil {
				if b, oerr := proto.Open(row.Key, *s.Marker, proto.ForMarker, row.ID, s.ID, ""); oerr == nil {
					remoteMarker = openedMarks(b)
				}
			}
			if s.Card != nil {
				if b, oerr := proto.Open(row.Key, *s.Card, proto.ForCard, row.ID, s.ID, ""); oerr == nil {
					var rc Card
					if json.Unmarshal(b, &rc) == nil {
						remoteCard = &rc
					}
				}
			}
			break
		}
		return c.Store.Update(func(tx *sql.Tx) error {
			if len(remoteMarker) > 0 {
				mergeOwnMarksTx(tx, row.ID, remoteMarker)
				if err := mergeOwnReplyingTx(tx, row, remoteMarker, c.now()); err != nil {
					return err
				}
			}
			// Another process may have changed the card, or sent it, while this
			// answer was on its way.
			var cardDirty, seatVer int64
			if err := tx.QueryRow(`SELECT card_dirty, seat_ver FROM chats WHERE id=?`, row.ID).Scan(&cardDirty, &seatVer); err != nil {
				return err
			}
			if seatVer != row.SeatVer && seatVer > st.SeatVer {
				return nil
			}
			if remoteCard != nil {
				if err := c.settlePersonTx(tx, row.ID, row.Seat, remoteCard); err != nil {
					return err
				}
				if cardDirty == 0 {
					syncRemoteOwnCardTx(tx, row.ID, row.Seat, remoteCard)
				} else {
					mergeRemoteCardAgentsTx(tx, row.ID, row.Seat, remoteCard)
				}
			}
			_, e := tx.Exec(`UPDATE chats SET seat_ver=?, changed=changed+1 WHERE id=?`, st.SeatVer, row.ID)
			return e
		})
	}
	for range 5 {
		fresh, err := c.Store.Chat(ch.ID)
		if err != nil {
			return err
		}
		ch = fresh
		sendCard := ch.CardDirty > 0
		cardVer := ch.CardDirty

		// When seat_ver is not yet known, fetch state first so PUT /seat always
		// carries an optimistic concurrency version and learns any remote agents.
		if ch.SeatVer < 0 {
			var st proto.StateResponse
			if gerr := c.in(ctx, ch, "GET", "/state", nil, &st); gerr != nil {
				return gerr
			}
			if uerr := reconcileRemote(ch, &st); uerr != nil {
				return uerr
			}
			ch, err = c.Store.Chat(ch.ID)
			if err != nil {
				return err
			}
			sendCard, cardVer = ch.CardDirty > 0, ch.CardDirty // the server's card may need putting right
		}

		if sendCard {
			if _, err := c.sendPictures(ctx, ch); err != nil {
				return err
			}
		}
		var card, marker []byte
		var files []string
		var pictures []worn
		var sealed map[string]marks
		if err := c.Store.View(func(tx *sql.Tx) error {
			if sendCard {
				own := ownCard(tx, ch)
				card, _ = json.Marshal(own)
				files = []string{}
				for _, p := range own.Pictures {
					files = append(files, p.ID)
				}
				var err error
				if pictures, err = wornTx(tx, ch.ID); err != nil {
					return err
				}
			}
			sealed = ownMarks(tx, ch.ID)
			err := c.addReplying(tx, ch, sealed)
			marker = sealedMarks(sealed)
			return err
		}); err != nil {
			return err
		}
		req := proto.PutSeat{}
		if sendCard {
			sc, err := c.seal(ch, proto.ForCard, "", card)
			if err != nil {
				return err
			}
			req.Card, req.Files = &sc, &files
			if ch.Group == "" {
				agent := ch.Person == ""
				req.Agent = &agent
			}
		}
		sm, err := c.seal(ch, proto.ForMarker, "", marker)
		if err != nil {
			return err
		}
		req.Marker = &sm
		if ch.SeatVer >= 0 {
			on := ch.SeatVer
			req.On = &on
		}
		var res proto.PutSeatResponse
		err = c.in(ctx, ch, "PUT", "/seat", req, &res)
		if err == nil {
			return c.Store.Update(func(tx *sql.Tx) error {
				if err := markReplyingSent(tx, ch, sealed); err != nil {
					return err
				}
				if err := c.forgetReplying(tx, ch.ID); err != nil {
					return err
				}
				if sendCard {
					for _, w := range pictures {
						if _, err := tx.Exec(`UPDATE pictures SET dirty=0 WHERE chat=? AND member=? AND file=? AND coming=''`, ch.ID, w.member, w.raw); err != nil {
							return err
						}
					}
					_, e := tx.Exec(`UPDATE chats SET seat_ver=?, card_dirty=CASE WHEN card_dirty=? THEN 0 ELSE card_dirty END WHERE id=?`, res.Ver, cardVer, ch.ID)
					return e
				}
				_, e := tx.Exec(`UPDATE chats SET seat_ver=? WHERE id=?`, res.Ver, ch.ID)
				return e
			})
		}
		if refusal(err) == proto.ErrFileGone {
			if err := c.Store.Update(func(tx *sql.Tx) error { return c.pictureAgain(tx, ch.ID, true) }); err != nil {
				return err
			}
			continue
		}
		if refusal(err) != proto.ErrStale {
			return err
		}
		// 409 stale: reload state, merge remote markers (max wins), keep remote
		// card intact on marker-only updates, and retry.
		var st proto.StateResponse
		if gerr := c.in(ctx, ch, "GET", "/state", nil, &st); gerr != nil {
			return gerr
		}
		if uerr := reconcileRemote(ch, &st); uerr != nil {
			return uerr
		}
	}
	return fail(proto.ErrStale, "Could not update seat state after several concurrent edits.")
}

// settlePersonTx makes this seat's card here and the one from the server, rc,
// agree that a person sits there when either says so. Someone who sits down
// stays, so a card without them comes from a version that lost track, and is
// put right on the server too. A seat where both name only agents is left alone.
func (c *Client) settlePersonTx(tx *sql.Tx, chatID, seatID string, rc *Card) error {
	ch, err := scanChat(tx.QueryRow(`SELECT `+chatCols+` FROM chats WHERE id=? AND seat=?`, chatID, seatID))
	if err == sql.ErrNoRows {
		return nil // this chat has another seat here by now
	}
	if err != nil {
		return err
	}
	if ch.CardDirty == 0 && !introduced(tx, ch, *rc) {
		if err := enqueueCardSeat(tx, chatID); err != nil {
			return err
		}
		ch.CardDirty++
	}
	if err := settlePicturesTx(tx, ch, rc); err != nil {
		return err
	}
	switch {
	case ch.Person == "" && rc.Person != "":
		sitDownTx(tx, chatID, rc.Person, rc.Icons[""])
		if acc, err := loadAccountTx(tx); err == nil && acc != nil && acc.Name == "" {
			var cfgName string
			tx.QueryRow(`SELECT value FROM config WHERE key='name'`).Scan(&cfgName)
			if cfgName == "" {
				tx.Exec(`INSERT INTO config VALUES('name',?) ON CONFLICT(key) DO UPDATE SET value=excluded.value`, rc.Person)
			}
			c.markVaultDirtyTx(tx, func(a *AccountState, ts int64) {
				if a.Name == "" {
					a.Name = rc.Person
				}
			})
		}
		touch(tx, chatID)
		return saveOwnCard(tx, ch)
	case ch.Person != "" && rc.Person == "":
		rc.Person, rc.Owner = ch.Person, ""
		if ch.Icon != "" {
			if rc.Icons == nil {
				rc.Icons = map[string]string{}
			}
			rc.Icons[""] = ch.Icon
		}
		if ch.CardDirty == 0 {
			return enqueueCardSeat(tx, chatID)
		}
	}
	return nil
}

// syncRemoteOwnCardTx adopts a shared seat's card from another device when
// this device has no local card edits waiting to be sent. It reports whether
// anything stored here changed.
func syncRemoteOwnCardTx(tx *sql.Tx, chatID, seatID string, rc *Card) bool {
	var curPerson, curIcon, curCard string
	tx.QueryRow(`SELECT person, icon FROM chats WHERE id=?`, chatID).Scan(&curPerson, &curIcon)
	tx.QueryRow(`SELECT card FROM members WHERE chat=? AND seat=?`, chatID, seatID).Scan(&curCard)
	changed := false
	if rc.Person != "" && curPerson != "" && curPerson != rc.Person {
		tx.Exec(`UPDATE chats SET person=? WHERE id=? AND person<>''`, rc.Person, chatID)
		changed = true
	}
	if curPerson != "" && curIcon != rc.Icons[""] {
		tx.Exec(`UPDATE chats SET icon=? WHERE id=? AND person<>''`, rc.Icons[""], chatID)
		changed = true
	}
	for _, a := range rc.Agents {
		if a == "" {
			continue
		}
		if res, err := tx.Exec(`UPDATE agents SET icon=? WHERE chat=? AND name=? COLLATE NOCASE AND icon<>?`, rc.Icons[a], chatID, a, rc.Icons[a]); err == nil {
			if n, _ := res.RowsAffected(); n > 0 {
				changed = true
			}
		}
	}
	b, _ := json.Marshal(rc)
	if curCard != string(b) {
		tx.Exec(`INSERT INTO members(chat, seat, card, state) VALUES(?,?,?,'in') ON CONFLICT(chat, seat) DO UPDATE SET card=excluded.card`, chatID, seatID, string(b))
		changed = true
	}
	return changed
}

// mergeRemoteCardAgentsTx reconciles remote agents from another device's seat
// card into the local member card so a concurrent card edit here (such as
// changing an icon or name) does not drop agents running on another device or
// resurrect ones just dismissed.
func mergeRemoteCardAgentsTx(tx *sql.Tx, chatID, seatID string, rc *Card) {
	latestAction := map[string]string{}
	if rows, err := tx.Query(`SELECT body FROM entries WHERE chat=? AND seat=? AND kind='agent' AND pos IS NULL AND failed='' ORDER BY rowid`, chatID, seatID); err == nil {
		for rows.Next() {
			var raw string
			rows.Scan(&raw)
			var b Body
			if json.Unmarshal([]byte(raw), &b) == nil && b.Name != "" && (b.Action == "brought" || b.Action == "dismissed") {
				latestAction[strings.ToLower(b.Name)] = b.Action
			}
		}
		rows.Close()
	}
	dismissed := map[string]bool{}
	for low, act := range latestAction {
		if act == "dismissed" {
			dismissed[low] = true
		}
	}
	if acc, _ := loadAccountTx(tx); acc != nil {
		for _, va := range acc.AgentTombstones {
			if va.Chat == chatID && va.Name != "" && va.RemovedAt > 0 && va.RemovedAt >= va.UpdatedAt {
				dismissed[strings.ToLower(va.Name)] = true
			}
		}
	}
	localSet := map[string]bool{}
	for _, a := range localAgents(tx, chatID) {
		localSet[strings.ToLower(a)] = true
	}
	var cur Card
	var raw string
	if tx.QueryRow(`SELECT card FROM members WHERE chat=? AND seat=?`, chatID, seatID).Scan(&raw) == nil && raw != "" {
		json.Unmarshal([]byte(raw), &cur)
	}
	if cur.Icons == nil {
		cur.Icons = map[string]string{}
	}
	remoteSet := map[string]bool{}
	for _, a := range rc.Agents {
		if a != "" {
			remoteSet[strings.ToLower(a)] = true
		}
	}
	kept := make([]string, 0, len(cur.Agents)+len(rc.Agents))
	have := map[string]bool{}
	for _, a := range cur.Agents {
		low := strings.ToLower(a)
		if localSet[low] || (remoteSet[low] && !dismissed[low]) {
			kept = append(kept, a)
			have[low] = true
		} else {
			delete(cur.Icons, a)
			delete(cur.Statuses, a)
		}
	}
	for _, a := range rc.Agents {
		low := strings.ToLower(a)
		if a == "" || dismissed[low] {
			continue
		}
		if !have[low] {
			have[low] = true
			kept = append(kept, a)
		}
		if !localSet[low] {
			if status := rc.Statuses[a]; status != "" {
				if cur.Statuses == nil {
					cur.Statuses = map[string]string{}
				}
				cur.Statuses[a] = status
			} else {
				delete(cur.Statuses, a)
			}
			if ic := rc.Icons[a]; ic != "" {
				cur.Icons[a] = ic
			} else {
				delete(cur.Icons, a)
			}
		}
	}
	cur.Agents = kept
	if rc.Pause != nil && (cur.Pause == nil || rc.Pause.At > cur.Pause.At) {
		cur.Pause = rc.Pause // this device may not have heard of it yet
	}
	b, _ := json.Marshal(cur)
	tx.Exec(`INSERT INTO members(chat, seat, card, state) VALUES(?,?,?,'in') ON CONFLICT(chat, seat) DO UPDATE SET card=excluded.card`, chatID, seatID, string(b))
}

// mergeOwnMarksTx merges remote read markers into the local markers and
// thread_markers tables, keeping the further read position per member and thread.
func mergeOwnMarksTx(tx *sql.Tx, chatID string, remote map[string]marks) {
	for who, rm := range remote {
		if rm.Read > 0 || rm.Seen > 0 {
			tx.Exec(`INSERT INTO markers(chat, member, pos, seen) VALUES(?1,?2,?3,?4)
				ON CONFLICT(chat, member) DO UPDATE SET pos=MAX(pos, excluded.pos), seen=MAX(seen, excluded.seen)`,
				chatID, who, rm.Read, rm.Seen)
		}
		for thread, pos := range rm.Threads {
			if pos > 0 {
				tx.Exec(`INSERT INTO thread_markers(chat, member, thread, pos) VALUES(?1,?2,?3,?4)
					ON CONFLICT(chat, member, thread) DO UPDATE SET pos=MAX(pos, excluded.pos)`,
					chatID, who, thread, pos)
			}
		}
		if rm.Read > 0 {
			tx.Exec(`DELETE FROM thread_markers WHERE chat=?1 AND member=?2 AND pos<=?3`, chatID, who, rm.Read)
		}
	}
}

// refusedThirdPartyRotated checks whether a not_found on a third-party chat
// may be caused by another device rotating the seat's credential. It returns
// true when the caller must NOT mark the chat Gone (either because a rotated
// credential was adopted, a rotation is pending, or the home server could not
// be reached to check the vault).
func (c *Client) refusedThirdPartyRotated(ctx context.Context, ch *chatRow, err error) bool {
	if refusal(err) != proto.ErrNotFound {
		return false
	}
	acc := c.loadAccount()
	if acc == nil || ch.Server == acc.HomeServer {
		return false
	}
	if _, perr := c.pullVault(ctx); perr != nil {
		// Home server unreachable or device removed: never mark third-party chat Gone.
		return true
	}
	fresh, ferr := c.Store.Chat(ch.ID)
	if ferr == nil && fresh.Credential != ch.Credential {
		return true
	}
	if cur := c.loadAccount(); cur != nil {
		for _, p := range cur.PendingRotations {
			if p.Chat == ch.first() {
				return true
			}
		}
	}
	return false
}

func (c *Client) title(chat string) string {
	ch, err := c.Store.Chat(chat)
	if err != nil {
		return ""
	}
	return ch.Title
}

func inviterName(c *Client, ch *chatRow) string {
	if ch.Person != "" {
		return ch.Person
	}
	return ch.Owner
}

// recover runs when the server has been restored from a snapshot older than
// what this installation has seen. Positions up to the snapshot's head are
// unchanged. Everything after is given back to the server, which keeps each
// entry once, and is then read again in the server's new order.
func (c *Client) recover(ctx context.Context, ch *chatRow) (base int64, err error) {
	var st proto.StateResponse
	bearer := c.chatBearer(ch)
	err = c.call(ctx, "GET", ch.Server, "/v1/chats/"+ch.ID+"/state", bearer, nil, &st)
	if ch.Group != "" && (refusal(err) != "" || err == nil && !st.In) {
		// The chat, or this seat's place in it, is newer than the snapshot.
		if err = c.startAgain(ctx, ch); err == nil {
			err = c.call(ctx, "GET", ch.Server, "/v1/chats/"+ch.ID+"/state", bearer, nil, &st)
		}
	}
	if refusal(err) == proto.ErrNotFound && ch.Creator && ch.Group == "" {
		// The chat itself is newer than the snapshot. Whoever started it
		// starts it again and gives back everything.
		if err = c.send(ctx, ch, opCreate, ""); err == nil {
			err = c.call(ctx, "GET", ch.Server, "/v1/chats/"+ch.ID+"/state", bearer, nil, &st)
		}
	}
	if err != nil {
		if c.refusedThirdPartyRotated(ctx, ch, err) {
			return 0, errOffline
		}
		return 0, err
	}
	if st.PrevEpoch == ch.Epoch {
		base = st.Base
	}
	var batch []proto.Entry
	size := 0
	push := func() error {
		if len(batch) == 0 {
			return nil
		}
		err := c.call(ctx, "POST", ch.Server, "/v1/chats/"+ch.ID+"/replay", bearer, proto.ReplayRequest{Entries: batch, Boxes: c.boxes(ch, batch)}, nil)
		batch, size = nil, 0
		if c.refusedThirdPartyRotated(ctx, ch, err) {
			return errOffline
		}
		return err
	}
	var wires []string
	if err := c.Store.View(func(tx *sql.Tx) error {
		rows, err := tx.Query(`SELECT wire FROM entries WHERE chat=? AND pos>? AND wire<>'' ORDER BY pos`, ch.ID, base)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var w string
			rows.Scan(&w)
			wires = append(wires, w)
		}
		return rows.Err()
	}); err != nil {
		return 0, err
	}
	for _, w := range wires {
		var e proto.Entry
		if json.Unmarshal([]byte(w), &e) != nil {
			continue
		}
		batch, size = append(batch, e), size+len(w)
		if size > 4<<20 || len(batch) >= 500 {
			if err := push(); err != nil {
				return 0, err
			}
		}
	}
	if err := push(); err != nil {
		return 0, err
	}
	return base, c.Store.Update(func(tx *sql.Tx) error {
		for _, q := range []string{
			`UPDATE entries SET was_pos=0 WHERE chat=?1 AND pos<=?2`,
			`UPDATE entries SET was_pos=pos, pos=NULL WHERE chat=?1 AND pos>?2`,
			`UPDATE markers SET old_pos=pos, pos=MIN(pos, ?2), old_seen=seen, seen=MIN(seen, ?2) WHERE chat=?1`,
			`UPDATE thread_markers SET old_pos=pos, pos=MIN(pos, ?2) WHERE chat=?1`,
			// Positions after the snapshot mean something else now, whoever's they
			// are. Below 0 a sign shows nowhere until it is heard again, and it
			// still knows when it was first heard.
			`UPDATE replying SET after_pos=-1 WHERE chat=?1 AND ?2>=0`,
			`UPDATE agents SET old_wake=wake_cursor, wake_cursor=MIN(wake_cursor, ?2) WHERE chat=?1`,
			// Whatever links were posted before the restore are gone unless
			// the restored server lists them, which it will not.
			`UPDATE links SET seen=1 WHERE chat=?1 AND ?2>=0 AND state='open' AND id NOT IN (SELECT ref FROM outbox WHERE chat=?1 AND op='link')`,
		} {
			if _, err := tx.Exec(q, ch.ID, base); err != nil {
				return err
			}
		}
		if err := c.pictureAgain(tx, ch.ID, false); err != nil {
			return err
		}
		if _, err := tx.Exec(`UPDATE group_art SET pos=CASE WHEN id='' THEN -1 END WHERE chat=?`, ch.ID); err != nil {
			return err
		}
		if _, err := tx.Exec(`UPDATE group_icons SET rev=-1, again=1 WHERE chat=?`, ch.ID); err != nil {
			return err
		}
		_, err := tx.Exec(`UPDATE chats SET cursor=MAX(?, ?), epoch=?, rev=-1, seat_ver=-1, group_rev=CASE WHEN group_rev<>0 THEN -1 ELSE 0 END, changed=changed+1 WHERE id=?`, base, st.From-1, st.Epoch, ch.ID)
		return err
	})
}

// settle runs once the log has been read again after a restore. Entries that
// did not come back are joins and leavings the server no longer vouches for.
// A seat that had to rejoin cannot read before its new place, so it keeps its
// own copies of what it saw, in the order it saw them, between the
// snapshot's end and its new beginning. The server put the same entries
// there, so there is room.
func (c *Client) settle(ch *chatRow, base int64) {
	c.Store.Update(func(tx *sql.Tx) error {
		rows, err := tx.Query(`SELECT id FROM entries WHERE chat=? AND pos IS NULL AND was_pos>0 AND (kind='deleted' OR kind IN `+kindsSQL+`)
			AND id NOT IN (SELECT ref FROM outbox WHERE chat=?) ORDER BY was_pos`, ch.ID, ch.ID)
		if err != nil {
			return err
		}
		var ids []string
		for rows.Next() {
			var id string
			rows.Scan(&id)
			ids = append(ids, id)
		}
		rows.Close()
		for i, id := range ids {
			tx.Exec(`UPDATE entries SET pos=? WHERE chat=? AND id=?`, base+int64(i)+1, ch.ID, id)
		}
		if _, err = tx.Exec(`DELETE FROM entries WHERE chat=? AND pos IS NULL AND was_pos>0`, ch.ID); err != nil || !ch.Open {
			return err
		}
		// A new name since the snapshot is in the log again. The rest of the
		// group reads it elsewhere.
		var renamed bool
		tx.QueryRow(`SELECT EXISTS(SELECT 1 FROM entries WHERE chat=? AND kind='title' AND pos>?)`, ch.ID, base).Scan(&renamed)
		if renamed {
			return enqueue(tx, ch.ID, opAbout, "")
		}
		return nil
	})
}
