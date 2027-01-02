package client

import (
	"bytes"
	"context"
	"database/sql"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/marcus/hilltop/internal/meet/proto"
	"github.com/marcus/hilltop/internal/meet/server"
)

// reacted is what one member sees on a message, as "👍 Robin,Finch*". A star
// says that they are one of them.
func reacted(c *Client, chat, as, id string) string {
	var out []string
	for _, r := range must(c.messageAs(chat, as, id)).Reactions {
		var names []string
		for _, a := range r.By {
			names = append(names, a.Name)
		}
		s := r.Emoji + " " + strings.Join(names, ",")
		if r.Mine {
			s += "*"
		}
		out = append(out, s)
	}
	return strings.Join(out, " | ")
}

func shows(t *testing.T, c *Client, chat, as, id, want, why string) {
	t.Helper()
	if got := reacted(c, chat, as, id); got != want {
		t.Fatalf("%s: %q, want %q", why, got, want)
	}
}

// reacts is how many reactions the server holds, as a member can read them.
func (p *place) reacts(c *Client, chat string) (n int) {
	ch := must(c.Store.Chat(chat))
	for _, e := range p.serverLog(c, chat) {
		if e.Kind == proto.Post {
			if b, _ := openBody(ch, e); b.Kind == "react" {
				n++
			}
		}
	}
	return
}

func TestReactionsReachEveryone(t *testing.T) {
	p, robin, sam, chat := kart(t)
	m := must(robin.Send(ctx, chat, "", "The track editor is in.", ""))
	got := must(sam.React(ctx, chat, "", m.ID, "👍", false))
	if got.ID != m.ID || got.ReactionsPending || len(got.Reactions) != 1 || !got.Reactions[0].Mine {
		t.Fatalf("the answer: %+v", got)
	}
	robin.Sync(ctx, chat)
	shows(t, robin, chat, "", m.ID, "👍 Sam", "Robin")

	// Sam and Sam's agent are two members at one seat.
	must(sam.React(ctx, chat, "finch", m.ID[:8], "👍", false))
	must(robin.React(ctx, chat, "", m.ID, "🎉", false))
	must(sam.React(ctx, chat, "", m.ID, "❤️", false))
	sam.Sync(ctx, chat)
	robin.Sync(ctx, chat)
	shows(t, robin, chat, "", m.ID, "👍 Sam,Finch | 🎉 Robin* | ❤️ Sam", "Robin, all of them")
	shows(t, sam, chat, "", m.ID, "👍 Sam,Finch* | 🎉 Robin | ❤️ Sam*", "Sam")
	shows(t, sam, chat, "Finch", m.ID, "👍 Sam,Finch* | 🎉 Robin | ❤️ Sam", "Finch")
	if ms := must(sam.MessagesAs(chat, "Finch", 0, 0, "")); len(ms[len(ms)-1].Reactions) != 3 || ms[len(ms)-1].Reactions[2].Mine {
		t.Fatalf("messages as Finch: %+v", ms[len(ms)-1].Reactions)
	}
	b := string(must(json.Marshal(must(robin.message(chat, m.ID)).Reactions[1])))
	if seat := must(robin.Store.Chat(chat)).Seat; b != `{"emoji":"🎉","by":[{"seat":"`+seat+`","name":"Robin","label":"Robin","mine":true}],"mine":true}` {
		t.Fatalf("the JSON: %s", b)
	}

	// Saying what is already so posts nothing, whichever way.
	n := p.reacts(robin, chat)
	if n != 4 {
		t.Fatalf("%d entries for 4 reactions", n)
	}
	must(sam.React(ctx, chat, "", m.ID, "👍", false))
	must(sam.React(ctx, chat, "", m.ID, "🚀", true))
	must(robin.React(ctx, chat, "", m.ID, "👍", true)) // others have it, Robin doesn't
	if is := p.reacts(robin, chat); is != n {
		t.Fatalf("%d entries became %d", n, is)
	}

	// Taking one off leaves the rest. The last one takes the emoji with it, and
	// put on again it comes last.
	must(sam.React(ctx, chat, "", m.ID, "👍", true))
	must(robin.React(ctx, chat, "", m.ID, "🎉", true))
	must(robin.React(ctx, chat, "", m.ID, "🎉", false))
	robin.Sync(ctx, chat)
	shows(t, robin, chat, "", m.ID, "👍 Finch | ❤️ Sam | 🎉 Robin*", "after taking some off")
	for _, e := range []string{"👍", "❤️", "🎉"} {
		sam.React(ctx, chat, "", m.ID, e, true)
		sam.React(ctx, chat, "Finch", m.ID, e, true)
		must(robin.React(ctx, chat, "", m.ID, e, true))
	}
	if b := string(must(json.Marshal(must(robin.message(chat, m.ID))))); strings.Contains(b, "reactions") {
		t.Fatalf("none are left, and the JSON says %s", b)
	}
}

func TestTooManyReactions(t *testing.T) {
	p, robin, sam, chat := kart(t)
	m := must(robin.Send(ctx, chat, "", "Pick a map", ""))
	for i := range maxReactions {
		must(robin.React(ctx, chat, "", m.ID, string(rune('🍇'+i)), false))
	}
	if _, err := robin.React(ctx, chat, "", m.ID, "👍", false); code(err) != "too_many_reactions" || !strings.Contains(err.Error(), "20") {
		t.Fatalf("one more: %v", err)
	}
	if n := p.reacts(robin, chat); n != maxReactions {
		t.Fatalf("%d were posted", n)
	}
	// One they have is no more, others have their own, and taking one off makes room.
	must(robin.React(ctx, chat, "", m.ID, "🍇", false))
	must(sam.React(ctx, chat, "", m.ID, "👍", false))
	must(robin.React(ctx, chat, "", m.ID, "🍇", true))
	must(robin.React(ctx, chat, "", m.ID, "👍", false))
}

