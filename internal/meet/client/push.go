package client

import (
	"context"
	"database/sql"
	"encoding/json"
	"slices"
	"sort"
	"strings"
	"time"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/meet/proto"
)

// Apple tells a phone that something happened and the phone finds out the rest
// here. docs/plans/active/ios.md says why each rule is the way it is.

const (
	pushConfig       = "push"        // this phone's push address
	pushDeviceConfig = "push_device" // what the home server last took for this device
	readGenConfig    = "read_gen"    // goes up when the person reads something new
	readSentConfig   = "read_sent"   // the one the other devices last heard of
	// A state no chat can be in. Whatever the server has, it is asked again.
	pushUnknown = "?"
	// The most messages one notification brings along.
	pushWakeMessages = 20
	// A read mark stays below the server's limit once sealed.
	readMarkPlain = 60 << 10
	// The snooze of a chat whose person chose nothing. The server keeps the
	// address, so that a new chat beside it can still reach the phone.
	forever = 1 << 53
)

type pushRegistration struct {
	Token       string `json:"token"`
	Environment string `json:"environment"`
}

// PushView says where this phone is told about new messages.
type PushView struct {
	Registered  bool   `json:"registered"`
	Environment string `json:"environment,omitempty"`
	Chats       int    `json:"chats"`                 // chats that send a push
	Off         int    `json:"off,omitempty"`         // chats where the person chose nothing
	Unavailable int    `json:"unavailable,omitempty"` // chats on servers that cannot push
	Waiting     int    `json:"waiting,omitempty"`     // changes a server has not heard yet
}

// PushWakeView says what to make of a push for one chat.
type PushWakeView struct {
	Found bool   `json:"found"` // false when no chat here has this tag
	Chat  string `json:"chat,omitempty"`
	Title string `json:"title,omitempty"`
	Group string `json:"group_title,omitempty"`
	// ShouldNotify is whether to tell the person. Wake then has the messages,
	// unless the server could not be reached in time, when Offline is true.
	ShouldNotify  bool  `json:"should_notify"`
	Wake          *Wake `json:"wake,omitempty"`
	AlreadyRead   bool  `json:"already_read"` // nothing in the chat is left to read
	UnreadTotal   int   `json:"unread_total"` // in every chat, for the badge
	DeviceRemoved bool  `json:"device_removed"`
	Offline       bool  `json:"offline,omitempty"`
	// Deleted are the IDs of the latest messages in this chat that were deleted, so a
	// phone can take away notifications that still show their words.
	Deleted []string `json:"deleted,omitempty"`
	// Invitations are the new ones, when the push is about those and no chat.
	Invitations []InvitationView `json:"invitations,omitempty"`
}

// ReadMarksView says what the person has read on their other devices.
type ReadMarksView struct {
	// ChatsRead has every chat the other devices mentioned, also those known
	// before, so that a notification missed last time is cleared this time.
	ChatsRead   []ReadChat `json:"chats_read"`
	UnreadTotal int        `json:"unread_total"`
	Published   bool       `json:"published,omitempty"` // told the other devices
}

type ReadChat struct {
	Chat   string `json:"chat"`
	ReadTo int64  `json:"read_to"` // in the chat
	Unread int    `json:"unread"`
}

// pushesTo asks a server which push environments it can send to. One without
// keys, or from before push, has none and is never given an address.
func (c *Client) pushesTo(ctx context.Context, server string) ([]string, error) {
	c.mu.Lock()
	envs, known := c.pushes[server]
	known = known && c.epochs[server] != ""
	c.mu.Unlock()
	if known {
		return envs, nil
	}
	var h proto.Health
	if err := c.call(ctx, "GET", server, "/v1/health", "", nil, &h); err != nil {
		return nil, errOffline
	}
	c.learnDeletes(server, h)
	c.learnOnlyChat(server, h)
	c.mu.Lock()
	c.pushes[server] = h.Push
	c.mu.Unlock()
	return h.Push, nil
}

func (c *Client) forgetPushesTo(server string) {
	c.mu.Lock()
	delete(c.pushes, server)
	c.mu.Unlock()
}

func (c *Client) pushRegistration() (r pushRegistration) {
	json.Unmarshal([]byte(c.Store.Config(pushConfig)), &r)
	return
}

