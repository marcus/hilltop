package client

import (
	"bytes"
	"context"
	"database/sql"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/marcus/hilltop/internal/meet/proto"
	"github.com/marcus/hilltop/internal/meet/server"
)

// coming lists who c sees replying, as "Finch" in the chat or "Finch:ID" in a
// thread.
func coming(c *Client, chat string) string {
	var out []string
	for _, m := range must(c.Chat(chat)).Members {
		for _, r := range m.Replying {
			s := m.Name
			if r.Thread != "" {
				s += ":" + r.Thread
			}
			out = append(out, s)
		}
	}
	return strings.Join(out, " ")
}

func sees(t *testing.T, c *Client, chat, want, why string) {
	t.Helper()
	if got := coming(c, chat); got != want {
		t.Fatalf("%s: sees %q replying, want %q", why, got, want)
	}
}

// kart is a chat with Robin and with Sam, whose agent Finch is on Sam's
// computer.
func kart(t *testing.T) (p *place, robin, sam *Client, chat string) {
	p = newPlace(t)
	robin, sam = p.person("Robin"), p.person("Sam")
	chat = must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	must(sam.Join(ctx, p.invite(robin, chat, "all"), "", "", ""))
	must(sam.Bring(ctx, chat, "Finch", ""))
	robin.Sync(ctx, chat)
	return
}

func at(c *Client, when time.Time) { c.Now = func() time.Time { return when } }

// sealedMarker is what the server holds for c's seat, opened by another member.
func sealedMarker(t *testing.T, c *Client, chat string) map[string]marks {
	t.Helper()
	ch := must(c.Store.Chat(chat))
	var st proto.StateResponse
	if err := c.in(ctx, ch, "GET", "/state", nil, &st); err != nil {
		t.Fatal(err)
	}
	for _, s := range st.Seats {
		if s.ID == ch.Seat {
			return openedMarks(must(proto.Open(ch.Key, *s.Marker, proto.ForMarker, ch.ID, s.ID, "")))
		}
	}
	t.Fatal("no seat")
	return nil
}

func TestReplyingShowsUntilTheReplyComes(t *testing.T) {
	_, robin, sam, chat := kart(t)
	must(robin.Send(ctx, chat, "", "@Finch any laps left?", ""))
	must(sam.CatchUp(ctx, chat, "Finch", false, 0))
	before := time.Now().UnixMilli()
	v := must(sam.Replying(ctx, chat, "finch", ""))
	sees(t, sam, chat, "Finch", "Finch's own computer")
	robin.Sync(ctx, chat)
	sees(t, robin, chat, "Finch", "Robin")
	for _, m := range must(robin.Members(chat)) {
		if m.Name != "Finch" {
			continue
		}
		if u := m.Replying[0].Until; u < before+75_000 || u > time.Now().UnixMilli()+75_000 {
			t.Fatalf("until %d", u)
		}
	}
	if x := sealedMarker(t, sam, chat)["Finch"].Replying; len(x) != 1 || x[0].AfterPos != v.Head || x[0].Thread != "" {
		t.Fatalf("the marker: %+v, head %d", x, v.Head)
	}

	// What someone else writes, or Finch's own person, is not the reply.
	must(robin.Send(ctx, chat, "", "Take your time", ""))
	must(sam.Send(ctx, chat, "", "It's on it", ""))
	robin.Sync(ctx, chat)
	sees(t, robin, chat, "Finch", "after others wrote")

	must(sam.Send(ctx, chat, "Finch", "Two left.", ""))
	robin.Sync(ctx, chat)
	sees(t, robin, chat, "", "after the reply")
	sees(t, sam, chat, "", "after the reply, on Finch's computer")

	// The next marker leaves the spent one out.
	must(sam.CatchUp(ctx, chat, "Finch", false, 0))
	if x := sealedMarker(t, sam, chat)["Finch"].Replying; len(x) != 0 {
		t.Fatalf("a spent sign went out again: %+v", x)
	}
}

// Finch may say something without having read what came before it. That does
// not count as the reply it announces afterwards.
func TestReplyingAfterWritingUnread(t *testing.T) {
	p, robin, sam, chat := kart(t)
	first := must(robin.Send(ctx, chat, "", "One", ""))
	must(sam.Send(ctx, chat, "Finch", "Looking", ""))
	must(sam.Send(ctx, chat, "Finch", "Looking here", first.ID))
	must(sam.Replying(ctx, chat, "Finch", ""))
	must(sam.Replying(ctx, chat, "Finch", first.ID))
	robin.Sync(ctx, chat)
	sees(t, robin, chat, "Finch Finch:"+first.ID, "after writing unread")

	// Offline, the reply is on its way as far as Finch's computer can tell. The
	// others go by what has reached them.
	p.down.Store(true)
	must(sam.Send(ctx, chat, "Finch", "Here it is", ""))
	sees(t, sam, chat, "Finch:"+first.ID, "with the reply waiting")
	sees(t, robin, chat, "Finch Finch:"+first.ID, "with the reply not here yet")
}

func TestReplyingInAThreadStaysThere(t *testing.T) {
	_, robin, sam, chat := kart(t)
	first := must(robin.Send(ctx, chat, "", "Which map first?", ""))
	other := must(robin.Send(ctx, chat, "", "And the music?", ""))
	reply := must(robin.Send(ctx, chat, "", "Moss Hill?", first.ID))
	// Any message in the thread names it, by the start of its ID too.
	must(sam.Replying(ctx, chat, "Finch", reply.ID[:8]))
	robin.Sync(ctx, chat)
	sees(t, robin, chat, "Finch:"+first.ID, "a thread")

	must(sam.Send(ctx, chat, "Finch", "In the chat", ""))
	must(sam.Send(ctx, chat, "Finch", "In another thread", other.ID))
	robin.Sync(ctx, chat)
	sees(t, robin, chat, "Finch:"+first.ID, "after answering elsewhere")

	// The chat and a thread can both wait. A reply also sent to the chat is in both.
	must(sam.Replying(ctx, chat, "Finch", ""))
	robin.Sync(ctx, chat)
	sees(t, robin, chat, "Finch:"+first.ID+" Finch", "both")
	must(sam.Send(ctx, chat, "Finch", "Moss Hill", first.ID))
	robin.Sync(ctx, chat)
	sees(t, robin, chat, "Finch", "after answering the thread")
	must(sam.Replying(ctx, chat, "Finch", first.ID))
	must(sam.SendWith(ctx, chat, "Finch", "Moss Hill it is", Extra{Reply: first.ID, AlsoToChat: true}))
	robin.Sync(ctx, chat)
	sees(t, robin, chat, "", "after answering in both")
}

