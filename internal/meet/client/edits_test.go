package client

import (
	"bytes"
	"fmt"
	"strings"
	"testing"
	"time"

	"github.com/marcus/hilltop/internal/meet/server"
)

// edit changes the words of a message.
func edit(c *Client, chat, as, id, text string) { must(c.Edit(ctx, chat, as, id, text)) }

func says(t *testing.T, c *Client, chat, id, want string) {
	t.Helper()
	if m := must(c.message(chat, id)); m.Text != want || !m.Edited {
		t.Fatalf("it says %q, edited %v, want %q", m.Text, m.Edited, want)
	}
}

func TestAnEditShowsWhereverTheMessageDoes(t *testing.T) {
	p, robin, sam, chat := kart(t)
	first := must(robin.SendFiles(ctx, chat, "", "The hairpin is to tight", "", []string{p.file("laps.csv", []byte("1,2"))}))
	reply := must(sam.Send(ctx, chat, "Finch", "I agree", first.ID))
	found := func(c *Client, words string) (out []string) {
		for _, m := range must(c.Search(ctx, words, "", 0)).Messages {
			out = append(out, m.ID)
		}
		return
	}
	for _, c := range []*Client{robin, sam} {
		c.Sync(ctx, chat)
		if m := must(c.message(chat, first.ID)); m.Edited || len(found(c, "hairpin")) != 1 {
			t.Fatalf("before: %+v", m)
		}
	}
	edit(robin, chat, "", first.ID, "The chicane is too tight, @Finch")
	edit(sam, chat, "Finch", reply.ID, "I widened it")
	for _, c := range []*Client{robin, sam} {
		c.Sync(ctx, chat)
		says(t, c, chat, first.ID, "The chicane is too tight, @Finch")
		m := must(c.message(chat, first.ID))
		if len(m.Files) != 1 || m.Files[0].Name != "laps.csv" || len(m.Mentions) != 1 || m.At != first.At {
			t.Fatalf("the rest of it: %+v", m)
		}
		if got := texts(must(c.Messages(chat, 0, 0, first.ID))); got != "The chicane is too tight, @Finch | I widened it" {
			t.Fatalf("the thread: %q", got)
		}
		if got := texts(must(c.Threads(chat, "", 0))); got != "The chicane is too tight, @Finch" {
			t.Fatalf("threads: %q", got)
		}
		if r := must(c.message(chat, reply.ID)); !strings.HasPrefix(r.ReplyTo.Excerpt, "The chicane") {
			t.Fatalf("a reply quotes %q", r.ReplyTo.Excerpt)
		}
		if a, b, f := found(c, "hairpin"), found(c, "chicane"), found(c, "laps"); len(a) != 0 || fmt.Sprint(b) != fmt.Sprint([]string{first.ID}) || len(f) != 1 {
			t.Fatalf("search: %v by the old words, %v by the new, %v by its file", a, b, f)
		}
		if f := must(c.Search(ctx, "widened", "", 0)).Messages; len(f) != 1 || marked(f[0].Words) != "I [widened] it" {
			t.Fatalf("search shows %+v", f)
		}
	}
	if v := must(sam.Chat(chat)); v.Last.Text != "I widened it" {
		t.Fatalf("the chat list says %q", v.Last.Text)
	}
	if up := must(robin.CatchUp(ctx, chat, "", true, 0)); texts(up.Messages) != "I widened it" {
		t.Fatalf("catching up: %+v", up.Messages)
	}
}

func TestOnlyTheWritersEditsCount(t *testing.T) {
	p, robin, sam, chat := kart(t)
	robins := must(robin.Send(ctx, chat, "", "Robin's", ""))
	sams := must(sam.Send(ctx, chat, "", "Sam's", ""))
	finchs := must(sam.Send(ctx, chat, "Finch", "Finch's", ""))
	for _, x := range []struct {
		c      *Client
		as, id string
	}{{sam, "", robins.ID}, {sam, "Finch", sams.ID}, {sam, "", finchs.ID}, {robin, "", finchs.ID}} {
		if _, err := x.c.Edit(ctx, chat, x.as, x.id, "changed"); code(err) != "not_yours" {
			t.Fatalf("editing someone else's: %v", err)
		}
		// A version that asks nobody.
		p.forge(x.c, chat, Body{Kind: "edit", Agent: x.as, ReplyTo: x.id, Text: "changed"})
	}
	if _, err := sam.Edit(ctx, chat, "", sams.ID, " \n"); code(err) != "empty" {
		t.Fatalf("editing the words away: %v", err)
	}
	if m := must(sam.Edit(ctx, chat, "", sams.ID, "Sam's")); m.Edited {
		t.Fatal("the same words count as an edit")
	}
	for _, b := range []any{Body{Kind: "edit", ReplyTo: sams.ID, Text: " \n"}, map[string]any{"kind": "edit", "reply_to": sams.ID}, map[string]any{"kind": "edit"}} {
		p.forge(sam, chat, b)
	}
	for _, c := range []*Client{robin, sam} {
		c.Sync(ctx, chat)
		ms := must(c.Messages(chat, 0, 3, ""))
		if texts(ms) != "Robin's | Sam's | Finch's" || ms[0].Edited || ms[1].Edited || ms[2].Edited {
			t.Fatalf("they say %+v", ms)
		}
	}
}