// RegisterPush remembers this phone's push address and gives it to the server
// of every chat that should notify. Repeating it sends only what changed.
func (c *Client) RegisterPush(ctx context.Context, token, env string) (*PushView, error) {
	env, ok := proto.PushEnvironment(env)
	if !ok {
		return nil, fail("bad_environment", "The environment is `production`, `sandbox` or `android`.")
	}
	token, ok = proto.PushToken(token, env)
	if !ok {
		if env == proto.PushAndroid {
			return nil, fail("bad_token", "An Android push address is 16 to 4096 printable ASCII characters with no spaces.")
		}
		return nil, fail("bad_token", "A push address is an even number of hex digits, 16 to 512 of them.")
	}
	b, _ := json.Marshal(pushRegistration{token, env})
	if err := c.Store.SetConfig(pushConfig, string(b)); err != nil {
		return nil, err
	}
	return c.pushResult(c.reconcilePush(ctx, "", nil))
}

// UnregisterPush takes this phone's address back from every server. One that
// cannot be reached now is told later.
func (c *Client) UnregisterPush(ctx context.Context) (*PushView, error) {
	if err := c.Store.SetConfig(pushConfig, ""); err != nil {
		return nil, err
	}
	return c.pushResult(c.reconcilePush(ctx, "", nil))
}

// SyncPush tells every server again where this phone is and which chats should
// notify, whatever they were told before.
func (c *Client) SyncPush(ctx context.Context) (*PushView, error) {
	if err := c.Store.Update(func(tx *sql.Tx) error {
		if _, err := tx.Exec(`UPDATE chats SET push_sent=?`, pushUnknown); err != nil {
			return err
		}
		_, err := tx.Exec(`UPDATE config SET value=? WHERE key=?`, pushUnknown, pushDeviceConfig)
		return err
	}); err != nil {
		return nil, err
	}
	return c.pushResult(c.reconcilePush(ctx, "", nil))
}

// PushChanged passes on a new choice for one chat.
func (c *Client) PushChanged(ctx context.Context, chat string) { c.reconcilePush(ctx, chat, nil) }

// pushPlan is what one chat's server should have and what it last took.
type pushPlan struct {
	ch        *chatRow
	off       bool // the person chose nothing
	snooze    int64
	tag       string
	want, has string
}

// pushPlans compares what servers should have with what they took. want names
// everything that matters, so a new address, choice, snooze, seat, credential
// or epoch each make it differ, however it came about.
func (c *Client) pushPlans(only string) (reg pushRegistration, plans []pushPlan, err error) {
	reg = c.pushRegistration()
	acc := c.loadAccount()
	err = c.Store.View(func(tx *sql.Tx) error {
		rows, err := tx.Query(`SELECT `+chatCols+`, push_tag, push_sent,
			COALESCE((SELECT mode FROM agents WHERE chat=chats.id AND name=''), ''), COALESCE((SELECT snooze_until FROM agents WHERE chat=chats.id AND name=''), 0)
			FROM chats WHERE state=?1 AND person<>'' AND epoch<>'' AND (?2='' OR id=?2) AND (?3 OR push_sent<>'') ORDER BY created`, Active, only, reg.Token != "")
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var p pushPlan
			var mode string
			if p.ch, err = scanChat(scanMore{rows, []any{&p.tag, &p.has, &mode, &p.snooze}}); err != nil {
				return err
			}
			if p.tag == "" {
				p.tag = cryptokit.ID()
			}
			if p.off = mode == "nothing"; p.off {
				p.snooze = forever
			}
			if reg.Token != "" {
				b, _ := json.Marshal([]any{reg, p.ch.Server, bearerFor(acc, p.ch), p.ch.Epoch, p.tag, p.snooze})
				p.want = cryptokit.Hash(string(b))
			}
			plans = append(plans, p)
		}
		return rows.Err()
	})
	return
}

// scanMore scans columns that follow a chat's own.
type scanMore struct {
	row  interface{ Scan(...any) error }
	more []any
}

func (s scanMore) Scan(to ...any) error { return s.row.Scan(append(to, s.more...)...) }