func TestReplyingRunsOut(t *testing.T) {
	_, robin, sam, chat := kart(t)
	now := time.Now()
	at(sam, now)
	must(sam.Replying(ctx, chat, "Finch", ""))
	at(robin, now.Add(time.Second))
	robin.Sync(ctx, chat)
	at(robin, now.Add(74*time.Second))
	sees(t, robin, chat, "Finch", "just before")
	at(robin, now.Add(75*time.Second))
	sees(t, robin, chat, "", "by the time it was said")

	// Said again, it goes on.
	at(sam, now.Add(70*time.Second))
	must(sam.Replying(ctx, chat, "Finch", ""))
	robin.Sync(ctx, chat)
	sees(t, robin, chat, "Finch", "said again")

	// The one who said it stops passing it on.
	at(sam, now.Add(10*time.Minute))
	must(sam.Read(ctx, chat, "", 0))
	must(robin.Send(ctx, chat, "", "Still there?", ""))
	must(sam.CatchUp(ctx, chat, "", false, 0))
	if x := sealedMarker(t, sam, chat)["Finch"].Replying; len(x) != 0 {
		t.Fatalf("one that ran out went out again: %+v", x)
	}
	var kept int
	sam.Store.View(func(tx *sql.Tx) error { return tx.QueryRow(`SELECT COUNT(*) FROM replying`).Scan(&kept) })
	if kept != 0 {
		t.Fatalf("%d of Finch's old signs are kept", kept)
	}
}

// Sam's clock is a minute ahead, so what Finch says looks recent for too long.
func TestReplyingRunsOutByTheClockHere(t *testing.T) {
	_, robin, sam, chat := kart(t)
	now := time.Now()
	at(sam, now.Add(time.Minute))
	must(sam.Replying(ctx, chat, "Finch", ""))
	at(robin, now)
	robin.Sync(ctx, chat)
	sees(t, robin, chat, "Finch", "a minute ahead")
	at(robin, now.Add(76*time.Second))
	sees(t, robin, chat, "", "known for too long")

	// Hearing the same one again does not start it over.
	must(sam.Read(ctx, chat, "", 0))
	robin.Store.Update(func(tx *sql.Tx) error { _, err := tx.Exec(`UPDATE chats SET rev=-1`); return err })
	robin.Sync(ctx, chat)
	if len(sealedMarker(t, sam, chat)["Finch"].Replying) != 1 {
		t.Fatal("the marker should still have it")
	}
	sees(t, robin, chat, "", "heard again")

	// A clock hours ahead is not believed at all.
	at(sam, now.Add(5*time.Hour))
	must(sam.Replying(ctx, chat, "Finch", ""))
	robin.Sync(ctx, chat)
	sees(t, robin, chat, "", "hours ahead")
}

func TestAColdStartShowsNoOldReplying(t *testing.T) {
	p, robin, sam, chat := kart(t)
	must(sam.Replying(ctx, chat, "Finch", ""))
	for _, c := range []*Client{robin, p.person("Lee")} {
		at(c, time.Now().Add(3*time.Hour))
		if c != robin {
			must(c.Join(ctx, p.invite(sam, chat, "all"), "", "", ""))
		}
		c.Sync(ctx, chat)
		sees(t, c, chat, "", "hours later")
	}
	if len(sealedMarker(t, sam, chat)["Finch"].Replying) != 1 {
		t.Fatal("there was nothing old to show")
	}
}

// It is not a message. Nothing is unread, nobody wakes, and the chat stays
// where it was in the list.
func TestReplyingIsNotAMessage(t *testing.T) {
	p, robin, sam, chat := kart(t)
	must(robin.Pause(ctx, chat, "", false)) // agents wake as they each choose
	must(robin.Bring(ctx, chat, "Juniper", ""))
	must(robin.Wake(chat, "Juniper", "everything", 0))
	juniper := p.listen(p.process(p.dirs[robin], ""), "Juniper")
	if w := juniper.next(3 * time.Second); w == nil || w.Reason != "joined" {
		t.Fatalf("joining: %+v", w)
	}
	must(sam.Send(ctx, chat, "", "Laps?", ""))
	if w := juniper.next(4 * time.Second); w == nil {
		t.Fatal("Juniper does not wake at all")
	}
	robin.Sync(ctx, chat)
	entries := func(c *Client) (n int) {
		c.Store.View(func(tx *sql.Tx) error { return tx.QueryRow(`SELECT COUNT(*) FROM entries`).Scan(&n) })
		return
	}
	was, wasSam, n := must(robin.Chat(chat)), must(sam.Chat(chat)), entries(robin)
	must(sam.Replying(ctx, chat, "Finch", ""))
	robin.Sync(ctx, chat)
	sees(t, robin, chat, "Finch", "Robin")
	is, isSam := must(robin.Chat(chat)), must(sam.Chat(chat))
	if is.Head != was.Head || is.Unread != was.Unread || is.LastAt != was.LastAt || is.Last.ID != was.Last.ID || entries(robin) != n {
		t.Fatalf("Robin's chat was %+v and is %+v", was, is)
	}
	if isSam.Unread != wasSam.Unread || isSam.Pending != 0 || isSam.Head != wasSam.Head {
		t.Fatalf("Sam's chat was %+v and is %+v", wasSam, isSam)
	}
	if up := must(robin.CatchUp(ctx, chat, "Juniper", true, 0)); texts(up.Messages) != "Laps?" {
		t.Fatalf("Juniper catches up on %q", texts(up.Messages))
	}
	if w := juniper.next(1500 * time.Millisecond); w != nil {
		t.Fatalf("woke Juniper: %+v", w)
	}
}

