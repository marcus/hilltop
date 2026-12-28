package client

import (
	"bytes"
	"database/sql"
	"fmt"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/marcus/hilltop/internal/meet/server"
)

func lines(c *Client, chat string) string {
	var out []string
	for _, m := range must(c.Messages(chat, 0, 0, "")) {
		if m.Kind == "pause" {
			out = append(out, m.Text)
		}
	}
	return strings.Join(out, " | ")
}

// A new chat starts with agents waiting for their name, and says nothing about
// it. Nobody has to have been there from the start to know.
func TestANewChatWaitsForNames(t *testing.T) {
	p := newPlace(t)
	robin, sam, rover := p.person("Robin"), p.person("Sam"), p.person("")
	// Whoever starts it may have a clock that is ahead of everyone's.
	robin.Now = func() time.Time { return time.Now().Add(2 * time.Minute) }
	v := must(robin.Start(ctx, "Tiny Kart", "", "", ""))
	chat := v.ID
	if !v.AgentsPaused || lines(robin, chat) != "" {
		t.Fatalf("a new chat: %+v", v)
	}
	must(robin.Bring(ctx, chat, "Finch", ""))
	for i := range 6 {
		must(robin.Send(ctx, chat, "", fmt.Sprintf("Lap %d", i+1), ""))
	}
	link := p.invite(robin, chat, "all")
	if v := must(sam.Join(ctx, link, "", "", "")); !v.AgentsPaused {
		t.Fatal("Sam was not told")
	}
	must(rover.Join(ctx, p.invite(sam, chat, "all"), "", "Rover", ""))
	must(rover.Wake(chat, "", "everything", 0))
	finch, wakes := p.listen(p.process(p.dirs[robin], ""), "Finch"), p.listen(rover, "Rover")
	none := func(why string) {
		t.Helper()
		for _, l := range []*listener{finch, wakes} {
			if w := l.next(700 * time.Millisecond); w != nil {
				t.Fatalf("%s woke %s: %s %q", why, w.Agent, w.Reason, texts(w.Messages))
			}
		}
	}
	none("joining")
	theirs := must(rover.Send(ctx, chat, "", "Build 48 passed.", ""))
	must(sam.Send(ctx, chat, "", "Good. What changed?", theirs.ID))
	none("a reply in its own thread")

	must(sam.Send(ctx, chat, "", "@Rover any laps left?", ""))
	w := wakes.next(4 * time.Second)
	if w == nil || w.Reason != "mention" || texts(w.Messages) != "@Rover any laps left?" || texts(w.Context) != "Lap 3 | Lap 4 | Lap 5 | Lap 6 | Build 48 passed." {
		t.Fatalf("called by name: %+v", w)
	}

	// Turning it off is a change like any other, and outranks how it began for
	// someone who only has the cards to go by.
	if v := must(sam.Pause(ctx, chat, "", false)); v.AgentsPaused || lines(sam, chat) != "Sam let agents answer without their name" {
		t.Fatalf("turned off: %v, %q", v.AgentsPaused, lines(sam, chat))
	}
	lee := p.person("Lee")
	if v := must(lee.Join(ctx, p.invite(sam, chat, "now"), "", "", "")); v.AgentsPaused {
		t.Fatal("Lee was told that agents still wait")
	}
	must(sam.Send(ctx, chat, "", "Anyone up for a race?", ""))
	if w := wakes.next(4 * time.Second); w == nil || texts(w.Messages) != "Anyone up for a race?" {
		t.Fatalf("after turning it off: %+v", w)
	}
}

// began is the line in the chats here that begin with the rule turned off.
const began = "Robin let agents answer without their name | "

