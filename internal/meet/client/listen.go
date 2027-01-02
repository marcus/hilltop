package client

import (
	"bufio"
	"bytes"
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"net/http"
	"slices"
	"sort"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/meet/proto"
)

// Event is one line of the long-lived stream every front end sits on.
//
//	ready           the stream is attached; load what you show, then apply events
//	message         an entry arrived or was sent
//	reacted         the reactions to a message or its words changed; Message is all of it as it is now
//	changed         something else about a chat changed; View is its new summary
//	group           a group or something in it changed; Group is how it is now
//	connection      a server became reachable or unreachable
//	wake            an agent or the person should look at a chat (only with
//	                ListenOptions.As or Me)
//	progress        a file in a message on its way out has got this far
//	device_removed  this device was removed from its account and wiped locally
//	vault_changed   the account vault was updated and reconciled
//	pairing         another device requested QR pairing approval
//	devices_changed the account's active device list changed
//	invitation      someone invited this person by username, or an invitation
//	                was answered or ended; Invitation says which
//	account         whether the account is open to invitations changed
type Event struct {
	Type    string     `json:"type"`
	Chat    string     `json:"chat,omitempty"`
	Message *Message   `json:"message,omitempty"`
	View    *ChatView  `json:"view,omitempty"`
	Group   *GroupView `json:"group,omitempty"`
	Server  string     `json:"server,omitempty"`
	Online  *bool      `json:"online,omitempty"`
	Wake    *Wake      `json:"wake,omitempty"`

	Progress   *Progress `json:"progress,omitempty"`
	PairingID  string    `json:"pairing_id,omitempty"`
	DevicesRev int64     `json:"devices_rev,omitempty"`
	VaultVer   int64     `json:"vault_ver,omitempty"`

	Invitation *InvitationView `json:"invitation,omitempty"`
	Account    *AccountView    `json:"account,omitempty"`
}

// Wake tells an agent why to look and at what, or a person when Agent is empty.
type Wake struct {
	Chat     string    `json:"chat,omitempty"`
	Agent    string    `json:"agent,omitempty"`
	Title    string    `json:"title"`
	Group    string    `json:"group_title,omitempty"`
	Reason   string    `json:"reason"` // joined, mention, reply, thread, answer or message
	Messages []Message `json:"messages"`
	// Context carries a few preceding messages from the same chat or thread.
	Context []Message `json:"context,omitempty"`
	Next    string    `json:"next"` // the command that shows everything unread
	// Thread is where the reason is, when that is a thread and not the chat.
	// ReplyTo is the message ID to pass to --reply when answering in that thread.
	// Answer is the command that answers an agent's reason in the same place.
	Thread  string `json:"thread,omitempty"`
	ReplyTo string `json:"reply_to,omitempty"`
	Answer  string `json:"answer,omitempty"`
	// While agents wait for their name in the chat, only a mention wakes one.
	AgentsPaused bool `json:"agents_paused,omitempty"`
}

type ListenOptions struct {
	As        string        // emit wakes for this agent
	Me        bool          // emit wakes for the person, which an app shows as notifications
	WakesOnly bool          // emit nothing but wakes
	Once      bool          // stop and return nil after emitting the first wake (and omit ready when WakesOnly)
	WakeDelay time.Duration // messages arriving this close together make one wake
}

const (
	wakeContextLimit = 5
	wakeClaimLease   = 10 * time.Second
)

var errOnceDone = errors.New("wake emitted")

type wakeClaim struct {
	chat       string
	name       string
	token      string
	joined     bool
	oldCursor  int64
	nextCursor int64
	wake       *Wake
}

type streamMsg struct {
	server  string
	online  bool
	changes []proto.ChatChange
	account *proto.AccountChange
	asks    []proto.Ask
}

type seen struct {
	pos, changed int64
	reactions    map[string]string // those waiting to be sent, and to which message
}