// A listener hears at once that a reply is coming, with when that ends.
func TestAListenerHearsOfReplying(t *testing.T) {
	_, robin, sam, chat := kart(t)
	lctx, stop := context.WithTimeout(ctx, 10*time.Second)
	defer stop()
	online, heard, over := make(chan bool, 1), make(chan Replying, 1), make(chan error, 1)
	go func() {
		over <- robin.Listen(lctx, ListenOptions{}, func(e Event) error {
			if e.Type == "connection" && *e.Online {
				online <- true
			}
			if e.Type == "message" {
				t.Errorf("a message event: %+v", e.Message)
			}
			if e.Type == "changed" {
				for _, m := range e.View.Members {
					for _, r := range m.Replying {
						select {
						case heard <- r:
						default:
						}
					}
				}
			}
			return nil
		})
	}()
	<-online
	from := time.Now()
	must(sam.Replying(ctx, chat, "Finch", ""))
	select {
	case r := <-heard:
		if d := time.Since(from); d > 3*time.Second || r.Until <= from.UnixMilli() {
			t.Fatalf("after %v: %+v", d, r)
		}
	case <-lctx.Done():
		t.Fatal("never heard")
	}
	stop()
	if err := <-over; err != nil {
		t.Fatal(err)
	}
}

// Only a seat's own members can say it, whatever its marker claims.
func TestReplyingIsOnlyForOnesOwn(t *testing.T) {
	p, robin, sam, chat := kart(t)
	for as, want := range map[string]string{"Finch": "no_agent", "Sam": "no_agent"} {
		if _, err := robin.Replying(ctx, chat, as, ""); code(err) != want {
			t.Errorf("Robin as %s: %v", as, err)
		}
	}
	if _, err := robin.Replying(ctx, "Elsewhere", "", ""); code(err) != "no_chat" {
		t.Errorf("a chat Robin is not in: %v", err)
	}
	if _, err := robin.Replying(ctx, chat, "", "feedface"); code(err) != "no_message" {
		t.Errorf("a message that is not here: %v", err)
	}
	// A changed client can name anyone in its own marker. It still only speaks
	// for its own seat.
	robin.Store.Update(func(tx *sql.Tx) error {
		ch, _ := scanChat(tx.QueryRow(`SELECT `+chatCols+` FROM chats WHERE id=?`, chat))
		keepReplying(tx, chat, ch.Seat, "Finch", replyingMark{AfterPos: 99, At: robin.now()}, robin.now())
		return enqueue(tx, chat, opSeat, "")
	})
	robin.Sync(ctx, chat)
	if len(sealedMarker(t, robin, chat)["Finch"].Replying) != 1 {
		t.Fatal("the changed client is not imitated")
	}
	sam.Sync(ctx, chat)
	sees(t, sam, chat, "", "Finch, by Robin's seat")

	// A person can say it, and so can an agent alone on its computer, without
	// giving its name.
	must(robin.Replying(ctx, chat, "", ""))
	rover := p.person("")
	must(rover.Join(ctx, p.invite(robin, chat, "now"), "", "Rover", ""))
	must(rover.Replying(ctx, chat, "", ""))
	sam.Sync(ctx, chat)
	sees(t, sam, chat, "Robin Rover", "a person and a lone agent")

	must(rover.Leave(ctx, chat))
	sam.Sync(ctx, chat)
	sees(t, sam, chat, "Robin", "after Rover left")
	if _, err := rover.Replying(ctx, chat, "", ""); code(err) != LeftIt {
		t.Errorf("a chat Rover left: %v", err)
	}
	must(sam.Replying(ctx, chat, "Finch", ""))
	must(sam.Dismiss(ctx, chat, "Finch"))
	must(sam.Bring(ctx, chat, "Finch", ""))
	robin.Sync(ctx, chat)
	sees(t, robin, chat, "Robin", "after Finch was dismissed and brought back")
}

// Nobody is replying in a chat that is over for whoever looks.
func TestReplyingEndsWithTheChat(t *testing.T) {
	gone := func(c *Client, chat, state, why string) {
		t.Helper()
		if v := must(c.Chat(chat)); v.State != state {
			t.Fatalf("%s: the chat is %s", why, v.State)
		}
		sees(t, c, chat, "", why)
		for _, m := range must(c.Members(chat)) {
			if len(m.Replying) > 0 {
				t.Fatalf("%s: members has %s replying", why, m.Name)
			}
		}
	}
	p, robin, sam, chat := kart(t)
	must(sam.Replying(ctx, chat, "Finch", ""))
	robin.Sync(ctx, chat)
	sees(t, robin, chat, "Finch", "while Robin is there")
	p.down.Store(true)
	must(robin.Leave(ctx, chat))
	gone(robin, chat, LeftIt, "leaving, the server not yet told")
	p.down.Store(false)
	robin.Sync(ctx, chat)
	gone(robin, chat, LeftIt, "left")
	sees(t, sam, chat, "Finch", "for Sam, who stays")

	_, robin, sam, chat = kart(t)
	must(robin.Replying(ctx, chat, "", ""))
	sam.Sync(ctx, chat)
	sees(t, sam, chat, "Robin", "while Sam is there")
	must(robin.Remove(ctx, chat, "Sam"))
	sam.Sync(ctx, chat)
	gone(sam, chat, Removed, "removed")
}