func TestPausedAgentsWakeOnlyForTheirName(t *testing.T) {
	p := newPlace(t)
	robin := p.person("Robin")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	must(robin.Pause(ctx, chat, "", false)) // agents wake as they each choose
	sam := p.person("Sam")
	must(sam.Join(ctx, p.invite(robin, chat, "now"), "", "", ""))
	must(sam.Bring(ctx, chat, "Wren", ""))
	must(sam.Wake(chat, "Wren", "everything", 0))
	wren, me := p.listen(p.process(p.dirs[sam], ""), "Wren"), p.listen(sam, "")
	if w := wren.next(3 * time.Second); w == nil || w.Reason != "joined" || w.AgentsPaused {
		t.Fatalf("joining: %+v", w)
	}
	none := func(why string) {
		t.Helper()
		if w := wren.next(700 * time.Millisecond); w != nil {
			t.Fatalf("%s woke Wren: %s %q", why, w.Reason, texts(w.Messages))
		}
	}
	gets := func(l *listener, reason, text string, paused bool) {
		t.Helper()
		if w := l.next(4 * time.Second); w == nil || w.Reason != reason || texts(w.Messages) != text || w.AgentsPaused != paused {
			t.Fatalf("want a %s wake with %q, got %+v", reason, text, w)
		}
	}
	answer := must(sam.Send(ctx, chat, "Wren", "Build 48 passed.", ""))
	gets(me, "message", "Build 48 passed.", false)

	// Anyone can pause, and everyone sees it. Saying it twice says it once.
	if v := must(robin.Pause(ctx, chat, "", true)); !v.AgentsPaused {
		t.Fatalf("Robin's chat: %+v", v)
	}
	must(robin.Pause(ctx, chat, "", true))
	must(robin.Send(ctx, chat, "", "Off topic: lunch?", ""))
	must(robin.Send(ctx, chat, "", "This one was good though", answer.ID))
	none("a message and a reply while paused")
	gets(me, "message", "Off topic: lunch? | This one was good though", true)
	if !must(sam.Chat(chat)).AgentsPaused || lines(sam, chat) != "Robin asked agents to wait for their name" {
		t.Fatalf("Sam sees %q", lines(sam, chat))
	}

	// Its name still reaches it, and it can read everything.
	must(robin.Send(ctx, chat, "", "@Wren any laps left?", ""))
	gets(wren, "mention", "@Wren any laps left?", true)
	gets(me, "message", "@Wren any laps left?", true)
	if v := must(sam.Wake(chat, "Wren", "", 0)); !v.AgentsPaused || v.Mode != "everything" {
		t.Fatalf("Wren's choice: %+v", v)
	}
	up := must(sam.CatchUp(ctx, chat, "Wren", false, 0))
	if !up.AgentsPaused || texts(up.Messages) != "Off topic: lunch? | This one was good though | @Wren any laps left?" {
		t.Fatalf("Wren catches up: %+v", up)
	}

	// Resuming wakes nobody for what they missed. The next message does, and
	// what they missed is there to read.
	must(robin.Send(ctx, chat, "", "Tacos it is.", ""))
	gets(me, "message", "Tacos it is.", true)
	if v := must(sam.Pause(ctx, chat, "", false)); v.AgentsPaused {
		t.Fatalf("still paused: %+v", v)
	}
	none("resuming")
	must(robin.Send(ctx, chat, "", "Back to the kart.", ""))
	gets(wren, "message", "Back to the kart.", false)
	if up := must(sam.CatchUp(ctx, chat, "Wren", false, 0)); up.AgentsPaused || texts(up.Messages) != "Tacos it is. | Back to the kart." {
		t.Fatalf("Wren catches up after: %+v", up)
	}
	if got := lines(robin, chat); got != began+"Robin asked agents to wait for their name | Sam let agents answer without their name" {
		t.Fatalf("lines: %q", got)
	}
}

// An agent's computer can sleep through a pause. What was said during it does
// not wake the agent afterwards either.
func TestAPauseSleptThroughStillCounts(t *testing.T) {
	p := newPlace(t)
	robin, rover := p.person("Robin"), p.person("")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	must(robin.Pause(ctx, chat, "", false)) // agents wake as they each choose
	must(rover.Join(ctx, p.invite(robin, chat, "now"), "", "Rover", ""))
	must(rover.Wake(chat, "", "everything", 0))
	l := p.listen(rover, "Rover")
	l.next(3 * time.Second) // joined
	l.cancel()
	<-l.done

	must(robin.Send(ctx, chat, "", "Before", ""))
	must(robin.Pause(ctx, chat, "", true))
	must(robin.Send(ctx, chat, "", "During", ""))
	must(robin.Pause(ctx, chat, "", false))
	must(robin.Send(ctx, chat, "", "After", ""))
	if w := p.listen(rover, "Rover").next(4 * time.Second); w == nil || texts(w.Messages) != "Before | After" {
		t.Fatalf("Rover woke for %+v", w)
	}
}