// Listen keeps the profile in step with its servers and reports what
// changes, until ctx ends. It asks a server nothing while nothing happens:
// each server holds one stream open and says which chats moved. Changes other
// processes make to the profile are noticed locally.
func (c *Client) Listen(ctx context.Context, opt ListenOptions, emit func(Event) error) error {
	if opt.WakeDelay <= 0 {
		opt.WakeDelay = 2 * time.Second
	}
	chats, err := c.Store.Chats()
	if err != nil {
		return err
	}
	onceDone := false
	emitted := map[string]seen{}
	for _, ch := range chats {
		_, waiting, err := c.reactedSince(ch.ID, ch.Cursor, nil)
		if err != nil {
			return err
		}
		emitted[ch.ID] = seen{ch.Cursor, ch.Changed, waiting}
	}
	groups := toldGroups{}
	if _, err := c.changedGroups(groups, nil); err != nil {
		return err
	}
	invited := toldInvitations{}
	invited.news(c)
	if opt.As != "" {
		found := false
		c.Store.View(func(tx *sql.Tx) error {
			var n int
			tx.QueryRow(`SELECT COUNT(*) FROM agents WHERE name=? COLLATE NOCASE`, opt.As).Scan(&n)
			found = n > 0
			return nil
		})
		if !found {
			return fail("no_agent", "No agent called "+opt.As+" is in any chat from this computer. Join or `bring` it first.")
		}
		if err := c.Store.Update(func(tx *sql.Tx) error { return c.moveHere(tx, opt.As) }); err != nil {
			return err
		}
		for _, ch := range chats { // it may have been added somewhere before it lived here
			if ch.State != Active {
				continue
			}
			if err := c.answerAdded(ctx, ch); err != nil {
				return err
			}
			if err := c.keepAgents(ctx, ch); err != nil {
				return err
			}
		}
		done := c.listening(opt.As)
		defer func() { done(onceDone || ctx.Err() == context.DeadlineExceeded) }()
	}
	if opt.Me && len(chats) > 0 {
		if err := c.Store.Update(func(tx *sql.Tx) error {
			for _, ch := range chats {
				if err := wakeRow(tx, ch, ""); err != nil {
					return err
				}
			}
			return nil
		}); err != nil {
			return err
		}
	}
	out := func(e Event) error {
		if opt.WakesOnly && e.Type != "wake" && (e.Type != "ready" || opt.Once) {
			return nil
		}
		return emit(e)
	}
	if err := out(Event{Type: "ready"}); err != nil {
		return err
	}

	msgs := make(chan streamMsg, 64)
	type running struct {
		key    string
		cancel context.CancelFunc
	}
	streams := map[string]*running{}
	defer func() {
		for _, r := range streams {
			r.cancel()
		}
	}()
	online := map[string]bool{}
	told := map[string]bool{}           // servers whose connection has been reported
	deadlines := map[string]time.Time{} // chat and member -> when a gathered wake goes out
	waiting := false                    // a wake is gathering or snoozed

	reconcile := func() {
		chats, _ := c.Store.Chats()
		acc := c.loadAccount()
		want := map[string][]proto.StreamChat{}
		wantAccount := map[string]string{}
		if acc != nil {
			// Always watch the home server while signed in, even with 0 chats.
			wantAccount[acc.HomeServer] = acc.DeviceToken
			if want[acc.HomeServer] == nil {
				want[acc.HomeServer] = []proto.StreamChat{}
			}
		}
		for _, ch := range chats {
			// A chat being left still needs its server: the leaving waits
			// to be sent, and may be the only reason to connect at all.
			if ch.State == Active || ch.State == Leaving {
				want[ch.Server] = append(want[ch.Server], proto.StreamChat{Chat: ch.ID, Credential: c.chatBearer(ch)})
			}
		}
		for server, r := range streams {
			if _, ok := want[server]; !ok {
				r.cancel()
				delete(streams, server)
			}
		}
		for server, list := range want {
			sort.Slice(list, func(i, j int) bool { return list[i].Chat < list[j].Chat })
			acctDev := wantAccount[server]
			var key strings.Builder
			key.WriteString(acctDev)
			for _, x := range list {
				key.WriteString("|" + x.Chat + ":" + cryptokit.Hash(x.Credential)[:12])
			}
			if r := streams[server]; r != nil && r.key == key.String() {
				continue
			} else if r != nil {
				r.cancel()
			}
			sctx, cancel := context.WithCancel(ctx)
			streams[server] = &running{key.String(), cancel}
			go c.stream(sctx, server, list, acctDev, msgs)
		}
	}

	report := func() error {
		if err := reopen(c.Store); err != nil {
			return err
		}
		chats, err := c.Store.Chats()
		if err != nil {
			return err
		}
		waiting = false
		for _, ch := range chats {
			was, known := emitted[ch.ID]
			if !known {
				was = seen{ch.Cursor, -1, nil}
			}
			if ch.Changed != was.changed {
				ms, err := c.queryAs(ch, opt.As, `AND pos>? `+quietSQL+`ORDER BY pos`, was.pos)
				if err != nil {
					return err
				}
				for i := range ms {
					if err := out(Event{Type: "message", Chat: ch.ID, Message: &ms[i]}); err != nil {
						return err
					}
				}
				reacted, waiting, err := c.reactedSince(ch.ID, was.pos, was.reactions)
				if err != nil {
					return err
				}
				for _, id := range reacted {
					if slices.ContainsFunc(ms, func(m Message) bool { return m.ID == id }) {
						continue // it has just gone out with them
					}
					m, err := c.wholeMessage(ch.ID, opt.As, id)
					var none *Error
					if errors.As(err, &none) && none.Code == "no_message" {
						continue // from before this seat joined, or lost in a restore
					} else if err != nil {
						return err
					}
					if m.Kind != "message" {
						continue
					}
					if err := out(Event{Type: "reacted", Chat: ch.ID, Message: m}); err != nil {
						return err
					}
				}
				v, err := c.chatView(ch.ID, !online[ch.Server])
				if err != nil {
					return err
				}
				if err := out(Event{Type: "changed", Chat: ch.ID, View: v}); err != nil {
					return err
				}
				emitted[ch.ID] = seen{ch.Cursor, ch.Changed, waiting}
			}
			var who []string
			if opt.As != "" {
				who = append(who, opt.As)
			}
			if opt.Me && ch.Person != "" {
				who = append(who, "")
			}
			for _, as := range who {
				if ch.State != Active {
					break
				}
				claim, pending, err := c.wake(ch, as, opt.WakeDelay, deadlines)
				if err != nil {
					return err
				}
				waiting = waiting || pending
				if claim != nil {
					if err := emit(Event{Type: "wake", Chat: ch.ID, Wake: claim.wake}); err != nil {
						c.releaseWake(claim)
						return err
					}
					if err := c.commitWake(claim); err != nil {
						return err
					}
					if claim.joined {
						waiting = true
					}
					if opt.Once {
						return errOnceDone
					}
				}
			}
		}
		if opt.WakesOnly {
			return nil
		}
		changed, err := c.changedGroups(groups, online)
		if err != nil {
			return err
		}
		for i := range changed {
			if err := out(Event{Type: "group", Group: &changed[i]}); err != nil {
				return err
			}
		}
		if opt.As != "" {
			return nil // invitations are between people
		}
		for _, e := range invited.news(c) {
			if err := out(e); err != nil {
				return err
			}
		}
		return nil
	}

	// A fetch or a send that fails while the stream stays up would otherwise
	// wait for the chat's next change. It is tried again, with a growing pause.
	type again struct {
		at    time.Time
		pause time.Duration
	}
	retry := map[string]again{}
	// Chats a stream was refused although they are still there, as one can be
	// for a moment after another device starts it. The stream says nothing
	// more about them, so it is opened again, with a growing pause.
	unheard := map[string]again{}
	var rotRetry, inviteRetry again
	// Where phones are told, and what the person has read for their other
	// devices, go out beside everything else.
	pushDue, pushRetry := true, again{}
	reading := readWatch{}
	reading.look(c)
	var lastDevicesRev int64
	if acc := c.loadAccount(); acc != nil {
		lastDevicesRev = acc.DevicesRev
	}
	try := func(id string, rev int64) bool {
		err := c.syncChat(ctx, id, rev)
		if refusal(err) == proto.ErrDeviceRemoved {
			delete(retry, id)
			return true
		}
		if err == nil || ctx.Err() != nil {
			delete(retry, id)
			return false
		}
		pause := min(max(retry[id].pause*2, time.Second), 30*time.Second)
		retry[id] = again{time.Now().Add(pause), pause}
		return false
	}

	// Files go up beside everything else, a few at a time, so that messages
	// keep coming and going meanwhile. One that fails is tried again like a
	// fetch, from where it stopped.
	type upload struct {
		chat, entry string
		progress    *Progress
		err         error
	}
	uploads := make(chan upload, 16)
	// Stopping lets go of what is half sent. Whoever goes on with it, or sends
	// something after it, would otherwise wait until the claim runs out.
	uctx, halt := context.WithCancel(ctx)
	var going sync.WaitGroup
	defer func() { halt(); going.Wait() }()
	sending := map[[2]string]bool{}
	resend := map[[2]string]again{}
	coming, later := map[string]bool{}, map[string]again{} // pictures, by hash
	wipeRemoved := func(server string) error {
		halt()
		going.Wait()
		for sr, r := range streams {
			r.cancel()
			delete(streams, sr)
		}
		for {
			select {
			case <-uploads:
			default:
				goto drained
			}
		}
	drained:
		clear(sending)
		clear(coming)
		clear(resend)
		clear(retry)
		clear(unheard)
		clear(emitted)
		clear(groups)
		invited = toldInvitations{}
		rotRetry, inviteRetry = again{}, again{}
		pushRetry, reading = again{}, readWatch{}
		lastDevicesRev = 0
		uctx, halt = context.WithCancel(ctx)
		_ = c.wipeLocal(nil)
		return out(Event{Type: "device_removed", Server: server})
	}
	// Files that go straight are given beside everything else too.
	var giving atomic.Int32
	startGiving := func(ask proto.Ask) {
		if giving.Add(1) > 8 {
			giving.Add(-1)
			return // someone else may have it, or they ask again
		}
		curCtx := uctx
		going.Add(1)
		go func() {
			defer going.Done()
			defer giving.Add(-1)
			c.give(curCtx, ask)
		}()
	}
	var dropped time.Time
	dropOld := func() {
		if time.Since(dropped) < 24*time.Hour {
			return
		}
		dropped = time.Now()
		going.Add(1)
		go func() { defer going.Done(); c.dropGiven(); c.dropPictures() }()
	}
	dropOld()
	startUploads := func() {
		for _, u := range c.waitingUploads() {
			ch, err := c.Store.Chat(u[0])
			if err != nil || !online[ch.Server] || ch.Epoch != c.epoch(ch.Server) || sending[u] || len(sending) >= 3 || time.Now().Before(resend[u].at) {
				continue
			}
			sending[u] = true
			curCtx := uctx
			going.Add(1)
			go func() {
				defer going.Done()
				pass := func(up upload) {
					select {
					case uploads <- up:
					case <-curCtx.Done():
					}
				}
				err := c.upload(curCtx, u[0], u[1], func(p Progress) { pass(upload{chat: u[0], entry: u[1], progress: &p}) })
				pass(upload{chat: u[0], entry: u[1], err: err})
			}()
		}
	}

	// Pictures of the members and groups come beside everything else too. Only an app shows
	// them. One that can't be had is asked for less and less often.
	type fetched struct {
		hash string
		err  error
	}
	pictures := make(chan fetched, 4)
	lookedAt, lacking := int64(-1), false
	startPictures := func() {
		if opt.WakesOnly || opt.As != "" || len(coming) >= 4 {
			return
		}
		var now int64
		c.Store.View(func(tx *sql.Tx) error {
			return tx.QueryRow(`SELECT COALESCE(SUM(changed), 0) FROM chats`).Scan(&now)
		})
		if now == lookedAt && !lacking {
			return
		}
		lookedAt = now
		all := c.wantedPictures("")
		lacking = len(all) > 0
		for _, w := range all {
			hash := w.p.hash()
			if len(coming) >= 4 || coming[hash] || !online[w.chat.Server] || time.Now().Before(later[hash].at) {
				continue
			}
			coming[hash] = true
			curCtx := uctx
			going.Add(1)
			go func() {
				defer going.Done()
				err := c.fetchPicture(curCtx, w)
				select {
				case pictures <- fetched{hash, err}:
				case <-curCtx.Done():
				}
			}()
		}
	}

	ears := ears{}
	ears.listen(c)
	tick := time.NewTicker(time.Second)
	defer tick.Stop()
	version := c.Store.Version()
	dirty := true
	for {
		if dirty {
			reconcile()
			if err := report(); err != nil {
				if onceDone = errors.Is(err, errOnceDone); onceDone {
					return nil
				}
				return err
			}
		}
		dirty = true
		select {
		case <-ctx.Done():
			return nil
		case m := <-msgs:
			if streams[m.server] == nil {
				continue
			}
			pushDue = true
			// Check device revocation FIRST before any reconnect push/rotation.
			if ac := m.account; ac != nil && ac.Gone == proto.ErrDeviceRemoved {
				if err := wipeRemoved(m.server); err != nil {
					return err
				}
				continue
			}
			// The first result for a server is reported either way, so an
			// app started with no connection is told so.
			if m.online != online[m.server] || !told[m.server] {
				wasOnline := online[m.server]
				online[m.server], told[m.server] = m.online, true
				c.forgetPushesTo(m.server) // it may have been updated meanwhile
				on := m.online
				if err := out(Event{Type: "connection", Server: m.server, Online: &on}); err != nil {
					return err
				}
				if m.online && !wasOnline {
					c.flushPendingRevocations(ctx)
					if acc := c.loadAccount(); acc != nil {
						if acc.HomeServer == m.server && acc.isDirty() {
							if _, err := c.pushVault(ctx); refusal(err) == proto.ErrDeviceRemoved {
								if err := wipeRemoved(m.server); err != nil {
									return err
								}
								continue
							}
						}
						if len(acc.PendingRotations) > 0 {
							if _, err := c.rotatePendingCredentials(ctx); refusal(err) == proto.ErrDeviceRemoved {
								if err := wipeRemoved(m.server); err != nil {
									return err
								}
								continue
							}
						}
					}
				}
			}
			if ac := m.account; ac != nil {
				if acc := c.loadAccount(); acc != nil {
					if ac.VaultVer > 0 && (ac.VaultVer != acc.VaultVer || acc.isDirty()) {
						chatsChanged, err := c.SyncVault(ctx)
						if refusal(err) == proto.ErrDeviceRemoved {
							if err := wipeRemoved(m.server); err != nil {
								return err
							}
							continue
						}
						if err == nil {
							after := c.loadAccount()
							ver := ac.VaultVer
							if after != nil {
								ver = after.VaultVer
							}
							if err := out(Event{Type: "vault_changed", Server: m.server, VaultVer: ver}); err != nil {
								return err
							}
							if chatsChanged {
								reconcile()
							}
							if after != nil && len(after.PendingRotations) > 0 {
								if _, err := c.rotatePendingCredentials(ctx); refusal(err) == proto.ErrDeviceRemoved {
									if err := wipeRemoved(m.server); err != nil {
										return err
									}
									continue
								}
							}
						}
					}
					if ac.InvitationsRev > 0 && ac.InvitationsRev != acc.InvitationsRev {
						err := c.fetchInvitations(ctx)
						if refusal(err) == proto.ErrDeviceRemoved {
							if err := wipeRemoved(m.server); err != nil {
								return err
							}
							continue
						}
						if inviteRetry = (again{}); err != nil {
							inviteRetry = again{time.Now().Add(time.Second), time.Second}
						}
					}
					if ac.Pairing != "" {
						if err := out(Event{Type: "pairing", Server: m.server, PairingID: ac.Pairing}); err != nil {
							return err
						}
					}
					if ac.DevicesRev > 0 && (ac.DevicesRev > acc.DevicesRev || ac.DevicesRev > lastDevicesRev) {
						if ac.DevicesRev > acc.DevicesRev {
							_ = c.updateAccount(func(a *AccountState) error {
								if ac.DevicesRev > a.DevicesRev {
									a.DevicesRev = ac.DevicesRev
								}
								return nil
							})
						}
						lastDevicesRev = ac.DevicesRev
						if err := out(Event{Type: "devices_changed", Server: m.server, DevicesRev: ac.DevicesRev}); err != nil {
							return err
						}
					}
				}
			}
			for _, ask := range m.asks {
				startGiving(ask)
			}
			for _, ch := range m.changes {
				if ch.Gone == proto.ErrDeviceRemoved {
					if acc := c.loadAccount(); acc != nil && acc.HomeServer == m.server {
						if err := wipeRemoved(m.server); err != nil {
							return err
						}
						break
					}
				}
				local, err := c.Store.Chat(ch.Chat)
				if err != nil {
					continue
				}
				var queued int
				c.Store.View(func(tx *sql.Tx) error {
					return tx.QueryRow(`SELECT (SELECT COUNT(*) FROM outbox WHERE chat=?1) + (SELECT COUNT(*) FROM uploads WHERE chat=?1 AND state='sent') + (SELECT COUNT(*) FROM chats WHERE id=?1 AND (`+iconBehindSQL+` OR `+artBehindSQL+`))`, ch.Chat).Scan(&queued)
				})
				if ch.Chats != 0 && ch.Chats != local.GroupRev {
					ch.Rev = -1 // the state says which chats there are now
				}
				if ch.Gone != "" || ch.Head > local.Cursor || ch.Rev != local.Rev || queued > 0 || local.Epoch != c.epoch(m.server) || (local.Person == "" && c.loadAccount() != nil) {
					if try(ch.Chat, ch.Rev) {
						if err := wipeRemoved(m.server); err != nil {
							return err
						}
						break
					}
				}
				if ch.Gone == "" {
					delete(unheard, ch.Chat)
				} else if local, err = c.Store.Chat(ch.Chat); err == nil && (local.State == Active || local.State == Leaving) {
					pause := min(max(unheard[ch.Chat].pause*2, time.Second), 5*time.Minute)
					unheard[ch.Chat] = again{time.Now().Add(pause), pause}
				}
			}
		case u := <-uploads:
			if u.progress != nil {
				if err := out(Event{Type: "progress", Chat: u.chat, Progress: u.progress}); err != nil {
					return err
				}
				dirty = false
				continue
			}
			key := [2]string{u.chat, u.entry}
			delete(sending, key)
			if refusal(u.err) == proto.ErrDeviceRemoved {
				srv := ""
				if acc := c.loadAccount(); acc != nil {
					srv = acc.HomeServer
				}
				if err := wipeRemoved(srv); err != nil {
					return err
				}
				continue
			}
			if u.err != nil {
				pause := min(max(resend[key].pause*2, time.Second), 30*time.Second)
				resend[key] = again{time.Now().Add(pause), pause}
			} else {
				delete(resend, key)
				if try(u.chat, -1) {
					srv := ""
					if acc := c.loadAccount(); acc != nil {
						srv = acc.HomeServer
					}
					if err := wipeRemoved(srv); err != nil {
						return err
					}
					continue
				}
			}
		case p := <-pictures:
			delete(coming, p.hash)
			if p.err != nil {
				pause := min(max(later[p.hash].pause*2, time.Second), time.Hour)
				later[p.hash] = again{time.Now().Add(pause), pause}
			} else {
				delete(later, p.hash)
			}
			startPictures()
		case <-tick.C:
			startUploads()
			startPictures()
			dropOld()
			worked := false
			for id, r := range retry {
				ch, err := c.Store.Chat(id)
				if err != nil || (ch.State != Active && ch.State != Leaving) {
					delete(retry, id)
				} else if online[ch.Server] && !time.Now().Before(r.at) {
					if try(id, -1) {
						if err := wipeRemoved(ch.Server); err != nil {
							return err
						}
						break
					}
					worked = true
				}
			}
			for id, r := range unheard {
				ch, err := c.Store.Chat(id)
				if err != nil || (ch.State != Active && ch.State != Leaving) {
					delete(unheard, id)
				} else if !r.at.IsZero() && !time.Now().Before(r.at) {
					unheard[id] = again{pause: r.pause} // until the stream answers
					if s := streams[ch.Server]; s != nil {
						s.cancel()
						delete(streams, ch.Server)
					}
					worked = true
				}
			}
			if acc := c.loadAccount(); acc != nil && len(acc.PendingRotations) > 0 && !time.Now().Before(rotRetry.at) {
				if _, err := c.rotatePendingCredentials(ctx); refusal(err) == proto.ErrDeviceRemoved {
					if err := wipeRemoved(acc.HomeServer); err != nil {
						return err
					}
					continue
				}
				if after := c.loadAccount(); after != nil && len(after.PendingRotations) > 0 {
					pause := min(max(rotRetry.pause*2, time.Second), 30*time.Second)
					rotRetry = again{time.Now().Add(pause), pause}
				} else {
					rotRetry = again{}
				}
				worked = true
			}
			if acc := c.loadAccount(); acc != nil && inviteRetry.pause > 0 && online[acc.HomeServer] && !time.Now().Before(inviteRetry.at) {
				if err := c.fetchInvitations(ctx); refusal(err) == proto.ErrDeviceRemoved {
					if err := wipeRemoved(acc.HomeServer); err != nil {
						return err
					}
					continue
				} else if err != nil {
					pause := min(inviteRetry.pause*2, 5*time.Minute)
					inviteRetry = again{time.Now().Add(pause), pause}
				} else {
					inviteRetry, worked = again{}, true
				}
			}
			if pushDue && !time.Now().Before(pushRetry.at) {
				acc := c.loadAccount()
				err := c.reconcilePush(ctx, "", func(server string) bool { return online[server] })
				if refusal(err) == proto.ErrDeviceRemoved && acc != nil {
					if err := wipeRemoved(acc.HomeServer); err != nil {
						return err
					}
					continue
				}
				if pushDue = err != nil; pushDue {
					pause := min(max(pushRetry.pause*2, time.Second), 5*time.Minute)
					pushRetry = again{time.Now().Add(pause), pause}
				} else {
					pushRetry = again{}
				}
			}
			if reading.due() {
				if acc := c.loadAccount(); acc == nil {
					reading = readWatch{}
				} else if online[acc.HomeServer] {
					_, err := c.PublishReadMark(ctx)
					var told *Error
					if errors.As(err, &told) && told.Code == proto.ErrDeviceRemoved {
						if err := wipeRemoved(acc.HomeServer); err != nil {
							return err
						}
						continue
					}
					reading.done(err)
				}
			}
			if !opt.WakesOnly && ears.listen(c) {
				worked = true
			}
			if v := c.Store.Version(); v != version {
				version, pushDue = v, true
				reading.look(c)
				if acc := c.loadAccount(); acc != nil && acc.isDirty() && online[acc.HomeServer] {
					if _, err := c.pushVault(ctx); refusal(err) == proto.ErrDeviceRemoved {
						if err := wipeRemoved(acc.HomeServer); err != nil {
							return err
						}
						continue
					} else if err == nil {
						worked = true
					}
				}
				// Another process queued something. Send it if we can.
				var ids []string
				c.Store.View(func(tx *sql.Tx) error {
					var held bool
					if tx.QueryRow(`SELECT EXISTS (SELECT 1 FROM outbox WHERE hold>?)`, c.now()).Scan(&held); held {
						version = -1 // look again, in case whoever makes its preview is gone
					}
					rows, err := tx.Query(`SELECT chat FROM outbox UNION SELECT chat FROM uploads WHERE state='sent' UNION SELECT chat FROM group_art WHERE pos IS NULL`)
					if err != nil {
						return err
					}
					defer rows.Close()
					for rows.Next() {
						var id string
						rows.Scan(&id)
						ids = append(ids, id)
					}
					return nil
				})
				for _, id := range ids {
					if _, _, _, ok := c.nextToSend(id); !ok && !c.hasPendingArt(id) {
						continue // it waits for files another process is sending
					}
					if ch, err := c.Store.Chat(id); err == nil && online[ch.Server] {
						if try(id, ch.Rev) {
							if err := wipeRemoved(ch.Server); err != nil {
								return err
							}
							break
						}
					}
				}
			} else if !worked {
				dirty = waiting
			}
		}
	}
}

