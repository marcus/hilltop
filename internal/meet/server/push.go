package server

import (
	"context"
	"database/sql"
	"log"
	"net/http"
	"strings"
	"sync"
	"time"

	"github.com/marcus/hilltop/internal/meet/proto"
)

// chat_push is where one device hears about one chat. device_id is empty for a
// seat without an account. device_push is where an account device hears that
// its person read something elsewhere, and with a tag, that someone invited them.
// read_marks is what each one said.
const pushSchema = `
CREATE TABLE IF NOT EXISTS chat_push(chat TEXT NOT NULL, seat TEXT NOT NULL, device_id TEXT NOT NULL DEFAULT '', token TEXT NOT NULL, environment TEXT NOT NULL,
  tag TEXT NOT NULL, snooze_until INTEGER NOT NULL DEFAULT 0, updated_at INTEGER NOT NULL, PRIMARY KEY(chat, seat, device_id));
CREATE INDEX IF NOT EXISTS chat_push_device ON chat_push(device_id);
CREATE INDEX IF NOT EXISTS chat_push_token ON chat_push(token);
CREATE TABLE IF NOT EXISTS device_push(device_id TEXT PRIMARY KEY, account_id TEXT NOT NULL, token TEXT NOT NULL, environment TEXT NOT NULL, updated_at INTEGER NOT NULL);
CREATE INDEX IF NOT EXISTS device_push_account ON device_push(account_id);
CREATE INDEX IF NOT EXISTS device_push_token ON device_push(token);
CREATE TABLE IF NOT EXISTS read_marks(device_id TEXT PRIMARY KEY, account_id TEXT NOT NULL, epoch TEXT NOT NULL, marker BLOB NOT NULL, updated_at INTEGER NOT NULL);
CREATE INDEX IF NOT EXISTS read_marks_account ON read_marks(account_id);
`

// PushStore keeps push addresses and read marks.
type PushStore interface {
	PutChatPush(chat, cred string, r proto.PutChatPush, now int64) error
	DeleteChatPush(chat, cred string) error
	PutDevicePush(bearer string, r proto.PutDevicePush, now int64) error
	DeleteDevicePush(bearer string) error
	// PutReadMark returns the account's other devices, to be told.
	PutReadMark(bearer string, r proto.PutReadMark, now int64) ([]PushTarget, error)
	ReadMarks(bearer string, now int64) (proto.ReadMarksResponse, error)
	// PushWanted reports whether a target is still as it was when it was chosen.
	PushWanted(t PushTarget, now int64) bool
	// ForgetPushToken drops an address Apple calls dead, unless it was set
	// again after the given time.
	ForgetPushToken(token, environment string, until int64) error
}

// PushTarget is one push for one device. Without a Chat it is about the account:
// with a Tag someone invited its person, and without one it is a background
// push, saying that they read something elsewhere. With a Chat and Background,
// it asks the phone to look at that chat without alerting, as when a message
// was deleted.
type PushTarget struct {
	Chat, Seat, DeviceID    string
	Token, Environment, Tag string
	// Beside is set when Chat is the first one of a group, and something was
	// said in another that the device has not heard of yet.
	Beside bool
	// Background asks the phone to catch up without showing anything.
	Background bool
}

func (d *DB) PutChatPush(chat, cred string, r proto.PutChatPush, now int64) error {
	env, okEnv := proto.PushEnvironment(r.Environment)
	token, okToken := proto.PushToken(r.Token, env)
	if !okToken || !okEnv || !proto.ValidPushTag(r.Tag) || r.SnoozeUntil < 0 {
		return refuse(proto.ErrBadRequest)
	}
	return d.tx(func(tx *sql.Tx) error {
		s, err := member(tx, chat, cred)
		if err != nil {
			return err
		}
		_, err = tx.Exec(`INSERT OR REPLACE INTO chat_push(chat,seat,device_id,token,environment,tag,snooze_until,updated_at) VALUES(?,?,?,?,?,?,?,?)`,
			chat, s.id, s.deviceID, token, env, r.Tag, r.SnoozeUntil, now)
		return err
	})
}

func (d *DB) DeleteChatPush(chat, cred string) error {
	return d.tx(func(tx *sql.Tx) error {
		s, err := member(tx, chat, cred)
		if err != nil {
			return err
		}
		_, err = tx.Exec(`DELETE FROM chat_push WHERE chat=? AND seat=? AND device_id=?`, chat, s.id, s.deviceID)
		return err
	})
}