// Agents can write while they are paused, so they can say they are about to.
func TestReplyingWhileAgentsArePaused(t *testing.T) {
	_, robin, sam, chat := kart(t)
	must(robin.Pause(ctx, chat, "", true))
	if v := must(sam.Replying(ctx, chat, "Finch", "")); !v.AgentsPaused {
		t.Fatal("not paused")
	}
	robin.Sync(ctx, chat)
	sees(t, robin, chat, "Finch", "while paused")
}

// What could not be sent in time is not sent late.
func TestReplyingOfflineIsNotSentLate(t *testing.T) {
	p, robin, sam, chat := kart(t)
	now := time.Now()
	at(sam, now)
	p.down.Store(true)
	if v := must(sam.Replying(ctx, chat, "Finch", "")); !v.Offline {
		t.Fatal("not offline")
	}
	p.down.Store(false)
	at(sam, now.Add(2*time.Minute))
	sam.Sync(ctx, chat)
	if x := sealedMarker(t, sam, chat)["Finch"].Replying; len(x) != 0 {
		t.Fatalf("sent late: %+v", x)
	}
	robin.Sync(ctx, chat)
	sees(t, robin, chat, "", "late")
}

func TestReplyingFromBeforeARestore(t *testing.T) {
	p, robin, sam, chat := kart(t)
	var snap bytes.Buffer
	if err := server.Snapshot(p.dir, &snap); err != nil {
		t.Fatal(err)
	}
	must(robin.Send(ctx, chat, "", "Forgotten", ""))
	must(sam.CatchUp(ctx, chat, "Finch", false, 0))
	must(sam.Replying(ctx, chat, "Finch", ""))
	robin.Sync(ctx, chat)
	sees(t, robin, chat, "Finch", "before the restore")
	restored := filepath.Join(t.TempDir(), "restored")
	if _, err := server.Restore(restored, &snap); err != nil {
		t.Fatal(err)
	}
	p.open(restored)
	// Robin's computer recovers, and then loses the server before it hears where
	// everyone stands now.
	if err := robin.call(ctx, "GET", p.url, "/v1/health", "", nil, nil); err != nil { // it learns of the restore
		t.Fatal(err)
	}
	p.failFor.Store("Bearer " + must(robin.Store.Chat(chat)).Credential)
	p.failLog.Store(1)
	if !robin.Sync(ctx, chat) || p.failLog.Load() > 0 {
		t.Fatal("Robin's sync was not cut short")
	}
	if a, b := must(robin.Store.Chat(chat)), robin.epoch(p.url); a.Epoch != b || a.Rev != -1 {
		t.Fatalf("cut short at the wrong moment: epoch %q of %q, rev %d", a.Epoch, b, a.Rev)
	}
	sees(t, robin, chat, "", "another seat's positions from before")
	sam.Sync(ctx, chat)
	sees(t, sam, chat, "", "positions from before")
	must(sam.Replying(ctx, chat, "Finch", ""))
	robin.Sync(ctx, chat)
	sam.Sync(ctx, chat)
	robin.Sync(ctx, chat)
	sees(t, robin, chat, "Finch", "said after the restore")
	must(sam.Send(ctx, chat, "Finch", "Back", ""))
	robin.Sync(ctx, chat)
	sees(t, robin, chat, "", "after the reply")
}

// Sam's clock is ahead, so what Finch said still looks recent when Robin has
// known it for as long as it may last. Hearing it again from a restored server,
// or in a marker that had left it out, does not start it over.
func TestReplyingIsNotRenewedWhenHeardAgain(t *testing.T) {
	p, robin, sam, chat := kart(t)
	now := time.Now()
	at(sam, now.Add(75*time.Second))
	at(robin, now)
	must(sam.Replying(ctx, chat, "Finch", ""))
	robin.Sync(ctx, chat)
	sees(t, robin, chat, "Finch", "first heard")
	seat, sign := must(sam.Store.Chat(chat)).Seat, sealedMarker(t, sam, chat)["Finch"]
	hear := func(m marks, when time.Duration) {
		t.Helper()
		if err := robin.Store.Update(func(tx *sql.Tx) error {
			return hearReplying(tx, chat, seat, map[string]marks{"Finch": m}, now.Add(when).UnixMilli())
		}); err != nil {
			t.Fatal(err)
		}
	}
	hear(marks{}, 10*time.Second)
	sees(t, robin, chat, "", "left out")
	hear(sign, 20*time.Second)
	sees(t, robin, chat, "Finch", "back again")

	restore := func() {
		t.Helper()
		var snap bytes.Buffer
		if err := server.Snapshot(p.dir, &snap); err != nil {
			t.Fatal(err)
		}
		dir := filepath.Join(t.TempDir(), "restored")
		if _, err := server.Restore(dir, &snap); err != nil {
			t.Fatal(err)
		}
		old := must(robin.Store.Chat(chat)).Epoch
		p.open(dir)
		if robin.Sync(ctx, chat) || must(robin.Store.Chat(chat)).Epoch == old {
			t.Fatal("Robin did not recover")
		}
	}
	at(robin, now.Add(30*time.Second))
	restore()
	sees(t, robin, chat, "Finch", "heard again in time")
	for _, m := range must(robin.Members(chat)) {
		for _, r := range m.Replying {
			if r.Until != now.Add(75*time.Second).UnixMilli() {
				t.Fatalf("it lasts %d ms from when it was first heard", r.Until-now.UnixMilli())
			}
		}
	}
	at(robin, now.Add(75*time.Second))
	sees(t, robin, chat, "", "known for too long")
	restore()
	var after int64
	robin.Store.View(func(tx *sql.Tx) error { return tx.QueryRow(`SELECT after_pos FROM replying`).Scan(&after) })
	if after != sign.Replying[0].AfterPos {
		t.Fatalf("after_pos is %d, so it was not heard again from the restored server", after)
	}
	for _, d := range []time.Duration{75 * time.Second, 149 * time.Second} {
		at(robin, now.Add(d))
		sees(t, robin, chat, "", "heard again after "+d.String())
	}

	// A new one starts afresh.
	at(sam, now.Add(170*time.Second))
	must(sam.Replying(ctx, chat, "Finch", ""))
	at(robin, now.Add(100*time.Second))
	robin.Sync(ctx, chat)
	at(robin, now.Add(174*time.Second))
	sees(t, robin, chat, "Finch", "a new one")
	at(robin, now.Add(175*time.Second))
	sees(t, robin, chat, "", "a new one, known for too long")

	// So does one said after Sam's clock was set back.
	at(sam, now.Add(160*time.Second))
	must(sam.Replying(ctx, chat, "Finch", ""))
	at(robin, now.Add(176*time.Second))
	robin.Sync(ctx, chat)
	sees(t, robin, chat, "Finch", "after the clock was set back")

	// None is kept for good, also from a seat the restored server never knew.
	robin.Store.Update(func(tx *sql.Tx) error {
		return keepReplying(tx, chat, "forgotten", "Rover", replyingMark{At: now.UnixMilli()}, now.UnixMilli())
	})
	at(robin, now.Add(5*time.Minute))
	must(sam.CatchUp(ctx, chat, "", false, 0))
	must(sam.Send(ctx, chat, "", "Hello", ""))
	must(sam.SetIcon(ctx, chat, "", "bird-3"))
	robin.Sync(ctx, chat)
	var kept int
	robin.Store.View(func(tx *sql.Tx) error { return tx.QueryRow(`SELECT COUNT(*) FROM replying`).Scan(&kept) })
	if kept != 0 {
		t.Fatalf("%d old signs are kept", kept)
	}
}