// Keyboards and command lines write one emoji with or without U+FE0F. It is one
// reaction, whoever wrote it which way, and shows in color if anyone's asked to.
func TestAnEmojiWrittenTwoWays(t *testing.T) {
	p, robin, sam, chat := kart(t)
	for _, x := range []struct{ what, bare, full string }{
		{"heart", "\u2764", "\u2764\ufe0f"},
		{"sun", "\u2600", "\u2600\ufe0f"},
		{"victory hand", "\u270c", "\u270c\ufe0f"},
		{"keycap, in the middle", "1\u20e3", "1\ufe0f\u20e3"},
		{"heart on fire, inside", "\u2764\u200d\U0001f525", "\u2764\ufe0f\u200d\U0001f525"},
		{"pirate flag, at the end", "\U0001f3f4\u200d\u2620", "\U0001f3f4\u200d\u2620\ufe0f"},
	} {
		if !oneEmoji(x.bare) || !oneEmoji(x.full) {
			t.Fatalf("%s: a form is refused", x.what)
		}
		for _, first := range []string{x.bare, x.full} {
			second := map[string]string{x.bare: x.full, x.full: x.bare}[first]
			m := must(robin.Send(ctx, chat, "", x.what, ""))
			see := func(want, why string) {
				t.Helper()
				for _, c := range []*Client{robin, sam} {
					c.Sync(ctx, chat)
					if got := strings.ReplaceAll(reacted(c, chat, "", m.ID), "*", ""); got != want {
						t.Fatalf("%s, %+q first, %s: %+q, want %+q", x.what, first, why, got, want)
					}
				}
			}
			n := p.reacts(robin, chat)
			must(robin.React(ctx, chat, "", m.ID, first, false))
			must(robin.React(ctx, chat, "", m.ID, second, false))
			if is := p.reacts(robin, chat); is != n+1 {
				t.Fatalf("%s: the other form posted %d entries", x.what, is-n-1)
			}
			see(first+" Robin", "one member")
			must(sam.React(ctx, chat, "", m.ID, second, false))
			see(x.full+" Robin,Sam", "two members")

			// Whoever wrote it in color takes it off with the form they didn't use.
			// It doesn't change how it shows to the other.
			color, form, other, left := robin, second, sam, "Sam"
			if first == x.bare {
				color, form, other, left = sam, first, robin, "Robin"
			}
			must(color.React(ctx, chat, "", m.ID, form, true))
			see(x.full+" "+left, "after the one in color took it off")
			must(sam.React(ctx, chat, "Finch", m.ID, x.bare, false))
			see(x.full+" "+left+",Finch", "after a bare one came later")
			must(sam.React(ctx, chat, "Finch", m.ID, x.full, true))
			must(other.React(ctx, chat, "", m.ID, x.full, true))
			see("", "after both took it off")
			must(sam.React(ctx, chat, "Finch", m.ID, x.bare, false))
			see(x.bare+" Finch", "put on again")
		}
	}

	// The forms of one emoji take one of the twenty places.
	m := must(robin.Send(ctx, chat, "", "Pick a map", ""))
	for i := range maxReactions - 1 {
		must(robin.React(ctx, chat, "", m.ID, string(rune('🍇'+i)), false))
	}
	must(robin.React(ctx, chat, "", m.ID, "\u2764", false))
	must(robin.React(ctx, chat, "", m.ID, "\u2764\ufe0f", false)) // the same one
	if _, err := robin.React(ctx, chat, "", m.ID, "👍", false); code(err) != "too_many_reactions" {
		t.Fatalf("one more: %v", err)
	}
	// Taking out the selector never makes one of two different emoji.
	for _, x := range [][2]string{{"1\ufe0f\u20e3", "2\ufe0f\u20e3"}, {"\u2764\ufe0f", "\u2764\ufe0f\u200d\U0001f525"}, {"👍", "👍🏽"}, {"🏴", "\U0001f3f4\u200d\u2620\ufe0f"}, {"🇳🇴", "🇸🇪"}} {
		if sameEmoji(x[0]) == sameEmoji(x[1]) {
			t.Errorf("%+q and %+q are taken for one", x[0], x[1])
		}
	}
}

func TestOneEmoji(t *testing.T) {
	for what, s := range map[string]string{
		"plain": "👍", "skin tone": "👍🏽", "family": "👨‍👩‍👧‍👦", "flag": "🇳🇴", "keycap": "1️⃣", "star keycap": "*️⃣", "keycap without a selector": "1⃣", "heart": "❤️", "heart as text": "❤",
		"flag of tags": "🏴󠁧󠁢󠁳󠁣󠁴󠁿", "pirate flag": "🏴‍☠️", "a couple, the longest": "👩🏻‍❤️‍💋‍👨🏼", "a job with a skin tone": "🧑🏿‍🚀", "exclamation marks": "‼️", "information": "ℹ️", "copyright": "©️", "one still to come": "\U0001fadd",
	} {
		if !oneEmoji(s) {
			t.Errorf("%s %q is refused", what, s)
		}
	}
	for what, s := range map[string]string{
		"nothing": "", "a space": " ", "a new line": "\n", "a letter": "a", "a letter with an accent": "e\u0301", "a word": "yes", "another script": "字", "a digit": "1", "a hash": "#", "a digit with a selector": "1\ufe0f",
		"two": "👍👍", "two different": "👍🎉", "a space after": "👍 ", "a letter after": "👍a", "text before": "+👍", "half a flag": "🇳", "half a flag with an accent": "🇳\u0301", "two flags": "🇳🇴🇸🇪", "a joiner alone": "\u200d", "a skin tone alone": "🏽",
		"punctuation": "!", "a smiley": ":)", "not text": "\xff", "a direction override": "\u202e", "one after an emoji": "👍\u202e", "far too long": "👍" + strings.Repeat("\u200d👍", 20),
	} {
		if oneEmoji(s) {
			t.Errorf("%s %q is taken", what, s)
		}
	}
}