// Two devices change the same message while offline, and one edit is there
// before its message. Everyone ends with the words that reached the chat last.
func TestTheLatestEditWins(t *testing.T) {
	p, robin, sam, chat := kart(t)
	id := strings.Repeat("cd", 16)
	p.forge(robin, chat, Body{Kind: "edit", ReplyTo: id, Text: "One"})
	sam.Sync(ctx, chat)
	must(robin.SendWith(ctx, chat, "", "Zero", Extra{ID: id}))
	sam.Sync(ctx, chat)
	says(t, sam, chat, id, "One")
	if got := must(sam.Search(ctx, "one", "", 0)).Messages; len(got) != 1 {
		t.Fatalf("search: %+v", got)
	}

	link := must(robin.DeviceLink(ctx, chat))
	phone := p.person("Robin")
	must(phone.Join(ctx, link.URL, "", "", ""))
	robin.Local, phone.Local = true, true
	edit(robin, chat, "", id, "Two")
	edit(phone, chat, "", id, "Three")
	says(t, robin, chat, id, "Two")
	says(t, phone, chat, id, "Three")
	robin.Local, phone.Local = false, false
	phone.Sync(ctx, chat)
	var snap bytes.Buffer
	if err := server.Snapshot(p.dir, &snap); err != nil {
		t.Fatal(err)
	}
	for _, c := range []*Client{robin, phone, sam} {
		c.Sync(ctx, chat)
		says(t, c, chat, id, "Two")
	}
	p.restore(snap.Bytes()) // which forgot the last one
	for range 2 {
		for _, c := range []*Client{sam, phone, robin} {
			c.Sync(ctx, chat)
		}
	}
	for _, c := range []*Client{robin, phone, sam} {
		says(t, c, chat, id, "Two")
	}
}