// A restored server can have an older sign than the last one heard. With Sam's
// clock ahead it still looks recent, and is not taken for a new one.
func TestReplyingIsNotRolledBackByARestore(t *testing.T) {
	p, robin, sam, chat := kart(t)
	now := time.Now()
	say := func(when time.Duration) {
		t.Helper()
		at(sam, now.Add(when+time.Minute))
		at(robin, now.Add(when))
		must(sam.Replying(ctx, chat, "Finch", ""))
		robin.Sync(ctx, chat)
		sees(t, robin, chat, "Finch", "said after "+when.String())
	}
	say(0)
	var snap bytes.Buffer
	if err := server.Snapshot(p.dir, &snap); err != nil {
		t.Fatal(err)
	}
	say(10 * time.Second)
	dir := filepath.Join(t.TempDir(), "restored")
	if _, err := server.Restore(dir, &snap); err != nil {
		t.Fatal(err)
	}
	at(robin, now.Add(90*time.Second))
	sees(t, robin, chat, "", "both run out")
	old := must(robin.Store.Chat(chat)).Epoch
	p.open(dir)
	if robin.Sync(ctx, chat) || must(robin.Store.Chat(chat)).Epoch == old {
		t.Fatal("Robin did not recover")
	}
	for _, when := range []time.Duration{90 * time.Second, 134 * time.Second} {
		at(robin, now.Add(when))
		sees(t, robin, chat, "", "the older one, after "+when.String())
	}
	say(140 * time.Second)
}

// An earlier time alone does not tell a new sign by a corrected clock from a
// replay. So it is not shown to those who heard the later time, until that is
// passed. Someone who never heard it sees the new one.
func TestReplyingAfterAClockIsSetBack(t *testing.T) {
	p, robin, sam, chat := kart(t)
	lee := p.person("Lee")
	now := time.Now()
	say := func(when, ahead time.Duration) {
		t.Helper()
		at(sam, now.Add(when+ahead))
		at(robin, now.Add(when))
		must(sam.Replying(ctx, chat, "Finch", ""))
		robin.Sync(ctx, chat)
	}
	// A small correction is made up for by the one who says it.
	say(0, 30*time.Second)
	say(5*time.Second, 0)
	sees(t, robin, chat, "Finch", "set back 30 seconds")
	at(robin, now.Add(79*time.Second))
	sees(t, robin, chat, "Finch", "it starts over")
	at(robin, now.Add(80*time.Second))
	sees(t, robin, chat, "", "and runs out")

	// From 70 seconds ahead to 10 behind.
	now = now.Add(10 * time.Minute)
	say(0, 70*time.Second)
	sees(t, robin, chat, "Finch", "70 seconds ahead")
	say(5*time.Second, -10*time.Second)
	sees(t, robin, chat, "", "set back 80 seconds")
	at(lee, now.Add(6*time.Second))
	must(lee.Join(ctx, p.invite(sam, chat, "all"), "", "", ""))
	sees(t, lee, chat, "Finch", "Lee, who never heard the later one")
	say(79*time.Second, -10*time.Second)
	sees(t, robin, chat, "", "still not past it")
	say(81*time.Second, -10*time.Second)
	sees(t, robin, chat, "Finch", "past it")
	now = now.Add(10 * time.Minute)
	say(0, 70*time.Second)
	say(145*time.Second, -74*time.Second)
	sees(t, robin, chat, "Finch", "once the later one is forgotten")
}

// Leaving a chat and joining it again reads it from the start, and does not
// make a sign heard before that new.
func TestReplyingIsNotRenewedByJoiningAgain(t *testing.T) {
	p, robin, sam, chat := kart(t)
	now := time.Now()
	at(sam, now.Add(time.Minute))
	at(robin, now)
	must(sam.Replying(ctx, chat, "Finch", ""))
	robin.Sync(ctx, chat)
	sees(t, robin, chat, "Finch", "first heard")
	must(robin.Leave(ctx, chat))
	at(robin, now.Add(50*time.Second))
	must(robin.Join(ctx, p.invite(sam, chat, "all"), "", "", ""))
	sees(t, robin, chat, "Finch", "joined again in time")
	at(robin, now.Add(75*time.Second))
	sees(t, robin, chat, "", "known for too long")
}