// Nobody wakes, nothing is unread, and the chat stays where it was with what it
// last said. An app that is showing it has nothing to read on to.
func TestReactionsAreQuiet(t *testing.T) {
	p := pushPlace(t)
	robin, sam := p.person("Robin"), p.person("Sam")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	must(robin.Pause(ctx, chat, "", false)) // agents wake as they each choose
	must(sam.Join(ctx, p.invite(robin, chat, "all"), "", "", ""))
	must(robin.Bring(ctx, chat, "Juniper", ""))
	must(robin.RegisterPush(ctx, phoneToken, "production"))
	tag := tagOf(t, robin, chat)
	juniper, person := p.listen(p.process(p.dirs[robin], ""), "Juniper"), p.listen(p.process(p.dirs[robin], ""), "")
	if w := juniper.next(3 * time.Second); w == nil || w.Reason != "joined" {
		t.Fatalf("joining: %+v", w)
	}
	own := must(robin.Send(ctx, chat, "Juniper", "Two laps left", ""))
	first := must(robin.Send(ctx, chat, "", "@Juniper which map first?", ""))
	for _, l := range []*listener{juniper, person} {
		if l.next(4*time.Second) == nil {
			t.Fatal("a message does not wake at all")
		}
	}
	reply := must(robin.Send(ctx, chat, "Juniper", "Moss Hill", first.ID))
	for w := (*Wake)(nil); w == nil || !strings.Contains(texts(w.Messages), "Moss Hill"); {
		if w = person.next(10 * time.Second); w == nil {
			t.Fatal("Robin is not told of Juniper's answer")
		}
	}
	must(robin.CatchUp(ctx, chat, "", false, 0))
	must(robin.CatchUp(ctx, chat, "Juniper", false, 0))
	must(robin.MarkUnread(chat, ""))
	sam.Sync(ctx, chat)
	was, wasSam := must(robin.Chat(chat)), must(sam.Chat(chat))

	i := 0
	for mode := range wakeModes {
		must(robin.Wake(chat, "Juniper", mode, 0))
		must(robin.Wake(chat, "", mode, 0))
		// To its own message, to one that mentions it, and in a thread it is in.
		for _, m := range []*Message{own, first, reply} {
			if i == 0 {
				must(sam.MakeReaction(ctx, chat, "", m.ID, "fox laugh", p.file("fox.png", aPicture(128, 128))))
			} else {
				must(sam.React(ctx, chat, "", m.ID, string(rune('🍇'+i)), false))
			}
			i++
		}
		if w := juniper.next(700 * time.Millisecond); w != nil {
			t.Fatalf("%s: woke Juniper: %+v", mode, w)
		}
		if w := person.next(20 * time.Millisecond); w != nil {
			t.Fatalf("%s: notified Robin: %+v", mode, w)
		}
	}
	must(robin.Wake(chat, "", "everything", 0))
	if v := must(robin.PushWake(ctx, tag)); v.ShouldNotify || v.Wake != nil {
		t.Fatalf("a push from an older server: %+v", v)
	}
	if n := strings.Count(reacted(robin, chat, "", own.ID), "Sam"); n != len(wakeModes) {
		t.Fatalf("Robin sees %d of them", n)
	}
	same := func(why string, is, was *ChatView) {
		t.Helper()
		if is.Unread != was.Unread || is.UnreadThreads != was.UnreadThreads || is.LastAt != was.LastAt || is.Last.ID != was.Last.ID || is.Head != was.Head || is.MarkedUnread != was.MarkedUnread || is.Pending != 0 {
			t.Fatalf("%s: the chat was %+v and is %+v", why, was, is)
		}
	}
	is := must(robin.Chat(chat))
	same("Robin", is, was)
	if is.Changed == was.Changed {
		t.Fatal("no app would look again")
	}
	sam.Sync(ctx, chat)
	same("Sam, who reacted", must(sam.Chat(chat)), wasSam)
	if v := must(robin.Read(ctx, chat, "", is.Head)); !v.MarkedUnread {
		t.Fatal("an app reading on took the reminder away")
	}
	for _, as := range []string{"", "Juniper"} {
		if up := must(robin.CatchUp(ctx, chat, as, true, 0)); len(up.Messages) != 0 {
			t.Fatalf("%q catches up on %+v", as, up.Messages)
		}
	}
	for _, thread := range []string{"", first.ID} {
		for _, m := range must(robin.Messages(chat, 0, 0, thread)) {
			if m.Kind == "react" || m.Kind == "unknown" || m.Kind == "unverified" {
				t.Fatalf("listed: %+v", m)
			}
		}
	}
	if ts := must(robin.Threads(chat, "", 0)); len(ts) != 1 || ts[0].Replies.Count != 1 || ts[0].Replies.Unread != 0 {
		t.Fatalf("threads: %+v", ts)
	}

	// The next message is read and wakes as ever, and says what is on it.
	must(robin.Wake(chat, "Juniper", "everything", 0))
	next := must(sam.Send(ctx, chat, "", "Laps?", ""))
	must(sam.React(ctx, chat, "", next.ID, "🏁", false))
	if w := juniper.next(4 * time.Second); w == nil || texts(w.Messages) != "Laps?" {
		t.Fatalf("the next message: %+v", w)
	}
	robin.Sync(ctx, chat)
	if up := must(robin.CatchUp(ctx, chat, "Juniper", false, 0)); len(up.Messages) != 1 || len(up.Messages[0].Reactions) != 1 {
		t.Fatalf("Juniper catches up on %+v", up.Messages)
	}
	if v := must(robin.Chat(chat)); v.Unread != 1 || v.Head != next.Pos || v.Last.ID != next.ID || v.LastAt != next.At {
		t.Fatalf("after the next message: %+v", v)
	}
}

// A reaction to a chat's newest message does not carry it past another chat.
func TestReactionsLeaveTheListAlone(t *testing.T) {
	_, robin, sam, chat := kart(t)
	m := must(robin.Send(ctx, chat, "", "Older", ""))
	time.Sleep(2 * time.Millisecond)
	other := must(robin.Start(ctx, "Maps", "", "", "")).ID
	must(robin.Send(ctx, other, "", "Newer", ""))
	for _, local := range []bool{true, false} { // waiting to go, and gone
		robin.Local = local
		must(robin.React(ctx, chat, "", m.ID, map[bool]string{true: "👍", false: "🎉"}[local], false))
		if a, b := must(robin.Chat(chat)), must(robin.Chat(other)); a.LastAt >= b.LastAt || a.Last.Text != "Older" {
			t.Fatalf("local %v: %d is not before %d, last %q", local, a.LastAt, b.LastAt, a.Last.Text)
		}
	}
	sam.Sync(ctx, chat)
	if v := must(sam.Chat(chat)); v.LastAt != m.At || v.Last.ID != m.ID {
		t.Fatalf("for Sam: %+v", v)
	}
}

func TestReactingInAThread(t *testing.T) {
	_, robin, sam, chat := kart(t)
	must(robin.Pause(ctx, chat, "", false)) // agents wake as they each choose
	first := must(robin.Send(ctx, chat, "", "Which map first?", ""))
	reply := must(robin.Send(ctx, chat, "", "Moss Hill?", first.ID))
	must(sam.React(ctx, chat, "Finch", reply.ID, "👀", false))
	robin.Sync(ctx, chat)
	ms := must(robin.Messages(chat, 0, 0, first.ID))
	if len(ms) != 2 || len(ms[0].Reactions) != 0 || len(ms[1].Reactions) != 1 || ms[1].Reactions[0].By[0].Label != "Finch (Sam's agent)" {
		t.Fatalf("the thread: %+v", ms)
	}
	// Reacting is not taking part, so what a person writes there next is not for Finch.
	must(robin.Send(ctx, chat, "", "Or Tide Pool?", first.ID))
	sam.Sync(ctx, chat)
	now := map[string]time.Time{chat + " Finch": {}}
	joined, _, err := sam.wake(must(sam.Store.Chat(chat)), "Finch", 0, now)
	if err != nil || joined == nil || sam.commitWake(joined) != nil {
		t.Fatalf("joining: %+v, %v", joined, err)
	}
	if claim, pending, err := sam.wake(must(sam.Store.Chat(chat)), "Finch", 0, now); claim != nil || pending || err != nil {
		t.Fatalf("Finch wakes for a thread it only reacted in: %+v, %v", claim, err)
	}

	// Someone who joined later may not have a thread's first message. A reaction
	// to that is not put on the reply that stands in for it.
	p2, robin, sam, chat := kart(t)
	first = must(robin.Send(ctx, chat, "", "Before Lee", ""))
	lee := p2.person("Lee")
	must(lee.Join(ctx, p2.invite(robin, chat, "now"), "", "", ""))
	must(robin.Send(ctx, chat, "", "After", first.ID))
	if _, err := lee.React(ctx, chat, "", first.ID, "👍", false); code(err) != "no_message" {
		t.Fatalf("a message Lee cannot see: %v", err)
	}
	// What others put on it does Lee no harm.
	must(sam.React(ctx, chat, "", first.ID, "👍", false))
	lee.Sync(ctx, chat)
	if ms := must(lee.Messages(chat, 0, 0, "")); texts(ms) != "After" || len(ms[len(ms)-1].Reactions) != 0 {
		t.Fatalf("Lee sees %+v", ms)
	}
}

