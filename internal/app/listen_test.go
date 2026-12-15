package app

import (
	"context"
	"net/http"
	"net/http/httptest"
	"sync/atomic"
	"testing"
	"time"

	"github.com/marcus/hilltop/internal/relay"
	"github.com/marcus/hilltop/internal/storage"
)

// A real HTTP stream, the native file notification source and two isolated
// profiles. All synchronization on the receiving side must come from Listen.
func TestListenReceivesAfterPairingWithoutIdleFetches(t *testing.T) {
	f := newFixture(t)
	h := f.r.service.Handler()
	var reads atomic.Int32
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/v2" {
			reads.Add(1)
		}
		h.ServeHTTP(w, r)
	}))
	defer server.Close()
	f.a.Relay = relay.NewHTTP()
	f.b.Relay = relay.NewHTTP()
	v, inv, err := f.a.InviteVersion(t.Context(), server.URL, time.Minute, 2)
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithTimeout(t.Context(), 8*time.Second)
	defer cancel()
	changes, err := f.a.Store.(storage.File).Changes(ctx)
	if err != nil {
		t.Fatal(err)
	}
	events := make(chan InboxEvent, 128)
	quit := make(chan error, 1)
	go func() { quit <- f.a.Listen(ctx, v.ID, changes, func(e InboxEvent) error { events <- e; return nil }) }()
	await := func(kind string, check func() bool) {
		t.Helper()
		for {
			select {
			case ev := <-events:
				if ev.ID != v.ID || ev.Event == "manual" || ev.Event == "sync_failed" {
					t.Fatalf("unexpected %s", ev.Event)
				}
				if ev.Event == kind && check() {
					return
				}
			case <-ctx.Done():
				t.Fatalf("missing %s", kind)
			case err := <-quit:
				t.Fatalf("early exit %v", err)
			}
		}
	}
	phase := func(name string) func() bool {
		return func() bool { rows, err := f.a.Status(v.ID); return err == nil && rows[0].Status == name }
	}
	await("synced", phase("waiting_for_peer"))
	if _, err = f.b.Accept(ctx, inv); err != nil {
		t.Fatal(err)
	}
	await("synced", phase("awaiting_confirmation"))
	a, err := f.a.Words(v.ID)
	if err != nil {
		t.Fatal(err)
	}
	b, err := f.b.Words(v.ID)
	if err != nil {
		t.Fatal(err)
	}
	if _, err = f.a.Confirm(ctx, v.ID, b); err != nil {
		t.Fatal(err)
	}
	if _, err = f.b.Confirm(ctx, v.ID, a); err != nil {
		t.Fatal(err)
	}
	await("synced", phase("connected"))
	if _, err = f.b.Send(v.ID, "user", "A cover photo?", ""); err != nil {
		t.Fatal(err)
	}
	if _, err = f.b.Sync(ctx, v.ID); err != nil {
		t.Fatal(err)
	}
	once := func() bool {
		msgs, e := f.a.History(v.ID)
		return e == nil && len(msgs) == 1 && msgs[0].Body == "A cover photo?" && len(msgs[0].Reads) == 0
	}
	await("synced", once)
	before := reads.Load()
	await("changed", once)
	if before != reads.Load() {
		t.Fatal("a local event triggered an idle mailbox fetch")
	}
	server.CloseClientConnections()
	await("reconnecting", once)
	await("synced", once)
	if _, err = f.b.Disconnect(v.ID); err != nil {
		t.Fatal(err)
	}
	if _, err = f.b.Sync(ctx, v.ID); err != nil {
		t.Fatal(err)
	}
	await("changed", phase("disconnected"))
	cancel()
	select {
	case <-quit:
	case <-time.After(2 * time.Second):
		t.Fatal("listener did not stop")
	}
}