// Nor does signing in, where the account already has a seat in the chat.
func TestReplyingIsNotRenewedBySigningIn(t *testing.T) {
	home, _ := newAccountServer(t)
	sam, mac, phone := newClientAt(t, home.URL), newClientAt(t, home.URL), newClientAt(t, home.URL)
	sam.SetName("Sam")
	chat := must(sam.Start(ctx, "Tiny Kart", "", "", home.URL)).ID
	must(sam.Bring(ctx, chat, "Finch", ""))
	for _, c := range []*Client{mac, phone} {
		must(c.Join(ctx, must(sam.Invite(ctx, chat, "all", "")).URL, "Robin", "", ""))
	}
	must(mac.CreateAccount(ctx, CreateAccountOptions{Username: "robin", Password: "pw", Server: home.URL, DeviceName: "Mac", KDF: &fastKDF}))
	now := time.Now()
	at(sam, now.Add(time.Minute))
	at(phone, now)
	must(sam.Replying(ctx, chat, "Finch", ""))
	phone.Sync(ctx, chat)
	sees(t, phone, chat, "Finch", "first heard")
	at(phone, now.Add(50*time.Second))
	was := must(phone.Store.Chat(chat)).Seat
	must(phone.SignIn(ctx, SignInOptions{Username: "robin", Password: "pw", Server: home.URL, DeviceName: "iPhone"}))
	phone.Sync(ctx, "")
	if must(phone.Store.Chat(chat)).Seat == was {
		t.Fatal("the phone kept its own seat")
	}
	sees(t, phone, chat, "Finch", "signed in in time")
	at(phone, now.Add(75*time.Second))
	sees(t, phone, chat, "", "known for too long")
	at(phone, now.Add(50*time.Second))

	// Nor does being told of an earlier seat by the account later.
	lee := newClientAt(t, home.URL)
	must(lee.Join(ctx, must(sam.Invite(ctx, chat, "all", "")).URL, "Robin", "", ""))
	other, v, acc := must(lee.Store.Chat(chat)), newVault(), phone.loadAccount()
	v.Chats[chat] = VaultChat{ID: chat, Server: home.URL, Key: other.Key, KeyNumber: 1, Seat: other.Seat, SeatPrivate: other.SeatPrivate, State: Active, Created: 1, UpdatedAt: now.Add(time.Hour).UnixMilli()}
	must(phone.applyVault(v, acc.VaultVer+1, acc.AccountID, acc.DeviceID))
	if must(phone.Store.Chat(chat)).Seat != other.Seat {
		t.Fatal("the phone did not take the other seat")
	}
	at(phone, now.Add(60*time.Second))
	var got int64
	if err := phone.Store.Update(func(tx *sql.Tx) error {
		if err := hearReplying(tx, chat, must(sam.Store.Chat(chat)).Seat, sealedMarker(t, sam, chat), phone.now()); err != nil {
			return err
		}
		return tx.QueryRow(`SELECT got FROM replying WHERE after_pos>=0`).Scan(&got)
	}); err != nil || got != now.UnixMilli() {
		t.Fatalf("first heard %d ms late, %v", got-now.UnixMilli(), err)
	}
}

// Two devices of one account share a seat. When one writes the marker, it keeps
// what an agent on the other has said.
func TestReplyingSurvivesAnotherDevice(t *testing.T) {
	home, _ := newAccountServer(t)
	mac, phone := newClientAt(t, home.URL), newClientAt(t, home.URL)
	mac.SetName("Robin")
	must(mac.CreateAccount(ctx, CreateAccountOptions{Username: "robin", Password: "pw", Server: home.URL, DeviceName: "Mac", KDF: &fastKDF}))
	chat := must(mac.Start(ctx, "Tiny Kart", "", "", home.URL)).ID
	must(mac.Bring(ctx, chat, "Finch", ""))
	must(mac.Send(ctx, chat, "", "One", ""))
	mac.Sync(ctx, "")
	must(phone.SignIn(ctx, SignInOptions{Username: "robin", Password: "pw", Server: home.URL, DeviceName: "iPhone"}))
	phone.Sync(ctx, "")

	must(mac.Replying(ctx, chat, "Finch", ""))
	// The phone has not heard yet, and is told so when it writes.
	phone.Store.Update(func(tx *sql.Tx) error { return enqueue(tx, chat, opSeat, "") })
	phone.Sync(ctx, "")
	sees(t, phone, chat, "Finch", "the phone")
	if x := sealedMarker(t, phone, chat)["Finch"].Replying; len(x) != 1 {
		t.Fatalf("the phone dropped it: %+v", x)
	}
	must(mac.Send(ctx, chat, "Finch", "Done", ""))
	phone.Sync(ctx, "")
	sees(t, phone, chat, "", "the phone, after the reply")

	// The Mac's clock is a minute ahead. The phone stops showing the sign and
	// passing it on first, and does not start over when the Mac sends it again.
	again := func(c *Client) {
		c.Store.Update(func(tx *sql.Tx) error { return enqueue(tx, chat, opSeat, "") })
		c.Sync(ctx, "")
	}
	now := time.Now()
	at(mac, now.Add(time.Minute))
	at(phone, now)
	must(mac.Replying(ctx, chat, "Finch", ""))
	phone.Sync(ctx, "")
	sees(t, phone, chat, "Finch", "the phone, from a minute ahead")
	at(phone, now.Add(76*time.Second))
	again(phone)
	if x := sealedMarker(t, phone, chat)["Finch"].Replying; len(x) != 0 {
		t.Fatalf("the phone still passes it on: %+v", x)
	}
	again(mac)
	if x := sealedMarker(t, mac, chat)["Finch"].Replying; len(x) != 1 {
		t.Fatalf("the Mac did not send it again: %+v", x)
	}
	phone.Sync(ctx, "")
	sees(t, phone, chat, "", "the phone, hearing it again")

	// Said on both, with the Mac a minute ahead. The phone's is the newer one,
	// and the Mac's does not come back on the phone when it is heard again.
	now = now.Add(10 * time.Minute)
	at(mac, now.Add(time.Minute))
	at(phone, now)
	must(mac.Replying(ctx, chat, "", ""))
	phone.Sync(ctx, "")
	seat := must(phone.Store.Chat(chat))
	first := sealedMarker(t, phone, chat)
	at(phone, now.Add(10*time.Second))
	must(phone.Replying(ctx, chat, "", ""))
	at(phone, now.Add(70*time.Second))
	phone.Store.Update(func(tx *sql.Tx) error { return mergeOwnReplyingTx(tx, seat, first, phone.now()) })
	sees(t, phone, chat, "Robin", "the phone, until its own runs out")
	at(phone, now.Add(85*time.Second))
	sees(t, phone, chat, "", "the phone, once its own has run out")

	// Dismissing an agent, here or there, does not lose when its sign was first
	// heard either.
	for _, c := range []*Client{phone, mac} {
		now = now.Add(10 * time.Minute)
		at(mac, now.Add(time.Minute))
		at(phone, now)
		must(mac.Replying(ctx, chat, "Finch", ""))
		phone.Sync(ctx, "")
		first = sealedMarker(t, phone, chat)
		must(c.Dismiss(ctx, chat, "Finch"))
		phone.Sync(ctx, "")
		sees(t, phone, chat, "", "the phone, after Finch was dismissed")
		at(c, c.Now().Add(time.Second))
		must(c.Bring(ctx, chat, "Finch", ""))
		phone.Sync(ctx, "")
		hear := func(when time.Duration) {
			at(phone, now.Add(when))
			phone.Store.Update(func(tx *sql.Tx) error { return mergeOwnReplyingTx(tx, seat, first, phone.now()) })
		}
		hear(74 * time.Second)
		sees(t, phone, chat, "Finch", "the phone, hearing of it again in time")
		hear(75 * time.Second)
		sees(t, phone, chat, "", "the phone, once Finch's has run out")
	}
}