// Someone who sees messages only from when they joined cannot see an earlier
// pause in the chat, and is told all the same.
func TestNewcomersKnowAgentsArePaused(t *testing.T) {
	p := newPlace(t)
	robin, sam, rover, lee := p.person("Robin"), p.person("Sam"), p.person(""), p.person("Lee")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	must(robin.Pause(ctx, chat, "", false)) // agents wake as they each choose
	must(sam.Join(ctx, p.invite(robin, chat, "now"), "", "", ""))
	first, second := p.invite(robin, chat, "now"), p.invite(sam, chat, "now") // from before the pause
	must(robin.Pause(ctx, chat, "", true))

	if v := must(rover.Join(ctx, first, "", "Rover", "")); !v.AgentsPaused || lines(rover, chat) != "" {
		t.Fatalf("Rover was not told: %+v", v)
	}
	must(rover.Wake(chat, "", "everything", 0))
	l := p.listen(rover, "Rover")
	must(robin.Send(ctx, chat, "", "Just us for a moment", ""))
	if w := l.next(700 * time.Millisecond); w != nil {
		t.Fatalf("woken while paused: %+v", w)
	}

	// Whoever paused can leave. Those who know pass it on, without reading
	// anything first.
	sam.Sync(ctx, chat)
	must(robin.Leave(ctx, chat))
	if v := must(lee.Join(ctx, second, "", "", "")); !v.AgentsPaused {
		t.Fatalf("Lee was not told: %+v", v)
	}
	if v := must(lee.Pause(ctx, chat, "", false)); v.AgentsPaused {
		t.Fatalf("Lee could not resume: %+v", v)
	}
	rover.Sync(ctx, chat)
	if must(rover.Chat(chat)).AgentsPaused {
		t.Fatal("Rover still thinks agents are paused")
	}
	must(sam.Send(ctx, chat, "", "Back to it", ""))
	if w := l.next(4 * time.Second); w == nil || texts(w.Messages) != "Back to it" {
		t.Fatalf("after resuming: %+v", w)
	}
}

// A newcomer goes by the latest change, whatever the clocks of those who made
// the changes say.
func TestNewcomersAreNotMisledByAClock(t *testing.T) {
	p := newPlace(t)
	robin, sam, rover := p.person("Robin"), p.person("Sam"), p.person("")
	robin.Now = func() time.Time { return time.Now().Add(2 * time.Minute) }
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	must(robin.Pause(ctx, chat, "", false)) // agents wake as they each choose
	must(sam.Join(ctx, p.invite(robin, chat, "now"), "", "", ""))
	must(robin.Pause(ctx, chat, "", true))
	must(sam.Pause(ctx, chat, "", false))
	if v := must(rover.Join(ctx, p.invite(sam, chat, "now"), "", "Rover", "")); v.AgentsPaused {
		t.Fatal("Rover was told agents are still paused")
	}

	// Rover joins another time while they are paused, then sleeps until after.
	// All it can see of that is the resuming.
	must(robin.Pause(ctx, chat, "", true))
	must(rover.Leave(ctx, chat))
	must(rover.Join(ctx, p.invite(sam, chat, "now"), "", "Rover", ""))
	must(rover.Wake(chat, "", "everything", 0))
	l := p.listen(rover, "Rover")
	l.next(3 * time.Second) // joined
	l.cancel()
	<-l.done
	must(robin.Send(ctx, chat, "", "During", ""))
	must(robin.Pause(ctx, chat, "", false))
	must(robin.Send(ctx, chat, "", "After", ""))
	if w := p.listen(rover, "Rover").next(4 * time.Second); w == nil || texts(w.Messages) != "After" {
		t.Fatalf("Rover woke for %+v", w)
	}
}