// reconcilePush tells servers what has changed about where this phone hears of
// its chats: all of them, or only one. Where nothing has, it asks nothing.
// reach says which servers are worth trying. What could not be told is still
// different next time, so it is tried again then.
func (c *Client) reconcilePush(ctx context.Context, only string, reach func(server string) bool) (first error) {
	if c.Local {
		return nil
	}
	down := map[string]bool{}
	// try reports whether a change was taken. A server out of reach is left
	// alone for the rest of this round.
	try := func(server string, err error) bool {
		if err == errOffline {
			down[server] = true
		}
		if first == nil || refusal(err) == proto.ErrDeviceRemoved {
			first = err
		}
		return err == nil
	}
	can := func(server string) ([]string, bool) {
		if down[server] || reach != nil && !reach(server) {
			return nil, false
		}
		envs, err := c.pushesTo(ctx, server)
		return envs, try(server, err)
	}
	reg, plans, err := c.pushPlans(only)
	if err != nil {
		return err
	}
	for _, p := range plans {
		if p.want == p.has {
			continue
		}
		envs, ok := can(p.ch.Server)
		if !ok {
			continue
		}
		if len(envs) == 0 && p.has != "" {
			c.setPushSent(p.ch.ID, p.has, "") // it can hold nothing to take back
		}
		if len(envs) == 0 || reg.Token != "" && !slices.Contains(envs, reg.Environment) {
			continue
		}
		claim := pushUnknown + cryptokit.ID()
		if err := c.Store.Update(func(tx *sql.Tx) error {
			// What notifies the person starts from here, not from whenever the
			// first push arrives.
			if err := wakeRow(tx, p.ch, ""); err != nil {
				return err
			}
			_, err := tx.Exec(`UPDATE chats SET push_tag=?, push_sent=? WHERE id=?`, p.tag, claim, p.ch.ID)
			return err
		}); err != nil {
			return err
		}
		if reg.Token == "" {
			err = c.in(ctx, p.ch, "DELETE", "/push", nil, nil)
		} else {
			err = c.in(ctx, p.ch, "PUT", "/push", proto.PutChatPush{Token: reg.Token, Environment: reg.Environment, Tag: p.tag, SnoozeUntil: p.snooze}, nil)
		}
		if try(p.ch.Server, err) {
			// Two processes may be telling the server different things. Then
			// neither knows which came last, and it is told once more.
			if !c.setPushSent(p.ch.ID, claim, p.want) {
				c.setPushSent(p.ch.ID, "", pushUnknown)
			}
		} else if refusal(err) == proto.ErrDeviceRemoved {
			return err
		}
	}
	if only == "" {
		if err := c.reconcileDevicePush(ctx, reg, can); err != nil {
			try("", err)
		}
	}
	return first
}

// setPushSent records what a server took, if the record is still as given, or
// in any case when was is empty.
func (c *Client) setPushSent(chat, was, is string) (ok bool) {
	c.Store.Update(func(tx *sql.Tx) error {
		res, err := tx.Exec(`UPDATE chats SET push_sent=?1 WHERE id=?2 AND (?3='' OR push_sent=?3)`, is, chat, was)
		if err == nil {
			n, _ := res.RowsAffected()
			ok = n > 0
		}
		return err
	})
	return
}

// reconcileDevicePush does the same for the address where an account's device
// hears what its person read elsewhere, and of invitations to them.
func (c *Client) reconcileDevicePush(ctx context.Context, reg pushRegistration, can func(string) ([]string, bool)) error {
	acc, has := c.loadAccount(), c.Store.Config(pushDeviceConfig)
	if acc == nil || reg.Token == "" && has == "" {
		return nil
	}
	envs, ok := can(acc.HomeServer)
	if !ok {
		return nil
	}
	want, tag := "", ""
	if reg.Token != "" && slices.Contains(envs, reg.Environment) {
		if h, err := c.health(ctx, acc.HomeServer); err != nil {
			return err
		} else if h.Invitations > 0 { // one that learns this later is told then
			var err error
			if tag, err = c.pushDeviceTag(); err != nil {
				return err
			}
		}
		b, _ := json.Marshal([]any{reg, acc.DeviceToken, c.epoch(acc.HomeServer), tag})
		want = cryptokit.Hash(string(b))
	}
	if want == has {
		return nil
	}
	if len(envs) > 0 {
		var err error
		if want == "" {
			err = c.call(ctx, "DELETE", acc.HomeServer, "/v1/devices/current/push", acc.DeviceToken, nil, nil)
		} else {
			err = c.call(ctx, "PUT", acc.HomeServer, "/v1/devices/current/push", acc.DeviceToken, proto.PutDevicePush{Token: reg.Token, Environment: reg.Environment, Tag: tag}, nil)
		}
		if err != nil {
			return err
		}
	}
	return c.Store.SetConfig(pushDeviceConfig, want)
}