func TestReactingOffline(t *testing.T) {
	for _, mode := range []string{"outage", "local"} {
		p, robin, sam, chat := kart(t)
		m := must(robin.Send(ctx, chat, "", "Any laps left?", ""))
		must(sam.React(ctx, chat, "", m.ID, "🎉", false))
		p.down.Store(mode == "outage")
		sam.Local = mode == "local"
		at(sam, time.Now().Add(-time.Hour)) // a clock set back changes no order
		queued := must(sam.Send(ctx, chat, "", "Two left", ""))
		for _, id := range []string{m.ID, queued.ID} {
			got := must(sam.React(ctx, chat, "", id, "👍", false))
			if !got.ReactionsPending || !strings.Contains(reacted(sam, chat, "", id), "👍 Sam*") {
				t.Fatalf("%s: %+v", mode, got)
			}
			must(sam.React(ctx, chat, "", id, "👍", false)) // nothing more to queue
		}
		if got := must(sam.React(ctx, chat, "", m.ID, "🎉", true)); !got.ReactionsPending || reacted(sam, chat, "", m.ID) != "👍 Sam*" {
			t.Fatalf("%s: taking one off: %+v", mode, got.Reactions)
		}
		// On and off again while waiting ends as it was last said.
		must(sam.React(ctx, chat, "", m.ID, "🏁", false))
		must(sam.React(ctx, chat, "", m.ID, "🏁", true))
		p.down.Store(false)
		if v := must(sam.Chat(chat)); v.Pending != 5 {
			t.Fatalf("%s: %d waiting", mode, v.Pending)
		}
		robin.Sync(ctx, chat)
		shows(t, robin, chat, "", m.ID, "🎉 Sam", mode+", before it is sent")
		sam.Local = false
		if sam.Sync(ctx, chat) || robin.Sync(ctx, chat) {
			t.Fatal("offline")
		}
		for _, c := range []*Client{sam, robin} {
			mine := map[bool]string{true: "*"}[c == sam]
			shows(t, c, chat, "", m.ID, "👍 Sam"+mine, mode)
			shows(t, c, chat, "", queued.ID, "👍 Sam"+mine, mode+", the queued message")
		}
		if must(sam.message(chat, m.ID)).ReactionsPending || must(sam.Chat(chat)).Pending != 0 {
			t.Fatalf("%s: still waiting once sent", mode)
		}
	}
}

// Files hold a message up. A reaction to it waits too, so it never comes before
// what it is on, and goes with the message if that is taken back.
func TestAReactionWaitsForItsMessage(t *testing.T) {
	p, robin, sam, chat := kart(t)
	path := filepath.Join(t.TempDir(), "laps.csv")
	if err := os.WriteFile(path, []byte("1,2,3"), 0600); err != nil {
		t.Fatal(err)
	}
	send := func() *Message {
		t.Helper()
		sam.Local = true
		m := must(sam.SendFiles(ctx, chat, "", "The laps so far", "", []string{path}))
		must(sam.React(ctx, chat, "", m.ID, "👀", false))
		must(sam.Send(ctx, chat, "", "Words go ahead", ""))
		sam.Local = false
		if err := sam.syncChat(ctx, chat, -1); err != nil { // words first, as a listener does
			t.Fatal(err)
		}
		if must(sam.Chat(chat)).Pending != 1 {
			t.Fatalf("%d waiting, want only the file", must(sam.Chat(chat)).Pending)
		}
		return m
	}
	m := send()
	if n := p.reacts(sam, chat); n != 0 {
		t.Fatal("the reaction overtook its message")
	}
	sam.Sync(ctx, chat)
	robin.Sync(ctx, chat)
	shows(t, robin, chat, "", m.ID, "👀 Sam", "once both are there")
	if must(sam.message(chat, m.ID)).ReactionsPending {
		t.Fatal("still waiting once sent")
	}

	// It can't be sent, so neither can what is on it.
	m = send()
	os.RemoveAll(filepath.Join(sam.fileFolder(chat), sam.carried(chat, m.ID)[0].ref))
	sam.Sync(ctx, chat)
	if got := must(sam.message(chat, m.ID)); got.Failed == "" || !got.ReactionsPending || must(sam.Chat(chat)).Pending != 0 || p.reacts(sam, chat) != 1 {
		t.Fatalf("after failing: %+v, %d on the server", got, p.reacts(sam, chat))
	}
	if err := sam.TakeBack(ctx, chat, m.ID); err != nil {
		t.Fatal(err)
	}
	var left int
	sam.Store.View(func(tx *sql.Tx) error {
		return tx.QueryRow(`SELECT (SELECT COUNT(*) FROM outbox)+(SELECT COUNT(*) FROM entries WHERE pos IS NULL)`).Scan(&left)
	})
	if left != 0 || p.reacts(sam, chat) != 1 {
		t.Fatalf("%d things left of a message taken back", left)
	}
}

// posted keeps what a client posts to a chat's log.
type posted struct {
	mu     sync.Mutex
	bodies []string
}

func (p *posted) RoundTrip(r *http.Request) (*http.Response, error) {
	if r.Method == "POST" && strings.HasSuffix(r.URL.Path, "/log") {
		b, _ := io.ReadAll(r.Body)
		r.Body = io.NopCloser(bytes.NewReader(b))
		p.mu.Lock()
		p.bodies = append(p.bodies, string(b))
		p.mu.Unlock()
	}
	return http.DefaultTransport.RoundTrip(r)
}

func TestReactionsAskForNoPush(t *testing.T) {
	_, robin, _, chat := kart(t)
	sent := &posted{}
	robin.HTTP = &http.Client{Transport: sent}
	m := must(robin.Send(ctx, chat, "", "Laps?", ""))
	must(robin.React(ctx, chat, "", m.ID, "👍", false))
	must(robin.React(ctx, chat, "", m.ID, "👍", true))
	if len(sent.bodies) != 3 || strings.Contains(sent.bodies[0], "silent") || !strings.Contains(sent.bodies[1], `"silent":true`) || !strings.Contains(sent.bodies[2], `"silent":true`) {
		t.Fatalf("posted %q", sent.bodies)
	}
}

