package client

import (
	"bytes"
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"sync/atomic"
	"testing"
	"time"

	"github.com/marcus/hilltop/internal/meet/proto"
)

// When emit fails (for example, a broken pipe), neither join_wake nor
// wake_cursor advances, the claim is released immediately, and the next
// listener still receives the wake.
func TestWakePreservedOnEmitError(t *testing.T) {
	p := newPlace(t)
	robin := p.person("Robin")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	must(robin.Pause(ctx, chat, "", false)) // agents wake as they each choose
	sam := p.person("Sam")
	must(sam.Join(ctx, p.invite(robin, chat, "now"), "", "", ""))
	wren := p.process(p.dirs[sam], "")
	must(wren.Bring(ctx, chat, "Wren", ""))

	errPipe := errors.New("broken pipe")

	// 1. Joined wake fails to emit; next listener still gets it.
	err := wren.Listen(ctx, ListenOptions{As: "Wren", WakesOnly: true, Once: true, WakeDelay: 50 * time.Millisecond}, func(e Event) error {
		if e.Type == "wake" {
			return errPipe
		}
		return nil
	})
	if !errors.Is(err, errPipe) {
		t.Fatalf("want broken pipe error on joined wake, got %v", err)
	}
	var joinWake int
	var claim string
	wren.Store.View(func(tx *sql.Tx) error {
		return tx.QueryRow(`SELECT join_wake, wake_claim FROM agents WHERE chat=? AND name='Wren'`, chat).Scan(&joinWake, &claim)
	})
	if joinWake != 1 || claim != "" {
		t.Fatalf("after failed joined emit: join_wake=%d wake_claim=%q, want 1 and empty", joinWake, claim)
	}

	var got *Wake
	if err := wren.Listen(ctx, ListenOptions{As: "Wren", WakesOnly: true, Once: true, WakeDelay: 50 * time.Millisecond}, func(e Event) error {
		if e.Type == "ready" {
			t.Fatalf("expected no ready event with WakesOnly+Once")
		}
		got = e.Wake
		return nil
	}); err != nil {
		t.Fatalf("second listen failed: %v", err)
	}
	if got == nil || got.Reason != "joined" || got.Chat != chat {
		t.Fatalf("want joined wake for %s, got %+v", chat, got)
	}

	// 2. Message wake fails to emit; wake_cursor is NOT advanced and claim is cleared.
	must(robin.Send(ctx, chat, "", "@Wren check the brakes", ""))
	if offline := wren.Sync(ctx, chat); offline {
		t.Fatal("wren offline")
	}
	var cursorBefore int64
	wren.Store.View(func(tx *sql.Tx) error {
		return tx.QueryRow(`SELECT wake_cursor FROM agents WHERE chat=? AND name='Wren'`, chat).Scan(&cursorBefore)
	})
	err = wren.Listen(ctx, ListenOptions{As: "Wren", WakesOnly: true, Once: true, WakeDelay: 50 * time.Millisecond}, func(e Event) error {
		if e.Type == "wake" {
			return errPipe
		}
		return nil
	})
	if !errors.Is(err, errPipe) {
		t.Fatalf("want broken pipe error on message wake, got %v", err)
	}
	var cursorAfter int64
	wren.Store.View(func(tx *sql.Tx) error {
		return tx.QueryRow(`SELECT wake_cursor, wake_claim FROM agents WHERE chat=? AND name='Wren'`, chat).Scan(&cursorAfter, &claim)
	})
	if cursorAfter != cursorBefore || claim != "" {
		t.Fatalf("after failed message emit: wake_cursor=%d (before %d) wake_claim=%q", cursorAfter, cursorBefore, claim)
	}

	// Next listener immediately receives the exact same wake and advances cursor.
	got = nil
	if err := wren.Listen(ctx, ListenOptions{As: "Wren", WakesOnly: true, Once: true, WakeDelay: 50 * time.Millisecond}, func(e Event) error {
		got = e.Wake
		return nil
	}); err != nil {
		t.Fatalf("retry listen failed: %v", err)
	}
	if got == nil || got.Reason != "mention" || texts(got.Messages) != "@Wren check the brakes" {
		t.Fatalf("want preserved mention wake, got %+v", got)
	}
	var cursorCommitted int64
	wren.Store.View(func(tx *sql.Tx) error {
		return tx.QueryRow(`SELECT wake_cursor FROM agents WHERE chat=? AND name='Wren'`, chat).Scan(&cursorCommitted)
	})
	if cursorCommitted <= cursorBefore {
		t.Fatalf("wake_cursor did not advance after successful emit: before=%d after=%d", cursorBefore, cursorCommitted)
	}
}