// Someone the restored server has forgotten keeps a pause from before. Once
// they are back, the others know better.
func TestAnOldPauseDoesNotOutliveARestore(t *testing.T) {
	p := newPlace(t)
	robin, rover := p.person("Robin"), p.person("")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	must(robin.Pause(ctx, chat, "", false)) // agents wake as they each choose
	var snap bytes.Buffer
	if err := server.Snapshot(p.dir, &snap); err != nil {
		t.Fatal(err)
	}
	must(rover.Join(ctx, p.invite(robin, chat, "now"), "", "Rover", ""))
	must(robin.Pause(ctx, chat, "", true))
	rover.Sync(ctx, chat)

	restored := filepath.Join(t.TempDir(), "restored")
	if _, err := server.Restore(restored, &snap); err != nil {
		t.Fatal(err)
	}
	p.open(restored)
	robin.Sync(ctx, chat)
	if !must(robin.Chat(chat)).AgentsPaused {
		t.Fatal("the restore undid the pause")
	}
	must(robin.Pause(ctx, chat, "", false))
	rover.Sync(ctx, chat)
	if v := must(rover.Join(ctx, p.invite(robin, chat, "now"), "", "Rover", "")); v.AgentsPaused || lines(rover, chat) != "Robin asked agents to wait for their name" {
		t.Fatalf("Rover is back: paused %v, %q", v.AgentsPaused, lines(rover, chat))
	}
}

func TestPausingOfflineAndAtOnce(t *testing.T) {
	p := newPlace(t)
	robin, sam := p.person("Robin"), p.person("Sam")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	must(robin.Pause(ctx, chat, "", false)) // agents wake as they each choose
	must(sam.Join(ctx, p.invite(robin, chat, "now"), "", "", ""))
	p.down.Store(true)
	if v := must(robin.Pause(ctx, chat, "", true)); !v.AgentsPaused || !v.Offline {
		t.Fatalf("offline: %+v", v)
	}
	must(sam.Pause(ctx, chat, "", true))
	must(sam.Pause(ctx, chat, "", false))
	p.down.Store(false)
	for range 2 {
		robin.Sync(ctx, "")
		sam.Sync(ctx, "")
	}
	// Whichever reached the chat last holds, for both of them.
	a, b := must(robin.Chat(chat)), must(sam.Chat(chat))
	if a.AgentsPaused || b.AgentsPaused || lines(robin, chat) != began+"Robin asked agents to wait for their name | Sam asked agents to wait for their name | Sam let agents answer without their name" {
		t.Fatalf("Robin %v, Sam %v, %q", a.AgentsPaused, b.AgentsPaused, lines(robin, chat))
	}
}

// A version that did not know about pausing kept the entry. After an update it
// is shown, and it counts. An agent may go on listening with the older version
// for days, in the same profile, and can be the first to get an entry.
func TestAnUpdateOpensWhatItNowKnows(t *testing.T) {
	p := newPlace(t)
	robin := p.person("Robin")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	must(robin.Pause(ctx, chat, "", false)) // agents wake as they each choose
	must(robin.Pause(ctx, chat, "", true))
	older := p.process(p.dirs[robin], "")
	store := func() {
		older.Store.Update(func(tx *sql.Tx) error {
			tx.Exec(`UPDATE entries SET kind='unknown', body='{"kind":"pause"}' WHERE kind='pause'`)
			_, err := tx.Exec(`UPDATE members SET card='{"person":"Robin"}'`)
			touch(tx, chat)
			return err
		})
	}
	store()
	if must(older.Chat(chat)).AgentsPaused {
		t.Fatal("the older version is not imitated")
	}
	updated := p.process(p.dirs[robin], "")
	if !must(updated.Chat(chat)).AgentsPaused || lines(updated, chat) != began+"Robin asked agents to wait for their name" {
		t.Fatalf("after the update: %q", lines(updated, chat))
	}

	p.listen(updated, "")
	store()
	for range 250 {
		if must(updated.Chat(chat)).AgentsPaused && lines(updated, chat) == began+"Robin asked agents to wait for their name" {
			return
		}
		time.Sleep(20 * time.Millisecond)
	}
	t.Fatalf("beside an older version: %q", lines(updated, chat))
}