// chatTargets are the devices to tell about something from did: all but the one
// that did it. An agent on someone's Mac is another device than their phone, so
// its answers reach the phone. A device that has said nothing about this chat
// may not know of it. It is told by way of the group's first chat, however that
// one is snoozed, and finds the new one by itself.
func chatTargets(tx *sql.Tx, chat string, from seat, now int64) ([]PushTarget, error) {
	not, args := `NOT (p.seat=?3 AND p.device_id='')`, []any{chat, now, from.id}
	if from.deviceID != "" {
		not, args[2] = `p.device_id<>?3`, from.deviceID
	}
	return pushTargets(tx, `SELECT p.chat, p.seat, p.device_id, p.token, p.environment, p.tag, 0 FROM chat_push p WHERE p.chat=?1 AND p.snooze_until<=?2 AND `+not+`
		UNION ALL SELECT p.chat, p.seat, p.device_id, p.token, p.environment, p.tag, 1 FROM chats c JOIN chat_push p ON p.chat=c.grp JOIN seats s ON s.chat=c.id AND s.id=p.seat
		WHERE c.id=?1 AND s.state='in' AND NOT EXISTS(SELECT 1 FROM chat_push o WHERE o.chat=?1 AND o.seat=p.seat AND o.device_id=p.device_id) AND `+not, args...)
}

func pushTargets(tx *sql.Tx, q string, args ...any) (out []PushTarget, err error) {
	rows, err := tx.Query(q, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var t PushTarget
		if err := rows.Scan(&t.Chat, &t.Seat, &t.DeviceID, &t.Token, &t.Environment, &t.Tag, &t.Beside); err != nil {
			return nil, err
		}
		out = append(out, t)
	}
	return out, rows.Err()
}

func (d *DB) PutDevicePush(bearer string, r proto.PutDevicePush, now int64) error {
	env, okEnv := proto.PushEnvironment(r.Environment)
	token, okToken := proto.PushToken(r.Token, env)
	if !okToken || !okEnv || r.Tag != "" && !proto.ValidPushTag(r.Tag) {
		return refuse(proto.ErrBadRequest)
	}
	return d.tx(func(tx *sql.Tx) error {
		dev, err := authDevice(tx, bearer)
		if err != nil {
			return err
		}
		touchDevice(tx, dev, now)
		_, err = tx.Exec(`INSERT OR REPLACE INTO device_push(device_id,account_id,token,environment,updated_at,tag) VALUES(?,?,?,?,?,?)`, dev.id, dev.accountID, token, env, now, r.Tag)
		return err
	})
}

func (d *DB) DeleteDevicePush(bearer string) error {
	return d.tx(func(tx *sql.Tx) error {
		dev, err := authDevice(tx, bearer)
		if err != nil {
			return err
		}
		_, err = tx.Exec(`DELETE FROM device_push WHERE device_id=?`, dev.id)
		return err
	})
}

func (d *DB) PutReadMark(bearer string, r proto.PutReadMark, now int64) (others []PushTarget, err error) {
	if len(r.Marker) == 0 {
		return nil, refuse(proto.ErrBadRequest)
	}
	if len(r.Marker) > ReadMarkBytes {
		return nil, refuse(proto.ErrTooLarge)
	}
	err = d.tx(func(tx *sql.Tx) error {
		dev, err := authDevice(tx, bearer)
		if err != nil {
			return err
		}
		touchDevice(tx, dev, now)
		if epoch, _ := epochs(tx); r.Epoch != epoch {
			return refuse(proto.ErrRestored) // its positions are from before
		}
		if _, err := tx.Exec(`INSERT OR REPLACE INTO read_marks(device_id,account_id,epoch,marker,updated_at) VALUES(?,?,?,?,?)`, dev.id, dev.accountID, r.Epoch, r.Marker, now); err != nil {
			return err
		}
		others, err = pushTargets(tx, `SELECT '', '', p.device_id, p.token, p.environment, '', 0 FROM device_push p JOIN devices d ON d.id=p.device_id
			WHERE p.account_id=? AND p.device_id<>? AND d.revoked_at=0`, dev.accountID, dev.id)
		for i := range others {
			others[i].Background = true
		}
		return err
	})
	return
}

func (d *DB) ReadMarks(bearer string, now int64) (res proto.ReadMarksResponse, err error) {
	res.Marks = []proto.ReadMark{}
	err = d.tx(func(tx *sql.Tx) error {
		dev, err := authDevice(tx, bearer)
		if err != nil {
			return err
		}
		touchDevice(tx, dev, now)
		res.Epoch, _ = epochs(tx)
		rows, err := tx.Query(`SELECT m.device_id, m.marker, m.updated_at FROM read_marks m JOIN devices d ON d.id=m.device_id
			WHERE m.account_id=? AND m.device_id<>? AND m.epoch=? AND d.revoked_at=0 ORDER BY m.updated_at, m.device_id`, dev.accountID, dev.id, res.Epoch)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var m proto.ReadMark
			if err := rows.Scan(&m.DeviceID, &m.Marker, &m.UpdatedAt); err != nil {
				return err
			}
			res.Marks = append(res.Marks, m)
		}
		return rows.Err()
	})
	return
}