// pushDeviceTag is what a push about an invitation carries, to tell it from one
// about a chat. It is as random as those.
func (c *Client) pushDeviceTag() (tag string, err error) {
	err = c.Store.Update(func(tx *sql.Tx) error {
		if tx.QueryRow(`SELECT value FROM config WHERE key=?`, pushDeviceTagConfig).Scan(&tag); tag != "" {
			return nil
		}
		tag = cryptokit.ID()
		_, err := tx.Exec(`INSERT INTO config VALUES(?,?)`, pushDeviceTagConfig, tag)
		return err
	})
	return
}

// pushResult sums up where things stand. A server that is out of reach is not
// a failure: what it has not heard counts as waiting.
func (c *Client) pushResult(err error) (*PushView, error) {
	if refusal(err) == proto.ErrDeviceRemoved {
		return nil, accountRefusal(err)
	}
	reg, plans, err := c.pushPlans("")
	if err != nil {
		return nil, err
	}
	v := &PushView{Registered: reg.Token != "", Environment: reg.Environment}
	for _, p := range plans {
		c.mu.Lock()
		envs, known := c.pushes[p.ch.Server]
		c.mu.Unlock()
		none := v.Registered && known && !slices.Contains(envs, reg.Environment)
		switch {
		case none && p.off:
			v.Off++
		case none:
			v.Unavailable++
		case p.want != p.has:
			v.Waiting++
		case p.off:
			v.Off++
		default:
			v.Chats++
		}
	}
	return v, nil
}

// pushedElsewhere lists this phone's chats on servers that do not know its
// account, which signing out says nothing to.
func (c *Client) pushedElsewhere(acc *AccountState) (out []*chatRow) {
	_, plans, _ := c.pushPlans("")
	for _, p := range plans {
		if p.ch.Server != acc.HomeServer && p.has != "" {
			out = append(out, p.ch)
		}
	}
	return
}

func (c *Client) stopPushes(ctx context.Context, chats []*chatRow) {
	down := map[string]bool{}
	for _, ch := range chats {
		if !down[ch.Server] {
			down[ch.Server] = c.call(ctx, "DELETE", ch.Server, "/v1/chats/"+ch.ID+"/push", ch.Credential, nil, nil) == errOffline
		}
	}
}

// --- A push arrives ---

// PushWake fetches the one chat a push is about and says whether to tell the
// person, by the rules that decide it for a running Listen. It claims what it
// answers, so each message notifies once.
func (c *Client) PushWake(ctx context.Context, tag string) (*PushWakeView, error) {
	return c.wakeForPush(ctx, tag, false)
}

// PushBackground fetches the one chat a background push is about without
// claiming any wakes, so a phone can remove notifications that show a deleted
// message and set its badge right.
func (c *Client) PushBackground(ctx context.Context, tag string) (*PushWakeView, error) {
	return c.wakeForPush(ctx, tag, true)
}