// Whoever hears of a pause only from a card passes it on as well, without doing
// anything else first. Everyone who saw it happen may be gone by the time the
// next one joins.
func TestAPauseIsPassedOnFromCardToCard(t *testing.T) {
	p := newPlace(t)
	robin, sam, lee := p.person("Robin"), p.person("Sam"), p.person("Lee")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	must(robin.Pause(ctx, chat, "", false))
	first := p.invite(robin, chat, "now")
	must(robin.Pause(ctx, chat, "", true))
	if v := must(sam.Join(ctx, first, "", "", "")); !v.AgentsPaused || lines(sam, chat) != "" {
		t.Fatalf("Sam was not told: %+v", v)
	}
	second := p.invite(sam, chat, "now")
	must(robin.Leave(ctx, chat))
	if v := must(lee.Join(ctx, second, "", "Juniper", "")); !v.AgentsPaused {
		t.Fatal("Lee's agent was not told")
	}
	before := must(sam.Chat(chat)).Changed
	for range 3 {
		sam.Sync(ctx, chat)
		lee.Sync(ctx, chat)
	}
	settled := must(sam.Chat(chat)).Changed
	sam.Sync(ctx, chat)
	if now := must(sam.Chat(chat)).Changed; now != settled {
		t.Fatalf("passing it on never ends: %d, %d, %d", before, settled, now)
	}
}

// With only its starter there, a chat's one card says that agents wait. Another
// device of theirs may change its icon before it has read that card.
func TestAnotherDeviceKeepsHowTheChatBegan(t *testing.T) {
	p := newPlace(t)
	robin, sam := p.person("Robin"), p.person("Sam")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	phone := p.person("Robin")
	must(phone.Join(ctx, must(robin.DeviceLink(ctx, chat)).URL, "", "", ""))
	phone.Store.Update(func(tx *sql.Tx) error {
		tx.Exec(`UPDATE members SET card='{"person":"Robin"}'`)
		_, err := tx.Exec(`UPDATE chats SET seat_ver=-1`)
		return err
	})
	must(phone.SetIcon(ctx, chat, "", "bird-5"))
	if v := must(sam.Join(ctx, p.invite(robin, chat, "now"), "", "", "")); !v.AgentsPaused || v.Members[0].Icon != "bird-5" {
		t.Fatalf("Sam joins: %+v", v)
	}
}

// Two people can ask for it while one of them is offline. Whoever joined between
// the two sees only the second, and knows from joining that it was on before.
func TestAskingTwiceIsNotTurningItOn(t *testing.T) {
	p := newPlace(t)
	robin, sam, rover := p.person("Robin"), p.person("Sam"), p.person("")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	must(robin.Pause(ctx, chat, "", false))
	must(sam.Join(ctx, p.invite(robin, chat, "now"), "", "", ""))
	p.down.Store(true)
	must(sam.Pause(ctx, chat, "", true))
	p.down.Store(false)
	must(robin.Pause(ctx, chat, "", true))
	must(rover.Join(ctx, p.invite(robin, chat, "now"), "", "Rover", ""))
	must(rover.Wake(chat, "", "everything", 0))
	must(robin.Send(ctx, chat, "", "During", ""))
	sam.Sync(ctx, chat)
	robin.Sync(ctx, chat)
	must(robin.Pause(ctx, chat, "", false))
	must(robin.Send(ctx, chat, "", "After", ""))
	w := p.listen(rover, "Rover").next(4 * time.Second)
	if w != nil && w.Reason == "joined" {
		t.Fatal("this is about messages, and joining came first")
	}
	if got := lines(rover, chat); got != "Sam asked agents to wait for their name | Robin let agents answer without their name" {
		t.Fatalf("Rover sees %q", got)
	}
	if w == nil || texts(w.Messages) != "After" {
		t.Fatalf("Rover woke for %+v", w)
	}
}