// An app that listens is told which message changed, also for what another
// process puts on one and when that has gone. It is no new message.
func TestAListenerHearsOfReactions(t *testing.T) {
	p, robin, sam, chat := kart(t)
	m := must(robin.Send(ctx, chat, "", "Laps?", ""))
	must(robin.Send(ctx, chat, "", "Anyone?", ""))
	sam.Sync(ctx, chat)
	lctx, stop := context.WithTimeout(ctx, 20*time.Second)
	defer stop()
	events, over := make(chan Event, 256), make(chan error, 1)
	go func() {
		over <- p.process(p.dirs[sam], "").Listen(lctx, ListenOptions{Me: true, WakeDelay: 100 * time.Millisecond}, func(e Event) error { events <- e; return nil })
	}()
	until := func(why string, ok func(Event) bool) Event {
		t.Helper()
		for {
			select {
			case e := <-events:
				if e.Type == "message" || e.Type == "wake" {
					t.Fatalf("%s: a %s event: %+v %+v", why, e.Type, e.Message, e.Wake)
				}
				if ok(e) {
					return e
				}
			case <-lctx.Done():
				t.Fatalf("never told: %s", why)
			}
		}
	}
	hears := func(why, emoji string, pending bool) {
		t.Helper()
		e := until(why, func(e Event) bool { return e.Type == "reacted" })
		var on []string
		for _, r := range e.Message.Reactions {
			on = append(on, r.Emoji)
		}
		if e.Chat != chat || e.Message.ID != m.ID || e.Message.Text != "Laps?" || strings.Join(on, "") != emoji || e.Message.ReactionsPending != pending {
			t.Fatalf("%s: %+v", why, e.Message)
		}
		until(why+", the chat", func(e Event) bool { return e.Type == "changed" })
	}
	until("online", func(e Event) bool { return e.Type == "connection" && *e.Online })
	must(robin.React(ctx, chat, "", m.ID, "👍", false))
	hears("someone else's", "👍", false)
	must(robin.React(ctx, chat, "", m.ID, "👍", true))
	hears("taken off", "", false)

	p.down.Store(true)
	p.restartStreams()
	until("offline", func(e Event) bool { return e.Type == "connection" && !*e.Online })
	sam.Local = true
	must(sam.React(ctx, chat, "", m.ID, "🎉", false))
	hears("one that waits", "🎉", true)
	p.down.Store(false)
	hears("once it has gone", "🎉", false)
	stop()
	if err := <-over; err != nil {
		t.Fatal(err)
	}
}

// onPost does something once, just before a post goes out.
type onPost struct {
	do   func()
	done bool
}

func (b *onPost) RoundTrip(r *http.Request) (*http.Response, error) {
	if !b.done && r.Method == "POST" && strings.HasSuffix(r.URL.Path, "/log") {
		b.done = true
		b.do()
	}
	return http.DefaultTransport.RoundTrip(r)
}

// A chat can end while a reaction is on its way. Then nobody got it, and
// whoever reacted is told, as they are when it had ended before.
func TestAChatEndsUnderAReaction(t *testing.T) {
	for _, state := range []string{Removed, LeftIt} {
		for _, remove := range []bool{false, true} {
			p, robin, sam, chat := kart(t)
			m := must(robin.Send(ctx, chat, "", "Laps?", ""))
			want := ""
			if remove {
				must(sam.React(ctx, chat, "", m.ID, "👍", false))
				want = "👍 Sam"
			}
			app := p.process(p.dirs[sam], "")
			sam.HTTP = &http.Client{Transport: &onPost{do: func() {
				if state == Removed {
					must(robin.Remove(ctx, chat, "Sam"))
				} else {
					must(app.Leave(ctx, chat))
				}
			}}}
			got, err := sam.React(ctx, chat, "", m.ID, "👍", remove)
			if got != nil || code(err) != state || err.Error() != stateText(state) {
				t.Fatalf("%s, remove %v: %+v, %v", state, remove, got, err)
			}
			robin.Sync(ctx, chat)
			if state == Removed {
				shows(t, robin, chat, "", m.ID, want, "Robin, who removed Sam")
			}
			// Trying again says the same.
			if _, again := sam.React(ctx, chat, "", m.ID, "👍", remove); code(again) != code(err) || again.Error() != err.Error() {
				t.Fatalf("%s: %v, then %v", state, err, again)
			}
		}
	}

	// Another process ends it after the last look at the server, before the
	// reaction is written. Nothing is left waiting.
	p, robin, sam, chat := kart(t)
	m := must(robin.Send(ctx, chat, "", "Laps?", ""))
	sam.Sync(ctx, chat)
	app := p.process(p.dirs[sam], "")
	sam.HTTP = &http.Client{Transport: &meanwhile{do: func() { must(app.Leave(ctx, chat)) }}}
	if _, err := sam.React(ctx, chat, "", m.ID, "👍", false); code(err) != LeftIt {
		t.Fatalf("left meanwhile: %v", err)
	}
	if must(sam.message(chat, m.ID)).ReactionsPending || p.reacts(robin, chat) != 0 {
		t.Fatal("a reaction was written in a chat that is over")
	}

	// The chat goes on, and the message itself is taken back by another process.
	p, _, sam, chat = kart(t)
	path := filepath.Join(t.TempDir(), "laps.csv")
	must(1, os.WriteFile(path, []byte("1,2,3"), 0600))
	sam.Local = true
	m = must(sam.SendFiles(ctx, chat, "", "The laps so far", "", []string{path}))
	sam.Local = false
	os.RemoveAll(filepath.Join(sam.fileFolder(chat), sam.carried(chat, m.ID)[0].ref)) // so it can't go
	app = p.process(p.dirs[sam], "")
	app.Local = true
	sam.HTTP = &http.Client{Transport: roundTripFunc(func(r *http.Request) (*http.Response, error) {
		if x, err := app.message(chat, m.ID); err == nil && x.ReactionsPending {
			must(1, app.TakeBack(ctx, chat, m.ID))
		}
		return http.DefaultTransport.RoundTrip(r)
	})}
	if got, err := sam.React(ctx, chat, "", m.ID, "👍", false); code(err) != "not_sent" {
		t.Fatalf("taken back meanwhile: %+v, %v", got, err)
	}
}

// blind is a profile where the one look a reaction takes by itself fails, which is
// for what became of the reaction. Everything else reads as ever.
type blind struct {
	Store
	looks *int
}

var errBlind = fail("failed", "The profile cannot be read.")

func (b blind) View(fn func(*sql.Tx) error) error {
	if pc, _, _, _ := runtime.Caller(1); strings.HasSuffix(runtime.FuncForPC(pc).Name(), "(*Client).say") {
		*b.looks++
		return errBlind
	}
	return b.Store.View(fn)
}

// Not being able to tell what became of a reaction is no success.
func TestAReactionThatCannotBeLookedUp(t *testing.T) {
	_, robin, sam, chat := kart(t)
	m := must(robin.Send(ctx, chat, "", "Laps?", ""))
	sam.Sync(ctx, chat)
	looks := 0
	sam.Store = blind{sam.Store, &looks}
	if got, err := sam.React(ctx, chat, "", m.ID, "👍", false); err != errBlind || looks != 1 {
		t.Fatalf("%+v, %v, after %d looks", got, err, looks)
	}
}

