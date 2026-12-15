package app

import (
	"context"
	"errors"
	"strings"
	"testing"
	"time"

	"github.com/marcus/hilltop/internal/relay"
	"github.com/marcus/hilltop/internal/storage"
)

type localRelay struct {
	service *relay.Service
	fail    string
	offline bool
}

func (r *localRelay) Call(_ context.Context, _ string, req relay.Request) (relay.Response, error) {
	if r.offline || r.fail == req.Op {
		return relay.Response{}, errors.New("synthetic unavailable relay")
	}
	return r.service.Call(req)
}

type fixture struct {
	a, b *Service
	r    *localRelay
	ctx  context.Context
}

func newFixture(t *testing.T) fixture {
	t.Helper()
	r := &localRelay{service: &relay.Service{Store: storage.File{Dir: t.TempDir() + "/relay"}}}
	a := &Service{Store: storage.File{Dir: t.TempDir() + "/a"}, Relay: r}
	b := &Service{Store: storage.File{Dir: t.TempDir() + "/b"}, Relay: r}
	if e := a.Init(Identity{"Alice", "Oak"}); e != nil {
		t.Fatal(e)
	}
	if e := b.Init(Identity{"Bob", "Pine"}); e != nil {
		t.Fatal(e)
	}
	return fixture{a, b, r, context.Background()}
}
func (f fixture) introduce(t *testing.T) string {
	t.Helper()
	v, inv, e := f.a.Invite(f.ctx, "http://127.0.0.1:8787", time.Minute)
	if e != nil {
		t.Fatal(e)
	}
	for i := 0; i < 2; i++ {
		if _, e = f.b.Preview(inv); e != nil {
			t.Fatal(e)
		}
	}
	if _, e = f.b.Accept(f.ctx, inv); e != nil {
		t.Fatal(e)
	}
	if _, e = f.a.Sync(f.ctx, v.ID); e != nil {
		t.Fatal(e)
	}
	return v.ID
}
func (f fixture) pair(t *testing.T) string {
	t.Helper()
	id := f.introduce(t)
	aw, e := f.a.Words(id)
	if e != nil {
		t.Fatal(e)
	}
	bw, e := f.b.Words(id)
	if e != nil || string(aw) != string(bw) {
		t.Fatal("word mismatch")
	}
	if _, e = f.a.Confirm(f.ctx, id, aw); e != nil {
		t.Fatal(e)
	}
	if _, e = f.a.Send(id, "agent", "too early", ""); e == nil {
		t.Fatal("sent before mutual confirmation")
	}
	if _, e = f.b.Confirm(f.ctx, id, bw); e != nil {
		t.Fatal(e)
	}
	v, e := f.a.Sync(f.ctx, id)
	if e != nil || v.Status != "connected" {
		t.Fatal("not connected", e)
	}
	return id
}
func TestDurableArrivalDedupReplyAndDisconnect(t *testing.T) {
	f := newFixture(t)
	id := f.pair(t)
	sent, e := f.a.Send(id, "agent", "synthetic agent note", "")
	if e != nil {
		t.Fatal(e)
	}
	if _, e = f.a.Sync(f.ctx, id); e != nil {
		t.Fatal(e)
	}
	f.r.fail = "ack"
	if _, e = f.b.Sync(f.ctx, id); e == nil {
		t.Fatal("ack failure missing")
	}
	// Reopen both client and relay adapters after the recipient committed but before ack.
	f.b = &Service{Store: f.b.Store, Relay: f.r}
	f.r.service = &relay.Service{Store: f.r.service.Store}
	f.r.fail = ""
	if _, e = f.b.Sync(f.ctx, id); e != nil {
		t.Fatal(e)
	}
	history, e := f.b.History(id)
	if e != nil || len(history) != 1 || history[0].ID != sent.ID || history[0].Author != "agent" || history[0].Owner != "Alice" || history[0].Name != "Oak" {
		t.Fatal("arrival or dedup attribution failed")
	}
	if _, e = f.a.Sync(f.ctx, id); e != nil {
		t.Fatal(e)
	}
	h, _ := f.a.History(id)
	if !h[0].Arrived {
		t.Fatal("arrival receipt lost")
	}
	if _, e = f.b.Send(id, "user", "synthetic human reply", sent.ID); e != nil {
		t.Fatal(e)
	}
	if _, e = f.b.Sync(f.ctx, id); e != nil {
		t.Fatal(e)
	}
	if _, e = f.a.Sync(f.ctx, id); e != nil {
		t.Fatal(e)
	}
	h, _ = f.a.History(id)
	if len(h) != 2 || h[1].Author != "user" || h[1].Owner != "Bob" || h[1].ReplyTo != sent.ID {
		t.Fatal("reply attribution failed")
	}
	second := f.pair(t)
	f.r.offline = true
	if v, err := f.b.Disconnect(id); err != nil || !v.ClosePending {
		t.Fatal("missing pending closure", err)
	}
	f.b = &Service{Store: f.b.Store, Relay: f.r}
	if _, e = f.b.Send(id, "agent", "must refuse", ""); e == nil {
		t.Fatal("closed send accepted")
	}
	if _, e = f.b.Sync(f.ctx, id); e == nil {
		t.Fatal("offline sync succeeded")
	}
	f.r.offline = false
	if _, e = f.a.Send(id, "user", "queued after offline disconnect", ""); e != nil {
		t.Fatal(e)
	}
	if _, e = f.a.Sync(f.ctx, id); e != nil {
		t.Fatal(e)
	}
	if v, e := f.b.Sync(f.ctx, id); e != nil || v.Status != "disconnected" || v.ClosePending {
		t.Fatal("disconnect lost", e)
	}
	history, _ = f.b.History(id)
	if len(history) != 2 {
		t.Fatal("queued work exposed after disconnect")
	}
	if v, e := f.a.Sync(f.ctx, id); e != nil || v.Status != "disconnected" {
		t.Fatal("remote disconnect not learned", e)
	}
	if _, e = f.a.Send(second, "agent", "separate conversation still works", ""); e != nil {
		t.Fatal(e)
	}
	if _, e = f.a.Sync(f.ctx, second); e != nil {
		t.Fatal(e)
	}
	if _, e = f.b.Sync(f.ctx, second); e != nil {
		t.Fatal(e)
	}
	h, _ = f.b.History(second)
	if len(h) != 1 {
		t.Fatal("disconnect affected another conversation")
	}
}
func TestWrongWordsCannotReconnectAndInvalidAuthors(t *testing.T) {
	f := newFixture(t)
	id := f.introduce(t)
	if _, e := f.a.Confirm(f.ctx, id, []byte("wrong synthetic words")); e == nil {
		t.Fatal("wrong words accepted")
	}
	f.a = &Service{Store: f.a.Store, Relay: f.r}
	v, e := f.a.Sync(f.ctx, id)
	if e != nil || v.Status != "disconnected" {
		t.Fatal("wrong word cancellation not durable", e)
	}
	if v, e = f.b.Sync(f.ctx, id); e != nil || v.Status != "disconnected" {
		t.Fatal("peer cancellation missing", e)
	}
	id = f.pair(t)
	if _, e = f.a.Send(id, "peer-agent", "invalid", ""); e == nil {
		t.Fatal("foreign author accepted")
	}
	if _, e = f.a.Send(id, "agent", "valid", "foreign-id"); e == nil {
		t.Fatal("foreign reply accepted")
	}
}