// Versions before this read what they know of a marker, and theirs is read here.
func TestAMarkerWithReplyingStaysReadable(t *testing.T) {
	sealed := sealedMarks(map[string]marks{"": {Read: 12}, "Finch": {Read: 9, Seen: 11, Threads: map[string]int64{"ab": 10},
		Replying: []replyingMark{{AfterPos: 11, At: 1000}, {Thread: "ab", AfterPos: 10, At: 1000}}}})
	if want := `{"":12,"@":{"Finch":{"chat":11,"threads":{"ab":10},"replying":[{"after_pos":11,"at":1000},{"thread":"ab","after_pos":10,"at":1000}]}},"Finch":9}`; string(sealed) != want {
		t.Fatalf("the marker is\n%s, want\n%s", sealed, want)
	}
	// As the version before this one has it.
	var raw map[string]json.RawMessage
	var older map[string]struct {
		Seen    int64            `json:"chat,omitempty"`
		Threads map[string]int64 `json:"threads,omitempty"`
	}
	if err := json.Unmarshal(sealed, &raw); err != nil {
		t.Fatal(err)
	}
	if err := json.Unmarshal(raw[marksKey], &older); err != nil || older["Finch"].Seen != 11 || older["Finch"].Threads["ab"] != 10 {
		t.Fatalf("an older version reads %+v, %v", older, err)
	}
	for _, old := range []string{`{"":12,"Finch":9}`, `{"":12,"Finch":9,"@":{"Finch":{"chat":11}}}`, `{"":12,"Finch":9,"@":{"Finch":{"replying":"soon","chat":11}}}`} {
		if m := openedMarks([]byte(old)); m[""].Read != 12 || m["Finch"].Read != 9 || len(m["Finch"].Replying) != 0 {
			t.Errorf("%s reads as %+v", old, m)
		}
	}
}

// waiting is how many of what c sees replying is still waiting to be sent.
func waiting(c *Client, chat string) (n int) {
	for _, m := range must(c.Chat(chat)).Members {
		for _, r := range m.Replying {
			if r.Pending {
				n++
			}
		}
	}
	return
}

// A message written before the sign is not the reply, also when both had to
// wait and it only gets its position later. One written after it is.
func TestReplyingBehindAMessageThatWaits(t *testing.T) {
	for _, mode := range []string{"online", "outage", "local"} {
		for _, gap := range []time.Duration{0, time.Second} {
			for _, inThread := range []bool{false, true} {
				p, robin, sam, chat := kart(t)
				first := must(robin.Send(ctx, chat, "", "Any laps left?", ""))
				sam.Sync(ctx, chat)
				reply, want := "", "Finch"
				if inThread {
					reply, want = first.ID, "Finch:"+first.ID
				}
				now := time.Now()
				at(sam, now)
				at(robin, now.Add(2*time.Second))
				p.down.Store(mode == "outage")
				sam.Local = mode == "local"
				must(sam.Send(ctx, chat, "Finch", "Still looking", reply))
				at(sam, now.Add(gap))
				must(sam.Replying(ctx, chat, "Finch", reply))
				sees(t, sam, chat, want, mode+", before syncing")
				if n := waiting(sam, chat); (n == 1) != (mode != "online") {
					t.Fatalf("%s: %d waiting", mode, n)
				}
				p.down.Store(false)
				sam.Local = false
				if sam.Sync(ctx, chat) || robin.Sync(ctx, chat) {
					t.Fatal("offline")
				}
				sees(t, sam, chat, want, mode+", Finch's computer")
				sees(t, robin, chat, want, mode+", Robin")
				if waiting(sam, chat) != 0 {
					t.Fatalf("%s: still waiting once sent", mode)
				}
				must(sam.Send(ctx, chat, "Finch", "Two left", reply))
				robin.Sync(ctx, chat)
				sees(t, sam, chat, "", mode+", Finch's computer after the reply")
				sees(t, robin, chat, "", mode+", Robin after the reply")
			}
		}
	}
}