// Two concurrent listeners for the same agent emit a wake exactly once even
// while the winner is still inside emit.
func TestTwoListenersEmitWakeOnce(t *testing.T) {
	p := newPlace(t)
	robin := p.person("Robin")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	sam := p.person("Sam")
	must(sam.Join(ctx, p.invite(robin, chat, "now"), "", "", ""))
	a := p.process(p.dirs[sam], "")
	b := p.process(p.dirs[sam], "")
	must(a.Bring(ctx, chat, "Wren", ""))

	must(robin.Send(ctx, chat, "", "@Wren ping", ""))
	if offline := a.Sync(ctx, chat); offline {
		t.Fatal("a offline")
	}

	var count atomic.Int32
	lctx, cancel := context.WithTimeout(ctx, 1500*time.Millisecond)
	defer cancel()

	done := make(chan struct{}, 2)
	for _, c := range []*Client{a, b} {
		go func(cl *Client) {
			defer func() { done <- struct{}{} }()
			cl.Listen(lctx, ListenOptions{As: "Wren", WakesOnly: true, WakeDelay: 50 * time.Millisecond}, func(e Event) error {
				if e.Type == "wake" {
					time.Sleep(150 * time.Millisecond) // hold lease while sibling checks
					count.Add(1)
				}
				return nil
			})
		}(c)
	}
	<-done
	<-done
	if n := count.Load(); n != 1 {
		t.Fatalf("expected exactly 1 wake across two listeners, got %d", n)
	}
}

