package client

import (
	"context"
	"database/sql"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func linesOf(ms []Message, kind string) string {
	var out []string
	for _, m := range ms {
		if m.Kind == kind {
			out = append(out, m.Text)
		}
	}
	return strings.Join(out, " | ")
}

// lineup is what a group is and which chats it has, by title.
func lineup(c *Client, g *GroupView) string {
	var titles []string
	for _, id := range g.Chats {
		titles = append(titles, must(c.Chat(id)).Title)
	}
	return g.Title + ": " + strings.Join(titles, ", ")
}

func TestAGroupAsAWhole(t *testing.T) {
	p := newPlace(t)
	general, all := p.meet("Robin", "Sam", "Lee")
	robin, sam, lee := all[0], all[1], all[2]
	if gs := must(robin.Groups()); len(gs) != 0 {
		t.Errorf("a chat on its own is a group: %+v", gs)
	}
	if _, err := robin.Group(general); code(err) != "no_group" {
		t.Errorf("%v", err)
	}
	sound := must(robin.StartIn(ctx, general, Starting{Title: "Sound", With: []string{"Sam"}}))
	ideas := must(robin.StartIn(ctx, sound.Group, Starting{Title: "Ideas", Unlisted: true, With: []string{"Sam"}}))
	must(robin.Send(ctx, general, "", "one", ""))
	must(robin.Send(ctx, ideas.ID, "", "two", ""))
	syncAll(all...)

	g := must(sam.Group("Tiny Kart"))
	expect(t, "Sam's group", lineup(sam, g), "Tiny Kart: General, Sound, Ideas")
	expect(t, "Lee's group", lineup(lee, must(lee.Group(groupID(general)))), "Tiny Kart: General")
	if g.ID != sound.Group || g.General != general || g.Unread != 2 || g.State != Active || g.Me != "Sam" || len(must(sam.Groups())) != 1 {
		t.Errorf("%+v", g)
	}
	for _, m := range g.Members {
		if m.Contact == "" || m.Contact != must(robin.Group(general)).Members[0].Contact && m.Name == "Robin" {
			t.Errorf("%s has no contact key, or another: %+v", m.Name, m)
		}
	}

	// Its first chat can't be left, renamed or forgotten alone.
	for what, err := range map[string]error{
		"leave":  second(robin.Leave(ctx, general)),
		"rename": second(robin.Rename(ctx, "General", "", "Main")),
		"remove": second(robin.Remove(ctx, general, "Lee")),
		"forget": robin.Forget(general),
	} {
		if code(err) != "group_only" {
			t.Errorf("%s: %v", what, err)
		}
	}
	must(robin.Rename(ctx, "Tiny Kart", "", "Kart Racer"))
	must(robin.Rename(ctx, sound.ID, "", "Noise"))
	syncAll(all...)
	expect(t, "Sam's group", lineup(sam, must(sam.Group(general))), "Kart Racer: General, Noise, Ideas")
	expect(t, "the line about it", linesOf(must(sam.Messages(general, 0, 50, "")), "title"), "Robin renamed the group to Kart Racer")
	expect(t, "what Lee can find", must(lee.Browse(ctx, general))[0].Title, "Noise")

	// The group is pinned beside its first chat.
	if must(robin.Pin("Kart Racer", true)); must(robin.Group(general)).PinnedAt == 0 || must(robin.Chat(general)).PinnedAt != 0 {
		t.Error("the group isn't pinned, or its first chat is")
	}
	must(sam.SetIcon(ctx, groupID(general), "", "bird-3"))
	robin.Sync(ctx, "")
	for _, chat := range []string{general, sound.ID, ideas.ID} {
		for _, m := range must(robin.Members(chat)) {
			if m.Name == "Sam" && m.Icon != "bird-3" {
				t.Errorf("Sam's icon in %s is %q", chat, m.Icon)
			}
		}
	}

	// Left without a connection, it is over here at once, and what waited still goes.
	p.down.Store(true)
	must(sam.Send(ctx, ideas.ID, "", "bye", ""))
	must(sam.Leave(ctx, "Kart Racer"))
	left := must(sam.Group(groupID(general)))
	if left.State != LeftIt || !strings.Contains(left.Note, "group") {
		t.Errorf("%+v", left)
	}
	for _, id := range left.Chats {
		if v := must(sam.Chat(id)); v.State != LeftIt || v.Group != g.ID {
			t.Errorf("%+v", v)
		}
	}
	p.down.Store(false)
	syncAll(sam, robin)
	expect(t, "Robin in Ideas", reads(robin, ideas.ID), "two | bye")
	expect(t, "who is in the group", people(must(robin.Chat(general))), "Robin, Lee")
	expect(t, "Sam's group", lineup(sam, must(sam.Group("Kart Racer"))), "Kart Racer: General, Noise, Ideas")
	if err := sam.Forget("Kart Racer"); err != nil || len(must(sam.Chats())) != 0 || len(must(sam.Groups())) != 0 {
		t.Errorf("%v, still %+v", err, must(sam.Chats()))
	}

	// With the others over, it is one chat again, under the name it has now.
	must(robin.Leave(ctx, sound.ID))
	must(robin.Leave(ctx, ideas.ID))
	syncAll(robin, lee)
	if v := must(robin.Chat(general)); v.Title != "Kart Racer" || v.Group != "" || len(must(robin.Groups())) != 0 {
		t.Errorf("%+v", v)
	}
	must(robin.Rename(ctx, general, "", "Tiny Kart"))
}

func second[T any](_ T, err error) error { return err }

func TestAChatWithoutANameBecomesAGroup(t *testing.T) {
	p := newPlace(t)
	robin := p.person("Robin")
	must(robin.SetName("Robin"))
	first := must(robin.Start(ctx, "", "", "", "")).ID
	must(robin.Bring(ctx, first, "Wren", ""))
	if _, err := robin.StartIn(ctx, first, Starting{Title: "Sound"}); code(err) != "needs_group_title" {
		t.Errorf("%v", err)
	}
	if _, err := robin.StartIn(ctx, first, Starting{}); code(err) != "bad_title" {
		t.Errorf("%v", err)
	}
	// An agent that starts a chat is in it.
	v := must(robin.StartIn(ctx, first, Starting{Title: "Sound", GroupTitle: "Tiny Kart", As: "Wren"}))
	expect(t, "the group", lineup(robin, must(robin.Group(first))), "Tiny Kart: General, Sound")
	expect(t, "who is in Sound", people(v), "Robin, Wren (Robin's agent)")
	said := must(robin.Messages(first, 0, 50, ""))
	expect(t, "the line in General", linesOf(said, "opened"), "Wren (Robin's agent) started Sound")
	if o := said[len(said)-1].Opened; o == nil || o.Chat != v.ID || o.Title != "Sound" {
		t.Errorf("%+v", said[len(said)-1])
	}
}

func TestDirectChats(t *testing.T) {
	p := newPlace(t)
	general, all := p.meet("Robin", "Sam", "Lee")
	robin, sam := all[0], all[1]
	one := must(robin.StartIn(ctx, general, Starting{With: []string{"Sam"}}))
	if !one.Direct || one.Listed || one.Title != "Sam" {
		t.Fatalf("%+v", one)
	}
	sam.Sync(ctx, "")
	if v := must(sam.StartIn(ctx, general, Starting{With: []string{"Robin"}})); v.ID != one.ID || v.Title != "Robin" || !v.Direct {
		t.Errorf("Sam has another one with Robin: %+v", v)
	}
	expect(t, "what General says", linesOf(must(sam.Messages(general, 0, 50, "")), "opened"), "")
	// One with a name, and one with more people, is something else.
	named := must(robin.StartIn(ctx, general, Starting{Title: "Track", Unlisted: true, With: []string{"Sam"}}))
	three := must(robin.StartIn(ctx, general, Starting{With: []string{"Sam", "Lee"}}))
	if named.Direct || three.Direct || three.ID == one.ID || named.ID == one.ID {
		t.Errorf("%+v %+v", named, three)
	}
	must(robin.Add(ctx, one.ID, []string{"Lee"}, false))
	if v := must(robin.StartIn(ctx, general, Starting{With: []string{"Sam"}})); v.ID == one.ID || !v.Direct {
		t.Errorf("%+v", v)
	}
	// Without a connection it is there too, once.
	p.down.Store(true)
	lee := must(robin.StartIn(ctx, general, Starting{With: []string{"Lee"}}))
	if again := must(robin.StartIn(ctx, general, Starting{With: []string{"Lee"}})); again.ID != lee.ID || people(again) != "Robin, Lee" {
		t.Errorf("%+v, then %+v", lee, again)
	}
}

func TestLookingInside(t *testing.T) {
	p := newPlace(t)
	general, all := p.meet("Robin", "Sam", "Lee")
	robin, sam, lee := all[0], all[1], all[2]
	must(robin.Bring(ctx, general, "Wren", ""))
	sound := must(robin.StartIn(ctx, general, Starting{Title: "Sound", With: []string{"Sam"}})).ID
	hum := must(robin.Send(ctx, sound, "", "An engine hum?", ""))
	sam.Sync(ctx, "")
	must(sam.Send(ctx, sound, "", "Yes", hum.ID))
	lee.Sync(ctx, "")

	look := func(c *Client, ref string) (*Client, func()) {
		in, done, err := c.Reading(ctx, ref)
		if err != nil {
			t.Fatal(err)
		}
		return in, done
	}
	in, done := look(lee, "Sound")
	v := must(in.Chat(sound))
	if v.State != Open || v.Group != groupID(general) || v.GroupTitle != "Tiny Kart" || !v.Listed || v.Unread != 0 || v.Title != "Sound" || people(v) != "Robin, Sam" {
		t.Errorf("%+v", v)
	}
	expect(t, "Lee looks inside", texts(must(in.Messages(sound, 0, 50, ""))), "An engine hum?")
	expect(t, "Lee looks into the thread", texts(must(in.Messages(sound, 0, 50, hum.ID))), "An engine hum? | Yes")
	done()
	// Nothing of it stays, and nobody is told.
	expect(t, "Lee in Sound", reads(lee, sound), "nothing")
	syncAll(all...)
	expect(t, "who is in Sound", people(must(robin.Chat(sound))), "Robin, Sam")
	open := must(lee.Browse(ctx, general))
	if len(open) != 1 || open[0].Joined || open[0].Count != 2 || open[0].Members[0].Name != "Robin" || open[0].LastAt == 0 {
		t.Errorf("%+v", open)
	}
	if !must(sam.Browse(ctx, general))[0].Joined {
		t.Error("Sam is in it")
	}

	// Only words join it.
	if _, err := lee.Send(ctx, "Sound", "", " ", ""); code(err) != "empty" || reads(lee, sound) != "nothing" {
		t.Errorf("%v, and Lee has %q", err, reads(lee, sound))
	}
	if _, err := lee.Read(ctx, sound, "", 0); code(err) != "not_in_chat" {
		t.Errorf("%v", err)
	}
	p.down.Store(true)
	if _, _, err := lee.Reading(ctx, sound); code(err) != "offline" {
		t.Errorf("%v", err)
	}
	if _, err := lee.Send(ctx, sound, "", "Me too", ""); code(err) != "offline" || reads(lee, sound) != "nothing" {
		t.Errorf("%v, and Lee has %q", err, reads(lee, sound))
	}
	p.down.Store(false)
	must(lee.Send(ctx, "Sound", "", "Me too", hum.ID))
	robin.Sync(ctx, "")
	expect(t, "the thread", texts(must(robin.Messages(sound, 0, 50, hum.ID))), "An engine hum? | Yes | Me too")
	expect(t, "who came", linesOf(must(robin.Messages(sound, 0, 50, "")), "joined"), "Robin started the chat | Lee joined")

	// Someone who left can look inside like anyone else.
	must(sam.Leave(ctx, sound))
	must(robin.Send(ctx, sound, "", "Louder", ""))
	in, done = look(sam, sound)
	defer done()
	expect(t, "Sam looks inside", texts(must(in.Messages(sound, 0, 50, ""))), "An engine hum? | Louder")

	// An agent that writes comes with its person.
	trailer := must(sam.StartIn(ctx, general, Starting{Title: "Trailer"})).ID
	robin.Sync(ctx, "")
	must(robin.Send(ctx, trailer, "Wren", "Start on the jump", ""))
	expect(t, "who is in Trailer", people(must(robin.Chat(trailer))), "Sam, Robin, Wren (Robin's agent)")
}

func TestALinkToAChatInAGroup(t *testing.T) {
	p := newPlace(t)
	general, all := p.meet("Robin", "Sam")
	robin := all[0]
	ideas := must(robin.StartIn(ctx, general, Starting{Title: "Ideas", Unlisted: true})).ID
	if _, err := robin.Invite(ctx, ideas, "", ""); code(err) != "unlisted" {
		t.Errorf("%v", err)
	}
	// Nothing tells a newcomer of a chat they can't see.
	kit, lee := p.person("Kit"), p.person("Lee")
	if inv := must(kit.Look(ctx, p.invite(robin, general, "now"))); inv.Group || inv.Title != "Tiny Kart" {
		t.Errorf("%+v", inv)
	}
	sound := must(robin.StartIn(ctx, general, Starting{Title: "Sound"})).ID
	link := must(robin.Invite(ctx, sound, "all", ""))
	if inv := must(lee.Look(ctx, link.URL)); !inv.Group || inv.Title != "Tiny Kart" || inv.Chat != general {
		t.Errorf("%+v", inv)
	}
	if v := must(lee.Join(ctx, link.URL, "", "", "")); v.ID != general || v.Title != "General" || v.Group == "" {
		t.Errorf("%+v", v)
	}
	expect(t, "who is in Sound", people(must(lee.Chat(sound))), "Robin, Lee")
	expect(t, "Lee in Ideas", reads(lee, ideas), "nothing")
	if ls := must(robin.Links(sound)); len(ls) != len(must(robin.Links(general))) || len(ls) == 0 {
		t.Errorf("%+v", ls)
	}
	// An agent with a computer of its own, and one on the person's.
	scout := p.process(filepath.Join(t.TempDir(), "profile"), "")
	must(scout.Join(ctx, must(robin.Invite(ctx, sound, "now", "agent")).URL, "", "Scout", ""))
	must(robin.Join(ctx, must(robin.Invite(ctx, sound, "now", "agent")).URL, "", "Finch", ""))
	robin.Sync(ctx, "")
	expect(t, "who is in Sound", people(must(robin.Chat(sound))), "Robin, Finch (Robin's agent), Lee, Scout (Robin's agent)")
	expect(t, "who is in the group", people(must(robin.Chat(general))), "Robin, Finch (Robin's agent), Sam, Lee, Scout (Robin's agent)")
}

func TestWhatNotifiesInAGroup(t *testing.T) {
	p := newPlace(t)
	general, all := p.meet("Robin", "Sam")
	robin, sam := all[0], all[1]
	must(sam.Bring(ctx, general, "Wren", ""))
	sound := must(robin.StartIn(ctx, general, Starting{Title: "Sound", With: []string{"Sam"}})).ID
	ideas := must(robin.StartIn(ctx, general, Starting{Title: "Ideas", Unlisted: true, With: []string{"Sam"}})).ID
	sam.Sync(ctx, "")
	for chat, want := range map[string]string{general: "everything", ideas: "everything", sound: "mentions"} {
		expect(t, "what notifies Sam", must(sam.Wake(chat, "", "", 0)).Mode, want)
	}
	must(sam.Bring(ctx, sound, "Wren", ""))
	must(sam.Pause(ctx, sound, "", false)) // so that only what it says keeps Wren asleep
	// wakes is why someone is woken by what was said in Sound, if they are.
	wakes := func(who string) (why string) {
		sam.Sync(ctx, sound)
		claim, _, err := sam.wake(must(sam.Store.Chat(sound)), who, 0, map[string]time.Time{sound + " " + who: {}})
		if err != nil {
			t.Fatal(err)
		}
		if claim == nil {
			return ""
		}
		if err := sam.commitWake(claim); err != nil {
			t.Fatal(err)
		}
		if claim.wake.Title != "Sound" || claim.wake.Group != "Tiny Kart" {
			t.Errorf("%+v", claim.wake)
		}
		return claim.wake.Reason
	}
	wakes("Wren") // it joined
	must(robin.Send(ctx, sound, "", "Anyone?", ""))
	expect(t, "Sam, of something", wakes(""), "")
	m := must(robin.Send(ctx, sound, "", "@everyone, lunch", ""))
	if !m.Everyone {
		t.Errorf("%+v", m)
	}
	expect(t, "Sam, of everyone", wakes(""), "mention")
	expect(t, "Wren, of everyone", wakes("Wren"), "")
	must(robin.Send(ctx, sound, "", "Soup @everyone", m.ID))
	expect(t, "Sam, of everyone in a thread", wakes(""), "mention")
	if v := must(sam.Chat(sound)); v.UnreadThreads != 1 {
		t.Errorf("%+v", v)
	}
	must(robin.Send(ctx, sound, "", "Mail sam@everyone.example, @everyones or `@everyone`", ""))
	expect(t, "Sam, of a word like it", wakes(""), "")
	must(sam.Wake(sound, "", "nothing", 0))
	must(robin.Send(ctx, sound, "", "@everyone!", ""))
	expect(t, "Sam, who wants nothing", wakes(""), "")
}

// The first word in a chat that someone was put in reaches them, also when it
// was there before they heard of the chat. What came before them doesn't.
func TestTheFirstWordInANewChat(t *testing.T) {
	p := newPlace(t)
	general, all := p.meet("Robin", "Sam")
	robin, sam := all[0], all[1]
	rover := p.person("")
	must(rover.Join(ctx, p.invite(robin, general, "now"), "", "Rover", ""))
	ideas := must(robin.StartIn(ctx, general, Starting{Title: "Ideas", Unlisted: true})).ID
	must(robin.Send(ctx, ideas, "", "@Rover and @Sam aren't here yet", ""))
	waiting := map[*Client]*listener{sam: p.listen(sam, ""), rover: p.listen(rover, "Rover")}
	p.down.Store(true)
	time.Sleep(50 * time.Millisecond)
	p.down.Store(false)
	must(robin.Add(ctx, ideas, []string{"Sam", "Rover"}, true))
	must(robin.Send(ctx, ideas, "", "Now @Rover is", ""))
	for c, l := range waiting {
		w := l.next(5 * time.Second)
		if w == nil || w.Chat != ideas || texts(w.Messages) != "Now @Rover is" {
			t.Errorf("%s heard %+v", must(c.Chat(general)).Me, w)
		}
	}

	// Another device that signs in later is told of nothing old.
	p.account(sam, "sam")
	must(sam.Send(ctx, ideas, "", "Hello", ""))
	must(robin.Send(ctx, ideas, "", "Hello Sam", ""))
	phone := p.signIn("sam")
	if w := p.listen(phone, "").next(700 * time.Millisecond); w != nil {
		t.Errorf("a new device announced %+v", w)
	}
	expect(t, "Sam's phone", reads(phone, ideas), "@Rover and @Sam aren't here yet | Now @Rover is | Hello | Hello Sam")
}

// remove deletes a message of c's, as an app that offers it does.
func remove(c *Client, chat, id string) {
	if err := c.Store.Update(func(tx *sql.Tx) error {
		_, err := c.post(tx, must(scanChat(tx.QueryRow(`SELECT `+chatCols+` FROM chats WHERE id=?`, chat))), Body{Kind: "delete", ReplyTo: id})
		return err
	}); err != nil {
		panic(err)
	}
	c.Sync(ctx, chat)
}

func TestDeletedMessages(t *testing.T) {
	p := newPlace(t)
	chat, all := p.meet("Robin", "Sam", "Lee")
	robin, sam, lee := all[0], all[1], all[2]
	snap := p.snapshot()
	asked := must(robin.Send(ctx, chat, "", "Red or blue?", ""))
	must(lee.Send(ctx, chat, "", "Blue", asked.ID))
	loose := must(robin.Send(ctx, chat, "", "Never mind the paint", ""))
	must(lee.Send(ctx, chat, "", "Fine", ""))
	last := must(robin.Send(ctx, chat, "", "Oops", ""))
	sam.Sync(ctx, "")
	if n := must(sam.Chat(chat)).Unread; n != 5 {
		t.Fatalf("Sam has %d unread", n)
	}
	for _, m := range []*Message{asked, loose, last} {
		remove(robin, chat, m.ID)
	}
	remove(sam, chat, must(lee.Messages(chat, 0, 50, ""))[1].ID) // which isn't Sam's to delete
	check := func(when string, c *Client) {
		t.Helper()
		c.Sync(ctx, "")
		ms := must(c.Messages(chat, 0, 50, ""))
		var talk []Message
		for _, m := range ms {
			if m.Kind == "message" {
				talk = append(talk, m)
			}
		}
		if len(talk) != 2 || !talk[0].Deleted || talk[0].Text != "" || talk[0].Replies == nil || talk[0].Replies.Count != 1 || talk[1].Text != "Fine" {
			t.Fatalf("%s: %+v", when, talk)
		}
		thread := must(c.Messages(chat, 0, 50, asked.ID))
		if len(thread) != 2 || !thread[0].Deleted || thread[1].Text != "Blue" || thread[1].ReplyTo.Excerpt != "Message deleted" {
			t.Errorf("%s, the thread: %+v", when, thread)
		}
		if ts := must(c.Threads(chat, "", 0)); len(ts) != 1 || !ts[0].Deleted {
			t.Errorf("%s, the threads: %+v", when, ts)
		}
		if v := must(c.Chat(chat)); v.Last.Text != "Fine" {
			t.Errorf("%s, the last one: %+v", when, v.Last)
		}
		for _, words := range []string{"paint", "blue?", "oops"} {
			for _, m := range must(c.Search(ctx, words, "", 0)).Messages {
				if m.ID != thread[1].ID {
					t.Errorf("%s, %q finds %+v", when, words, m)
				}
			}
		}
	}
	check("Sam", sam)
	if n := must(sam.Chat(chat)).Unread; n != 2 { // Blue and Fine
		t.Errorf("Sam has %d unread", n)
	}
	if got := texts(must(sam.CatchUp(ctx, chat, "", true, 0)).Messages); strings.Contains(got, "Oops") {
		t.Errorf("Sam catches up on %q", got)
	}
	if _, err := lee.React(ctx, chat, "", asked.ID, "👍", false); code(err) != "no_message" {
		t.Errorf("%v", err)
	}
	p.restore(snap)
	syncAll(all...)
	check("Lee after a restore", lee)
	check("Robin after a restore", robin)
}

func TestAListenerHearsOfGroups(t *testing.T) {
	p := newPlace(t)
	general, all := p.meet("Robin", "Sam")
	robin, sam := all[0], all[1]
	heard := make(chan *GroupView, 100)
	lctx, cancel := context.WithCancel(ctx)
	done := make(chan struct{})
	go func() {
		defer close(done)
		sam.Listen(lctx, ListenOptions{}, func(e Event) error {
			if e.Type == "group" {
				heard <- e.Group
			}
			return nil
		})
	}()
	defer func() { cancel(); <-done }()
	next := func(what string, is func(*GroupView) bool) {
		t.Helper()
		for late := time.After(10 * time.Second); ; {
			select {
			case g := <-heard:
				if is(g) {
					return
				}
			case <-late:
				t.Fatalf("never heard of %s", what)
			}
		}
	}
	sound := must(robin.StartIn(ctx, general, Starting{Title: "Sound"})).ID
	next("the group", func(g *GroupView) bool { return g.Title == "Tiny Kart" && g.General == general && len(g.Chats) == 1 })
	must(robin.Add(ctx, sound, []string{"Sam"}, false))
	next("Sound in it", func(g *GroupView) bool { return len(g.Chats) == 2 })
	must(robin.Send(ctx, sound, "", "Hum", ""))
	next("something unread", func(g *GroupView) bool { return g.Unread == 1 })
	must(robin.Leave(ctx, sound))
	sam.Leave(ctx, sound)
	next("the end of it", func(g *GroupView) bool { return g.State == Gone && g.ID == groupID(general) })
}

func TestAGroupYouComeBackToIsTheNewerOne(t *testing.T) {
	p := newPlace(t)
	general, all := p.meet("Robin", "Sam")
	robin, sam := all[0], all[1]
	for _, title := range []string{"Sound", "Ideas"} {
		must(robin.StartIn(ctx, general, Starting{Title: title, Unlisted: title == "Ideas", With: []string{"Sam"}}))
	}
	sam.Sync(ctx, "")
	in := must(sam.Groups())[0]
	must(sam.Leave(ctx, groupID(general)))
	left := must(sam.Groups())[0]
	must(sam.Join(ctx, p.invite(robin, general, ""), "", "", ""))
	back := must(sam.Groups())[0]
	if in.Changed >= left.Changed || left.Changed >= back.Changed {
		t.Errorf("in %d, left %d, back %d", in.Changed, left.Changed, back.Changed)
	}
}