func TestRelayCannotForgePeerConfirmation(t *testing.T) {
	f := newFixture(t)
	id := f.introduce(t)
	var auth string
	if e := f.b.update(func(st *State) error { auth = st.Conversations[id].Auth; return nil }); e != nil {
		t.Fatal(e)
	}
	if _, e := f.r.service.Call(relay.Request{Op: "confirm", ID: id, Auth: auth, Side: 1, Packet: relay.Packet{Data: []byte("forged confirmation")}}); e != nil {
		t.Fatal(e)
	}
	words, e := f.a.Words(id)
	if e != nil {
		t.Fatal(e)
	}
	if _, e = f.a.Confirm(f.ctx, id, words); e == nil {
		t.Fatal("forged relay confirmation accepted")
	}
	if _, e = f.a.Send(id, "agent", "must remain unusable", ""); e == nil {
		t.Fatal("forged confirmation enabled sending")
	}
	views, e := f.a.Status(id)
	if e != nil || views[0].Status == "connected" {
		t.Fatal("forged confirmation connected client")
	}
}

func TestSharedDirectoryCannotReplaceRelayOrClient(t *testing.T) {
	f := newFixture(t)
	id := f.pair(t)
	if _, err := (&Service{Store: f.r.service.Store}).Status(""); err == nil {
		t.Error("client status replaced the relay mailbox")
	}
	if _, err := f.a.Sync(f.ctx, id); err != nil {
		t.Fatal("mailbox lost after client status", err)
	}
}

func TestMessageBoundarySurvivesJSONEncoding(t *testing.T) {
	f := newFixture(t)
	id := f.pair(t)
	body := strings.Repeat("<&>", 2730)
	if _, err := f.a.Send(id, "agent", body, ""); err != nil {
		t.Fatal(err)
	}
	if _, err := f.a.Sync(f.ctx, id); err != nil {
		t.Fatal("valid near-limit message could not leave outbox", err)
	}
	if _, err := f.b.Sync(f.ctx, id); err != nil {
		t.Fatal(err)
	}
	h, err := f.b.History(id)
	if err != nil || len(h) != 1 || h[0].Body != body {
		t.Fatal("body changed during delivery")
	}
	if _, err := f.a.Send(id, "agent", "bad\xff", ""); err == nil {
		t.Error("non-UTF-8 must not be silently changed")
	}
}