func TestAnEditWakesNobody(t *testing.T) {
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
	// Juniper never hears of this one, so the edit is the first to name them.
	old := must(sam.Send(ctx, chat, "", "Laps?", ""))
	if person.next(4*time.Second) == nil {
		t.Fatal("a message does not wake at all")
	}
	must(robin.CatchUp(ctx, chat, "", false, 0))
	must(robin.CatchUp(ctx, chat, "Juniper", false, 0))
	time.Sleep(2 * time.Millisecond)
	other := must(robin.Start(ctx, "Maps", "", "", "")).ID
	must(robin.Send(ctx, other, "", "Newer", ""))
	sam.Sync(ctx, chat)
	was, wasSam := must(robin.Chat(chat)), must(sam.Chat(chat))
	sent := &posted{}
	sam.HTTP.Transport = sent
	for mode := range wakeModes {
		must(robin.Wake(chat, "Juniper", mode, 0))
		must(robin.Wake(chat, "", mode, 0))
		edit(sam, chat, "", old.ID, "@Juniper @Robin how many laps? "+mode)
		if w := juniper.next(700 * time.Millisecond); w != nil {
			t.Fatalf("%s: woke Juniper: %+v", mode, w)
		}
		if w := person.next(20 * time.Millisecond); w != nil {
			t.Fatalf("%s: notified Robin: %+v", mode, w)
		}
		says(t, robin, chat, old.ID, "@Juniper @Robin how many laps? "+mode)
	}
	if len(sent.bodies) != len(wakeModes) || strings.Count(strings.Join(sent.bodies, ""), `"silent":true`) != len(wakeModes) {
		t.Fatalf("posted %q", sent.bodies)
	}
	must(robin.Wake(chat, "", "everything", 0))
	if v := must(robin.PushWake(ctx, tag)); v.ShouldNotify || v.Wake != nil {
		t.Fatalf("a push from an older server: %+v", v)
	}
	sam.Sync(ctx, chat)
	for _, x := range []struct{ is, was *ChatView }{{must(robin.Chat(chat)), was}, {must(sam.Chat(chat)), wasSam}} {
		if x.is.Unread != x.was.Unread || x.is.LastAt != x.was.LastAt || x.is.Last.ID != x.was.Last.ID || x.is.Head != x.was.Head || x.is.Pending != 0 {
			t.Fatalf("the chat was %+v and is %+v", x.was, x.is)
		}
	}
	for _, as := range []string{"", "Juniper"} {
		if up := must(robin.CatchUp(ctx, chat, as, true, 0)); len(up.Messages) != 0 {
			t.Fatalf("%q catches up on %+v", as, up.Messages)
		}
	}
	for _, m := range must(robin.Messages(chat, 0, 0, "")) {
		if m.Kind == "edit" || m.Kind == "unknown" || m.Kind == "unverified" {
			t.Fatalf("listed: %+v", m)
		}
	}

	// A message and its edit that arrive together. The first wakes as it would
	// have, with the latest words. A mention that only the edit has wakes nobody.
	must(robin.Wake(chat, "Juniper", "mentions", 0))
	id := strings.Repeat("ef", 16)
	p.forge(sam, chat, Body{Kind: "edit", ReplyTo: id, Text: "@Juniper Moss Hill"})
	must(sam.SendWith(ctx, chat, "", "Moss Hil", Extra{ID: id}))
	if w := person.next(4 * time.Second); w == nil || texts(w.Messages) != "@Juniper Moss Hill" {
		t.Fatalf("Robin is told of %+v", w)
	}
	if w := juniper.next(700 * time.Millisecond); w != nil {
		t.Fatalf("woke Juniper: %+v", w)
	}
}

func TestAListenerHearsOfAnEdit(t *testing.T) {
	_, robin, sam, chat := kart(t)
	m := must(robin.Send(ctx, chat, "", "Laps?", ""))
	sam.Sync(ctx, chat)
	pos := must(sam.Store.Chat(chat)).Cursor
	edit(robin, chat, "", m.ID, "Ten laps?")
	sam.Sync(ctx, chat)
	if ids, _, err := sam.reactedSince(chat, pos, nil); err != nil || fmt.Sprint(ids) != fmt.Sprint([]string{m.ID}) {
		t.Fatalf("a listener tells of %v, %v", ids, err)
	}
}

// What a version that doesn't know edits does with one, and what an update makes
// of it.
func TestAVersionBeforeEdits(t *testing.T) {
	p, robin, sam, chat := kart(t)
	m := must(sam.Send(ctx, chat, "", "Laps?", ""))
	robin.Sync(ctx, chat)
	must(robin.CatchUp(ctx, chat, "", false, 0))
	was := must(robin.Chat(chat))
	must(robin.Search(ctx, "laps", "", 0))
	time.Sleep(2 * time.Millisecond)
	edit(sam, chat, "", m.ID, "Ten rounds?")
	func() {
		all := kinds
		defer func() { kinds = all }()
		kinds = []string{"message", "title", "agent", "pause", "react"}
		robin.Sync(ctx, chat)
	}()
	ms := must(robin.Messages(chat, 0, 0, ""))
	if n := len(ms); ms[n-1].Text != "Update Hilltop to see this" || ms[n-2].Text != "Laps?" {
		t.Fatalf("before the update: %+v", ms)
	}
	if v := must(robin.Chat(chat)); v.Unread != 0 || v.LastAt <= was.LastAt || v.Last.ID != m.ID {
		t.Fatalf("before the update the chat is %+v", v)
	}
	updated := p.process(p.dirs[robin], "")
	says(t, updated, chat, m.ID, "Ten rounds?")
	if ms := must(updated.Messages(chat, 0, 0, "")); ms[len(ms)-1].ID != m.ID {
		t.Fatalf("after the update: %+v", ms)
	}
	if v := must(updated.Chat(chat)); v.Unread != 0 || v.LastAt != was.LastAt || v.Head != was.Head {
		t.Fatalf("after the update the chat was %+v and is %+v", was, v)
	}
	if f := must(updated.Search(ctx, "rounds", "", 0)); len(f.Messages) != 1 {
		t.Fatalf("search after the update: %+v", f.Messages)
	}
}