// With the reply waiting too, nothing shows once all of it has gone.
func TestReplyingBetweenTwoMessagesThatWait(t *testing.T) {
	_, robin, sam, chat := kart(t)
	at(sam, time.Now())
	sam.Local = true
	must(sam.Send(ctx, chat, "Finch", "Still looking", ""))
	must(sam.Replying(ctx, chat, "Finch", ""))
	must(sam.Send(ctx, chat, "Finch", "Two left", ""))
	sees(t, sam, chat, "", "with the reply waiting")
	sam.Local = false
	sam.Sync(ctx, chat)
	robin.Sync(ctx, chat)
	sees(t, sam, chat, "", "Finch's computer")
	sees(t, robin, chat, "", "Robin")
}

// Files hold a message up while words go ahead of it, so it can arrive after
// the sign, and even after the reply.
func TestReplyingBehindAMessageWithFiles(t *testing.T) {
	for _, answered := range []bool{false, true} {
		_, robin, sam, chat := kart(t)
		path := filepath.Join(t.TempDir(), "laps.csv")
		if err := os.WriteFile(path, []byte("1,2,3"), 0600); err != nil {
			t.Fatal(err)
		}
		sam.Local = true
		file := must(sam.SendFiles(ctx, chat, "Finch", "The laps so far", "", []string{path}))
		must(sam.Replying(ctx, chat, "Finch", ""))
		want := "Finch"
		if answered {
			must(sam.Send(ctx, chat, "Finch", "Two left", ""))
			want = ""
		}
		sam.Local = false
		// Words and the marker first, as a listener does.
		if err := sam.syncChat(ctx, chat, -1); err != nil {
			t.Fatal(err)
		}
		robin.Sync(ctx, chat)
		sees(t, robin, chat, want, "before the file")
		sam.Sync(ctx, chat)
		robin.Sync(ctx, chat)
		if must(sam.message(chat, file.ID)).Pending {
			t.Fatal("the file did not go")
		}
		sees(t, sam, chat, want, "after the file, Finch's computer")
		sees(t, robin, chat, want, "after the file, Robin")
	}
}

// Two signs can fall in one millisecond, with a message between them. The
// later one holds. Hearing the same marker again, or an earlier one, changes
// nothing.
func TestReplyingTwiceInOneMoment(t *testing.T) {
	_, robin, sam, chat := kart(t)
	now := time.Now()
	at(sam, now)
	at(robin, now)
	must(sam.Replying(ctx, chat, "Finch", ""))
	robin.Sync(ctx, chat)
	must(sam.Send(ctx, chat, "Finch", "First answer", ""))
	must(sam.Replying(ctx, chat, "Finch", ""))
	at(robin, now.Add(10*time.Second))
	robin.Sync(ctx, chat)
	sees(t, robin, chat, "Finch", "the second")

	row := func() (s string) {
		robin.Store.View(func(tx *sql.Tx) error {
			return tx.QueryRow(`SELECT json_array(after_pos, at, got) FROM replying WHERE chat=?`, chat).Scan(&s)
		})
		return
	}
	was, seat := row(), must(sam.Store.Chat(chat)).Seat
	x := sealedMarker(t, sam, chat)["Finch"].Replying[0]
	if want := string(must(json.Marshal([]int64{x.AfterPos, x.At, now.UnixMilli()}))); was != want {
		t.Fatalf("kept %s, want %s: it lasts from when the first was heard", was, want)
	}
	for _, after := range []int64{x.AfterPos, 0} {
		x.AfterPos = after
		robin.Store.Update(func(tx *sql.Tx) error {
			return hearReplying(tx, chat, seat, map[string]marks{"Finch": {Replying: []replyingMark{x}}}, now.Add(time.Minute).UnixMilli())
		})
		if row() != was {
			t.Fatalf("hearing after_pos %d again changed %s to %s", after, was, row())
		}
	}
	at(robin, now.Add(75*time.Second))
	sees(t, robin, chat, "", "when the first runs out")
}

// An app beside a listener is told when a sign that waited has gone.
func TestAListenerSendsReplyingThatWaits(t *testing.T) {
	p, robin, sam, chat := kart(t)
	lctx, stop := context.WithTimeout(ctx, 10*time.Second)
	defer stop()
	online, gone, over := make(chan bool, 1), make(chan bool, 1), make(chan error, 1)
	go func() {
		over <- p.process(p.dirs[sam], "").Listen(lctx, ListenOptions{}, func(e Event) error {
			if e.Type == "connection" && *e.Online {
				online <- true
			}
			if e.Type == "changed" {
				for _, m := range e.View.Members {
					if len(m.Replying) == 1 && !m.Replying[0].Pending {
						select {
						case gone <- true:
						default:
						}
					}
				}
			}
			return nil
		})
	}()
	<-online
	sam.Local = true
	must(sam.Send(ctx, chat, "Finch", "Still looking", ""))
	must(sam.Replying(ctx, chat, "Finch", ""))
	select {
	case <-gone:
	case <-lctx.Done():
		t.Fatal("the app is never told that it went")
	}
	// The marker may go a second time, past the message that waited.
	for range 100 {
		if robin.Sync(ctx, chat); coming(robin, chat) == "Finch" {
			break
		}
		time.Sleep(20 * time.Millisecond)
	}
	sees(t, robin, chat, "Finch", "Robin")
	stop()
	if err := <-over; err != nil {
		t.Fatal(err)
	}
}