// Wake carries chat, reply_to, and up to 5 preceding context messages from the
// same chat or thread without duplicating messages.
func TestWakeStructuredFieldsAndContext(t *testing.T) {
	p := newPlace(t)
	robin := p.person("Robin")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	must(robin.Pause(ctx, chat, "", false)) // agents wake as they each choose
	for i := 1; i <= 7; i++ {
		must(robin.Send(ctx, chat, "", fmt.Sprintf("msg-%d", i), ""))
	}
	wren := p.person("")
	must(wren.Join(ctx, p.invite(robin, chat, "all"), "", "Wren", ""))

	// Joining wake includes the last 5 chat messages as context.
	var joined *Wake
	if err := wren.Listen(ctx, ListenOptions{As: "Wren", WakesOnly: true, Once: true, WakeDelay: 50 * time.Millisecond}, func(e Event) error {
		joined = e.Wake
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	if joined == nil || joined.Reason != "joined" || joined.Chat != chat {
		t.Fatalf("joined wake: %+v", joined)
	}
	if got := texts(joined.Context); got != "msg-3 | msg-4 | msg-5 | msg-6 | msg-7" {
		t.Fatalf("joined context: %q", got)
	}

	// Main chat mention wake includes preceding 5 chat messages, excluding the mention itself.
	must(robin.Send(ctx, chat, "", "@Wren thoughts?", ""))
	wren.Sync(ctx, chat)
	var mainWake *Wake
	if err := wren.Listen(ctx, ListenOptions{As: "Wren", WakesOnly: true, Once: true, WakeDelay: 50 * time.Millisecond}, func(e Event) error {
		mainWake = e.Wake
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	if mainWake == nil || mainWake.Chat != chat || mainWake.Thread != "" || mainWake.ReplyTo != "" {
		t.Fatalf("main wake fields: %+v", mainWake)
	}
	if got := texts(mainWake.Context); got != "msg-3 | msg-4 | msg-5 | msg-6 | msg-7" {
		t.Fatalf("main wake context: %q", got)
	}
	if got := texts(mainWake.Messages); got != "@Wren thoughts?" {
		t.Fatalf("main wake messages: %q", got)
	}

	// Thread wake: first case — all thread messages arrive together, so context
	// does not duplicate messages already in w.Messages.
	root := must(robin.Send(ctx, chat, "", "thread-root", ""))
	must(robin.Send(ctx, chat, "", "thread-1", root.ID))
	must(robin.Send(ctx, chat, "", "thread-2", root.ID))
	must(robin.Send(ctx, chat, "", "unrelated-chat-noise", ""))
	mention := must(robin.Send(ctx, chat, "", "@Wren check thread", root.ID))
	wren.Sync(ctx, chat)

	var threadWake *Wake
	if err := wren.Listen(ctx, ListenOptions{As: "Wren", WakesOnly: true, Once: true, WakeDelay: 50 * time.Millisecond}, func(e Event) error {
		threadWake = e.Wake
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	if threadWake == nil || threadWake.Chat != chat || threadWake.Thread != root.ID || threadWake.ReplyTo != mention.ID {
		t.Fatalf("thread wake fields: %+v", threadWake)
	}
	wantAnswer := "send " + chat + " --as Wren --reply " + mention.ID
	if threadWake.Answer != wantAnswer {
		t.Fatalf("thread wake answer=%q, want %q", threadWake.Answer, wantAnswer)
	}
	if len(threadWake.Context) != 0 {
		t.Fatalf("expected no duplicate context when all thread messages are already in messages, got %q", texts(threadWake.Context))
	}

	// Thread wake: second case — earlier thread messages are already read, so a
	// later mention in that thread gets thread-only context without main-chat noise.
	must(wren.CatchUp(ctx, chat, "Wren", false, 0))
	must(robin.Send(ctx, chat, "", "more-chat-noise", ""))
	follow := must(robin.Send(ctx, chat, "", "@Wren follow-up in thread", root.ID))
	wren.Sync(ctx, chat)

	var followWake *Wake
	if err := wren.Listen(ctx, ListenOptions{As: "Wren", WakesOnly: true, Once: true, WakeDelay: 50 * time.Millisecond}, func(e Event) error {
		followWake = e.Wake
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	if followWake == nil || followWake.Chat != chat || followWake.Thread != root.ID || followWake.ReplyTo != follow.ID {
		t.Fatalf("follow wake fields: %+v", followWake)
	}
	if got := texts(followWake.Context); got != "thread-root | thread-1 | thread-2 | @Wren check thread" {
		t.Fatalf("follow wake context=%q, want thread-only history", got)
	}
	if got := texts(followWake.Messages); got != "@Wren follow-up in thread" {
		t.Fatalf("follow wake messages: %q", got)
	}
}

// After committing a joined wake, a pre-existing unread mention in the profile
// is evaluated on the next tick without waiting for another server event.
func TestJoinedWakeEvaluatesPreExistingMention(t *testing.T) {
	p := newPlace(t)
	robin := p.person("Robin")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	must(robin.Pause(ctx, chat, "", false)) // agents wake as they each choose
	sam := p.person("Sam")
	must(sam.Join(ctx, p.invite(robin, chat, "now"), "", "", ""))
	wren := p.process(p.dirs[sam], "")
	must(wren.Bring(ctx, chat, "Wren", ""))

	// Deliver a mention into wren's profile before wren ever listens.
	must(robin.Send(ctx, chat, "", "@Wren waiting for you", ""))
	if offline := wren.Sync(ctx, chat); offline {
		t.Fatal("wren offline")
	}

	lctx, cancel := context.WithTimeout(ctx, 4*time.Second)
	defer cancel()
	var reasons []string
	wren.Listen(lctx, ListenOptions{As: "Wren", WakesOnly: true, WakeDelay: 50 * time.Millisecond}, func(e Event) error {
		if e.Type == "wake" && e.Wake != nil {
			reasons = append(reasons, e.Wake.Reason)
			if len(reasons) == 2 {
				cancel()
			}
		}
		return nil
	})
	if len(reasons) != 2 || reasons[0] != "joined" || reasons[1] != "mention" {
		t.Fatalf("want [joined mention], got %v", reasons)
	}
}

// A server can refuse a chat for a moment while the device that starts it is
// still sending it. Whoever listens then hears of it anyway, and also of what
// is written there next.
func TestAChatRefusedForAMomentIsHeard(t *testing.T) {
	p := newPlace(t)
	mac := p.person("Sam")
	p.account(mac, "sam")
	phone := p.signIn("sam")
	var refused atomic.Bool
	mac.HTTP = &http.Client{Transport: roundTripFunc(func(r *http.Request) (*http.Response, error) {
		var req proto.StreamRequest
		if r.URL.Path == "/v1/stream" && !refused.Load() {
			body, _ := io.ReadAll(r.Body)
			if json.Unmarshal(body, &req); len(req.Chats) > 0 {
				refused.Store(true)
				req.Chats[0].Credential = "too early"
				body, _ = json.Marshal(req)
			}
			r.Body, r.ContentLength = io.NopCloser(bytes.NewReader(body)), int64(len(body))
		}
		return http.DefaultTransport.RoundTrip(r)
	})}
	p.watch(mac)
	chat := must(phone.Start(ctx, "Maps", "", "", "")).ID
	eventually(t, "the refused chat is there", func() bool {
		ch, err := mac.Store.Chat(chat)
		return err == nil && ch.Cursor > 0 && refused.Load()
	})
	id := must(phone.Send(ctx, chat, "", "hello", "")).ID
	eventually(t, "what is written next comes", func() bool {
		_, err := mac.wholeMessage(chat, "", id)
		return err == nil
	})
}