// stream holds one connection to a server and passes on what it says. It
// reconnects with a growing pause, and a reconnect catches up by itself
// because the first event lists where every chat stands.
func (c *Client) stream(ctx context.Context, server string, chats []proto.StreamChat, accountDevice string, out chan<- streamMsg) {
	send := func(m streamMsg) {
		m.server = server
		select {
		case out <- m:
		case <-ctx.Done():
		}
	}
	body, _ := json.Marshal(proto.StreamRequest{Chats: chats, AccountDevice: accountDevice})
	hc := *c.HTTP
	hc.Timeout = 0
	pause := time.Second
	for ctx.Err() == nil {
		// The server closes a stream that has no chat or device left to report on.
		// That is an answer, not an outage: it is not reported as one, and
		// asking again waits longer each time.
		ready, watching := false, 0
		func() {
			rctx, cancel := context.WithCancel(ctx)
			defer cancel()
			// A connection that has gone silent is dead. The server sends a
			// blank line every 25 seconds.
			dead := time.AfterFunc(20*time.Second, cancel)
			defer dead.Stop()
			req, _ := http.NewRequestWithContext(rctx, "POST", server+"/v1/stream", bytes.NewReader(body))
			req.Header.Set("Content-Type", "application/json")
			res, err := hc.Do(req)
			if err != nil {
				return
			}
			defer res.Body.Close()
			if res.StatusCode != 200 {
				return
			}
			sc := bufio.NewScanner(res.Body)
			sc.Buffer(make([]byte, 64<<10), 4<<20)
			for sc.Scan() {
				dead.Reset(70 * time.Second)
				if len(sc.Bytes()) == 0 {
					continue
				}
				var ev proto.StreamEvent
				if json.Unmarshal(sc.Bytes(), &ev) != nil {
					return
				}
				if ev.Account != nil {
					if ev.Ready && ev.Account.Gone == "" {
						watching++
					} else if !ev.Ready && ev.Account.Gone != "" {
						watching--
					}
				}
				for _, ch := range ev.Chats {
					if ev.Ready && ch.Gone == "" {
						watching++
					} else if !ev.Ready && ch.Gone != "" {
						watching--
					}
				}
				if ev.Ready {
					if ready = true; watching > 0 {
						pause = time.Second
					}
					if ev.Epoch != "" {
						c.mu.Lock()
						c.epochs[server] = ev.Epoch
						c.mu.Unlock()
					}
					send(streamMsg{online: true, account: ev.Account})
				}
				if ev.Chats == nil {
					ev.Chats = []proto.ChatChange{}
				}
				if !ev.Ready {
					send(streamMsg{online: true, changes: ev.Chats, account: ev.Account, asks: ev.Asks})
				} else if len(ev.Chats) > 0 {
					send(streamMsg{online: true, changes: ev.Chats})
				}
			}
		}()
		if ctx.Err() != nil {
			return
		}
		if !ready || watching > 0 {
			send(streamMsg{online: false})
		}
		select {
		case <-ctx.Done():
		case <-time.After(pause):
		}
		pause = min(pause*2, 30*time.Second)
	}
}