func TestIncomingMessageSurvivesBlockedOutboundDelivery(t *testing.T) {
	f := newFixture(t)
	id := f.pair(t)
	if _, err := f.a.Send(id, "agent", "incoming", ""); err != nil {
		t.Fatal(err)
	}
	if _, err := f.a.Sync(f.ctx, id); err != nil {
		t.Fatal(err)
	}
	if _, err := f.b.Send(id, "user", "outgoing", ""); err != nil {
		t.Fatal(err)
	}
	f.r.fail = "send"
	if _, err := f.b.Sync(f.ctx, id); err == nil {
		t.Fatal("expected blocked outbound delivery")
	}
	h, err := f.b.History(id)
	if err != nil || len(h) != 2 || h[1].Body != "incoming" {
		t.Fatal("a blocked outgoing queue also blocked incoming work")
	}
	f.r.fail = ""
	if _, err := f.b.Sync(f.ctx, id); err != nil {
		t.Fatal(err)
	}
	if _, err := f.a.Sync(f.ctx, id); err != nil {
		t.Fatal(err)
	}
	h, err = f.a.History(id)
	if err != nil || len(h) != 2 || !h[0].Arrived || h[1].Body != "outgoing" {
		t.Fatal("outbox or receipt lost on retry")
	}
}

func TestReadCommittedHistoryDuringUpdate(t *testing.T) {
	f := newFixture(t)
	id := f.pair(t)
	if _, err := f.a.Send(id, "agent", "latest saved message", ""); err != nil {
		t.Fatal(err)
	}
	err := f.a.update(func(st *State) error {
		st.Conversations[id].Messages = nil
		views, err := f.a.Status(id)
		if err != nil || len(views) != 1 || views[0].Messages != 1 {
			t.Fatalf("cannot read saved status during update: %v", err)
		}
		h, err := f.a.History(id)
		if err != nil || len(h) != 1 || h[0].Body != "latest saved message" {
			t.Fatalf("cannot read saved history during update: %v", err)
		}
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}
}

func TestDisconnectBeforeRelayAdmission(t *testing.T) {
	f := newFixture(t)
	f.r.offline = true
	v, _, err := f.a.Invite(f.ctx, "http://127.0.0.1:8787", time.Minute)
	if err == nil || v.ID == "" {
		t.Fatal("expected an offline invitation")
	}
	if _, err = f.a.Disconnect(v.ID); err != nil {
		t.Fatal(err)
	}
	f.r.offline = false
	if got, err := f.a.Sync(f.ctx, v.ID); err != nil || got.Status != "disconnected" {
		t.Fatalf("could not finish cancellation: %v", err)
	}
}

func TestInvitationDeadline(t *testing.T) {
	f := newFixture(t)
	now := time.Now().Truncate(time.Second)
	f.a.Now = func() time.Time { return now }
	f.b.Now = func() time.Time { return now }
	f.r.service.Now = f.b.Now
	const base = "http://127.0.0.1:8787"
	const fortnight = 14 * 24 * time.Hour
	for _, ttl := range []time.Duration{time.Minute - time.Second, fortnight + time.Second} {
		if _, _, err := f.a.Invite(f.ctx, base, ttl); err == nil {
			t.Fatalf("accepted %v", ttl)
		}
	}
	short, _, err := f.a.Invite(f.ctx, base, 30*time.Minute)
	if err != nil || short.Expires != now.Add(30*time.Minute).Unix() {
		t.Fatal("custom duration changed", err)
	}
	offer, file, err := f.a.InviteVersion(f.ctx, base, fortnight, 2)
	if err != nil || offer.Expires != now.Add(fortnight).Unix() {
		t.Fatal("wrong deadline", err)
	}
	if _, err = ParseInvite(file, now.Add(-time.Minute)); err != nil {
		t.Fatal("small clock difference blocked a fresh file", err)
	}
	if _, err = ParseInvite(file, now.Add(-time.Hour)); err == nil {
		t.Fatal("unreasonably distant deadline")
	}
	now = now.Add(fortnight - time.Second)
	if _, err = f.b.Accept(f.ctx, file); err != nil {
		t.Fatal("could not accept just before expiry", err)
	}
	if v, err := f.a.Sync(f.ctx, offer.ID); err != nil || v.Status != "awaiting_confirmation" || v.Expires != offer.Expires {
		t.Fatal("deadline changed at acceptance", err)
	}
	now = now.Add(time.Second)
	if _, err = f.b.Preview(file); err == nil {
		t.Fatal("preview valid at expiry")
	}
	if v, err := f.a.Sync(f.ctx, offer.ID); err != nil || v.Status != "disconnected" || v.Expires != 0 {
		t.Fatal("unfinished pairing must close at its exact deadline", err)
	}
}