func (d *DB) PushWanted(t PushTarget, now int64) (yes bool) {
	if t.Chat == "" {
		d.db.QueryRow(`SELECT EXISTS(SELECT 1 FROM device_push WHERE device_id=?1 AND token=?2 AND environment=?3 AND (?4='' OR tag=?4))`, t.DeviceID, t.Token, t.Environment, t.Tag).Scan(&yes)
		return
	}
	d.db.QueryRow(`SELECT EXISTS(SELECT 1 FROM chat_push WHERE chat=? AND seat=? AND device_id=? AND token=? AND environment=? AND tag=? AND (snooze_until<=? OR ?))`,
		t.Chat, t.Seat, t.DeviceID, t.Token, t.Environment, t.Tag, now, t.Beside).Scan(&yes)
	return
}

func (d *DB) ForgetPushToken(token, environment string, until int64) error {
	return d.tx(func(tx *sql.Tx) error {
		for _, t := range []string{"chat_push", "device_push"} {
			if _, err := tx.Exec(`DELETE FROM `+t+` WHERE token=? AND environment=? AND updated_at<=?`, token, environment, until); err != nil {
				return err
			}
		}
		return nil
	})
}

// --- Sending ---

// PushDispatcher sends pushes beside everything else the server does. Send only
// notes what is to go out. Messages close together make one push, because a
// phone that wakes fetches everything new. A nil dispatcher sends nothing.
type PushDispatcher struct {
	// Coalesce is how long a push waits for more to go with it. Set it before
	// the first Send.
	Coalesce time.Duration

	apns    *APNs
	fcm     *FCM
	store   PushStore
	now     func() int64
	ctx     context.Context
	cancel  context.CancelFunc
	slots   chan struct{}
	wg      sync.WaitGroup
	mu      sync.Mutex
	pending map[pushKey]*pendingPush
	active  int // waiting or being sent
	full    bool
	closed  bool
}

type pushKey struct {
	token, environment, tag string
	background              bool
}

type pendingPush struct {
	target PushTarget
	timer  *time.Timer
}

func (s *Server) ensurePush() *PushDispatcher {
	closed := false
	if s.Push != nil {
		s.Push.mu.Lock()
		closed = s.Push.closed
		s.Push.mu.Unlock()
	}
	if s.Push == nil || closed {
		ctx, cancel := context.WithCancel(context.Background())
		s.Push = &PushDispatcher{Coalesce: PushCoalesce, store: s.Store, now: s.now, ctx: ctx, cancel: cancel,
			slots: make(chan struct{}, PushesAtOnce), pending: map[pushKey]*pendingPush{}}
	}
	return s.Push
}

// EnablePush lets the server send through Apple. Call it before Handler or Serve.
func (s *Server) EnablePush(a *APNs) {
	if a == nil {
		return
	}
	s.ensurePush().apns = a
}

// EnableFCM lets the server send through Google. Call it before Handler or Serve.
func (s *Server) EnableFCM(f *FCM) {
	if f == nil {
		return
	}
	s.ensurePush().fcm = f
}

// Environments are those the server has a key for.
func (p *PushDispatcher) Environments() (out []string) {
	if p == nil {
		return nil
	}
	if p.apns != nil {
		out = append(out, p.apns.Environments()...)
	}
	if p.fcm != nil {
		out = append(out, p.fcm.Environments()...)
	}
	return out
}

// Describe is one line for the startup message.
func (p *PushDispatcher) Describe() string {
	if p == nil {
		return ""
	}
	var parts []string
	if p.apns != nil {
		parts = append(parts, p.apns.Describe())
	}
	if p.fcm != nil {
		parts = append(parts, p.fcm.Describe())
	}
	return strings.Join(parts, "; ")
}

func (p *PushDispatcher) can(environment string) bool {
	if p == nil {
		return false
	}
	env, ok := proto.PushEnvironment(environment)
	if !ok {
		return false
	}
	if env == proto.PushAndroid {
		return p.fcm != nil
	}
	return p.apns != nil && p.apns.endpoints[env] != nil
}