// A listener's message can take the place of the one an app shows. For the
// first message of a thread that includes how many replies are under it.
func TestAReactionKeepsTheThreadSummary(t *testing.T) {
	p, robin, sam, chat := kart(t)
	first := must(robin.Send(ctx, chat, "", "Which map first?", ""))
	one := must(robin.Send(ctx, chat, "", "Moss Hill?", first.ID))
	must(sam.React(ctx, chat, "", one.ID, "👀", false))
	must(robin.Send(ctx, chat, "", "Or Tide Pool?", first.ID))
	sam.Sync(ctx, chat)
	// What an app shows, by ID, for the person and for an agent.
	for _, as := range []string{"", "Finch"} {
		shown := func() map[string]string {
			out := map[string]string{}
			for _, thread := range []string{"", first.ID} {
				for _, m := range must(sam.MessagesAs(chat, as, 0, 0, thread)) {
					out[m.ID] = string(must(json.Marshal(m)))
				}
			}
			return out
		}
		app := shown()
		var had Message
		json.Unmarshal([]byte(app[first.ID]), &had)
		if had.Replies == nil || had.Replies.Count != 2 || as == "" && had.Replies.Unread != 2 {
			t.Fatalf("%q starts with %+v", as, had.Replies)
		}
		lctx, stop := context.WithTimeout(ctx, 10*time.Second)
		over := make(chan error, 1)
		online, heard := make(chan bool, 1), make(chan Message, 8)
		go func() {
			over <- p.process(p.dirs[sam], "").Listen(lctx, ListenOptions{As: as}, func(e Event) error {
				if e.Type == "connection" && *e.Online {
					online <- true
				}
				if e.Type == "reacted" {
					heard <- *e.Message
				}
				return nil
			})
		}()
		<-online
		for _, remove := range []bool{false, true} {
			must(robin.React(ctx, chat, "", first.ID, "👍", remove))
			select {
			case m := <-heard:
				app[m.ID] = string(must(json.Marshal(m))) // as documented
			case <-lctx.Done():
				t.Fatal("never told")
			}
			if want := shown(); app[first.ID] != want[first.ID] || !strings.Contains(app[first.ID], `"replies":{"count":2`) || strings.Contains(app[first.ID], "👍") == remove {
				t.Fatalf("%q, remove %v: the app shows\n%s, want\n%s", as, remove, app[first.ID], want[first.ID])
			}
		}
		stop()
		if err := <-over; err != nil {
			t.Fatal(err)
		}
		// The command answers with the same.
		got := must(sam.React(ctx, chat, as, first.ID, "🎉", false))
		if b := string(must(json.Marshal(got))); b != shown()[first.ID] {
			t.Fatalf("%q: react returns\n%s, want\n%s", as, b, shown()[first.ID])
		}
	}
}

// It fails as sending does.
func TestReactingIsOnlyForOnesOwn(t *testing.T) {
	p, robin, sam, chat := kart(t)
	m := must(robin.Send(ctx, chat, "", "Laps?", ""))
	sam.Sync(ctx, chat)
	var joined string
	for _, x := range must(robin.Messages(chat, 0, 0, "")) {
		if x.Kind == proto.Joined {
			joined = x.ID
		}
	}
	for _, x := range []struct{ chat, as, id, emoji, want string }{
		{chat, "Finch", m.ID, "👍", "no_agent"},
		{chat, "Sam", m.ID, "👍", "no_agent"},
		{"Elsewhere", "", m.ID, "👍", "no_chat"},
		{chat, "", "feedface", "👍", "no_message"},
		{chat, "", m.ID[:3], "👍", "no_message"},
		{chat, "", joined, "👍", "no_message"},
		{chat, "", m.ID, "nice", "bad_emoji"},
	} {
		for _, remove := range []bool{false, true} {
			if _, err := robin.React(ctx, x.chat, x.as, x.id, x.emoji, remove); code(err) != x.want {
				t.Errorf("%+v: %v", x, err)
			}
		}
	}
	// An agent alone on its computer need not say who it is. Then a reaction is no
	// message either, for a reaction.
	rover := p.person("")
	must(rover.Join(ctx, p.invite(robin, chat, "all"), "", "Rover", ""))
	if got := must(rover.React(ctx, chat, "", m.ID, "👍", false)); got.Reactions[0].By[0].Name != "Rover" || !got.Reactions[0].Mine {
		t.Fatalf("Rover: %+v", got.Reactions)
	}
	robin.Sync(ctx, chat)
	var entry string
	robin.Store.View(func(tx *sql.Tx) error {
		return tx.QueryRow(`SELECT id FROM entries WHERE kind='react'`).Scan(&entry)
	})
	if _, err := robin.React(ctx, chat, "", entry, "👍", false); code(err) != "no_message" {
		t.Errorf("reacting to a reaction: %v", err)
	}

	// Whoever leaves stays on it, by name.
	must(rover.Leave(ctx, chat))
	robin.Sync(ctx, chat)
	shows(t, robin, chat, "", m.ID, "👍 Rover", "after Rover left")
	if _, err := rover.React(ctx, chat, "", m.ID, "🎉", false); code(err) != LeftIt {
		t.Errorf("a chat Rover left: %v", err)
	}
	must(sam.React(ctx, chat, "Finch", m.ID, "🎉", false))
	must(sam.Dismiss(ctx, chat, "Finch"))
	robin.Sync(ctx, chat)
	shows(t, robin, chat, "", m.ID, "👍 Rover | 🎉 Finch", "after Finch was dismissed")
}

func TestReactingWhileAgentsArePaused(t *testing.T) {
	_, robin, sam, chat := kart(t)
	m := must(robin.Send(ctx, chat, "", "Laps?", ""))
	must(robin.Pause(ctx, chat, "", true))
	must(sam.React(ctx, chat, "Finch", m.ID, "👍", false))
	robin.Sync(ctx, chat)
	shows(t, robin, chat, "", m.ID, "👍 Finch", "while paused")
}