func (c *Client) wakeForPush(ctx context.Context, tag string, background bool) (*PushWakeView, error) {
	if !proto.ValidPushTag(tag) {
		return nil, fail("bad_tag", "A push tag is 32 lowercase hex digits.")
	}
	if tag == c.Store.Config(pushDeviceTagConfig) {
		if background {
			return &PushWakeView{UnreadTotal: c.unreadTotal()}, nil
		}
		return c.invitationWake(ctx, &PushWakeView{})
	}
	var id string
	if c.Store.View(func(tx *sql.Tx) error { return tx.QueryRow(`SELECT id FROM chats WHERE push_tag=?`, tag).Scan(&id) }) != nil {
		return &PushWakeView{UnreadTotal: c.unreadTotal()}, nil
	}
	v, moved, err := c.pushWake(ctx, id, background)
	if err != nil || v.Wake != nil || v.Offline || v.DeviceRemoved {
		return v, err
	}
	// It may be about a chat beside this one that the server has not been told
	// of from here, or that this phone has only now heard of.
	var beside []string
	if err := c.Store.View(func(tx *sql.Tx) (err error) {
		beside, err = idsOf(tx, `SELECT id FROM chats WHERE grp=? AND state=? AND person<>'' AND push_sent='' ORDER BY created, rowid`, id, Active)
		return
	}); err != nil {
		return nil, err
	}
	for _, id := range beside {
		new, newMoved, err := c.pushWake(ctx, id, background)
		if err != nil {
			return nil, err
		}
		if !background && new.Wake != nil && v.Wake == nil {
			v = new
		} else if background && !moved && newMoved && len(new.Deleted) > 0 {
			v, moved = new, true
		}
		c.reconcilePush(ctx, id, nil)
		if !background && v.Wake != nil {
			break // each of the others has a push of its own
		}
	}
	if background && len(beside) > 0 {
		v.UnreadTotal = c.unreadTotal()
	}
	return v, nil
}

func (c *Client) pushWake(ctx context.Context, id string, background bool) (*PushWakeView, bool, error) {
	v := &PushWakeView{Found: true, Chat: id}
	ch, err := c.Store.Chat(id)
	if err != nil {
		return nil, false, err
	}
	before := ch.Cursor
	if !background && ch.State == Active && ch.Person != "" {
		// Before fetching, so that what arrives now counts as new.
		if err := c.Store.Update(func(tx *sql.Tx) error { return wakeRow(tx, ch, "") }); err != nil {
			return nil, false, err
		}
	}
	if !c.Local {
		err := c.syncChat(ctx, id, -1)
		if refusal(err) == proto.ErrDeviceRemoved {
			v.DeviceRemoved = true
			return v, false, nil
		}
		v.Offline = err != nil
	}
	if ch, err = c.Store.Chat(id); err != nil {
		return nil, false, err
	}
	unread, hushed := 0, true
	if err := c.Store.View(func(tx *sql.Tx) error {
		r, err := c.loadRoster(tx, ch)
		if err != nil {
			return err
		}
		v.Title, v.Group, unread = r.displayTitle(), r.groupTitle(tx), r.unread(tx)
		v.Deleted, err = idsOf(tx, `SELECT id FROM entries WHERE chat=? AND kind=? ORDER BY pos DESC, rowid DESC LIMIT 200`, id, deletedKind)
		if err != nil {
			return err
		}
		return tx.QueryRow(`SELECT mode='nothing' OR snooze_until>? FROM agents WHERE chat=? AND name=''`, c.now(), id).Scan(&hushed)
	}); err != nil && err != sql.ErrNoRows {
		return nil, false, err
	}
	if !background && ch.State == Active && ch.Person != "" {
		// No time to wait for more. The gathering is over before it starts.
		claim, _, err := c.wake(ch, "", 0, map[string]time.Time{id + " ": {}})
		if err != nil {
			return nil, false, err
		}
		if claim != nil {
			if err := c.commitWake(claim); err != nil {
				return nil, false, err
			}
			v.Wake = claim.wake
			if ms := v.Wake.Messages; len(ms) > pushWakeMessages {
				v.Wake.Messages = ms[len(ms)-pushWakeMessages:]
			}
		}
		// Out of reach, something did happen and nobody knows what.
		v.ShouldNotify = v.Wake != nil || v.Offline && !hushed
	}
	v.AlreadyRead = unread == 0 && !v.ShouldNotify && !v.Offline
	v.UnreadTotal = c.unreadTotal()
	return v, ch.Cursor > before, nil
}

// unread is how many messages the person has left to read, as a Chat counts them.
func (r *roster) unread(tx *sql.Tx) (n int) {
	tx.QueryRow(`SELECT COUNT(*) FROM entries WHERE chat=? `+othersSQL+unreadSQL+theirsSQL, readerOf(tx, r, "").with(r.ch.ID)...).Scan(&n)
	return
}