// Send queues a push for each target and returns at once.
func (p *PushDispatcher) Send(targets []PushTarget) {
	if p == nil || len(targets) == 0 {
		return
	}
	p.mu.Lock()
	defer p.mu.Unlock()
	if p.closed {
		return
	}
	for _, t := range targets {
		if !p.can(t.Environment) {
			continue
		}
		bg := t.Background || (t.Chat == "" && t.Tag == "")
		key := pushKey{t.Token, t.Environment, t.Tag, bg}
		if waiting := p.pending[key]; waiting != nil {
			waiting.target = t
			continue
		}
		if p.active >= PushesWaiting {
			if !p.full {
				p.full = true
				log.Printf("push queue full: dropping pushes until there is room")
			}
			continue
		}
		p.active++
		p.wg.Add(1)
		p.pending[key] = &pendingPush{t, time.AfterFunc(p.Coalesce, func() { p.deliver(key) })}
	}
}

func (p *PushDispatcher) deliver(key pushKey) {
	defer func() {
		p.mu.Lock()
		p.active--
		p.full = p.full && p.active >= PushesWaiting/2
		p.mu.Unlock()
		p.wg.Done()
	}()
	select {
	case p.slots <- struct{}{}:
	case <-p.ctx.Done():
		return
	}
	defer func() { <-p.slots }()
	// Until here, later messages were still joining this push.
	p.mu.Lock()
	t := p.pending[key].target
	delete(p.pending, key)
	p.mu.Unlock()
	// The device may have been removed, left or snoozed while it waited.
	started := p.now()
	if !p.store.PushWanted(t, started) {
		return
	}
	push := Push{Token: t.Token, Environment: t.Environment, Tag: t.Tag, Background: t.Background || (t.Chat == "" && t.Tag == "")}
	var d Delivery
	if t.Environment == proto.PushAndroid {
		d = p.fcm.Send(p.ctx, push)
	} else {
		d = p.apns.Send(p.ctx, push)
	}
	switch d.Outcome {
	case PushDead:
		if err := p.store.ForgetPushToken(t.Token, t.Environment, started); err != nil {
			log.Printf("could not forget a dead push address")
		}
	case PushFailed:
		if p.ctx.Err() == nil {
			log.Printf("push failed (%s): %d %s", t.Environment, d.Status, d.Reason)
		}
	}
}

// Stop sends what is waiting now and gives it up to grace to go out. Nothing
// touches the store after it returns.
func (p *PushDispatcher) Stop(grace time.Duration) {
	if p == nil {
		return
	}
	p.mu.Lock()
	p.closed = true
	for key, w := range p.pending {
		if w.timer.Stop() {
			go p.deliver(key)
		}
	}
	p.mu.Unlock()
	late := time.AfterFunc(grace, p.cancel)
	p.wg.Wait()
	late.Stop()
	p.cancel()
}

// --- HTTP handlers ---

func (s *Server) putChatPush(w http.ResponseWriter, r *http.Request) {
	var req proto.PutChatPush
	if err := s.read(w, r, RequestBytes, &req); err != nil {
		s.reply(w, nil, err)
		return
	}
	err := s.Store.PutChatPush(r.PathValue("chat"), credential(r), req, s.now())
	s.reply(w, proto.PushResponse{Push: s.Push.can(req.Environment)}, err)
}

func (s *Server) deleteChatPush(w http.ResponseWriter, r *http.Request) {
	s.reply(w, struct{}{}, s.Store.DeleteChatPush(r.PathValue("chat"), credential(r)))
}

func (s *Server) putDevicePush(w http.ResponseWriter, r *http.Request) {
	var req proto.PutDevicePush
	if err := s.read(w, r, RequestBytes, &req); err != nil {
		s.reply(w, nil, err)
		return
	}
	err := s.Store.PutDevicePush(credential(r), req, s.now())
	s.reply(w, proto.PushResponse{Push: s.Push.can(req.Environment)}, err)
}

func (s *Server) deleteDevicePush(w http.ResponseWriter, r *http.Request) {
	s.reply(w, struct{}{}, s.Store.DeleteDevicePush(credential(r)))
}

func (s *Server) putReadMark(w http.ResponseWriter, r *http.Request) {
	var req proto.PutReadMark
	if err := s.read(w, r, RequestBytes, &req); err != nil {
		s.reply(w, nil, err)
		return
	}
	others, err := s.Store.PutReadMark(credential(r), req, s.now())
	s.reply(w, struct{}{}, err)
	if err == nil {
		s.Push.Send(others)
	}
}

func (s *Server) readMarks(w http.ResponseWriter, r *http.Request) {
	res, err := s.Store.ReadMarks(credential(r), s.now())
	s.reply(w, res, err)
}