// What had not gone when a chat ended never will, and is not shown.
func TestAReactionThatWaitsEndsWithTheChat(t *testing.T) {
	_, robin, sam, chat := kart(t)
	m := must(robin.Send(ctx, chat, "", "Laps?", ""))
	must(sam.React(ctx, chat, "", m.ID, "🎉", false))
	sam.Local = true
	must(sam.React(ctx, chat, "", m.ID, "👍", false))
	must(robin.Remove(ctx, chat, "Sam"))
	sam.Local = false
	sam.Sync(ctx, chat)
	if v := must(sam.Chat(chat)); v.State != Removed {
		t.Fatalf("Sam's chat is %s", v.State)
	}
	shows(t, sam, chat, "", m.ID, "🎉 Sam*", "after Sam was removed")
	if must(sam.message(chat, m.ID)).ReactionsPending {
		t.Fatal("something still waits in a chat that is over")
	}

	// Another of the account's devices can end it too.
	p, robin, sam, chat := kart(t)
	m = must(robin.Send(ctx, chat, "", "Laps?", ""))
	p.account(robin, "robin")
	mac := p.signIn("robin")
	mac.Sync(ctx, chat)
	mac.Local = true
	must(mac.React(ctx, chat, "", m.ID, "👍", false))
	mac.Local = false
	must(robin.Leave(ctx, chat))
	robin.Sync(ctx, "")
	if _, err := mac.SyncVault(ctx); err != nil {
		t.Fatal(err)
	}
	if v := must(mac.Chat(chat)); v.State != LeftIt {
		t.Fatalf("the chat on the Mac is %s", v.State)
	}
	shows(t, mac, chat, "", m.ID, "", "after leaving on another device")
	sam.Sync(ctx, chat)
	shows(t, sam, chat, "", m.ID, "", "Sam, who stays")
}

// restore takes the server back to an earlier snapshot.
func (p *place) restore(snap []byte) {
	p.t.Helper()
	dir := filepath.Join(p.t.TempDir(), "restored")
	if _, err := server.Restore(dir, bytes.NewReader(snap)); err != nil {
		p.t.Fatal(err)
	}
	p.open(dir)
}

func TestReactionsAfterARestore(t *testing.T) {
	p, robin, sam, chat := kart(t)
	before := must(robin.Send(ctx, chat, "", "Before", ""))
	must(sam.React(ctx, chat, "", before.ID, "👍", false))
	must(sam.React(ctx, chat, "", before.ID, "🎉", false))
	robin.Sync(ctx, chat)
	var snap bytes.Buffer
	if err := server.Snapshot(p.dir, &snap); err != nil {
		t.Fatal(err)
	}
	// All of this the server forgets. Lee joins after the snapshot.
	must(sam.React(ctx, chat, "", before.ID, "👍", true))
	after := must(robin.Send(ctx, chat, "", "After", ""))
	must(sam.React(ctx, chat, "Finch", after.ID, "👀", false))
	lee := p.person("Lee")
	must(lee.Join(ctx, p.invite(robin, chat, "all"), "", "", ""))
	must(lee.React(ctx, chat, "", after.ID, "🏁", false))
	// Nobody has the message this one is on any more.
	p.forge(sam, chat, Body{Kind: "react", ReplyTo: strings.Repeat("ab", 16), Emoji: "👍", Action: reactAdded})
	for _, c := range []*Client{robin, sam, lee} {
		c.Sync(ctx, chat)
	}
	sam.Local = true
	must(sam.React(ctx, chat, "", after.ID, "❤️", false)) // still waiting when it happens
	sam.Local = false
	lee.Local = true
	must(lee.React(ctx, chat, "", before.ID, "🚀", false)) // never gets to go
	lee.Local = false
	was := must(robin.Chat(chat))
	p.restore(snap.Bytes())

	for range 2 {
		for _, c := range []*Client{robin, sam, robin} {
			c.Sync(ctx, chat)
		}
	}
	for _, c := range []*Client{robin, sam} {
		mine := map[bool]string{true: "*"}[c == sam]
		shows(t, c, chat, "", before.ID, "🎉 Sam"+mine, "on the message from before")
		shows(t, c, chat, "", after.ID, "👀 Finch | 🏁 Lee | ❤️ Sam"+mine, "on the message from after")
		if got := texts(must(c.Messages(chat, 0, 0, ""))); got != "Before | After" {
			t.Fatalf("messages: %q", got)
		}
	}
	if v := must(robin.Chat(chat)); v.Unread != was.Unread || v.Last.ID != after.ID {
		t.Fatalf("Robin's chat was %+v and is %+v", was, v)
	}

	// The server no longer knows Lee, who comes back with a new link and keeps
	// what Lee had seen. What had not gone is not left waiting for ever.
	lee.Sync(ctx, chat)
	if v := must(lee.Chat(chat)); v.State != Lost {
		t.Fatalf("Lee's chat is %s", v.State)
	}
	must(lee.Join(ctx, p.invite(robin, chat, "now"), "", "", ""))
	shows(t, lee, chat, "", before.ID, "🎉 Sam", "Lee, before")
	if got := reacted(lee, chat, "", after.ID); !strings.HasPrefix(got, "👀 Finch | 🏁 Lee*") {
		t.Fatalf("Lee, after: %q", got)
	}
	if must(lee.message(chat, before.ID)).ReactionsPending || must(lee.Chat(chat)).Pending != 0 {
		t.Fatal("something waits that will never go")
	}
}

// A restore can bring the target back later than a reaction to it, or in
// another place. The reaction finds it by its ID either way.
func TestAReactionBeforeItsMessage(t *testing.T) {
	p, robin, sam, chat := kart(t)
	id := strings.Repeat("cd", 16)
	p.forge(sam, chat, Body{Kind: "react", ReplyTo: id, Emoji: "👍", Action: reactAdded})
	robin.Sync(ctx, chat)
	must(sam.SendWith(ctx, chat, "", "Late", Extra{ID: id}))
	robin.Sync(ctx, chat)
	shows(t, robin, chat, "", id, "👍 Sam", "a message that came after")
}

// A changed client can put anything in an entry.
func TestOddReactionsShowNothing(t *testing.T) {
	p, robin, sam, chat := kart(t)
	m := must(robin.Send(ctx, chat, "", "Laps?", ""))
	for _, b := range []any{
		Body{Kind: "react", ReplyTo: m.ID, Emoji: strings.Repeat("spam ", 1000), Action: reactAdded},
		Body{Kind: "react", ReplyTo: m.ID, Action: reactAdded},
		Body{Kind: "react", ReplyTo: m.ID, Emoji: "👍", Action: "doubled"},
		Body{Kind: "react", ReplyTo: m.ID, Emoji: "👍", Action: reactRemoved},
		Body{Kind: "react", Emoji: "👍", Action: reactAdded},
		map[string]any{"kind": "react"},
	} {
		p.forge(sam, chat, b)
	}
	must(sam.React(ctx, chat, "", m.ID, "🎉", false))
	robin.Sync(ctx, chat)
	shows(t, robin, chat, "", m.ID, "🎉 Sam", "beside odd ones")
	if ms := must(robin.CatchUp(ctx, chat, "", true, 0)).Messages; strings.Contains(fmt.Sprint(ms), "spam") {
		t.Fatalf("listed: %+v", ms)
	}
}