func (c *Client) unreadTotal() (n int) {
	chats, _ := c.Store.Chats()
	c.Store.View(func(tx *sql.Tx) error {
		for _, ch := range chats {
			if ch.State != Active || ch.Person == "" {
				continue
			}
			if r, err := c.loadRoster(tx, ch); err == nil {
				left, marked := r.unread(tx), 0
				tx.QueryRow(`SELECT marked FROM markers WHERE chat=? AND member=''`, ch.ID).Scan(&marked)
				n += max(left, marked) // marked unread counts as one, as in the app
			}
		}
		return nil
	})
	return
}

// --- Read on one device, gone on the others ---

// readMark is what one device tells the others, once opened. Each chat has the
// person's part of its own marker, and the epoch its positions belong to.
type readMark struct {
	Chats map[string]readMarkChat `json:"chats"`
}

type readMarkChat struct {
	Epoch  string          `json:"epoch"`
	Marker json.RawMessage `json:"marker"`
}

// notePersonRead returns what to run once a marker of the person's has moved.
// Only reading what someone else wrote is worth telling the other devices. An
// agent's reading never gets here, and neither does what they told us.
func (c *Client) notePersonRead(tx *sql.Tx, ch *chatRow) func() {
	if acc, err := loadAccountTx(tx); err != nil || acc == nil {
		return func() {}
	}
	left := func() (n int) {
		if r, err := c.loadRoster(tx, ch); err == nil {
			tx.QueryRow(`SELECT COUNT(*) FROM entries WHERE chat=? `+othersSQL+unreadSQL, readerOf(tx, r, "").with(ch.ID)...).Scan(&n)
		}
		return
	}
	before := left()
	return func() {
		if before > 0 && left() < before {
			tx.Exec(`INSERT INTO config VALUES(?,'1') ON CONFLICT(key) DO UPDATE SET value=CAST(CAST(value AS INTEGER)+1 AS TEXT)`, readGenConfig)
		}
	}
}

// PublishReadMark tells the person's other devices what they have read here,
// if that has changed since the last time.
func (c *Client) PublishReadMark(ctx context.Context) (*ReadMarksView, error) {
	acc, err := c.requireAccount()
	if err != nil {
		return nil, err
	}
	v := &ReadMarksView{ChatsRead: []ReadChat{}, UnreadTotal: c.unreadTotal()}
	gen := c.Store.Config(readGenConfig)
	if gen == "" {
		return v, nil
	}
	envs, err := c.pushesTo(ctx, acc.HomeServer)
	if err != nil {
		return nil, accountRefusal(err)
	}
	epoch := c.epoch(acc.HomeServer)
	state := gen + " " + epoch
	if c.Store.Config(readSentConfig) == state {
		return v, nil
	}
	if len(envs) > 0 { // otherwise no phone is waiting to hear of it
		plain, err := c.ownReadMark()
		if err != nil {
			return nil, err
		}
		sealed, err := proto.SealReadMark(acc.VaultKey, acc.AccountID, acc.DeviceID, plain)
		if err != nil {
			return nil, err
		}
		if err := c.call(ctx, "PUT", acc.HomeServer, "/v1/devices/current/read-mark", acc.DeviceToken, proto.PutReadMark{Marker: sealed, Epoch: epoch}, nil); err != nil {
			if refusal(err) == proto.ErrRestored {
				err = errOffline // it was restored just now, so try again
			}
			return nil, accountRefusal(err)
		}
		v.Published = true
	}
	return v, c.Store.SetConfig(readSentConfig, state)
}

// ownReadMark gathers the person's markers, the chats they read latest first,
// until the mark is as large as it may be.
func (c *Client) ownReadMark() ([]byte, error) {
	type read struct {
		id   string
		at   int64
		mark readMarkChat
	}
	var all []read
	chats, err := c.Store.Chats()
	if err != nil {
		return nil, err
	}
	err = c.Store.View(func(tx *sql.Tx) error {
		for _, ch := range chats {
			m := ownMarks(tx, ch.ID)[""]
			last := m.chat()
			for _, pos := range m.Threads {
				last = max(last, pos)
			}
			if ch.State != Active || ch.Person == "" || ch.Epoch == "" || last == 0 {
				continue
			}
			r := read{id: ch.ID, mark: readMarkChat{ch.Epoch, sealedMarks(map[string]marks{"": m})}}
			tx.QueryRow(`SELECT at FROM entries WHERE chat=? AND pos<=? `+quietSQL+`ORDER BY pos DESC LIMIT 1`, ch.ID, last).Scan(&r.at)
			all = append(all, r)
		}
		return nil
	})
	if err != nil {
		return nil, err
	}
	sort.SliceStable(all, func(i, j int) bool { return all[i].at > all[j].at })
	out, size := readMark{Chats: map[string]readMarkChat{}}, 16
	for _, r := range all {
		b, _ := json.Marshal(r.mark)
		if n := len(b) + len(r.id) + 4; size+n <= readMarkPlain {
			out.Chats[r.id], size = r.mark, size+n
		}
	}
	return json.Marshal(out)
}