// wake decides whether an agent should be woken in a chat, or its person
// notified when as is empty. The rules run here, on their own computer, because the server cannot read messages.
// It claims the wake with a short lease without advancing wake_cursor or clearing join_wake;
// the caller emits the wake first and then calls commitWake (or releaseWake on emit error).
func (c *Client) wake(ch *chatRow, as string, delay time.Duration, deadlines map[string]time.Time) (claim *wakeClaim, pending bool, err error) {
	now := c.Now()
	nowMS := now.UnixMilli()
	claimUntil := now.Add(wakeClaimLease).UnixMilli()
	err = c.Store.Update(func(tx *sql.Tx) error {
		var name, mode, activeClaim, device string
		var snooze, cursor, oldWake, activeClaimUntil int64
		var joined bool
		if err := wakeRow(tx, ch, as); err != nil {
			return err
		}
		if tx.QueryRow(`SELECT name, mode, snooze_until, wake_cursor, old_wake, join_wake, wake_claim, wake_claim_until, device_id FROM agents WHERE chat=? AND name=? COLLATE NOCASE`, ch.ID, as).Scan(&name, &mode, &snooze, &cursor, &oldWake, &joined, &activeClaim, &activeClaimUntil, &device) != nil || name != "" && namesake(tx, ch, name, device) {
			return nil
		}
		if cursor == fromJoining {
			if tx.QueryRow(`SELECT joined FROM members WHERE chat=? AND seat=?`, ch.ID, ch.Seat).Scan(&cursor); cursor == 0 {
				return nil // where that is has yet to arrive
			}
			if _, err := tx.Exec(`UPDATE agents SET wake_cursor=? WHERE chat=? AND name=?`, cursor, ch.ID, name); err != nil {
				return err
			}
		}
		next, key := "catch-up "+ch.ID, ch.ID+" "+name
		if name != "" {
			next += " --as " + quote(name)
		}
		r, err := c.loadRoster(tx, ch)
		if err != nil {
			return err
		}
		pauses, err := loadPauses(tx, ch.ID)
		if err != nil {
			return err
		}
		if joined && pauses.latest().On {
			// Nobody has called it yet. It has joined, and now it waits.
			if _, err := tx.Exec(`UPDATE agents SET join_wake=0 WHERE chat=? AND name=?`, ch.ID, name); err != nil {
				return err
			}
			joined = false
		}
		if joined {
			if activeClaim != "" && activeClaimUntil > nowMS {
				pending = true
				return nil
			}
			// Claim the joining wake so two listeners emit it once, while leaving
			// join_wake=1 until emit succeeds.
			token := cryptokit.ID()
			res, err := tx.Exec(`UPDATE agents SET wake_claim=?, wake_claim_until=? WHERE chat=? AND name=? AND join_wake=1 AND (wake_claim='' OR wake_claim_until<=?)`, token, claimUntil, ch.ID, name, nowMS)
			if err != nil {
				return err
			}
			if n, _ := res.RowsAffected(); n == 1 {
				ctxMsgs, err := loadWakeContext(tx, r, ch.ID, "", ch.Cursor+1, nil)
				if err != nil {
					return err
				}
				claim = &wakeClaim{
					chat:   ch.ID,
					name:   name,
					token:  token,
					joined: true,
					wake:   &Wake{Chat: ch.ID, Agent: name, Title: r.displayTitle(), Group: r.groupTitle(tx), Reason: "joined", Messages: []Message{}, Context: ctxMsgs, Next: next, AgentsPaused: pauses.latest().On},
				}
			}
			return nil
		}
		if ch.Cursor <= cursor {
			delete(deadlines, key)
			return nil
		}
		r.asking = name
		reader := readerOf(tx, r, name)
		rows, err := tx.Query(`SELECT `+entryCols+`, `+partSQL+` FROM entries WHERE chat=@chat AND pos>@from AND pos<=@to AND NOT (was_pos>0 AND was_pos<=@old_wake) `+othersSQL+unreadSQL+`ORDER BY pos`,
			reader.with(sql.Named("from", cursor), sql.Named("to", ch.Cursor), sql.Named("old_wake", oldWake))...)
		if err != nil {
			return err
		}
		var es []entryRow
		theirs := map[string]bool{} // in a thread this member has a part in
		for rows.Next() {
			var part bool
			e, err := scanEntry(rows, &part)
			if err != nil {
				rows.Close()
				return err
			}
			es, theirs[e.id] = append(es, e), part
		}
		rows.Close()
		rank := map[string]int{"mention": 3, "reply": 2, "thread": 1, "message": 0}
		reason, where := "", entryRow{}
		var hits []Message
		for _, e := range es {
			// Whom it mentioned at first. An edit wakes nobody.
			var b Body
			json.Unmarshal([]byte(e.body), &b)
			why := "message"
			var n int
			for _, m := range b.Mentions {
				if m.Seat == ch.Seat && m.Agent == name {
					why = "mention"
				}
			}
			if name == "" && b.Everyone {
				why = "mention"
			}
			if why == "message" && b.ReplyTo != "" {
				if tx.QueryRow(`SELECT COUNT(*) FROM entries WHERE chat=? AND id=? AND seat=? AND agent=?`, ch.ID, b.ReplyTo, ch.Seat, name).Scan(&n); n > 0 {
					why = "reply"
				}
			}
			if why == "message" && theirs[e.id] {
				why = "thread"
			}
			if name != "" && why != "mention" && pauses.holds(e.pos.Int64) {
				continue // it waits as unread, and people are told as ever
			}
			mode := r.wakeMode(mode)
			need := map[string]int{"everything": 0, "threads": 1, "people": 2, "mentions": 2, "nothing": 9}[mode]
			// What a person writes in a thread someone is part of is for them.
			// Agents in a thread do not keep each other awake.
			person := e.agent == "" && (mode == "people" && (e.inChat || why == "thread") || mode == "mentions" && why == "thread")
			if rank[why] < need && !person {
				continue
			}
			if reason == "" || rank[why] >= rank[reason] {
				reason, where = why, e
			}
			hits = append(hits, r.message(tx, e))
		}
		if name != "" && r.wakeMode(mode) != "nothing" {
			// Answers to its own questions, also while agents wait for their name.
			qs, err := r.answersTo(tx, name, cursor, ch.Cursor, oldWake)
			if err != nil {
				return err
			}
			for _, e := range qs {
				if rank[reason] < rank["mention"] || reason == "" {
					reason, where = "answer", e
				}
				hits = append(hits, r.message(tx, e))
			}
		}
		if len(hits) == 0 {
			// Nothing here concerns this member. Do not look at it again.
			_, err := tx.Exec(`UPDATE agents SET wake_cursor=? WHERE chat=? AND name=? AND wake_cursor<?`, ch.Cursor, ch.ID, name, ch.Cursor)
			delete(deadlines, key)
			return err
		}
		if snooze > nowMS {
			pending = true // held until the snooze ends, then one wake
			return nil
		}
		if activeClaim != "" && activeClaimUntil > nowMS {
			pending = true // another listener is emitting this wake right now
			return nil
		}
		due, gathering := deadlines[key]
		if !gathering {
			deadlines[key] = now.Add(delay)
			pending = true
			return nil
		}
		if now.Before(due) {
			pending = true
			return nil
		}
		delete(deadlines, key)
		// Lease the wake so two listeners for one agent emit it once, without
		// advancing wake_cursor until emit succeeds.
		token := cryptokit.ID()
		res, err := tx.Exec(`UPDATE agents SET wake_claim=?, wake_claim_until=? WHERE chat=? AND name=? AND wake_cursor=? AND (wake_claim='' OR wake_claim_until<=?)`, token, claimUntil, ch.ID, name, cursor, nowMS)
		if err != nil {
			return err
		}
		if n, _ := res.RowsAffected(); n == 1 {
			w := &Wake{Chat: ch.ID, Agent: name, Title: r.displayTitle(), Group: r.groupTitle(tx), Reason: reason, Messages: hits, Next: next, AgentsPaused: pauses.latest().On}
			if where.thread != where.id {
				w.Thread = where.thread
			}
			for _, m := range hits {
				if name == "" && m.From != nil {
					m.From.Picture = r.pictureOf(m.From.Seat, m.From.Agent)
				}
			}
			if w.Thread != "" {
				to := where.id
				if name != "" && where.agent != "" && reason != "mention" {
					// Answering its message would wake that agent, whose answer
					// would wake this one, and so on. This goes to the thread.
					to = where.thread
				}
				w.ReplyTo = to
				if name != "" {
					w.Answer = "send " + ch.ID + " --as " + quote(name) + " --reply " + to
				}
			} else if name != "" {
				w.Answer = "send " + ch.ID + " --as " + quote(name)
			}
			if m := r.message(tx, where); reason == "answer" {
				w.Answer = "close " + ch.ID + " " + where.id + " --as " + quote(name)
			} else if name != "" && m.Question != nil && m.Question.Waiting {
				w.Answer = "answer " + ch.ID + " " + where.id + " --as " + quote(name)
			}
			before := where.pos.Int64
			skip := make(map[string]bool, len(hits))
			for _, h := range hits {
				skip[h.ID] = true
				samePlace := (w.Thread != "" && h.Thread == w.Thread) || (w.Thread == "" && h.InChat)
				if samePlace && h.Pos > 0 && (before == 0 || h.Pos < before) {
					before = h.Pos
				}
			}
			if before > 0 {
				w.Context, err = loadWakeContext(tx, r, ch.ID, w.Thread, before, skip)
				if err != nil {
					return err
				}
			}
			if name != "" {
				for _, ms := range [][]Message{w.Messages, w.Context} {
					for i := range ms {
						ms[i].Preview.brief()
					}
				}
			}
			claim = &wakeClaim{
				chat:       ch.ID,
				name:       name,
				token:      token,
				oldCursor:  cursor,
				nextCursor: ch.Cursor,
				wake:       w,
			}
		}
		return nil
	})
	return
}