// A version from before reactions reads the chat on past one. It says there is
// something to update for, counts nothing as unread and wakes nobody. Once
// updated, the same profile shows the reaction.
func TestAVersionBeforeReactions(t *testing.T) {
	// The body as that version has it.
	var older struct {
		Kind    string `json:"kind"`
		Agent   string `json:"agent,omitempty"`
		Text    string `json:"text,omitempty"`
		ReplyTo string `json:"reply_to,omitempty"`
		Thread  string `json:"thread,omitempty"`
		Sent    int64  `json:"sent,omitempty"`
		Action  string `json:"action,omitempty"`
	}
	wire := must(json.Marshal(Body{Kind: "react", Agent: "Finch", ReplyTo: "ab", Emoji: "👍", Action: reactAdded, Sent: 1}))
	if want := `{"kind":"react","agent":"Finch","reply_to":"ab","sent":1,"action":"added","emoji":"👍"}`; string(wire) != want {
		t.Fatalf("the body is\n%s, want\n%s", wire, want)
	}
	if err := json.Unmarshal(wire, &older); err != nil || older.Kind != "react" {
		t.Fatalf("an older version reads %+v, %v", older, err)
	}

	p, robin, sam, chat := kart(t)
	m := must(robin.Send(ctx, chat, "", "Laps?", ""))
	must(robin.Wake(chat, "", "everything", 0))
	was := must(robin.Chat(chat))
	asBefore := func(do func()) {
		now := kinds
		defer func() { kinds = now }()
		kinds = []string{"message", "title", "agent", "pause"}
		do()
	}
	time.Sleep(2 * time.Millisecond)
	must(sam.React(ctx, chat, "", m.ID, "👍", false))
	asBefore(func() { robin.Sync(ctx, chat) })
	if is := must(robin.Chat(chat)); is.Unread != was.Unread || is.Last.ID != m.ID || is.LastAt <= was.LastAt {
		t.Fatalf("an older version's chat was %+v and is %+v", was, is)
	}
	must(sam.Send(ctx, chat, "", "Two", ""))
	asBefore(func() { robin.Sync(ctx, chat) })
	ms := must(robin.Messages(chat, 0, 0, ""))
	if n := len(ms); ms[n-1].Text != "Two" || ms[n-2].Kind != "unknown" || ms[n-2].Text != "Update Hilltop to see this" {
		t.Fatalf("an older version shows %+v", ms)
	}
	if v := must(robin.Chat(chat)); v.Unread != 1 {
		t.Fatalf("an older version counts %d unread", v.Unread)
	}
	ch := must(robin.Store.Chat(chat))
	if claim, _, err := robin.wake(ch, "", 0, map[string]time.Time{chat + " ": {}}); err != nil || claim == nil || texts(claim.wake.Messages) != "Two" || len(claim.wake.Messages) != 1 {
		t.Fatalf("an older version wakes for %+v, %v", claim, err)
	}
	updated := p.process(p.dirs[robin], "")
	shows(t, updated, chat, "", m.ID, "👍 Sam", "after the update")
	if ms := must(updated.Messages(chat, 0, 0, "")); ms[len(ms)-2].ID != m.ID {
		t.Fatalf("after the update: %+v", ms)
	}
}

// Opening a profile turns the reactions an older version stored, without knowing
// what they were, into reactions on their messages. That is no news to anyone.
func TestAnUpdateOpensStoredReactions(t *testing.T) {
	p, robin, sam, chat := kart(t)
	must(robin.Pause(ctx, chat, "", false)) // agents wake as they each choose
	must(robin.Bring(ctx, chat, "Juniper", ""))
	first := must(robin.Send(ctx, chat, "", "Which map first?", ""))
	reply := must(robin.Send(ctx, chat, "", "Moss Hill?", first.ID))
	other := must(robin.Send(ctx, chat, "", "Laps?", ""))
	members := []string{"", "Juniper"}
	now := map[string]time.Time{}
	for _, as := range members {
		must(robin.Wake(chat, as, "everything", 0))
		now[chat+" "+as] = time.Time{} // nothing is left to gather
		must(robin.CatchUp(ctx, chat, as, false, 0))
	}
	joined, _, err := robin.wake(must(robin.Store.Chat(chat)), "Juniper", 0, now)
	if err != nil || joined == nil || robin.commitWake(joined) != nil {
		t.Fatalf("joining: %+v, %v", joined, err)
	}
	was := must(robin.Chat(chat))

	must(sam.React(ctx, chat, "", first.ID, "👍", false))
	must(sam.React(ctx, chat, "Finch", first.ID, "👍", false))
	must(sam.React(ctx, chat, "", first.ID, "👍", true))
	must(sam.React(ctx, chat, "Finch", reply.ID, "👀", false))
	must(sam.React(ctx, chat, "", other.ID, "🏁", false))
	func() { // fetched and stored by a version that knows only these
		all := kinds
		defer func() { kinds = all }()
		kinds = []string{"message", "title", "agent", "pause"}
		robin.Sync(ctx, chat)
	}()
	stored := func(c *Client, kind, body string) (n int) {
		c.Store.View(func(tx *sql.Tx) error {
			return tx.QueryRow(`SELECT COUNT(*) FROM entries WHERE kind=? AND body LIKE ? AND wire<>''`, kind, body).Scan(&n)
		})
		return
	}
	if n := stored(robin, "unknown", `{"kind":"react"}`); n != 5 || stored(robin, "react", "%") != 0 {
		t.Fatalf("%d of 5 are stored as an older version does", n)
	}
	if got := reacted(robin, chat, "", first.ID) + reacted(robin, chat, "", other.ID); got != "" {
		t.Fatalf("shown before the update: %q", got)
	}

	updated := p.process(p.dirs[robin], "") // without asking the server
	if n := stored(updated, "react", "%"); n != 5 || stored(updated, "unknown", "%") != 0 {
		t.Fatalf("%d of 5 were opened", n)
	}
	shows(t, updated, chat, "", first.ID, "👍 Finch", "the first message")
	shows(t, updated, chat, "", reply.ID, "👀 Finch", "the reply in its thread")
	shows(t, updated, chat, "", other.ID, "🏁 Sam", "the other message")
	is := must(updated.Chat(chat))
	if is.Unread != 0 || is.UnreadThreads != 0 || is.Head != was.Head || is.LastAt != was.LastAt || is.Last.ID != other.ID {
		t.Fatalf("the chat was %+v and is %+v", was, is)
	}
	for _, m := range must(updated.Messages(chat, 0, 0, "")) {
		if m.Kind == "react" || m.Kind == "unknown" || m.Kind == "unverified" {
			t.Fatalf("listed: %+v", m)
		}
	}
	for _, as := range members {
		if claim, pending, err := updated.wake(must(updated.Store.Chat(chat)), as, 0, now); claim != nil || pending || err != nil {
			t.Fatalf("%q wakes: %+v, %v", as, claim, err)
		}
		if up := must(updated.CatchUp(ctx, chat, as, true, 0)); len(up.Messages) != 0 {
			t.Fatalf("%q has unread: %+v", as, up.Messages)
		}
	}
}