// SyncReadMarks asks once what the person has read on their other devices and
// moves their markers here up to there. An agent's markers never move.
func (c *Client) SyncReadMarks(ctx context.Context) (*ReadMarksView, error) {
	acc, err := c.requireAccount()
	if err != nil {
		return nil, err
	}
	var res proto.ReadMarksResponse
	if err := c.call(ctx, "GET", acc.HomeServer, "/v1/accounts/read-marks", acc.DeviceToken, nil, &res); err != nil {
		return nil, accountRefusal(err)
	}
	v := &ReadMarksView{ChatsRead: []ReadChat{}}
	told := map[string][]readMarkChat{}
	for _, m := range res.Marks {
		plain, err := proto.OpenReadMark(acc.VaultKey, acc.AccountID, m.DeviceID, m.Marker)
		var mark readMark
		if err != nil || json.Unmarshal(plain, &mark) != nil {
			continue
		}
		for id, ch := range mark.Chats {
			told[id] = append(told[id], ch)
		}
	}
	err = c.Store.Update(func(tx *sql.Tx) error {
		for id, marks := range told {
			ch, err := scanChat(tx.QueryRow(`SELECT `+chatCols+` FROM chats WHERE id=?`, id))
			if err != nil || ch.State != Active || ch.Person == "" {
				continue
			}
			r, err := c.loadRoster(tx, ch)
			if err != nil {
				return err
			}
			before, known := r.unread(tx), false
			for _, m := range marks {
				if m.Epoch == ch.Epoch { // otherwise its positions mean something else
					known = true
					mergeOwnMarksTx(tx, id, personOnly(openedMarks(m.Marker)))
				}
			}
			if !known {
				continue
			}
			left := r.unread(tx)
			if left != before {
				touch(tx, id)
			}
			v.ChatsRead = append(v.ChatsRead, ReadChat{id, ownMarks(tx, id)[""].chat(), left})
		}
		return nil
	})
	if err != nil {
		return nil, err
	}
	sort.Slice(v.ChatsRead, func(i, j int) bool { return strings.Compare(v.ChatsRead[i].Chat, v.ChatsRead[j].Chat) < 0 })
	v.UnreadTotal = c.unreadTotal()
	return v, nil
}

func personOnly(all map[string]marks) map[string]marks { return map[string]marks{"": all[""]} }

// readWatch decides when a listener publishes what its person has read: once
// they have stopped for a moment, so that several chats make one write.
type readWatch struct {
	gen         string
	at, latest  time.Time
	failedPause time.Duration
}

const (
	readSettle = 3 * time.Second
	readWait   = 30 * time.Second // for someone who never stops
)

func (w *readWatch) look(c *Client) {
	gen := c.Store.Config(readGenConfig)
	if sent, _, _ := strings.Cut(c.Store.Config(readSentConfig), " "); gen == "" || gen == sent || gen == w.gen {
		return
	}
	now := time.Now()
	if w.at.IsZero() {
		w.latest = now.Add(readWait)
	}
	w.gen, w.at = gen, now.Add(readSettle)
	if w.at.After(w.latest) {
		w.at = w.latest
	}
}

func (w *readWatch) due() bool { return !w.at.IsZero() && !time.Now().Before(w.at) }

func (w *readWatch) done(err error) {
	if err == nil {
		*w = readWatch{gen: w.gen}
		return
	}
	w.failedPause = min(max(w.failedPause*2, time.Second), 5*time.Minute)
	w.at = time.Now().Add(w.failedPause)
}