func (c *Client) commitWake(claim *wakeClaim) error {
	return c.Store.Update(func(tx *sql.Tx) error {
		if claim.joined {
			_, err := tx.Exec(`UPDATE agents SET join_wake=0, wake_claim='', wake_claim_until=0 WHERE chat=? AND name=? AND wake_claim=?`,
				claim.chat, claim.name, claim.token)
			return err
		}
		_, err := tx.Exec(`UPDATE agents SET wake_cursor=CASE WHEN wake_cursor=? THEN ? ELSE wake_cursor END, wake_claim='', wake_claim_until=0 WHERE chat=? AND name=? AND wake_claim=?`,
			claim.oldCursor, claim.nextCursor, claim.chat, claim.name, claim.token)
		return err
	})
}

func (c *Client) releaseWake(claim *wakeClaim) {
	_ = c.Store.Update(func(tx *sql.Tx) error {
		_, err := tx.Exec(`UPDATE agents SET wake_claim='', wake_claim_until=0 WHERE chat=? AND name=? AND wake_claim=?`,
			claim.chat, claim.name, claim.token)
		return err
	})
}

func loadWakeContext(tx *sql.Tx, r *roster, chatID, thread string, before int64, skip map[string]bool) ([]Message, error) {
	var rows *sql.Rows
	var err error
	limit := wakeContextLimit + len(skip)
	if thread != "" {
		rows, err = tx.Query(`SELECT `+entryCols+` FROM entries WHERE chat=? AND thread=? AND kind='message' AND pos>0 AND pos<? ORDER BY pos DESC LIMIT ?`,
			chatID, thread, before, limit)
	} else {
		rows, err = tx.Query(`SELECT `+entryCols+` FROM entries WHERE chat=? AND `+inChatSQL+` AND kind='message' AND pos>0 AND pos<? ORDER BY pos DESC LIMIT ?`,
			chatID, before, limit)
	}
	if err != nil {
		return nil, err
	}
	var es []entryRow
	for rows.Next() {
		e, err := scanEntry(rows)
		if err != nil {
			rows.Close()
			return nil, err
		}
		if skip[e.id] {
			continue
		}
		es = append(es, e)
		if len(es) >= wakeContextLimit {
			break
		}
	}
	rows.Close()
	if len(es) == 0 {
		return nil, nil
	}
	out := make([]Message, len(es))
	for i := range es {
		out[len(es)-1-i] = r.message(tx, es[i])
	}
	return out, nil
}

func quote(s string) string {
	if strings.ContainsAny(s, " '\"") {
		return "'" + strings.ReplaceAll(s, "'", `'\''`) + "'"
	}
	return s
}
