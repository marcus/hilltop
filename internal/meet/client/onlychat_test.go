package client

import (
	"bytes"
	"context"
	"database/sql"
	"encoding/json"
	"io"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/marcus/hilltop/internal/meet/proto"
)

// lets has someone in as a guest who can only chat.
func (p *place) lets(robin *Client, chat, name string) *Client {
	p.t.Helper()
	l := must(robin.InviteWith(ctx, chat, Inviting{History: "all", OnlyChat: true}))
	if l.URL == "" || !l.OnlyChat || l.Pending || l.State != "open" {
		p.t.Fatalf("a link for a guest: %+v", l)
	}
	c := p.person(name)
	if v := must(c.Join(ctx, l.URL, "", "", "")); !v.OnlyChat || v.CanLimit {
		p.t.Fatalf("%s joins and sees %+v", name, v)
	}
	return c
}

func (c *Client) waitingToGo() (n int) {
	c.Store.View(func(tx *sql.Tx) error { return tx.QueryRow(`SELECT COUNT(*) FROM outbox`).Scan(&n) })
	return
}

// onlyChatters are the members who can only chat, by name.
func onlyChatters(c *Client, chat string) string {
	var out []string
	for _, m := range must(c.Members(chat)) {
		if m.OnlyChat && m.State == "in" {
			out = append(out, m.Name)
		}
	}
	return strings.Join(out, ", ")
}

// refusedAll tries everything that takes more than chatting, as c.
func refusedAll(t *testing.T, when string, c *Client, chat, beside string) {
	t.Helper()
	for what, try := range map[string]func() error{
		"a link":                 func() error { return second(c.Invite(ctx, chat, "now", "")) },
		"a link with everything": func() error { return second(c.Invite(ctx, chat, "all", "")) },
		"a link for a guest":     func() error { return second(c.InviteWith(ctx, chat, Inviting{OnlyChat: true})) },
		"a link for an agent":    func() error { return second(c.Invite(ctx, beside, "now", "agent")) },
		"by username":            func() error { return second(c.InviteUser(ctx, chat, "lee", "")) },
		"a chat beside it":       func() error { return second(c.StartIn(ctx, chat, Starting{Title: "Pits"})) },
		"a direct chat":          func() error { return second(c.StartIn(ctx, chat, Starting{With: []string{"Robin"}})) },
		"adding someone":         func() error { return second(c.Add(ctx, beside, []string{"Kit"}, false)) },
		"an agent":               func() error { return second(c.Bring(ctx, chat, "Finch", "")) },
		"an agent they have":     func() error { return second(c.BringMine(ctx, chat, "Finch")) },
		"pause":                  func() error { return second(c.Pause(ctx, chat, "", true)) },
		"resume":                 func() error { return second(c.Pause(ctx, beside, "", false)) },
		"saying it of someone":   func() error { return second(c.OnlyChat(ctx, chat, "Kit", true)) },
		"lifting it":             func() error { return second(c.OnlyChat(ctx, chat, "Sam", false)) },
	} {
		if err := try(); code(err) != proto.ErrOnlyChat {
			t.Errorf("%s: %s: %v", when, what, err)
		}
	}
	if c.loadAccount() == nil {
		if _, err := c.DeviceLink(ctx, chat); code(err) != proto.ErrOnlyChat {
			t.Errorf("%s: a device link: %v", when, err)
		}
	}
	if n := c.waitingToGo(); n != 0 {
		t.Errorf("%s: %d things wait to be sent", when, n)
	}
}

func TestAGuestWhoOnlyChats(t *testing.T) {
	p := newPlace(t)
	chat, all := p.meet("Robin", "Kit")
	robin, kit := all[0], all[1]
	if v := must(robin.Chat(chat)); v.OnlyChat || !v.CanLimit {
		t.Errorf("Robin's own chat: %+v", v)
	}
	sound := must(robin.StartIn(ctx, chat, Starting{Title: "Sound"}))
	sam := p.lets(robin, chat, "Sam")
	must(sam.Enter(ctx, sound.ID, ""))
	syncAll(robin, kit, sam)
	refusedAll(t, "let in this way", sam, chat, sound.ID)
	for name, c := range map[string]*Client{"Robin": robin, "Kit": kit, "Sam": sam} {
		c.Sync(ctx, "")
		expect(t, name+" sees who only chats", onlyChatters(c, chat), "Sam")
		if c != kit {
			expect(t, name+" sees that in the other chat", onlyChatters(c, sound.ID), "Sam")
		}
	}
	if v := must(sam.Chat(sound.ID)); !v.OnlyChat {
		t.Errorf("Sam's other chat: %+v", v)
	}
	if v := must(sam.Group(chat)); !v.OnlyChat || v.CanLimit {
		t.Errorf("Sam's group: %+v", v)
	}
	// Robin has an agent for Sam's computer. It takes a computer of its own.
	if _, err := sam.Join(ctx, p.invite(robin, chat, "now"), "", "Finch", ""); code(err) != proto.ErrOnlyChat {
		t.Errorf("an agent on Sam's own seat: %v", err)
	}

	// All the rest works.
	for _, id := range []string{chat, sound.ID} {
		m := must(sam.Send(ctx, id, "", "hi", ""))
		must(sam.Send(ctx, id, "", "and a thread", m.ID))
		must(sam.React(ctx, id, "", m.ID, "👍", false))
		must(sam.Edit(ctx, id, "", m.ID, "hello"))
		must(sam.SendFiles(ctx, id, "", "", "", []string{p.file("corner.txt", []byte("tight"))}))
		must(sam.Delete(ctx, id, "", must(sam.Send(ctx, id, "", "oops", "")).ID))
	}
	must(sam.SetName("Samuel"))
	must(sam.SetIcon(ctx, chat, "", "bird-2"))
	must(sam.Leave(ctx, sound.ID))
	must(sam.Enter(ctx, sound.ID, ""))
	sam.Sync(ctx, "")
	robin.Sync(ctx, "")
	if got := reads(robin, chat); !strings.HasPrefix(got, "hello") {
		t.Errorf("Robin reads %q", got)
	}
	expect(t, "and sees who only chats", onlyChatters(robin, chat), "Samuel")

	// Lifted, while Sam's app hasn't heard of it.
	must(robin.OnlyChat(ctx, chat, "Samuel", false))
	p.invite(sam, chat, "now")
	// And told again. Sam's app finds out from the server.
	link := p.invite(sam, chat, "all")
	must(robin.OnlyChat(ctx, sound.Group, "Samuel", true))
	if _, err := sam.Invite(ctx, chat, "all", ""); code(err) != proto.ErrOnlyChat {
		t.Errorf("a link before Sam's app knew: %v", err)
	}
	refusedAll(t, "told later", sam, chat, sound.ID)
	if _, err := p.person("Lee").Join(ctx, link, "", "", ""); code(err) != proto.ErrLinkRevoked {
		t.Errorf("a link from before: %v", err)
	}
	if v := must(sam.Leave(ctx, groupID(chat))); v.State != LeftIt {
		t.Errorf("leaving: %+v", v)
	}
}

// The next in line takes over from the eldest, unless they can only chat.
func TestWhoCanRemoveAfterTheEldest(t *testing.T) {
	p := newPlace(t)
	chat, all := p.meet("Robin", "Sam", "Lee", "Kit")
	robin, sam, lee, kit := all[0], all[1], all[2], all[3]
	may := func(c *Client) string {
		c.Sync(ctx, "")
		var out []string
		for _, m := range must(c.Members(chat)) {
			if m.CanRemove != m.CanLimit {
				t.Errorf("%s: %+v", m.Name, m)
			}
			if m.CanRemove {
				out = append(out, m.Name)
			}
		}
		return strings.Join(out, ", ")
	}
	expect(t, "Robin can remove", may(robin), "Sam, Lee, Kit")
	expect(t, "Sam can remove", may(sam), "")
	if _, err := sam.OnlyChat(ctx, chat, "Kit", true); code(err) != "forbidden" {
		t.Errorf("Sam says it of Kit: %v", err)
	}
	if _, err := robin.OnlyChat(ctx, chat, "Robin", true); code(err) != "not_yourself" {
		t.Errorf("Robin says it of Robin: %v", err)
	}
	must(robin.OnlyChat(ctx, chat, "Sam", true))
	must(robin.Leave(ctx, chat))
	expect(t, "Sam can remove", may(sam), "")
	expect(t, "Lee can remove", may(lee), "Sam, Kit")
	if _, err := sam.Remove(ctx, chat, "Kit"); code(err) != "forbidden" {
		t.Errorf("Sam removes Kit: %v", err)
	}
	must(lee.OnlyChat(ctx, chat, "Kit", true))
	must(lee.Leave(ctx, chat))
	expect(t, "with only guests left, Sam can remove", may(sam), "")
	expect(t, "and Kit", may(kit), "")
	must(sam.Send(ctx, chat, "", "still here", ""))
	kit.Sync(ctx, "")
	expect(t, "Kit reads", reads(kit, chat), "still here")
	must(sam.Leave(ctx, chat))
}

// fromBefore makes a server answer as one from before this did: it says nothing
// of it, has no such address, and leaves out what it doesn't know. links counts
// those that got through.
func (p *place) fromBefore() (links *int) {
	links = new(int)
	inner := *p.handler.Load()
	var h http.Handler = http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if strings.HasSuffix(r.URL.Path, "/only-chat") {
			http.NotFound(w, r)
			return
		}
		if r.Method == "POST" && strings.HasSuffix(r.URL.Path, "/links") {
			*links++
			b, _ := io.ReadAll(r.Body)
			b = bytes.ReplaceAll(b, []byte(`,"only_chat":true`), nil)
			r.Body, r.ContentLength = io.NopCloser(bytes.NewReader(b)), int64(len(b))
		}
		if r.URL.Path != "/v1/health" {
			inner.ServeHTTP(w, r)
			return
		}
		h := proto.Health{Hilltop: "meeting-place", Protocol: 1, Accounts: 1, Groups: 1, Invitations: 1, Deletes: 1, Straight: true, Files: 100 << 20}
		w.Header().Set(proto.EpochHeader, must2(p.db.Epoch()))
		json.NewEncoder(w).Encode(h)
	})
	p.handler.Store(&h)
	return links
}

func must2(epoch, _ string, err error) string { return must(epoch, err) }

// One profile has a chat on a server that knows of this and one on a server from
// before. Each goes by its own.
func TestOnlyChattingGoesByTheChatsServer(t *testing.T) {
	now, before := newPlace(t), newPlace(t)
	updated := before.handler.Load()
	links := before.fromBefore()
	robin := now.person("Robin")
	here := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	there := must(robin.Start(ctx, "Boats", "", "", before.url)).ID
	sam := before.person("Sam")
	must(sam.Join(ctx, before.invite(robin, there, "all"), "", "", ""))
	robin.Sync(ctx, "")
	*links = 0

	if v := must(robin.Chat(there)); v.CanLimit {
		t.Error("it is offered where the server can't do it")
	}
	for what, err := range map[string]error{
		"a link":      second(robin.InviteWith(ctx, there, Inviting{OnlyChat: true})),
		"told later":  second(robin.OnlyChat(ctx, there, "Sam", true)),
		"and lifting": second(robin.OnlyChat(ctx, there, "Sam", false)),
	} {
		if code(err) != "old_server" {
			t.Errorf("%s: %v", what, err)
		}
	}
	if *links != 0 || robin.waitingToGo() != 0 || len(must(robin.Links(there))) != 1 {
		t.Errorf("%d links got there, and %d things wait", *links, robin.waitingToGo())
	}
	// All else is as it was, there and here.
	before.invite(robin, there, "now")
	must(sam.StartIn(ctx, there, Starting{Title: "Sails"}))
	must(sam.Pause(ctx, there, "", false))
	must(robin.Remove(ctx, there, "Sam"))
	guest := now.lets(robin, here, "Lee")
	if v := must(robin.Chat(here)); !v.CanLimit {
		t.Error("it isn't offered where the server can do it")
	}
	if _, err := guest.Invite(ctx, here, "", ""); code(err) != proto.ErrOnlyChat {
		t.Errorf("a guest here: %v", err)
	}
	must(guest.Start(ctx, "My own", "", "", before.url))

	// The server goes back to an older version while Robin's app runs. An open app
	// looks at a chat again when that says it changed.
	was := must(robin.Chat(here)).Changed
	links = now.fromBefore()
	if _, err := robin.InviteWith(ctx, here, Inviting{OnlyChat: true}); code(err) != "old_server" || *links != 0 {
		t.Errorf("after that: %v, and %d links got there", err, *links)
	}
	if v := must(robin.Chat(here)); v.CanLimit || v.Changed == was {
		t.Errorf("still offered: %v, and an open app hears of it: %v", v.CanLimit, v.Changed != was)
	}

	// And the other server is updated.
	was = must(robin.Chat(there)).Changed
	before.handler.Store(updated)
	robin.forgetPushesTo(before.url) // as when its stream comes back
	robin.Sync(ctx, there)
	if v := must(robin.Chat(there)); !v.CanLimit || v.Changed == was {
		t.Errorf("offered: %v, and an open app hears of it: %v", v.CanLimit, v.Changed != was)
	}
	was = must(robin.Chat(there)).Changed
	robin.forgetPushesTo(before.url)
	robin.Sync(ctx, there)
	if v := must(robin.Chat(there)); v.Changed != was {
		t.Error("the same answer again changed something")
	}
}

// A link for a guest goes at once or not at all. Left waiting, an older version
// that shares the profile would send it without the one word that matters.
func TestALinkForAGuestNeverWaits(t *testing.T) {
	p := newPlace(t)
	robin := p.person("Robin")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	none := func(when string, err error) {
		t.Helper()
		if code(err) != "offline" || robin.waitingToGo() != 0 || len(must(robin.Links(chat))) != 0 {
			t.Errorf("%s: %v, %d waiting, %d links", when, err, robin.waitingToGo(), len(must(robin.Links(chat))))
		}
	}
	p.down.Store(true)
	none("offline", second(robin.InviteWith(ctx, chat, Inviting{OnlyChat: true})))
	p.down.Store(false)
	undo := through(robin, func(r *http.Request, on func() (*http.Response, error)) (*http.Response, error) {
		if strings.HasSuffix(r.URL.Path, "/links") {
			return nil, io.ErrUnexpectedEOF
		}
		return on()
	})
	none("cut off", second(robin.InviteWith(ctx, chat, Inviting{OnlyChat: true})))
	undo()
	// A chat that itself was started offline goes first.
	p.down.Store(true)
	boats := must(robin.Start(ctx, "Boats", "", "", "")).ID
	p.down.Store(false)
	p.lets(robin, boats, "Sam")
}

// A version from before this tries things, is refused, and goes on.
func TestAnOlderAppIsRefusedAndGoesOn(t *testing.T) {
	p := newPlace(t)
	chat, all := p.meet("Robin", "Kit")
	robin := all[0]
	sound := must(robin.StartIn(ctx, chat, Starting{Title: "Sound"}))
	sam := p.lets(robin, chat, "Sam")
	must(sam.Enter(ctx, sound.ID, ""))
	kit := seatHere(all[1], chat)
	// It knows of no such thing, so nothing here stops it.
	older := func() {
		sam.Store.Update(func(tx *sql.Tx) error {
			_, err := tx.Exec(`UPDATE members SET only_chat=0`)
			return err
		})
	}
	older()
	for name, queue := range map[string]func(tx *sql.Tx) error{
		"a link": func(tx *sql.Tx) error {
			tx.Exec(`INSERT INTO links(chat, id, secret, history, state, made_by) VALUES(?,'0123456789abcdef0123456789abcdef',?,'all','open',?)`, chat, make([]byte, 32), "x")
			return enqueue(tx, chat, opLink, "0123456789abcdef0123456789abcdef")
		},
		"someone added": func(tx *sql.Tx) error {
			ref, _ := json.Marshal(placing{ID: "0123456789abcdef0123456789abcdef", Seat: kit})
			return enqueue(tx, sound.ID, opPlace, string(ref))
		},
	} {
		if err := sam.Store.Update(queue); err != nil {
			t.Fatal(name, err)
		}
	}
	for _, id := range []string{chat, sound.ID} {
		older()
		must(sam.Send(ctx, id, "", "after that", ""))
	}
	if sam.Sync(ctx, "") || sam.waitingToGo() != 0 {
		t.Errorf("%d things are stuck", sam.waitingToGo())
	}
	robin.Sync(ctx, "")
	expect(t, "Robin reads", reads(robin, chat), "after that")
	expect(t, "and in Sound", reads(robin, sound.ID), "after that")
	expect(t, "who is in Sound", people(must(robin.Chat(sound.ID))), "Robin, Sam")
}

// A profile that an older version kept up to date learns of it with the first
// look, though nothing has happened in the chat since.
func TestAnUpdatedAppLearnsWhoOnlyChats(t *testing.T) {
	p := newPlace(t)
	robin := p.person("Robin")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	sam := p.lets(robin, chat, "Sam")
	sam.Sync(ctx, "")
	sam.Store.Update(func(tx *sql.Tx) error { _, err := tx.Exec(`UPDATE members SET only_chat=0`); return err })
	before := must(sam.Chat(chat))
	sam.Sync(ctx, "")
	if v := must(sam.Chat(chat)); !v.OnlyChat || v.Changed == before.Changed {
		t.Errorf("after an update: %+v", v)
	}
	before = must(sam.Chat(chat))
	sam.Sync(ctx, "")
	if v := must(sam.Chat(chat)); v.Changed != before.Changed {
		t.Error("looking again changed something")
	}
}

// A guest who makes an account, signs in to one or gets another device is the
// same guest.
func TestAnAccountDoesNotLiftIt(t *testing.T) {
	p := newPlace(t)
	chat, all := p.meet("Robin", "Kit")
	robin := all[0]
	sound := must(robin.StartIn(ctx, chat, Starting{Title: "Sound"}))
	still := func(when string, c *Client, name string) {
		t.Helper()
		c.Sync(ctx, "")
		refusedAll(t, when, c, chat, sound.ID)
		robin.Sync(ctx, "")
		if got := onlyChatters(robin, chat); !strings.Contains(got, name) {
			t.Errorf("%s: Robin sees that %q only chat", when, got)
		}
	}
	// Sam makes one, which takes over the seat.
	sam := p.lets(robin, chat, "Sam")
	must(sam.Enter(ctx, sound.ID, ""))
	seat := seatHere(sam, chat)
	p.account(sam, "sam")
	still("Sam makes an account", sam, "Sam")
	if seatHere(sam, chat) != seat {
		t.Error("Sam has another seat")
	}
	still("Sam's other device", p.signIn("sam"), "Sam")

	// Lee has one already, and signs in where the chat is.
	p.account(p.person("Lee"), "lee")
	lee := p.lets(robin, chat, "Lee")
	must(lee.Enter(ctx, sound.ID, ""))
	seat = seatHere(lee, chat)
	if r := must(lee.SignIn(ctx, SignInOptions{Username: "lee", Password: "pw", Server: p.url})); r.ClaimedChats != 1 {
		t.Fatalf("signing in: %+v", r)
	}
	still("Lee signs in", lee, "Lee")
	if seatHere(lee, chat) != seat {
		t.Error("Lee has another seat")
	}
	still("Lee's other device", p.signIn("lee"), "Lee")

	// Pat is signed in before, and is invited by username.
	p.account(robin, "robin")
	pat := p.person("Pat")
	p.account(pat, "pat")
	must(robin.InviteUserWith(ctx, chat, "pat", Inviting{}))
	must(robin.InviteUserWith(ctx, chat, "pat", Inviting{OnlyChat: true})) // on second thought
	list := must(pat.Invitations(ctx))
	if len(list) != 1 {
		t.Fatalf("Pat's invitations: %+v", list)
	}
	if v := must(pat.Accept(ctx, list[0].ID, "", "")); !v.OnlyChat {
		t.Errorf("Pat joins: %+v", v)
	}
	must(pat.Enter(ctx, sound.ID, ""))
	still("Pat accepts", pat, "Pat")

	// On a closed server a guest makes none.
	kay := p.lets(robin, chat, "Kay")
	p.s.Closed = true
	if _, err := kay.CreateAccount(ctx, CreateAccountOptions{Username: "kay", Password: "pw", KDF: &fastKDF}); code(err) != proto.ErrForbidden {
		t.Errorf("Kay makes an account: %v", err)
	}
	if v := must(kay.Chat(chat)); !v.OnlyChat || v.State != Active {
		t.Errorf("Kay's chat: %+v", v)
	}
}

// It is in a snapshot from after it was said. One from before has forgotten it,
// until whoever may say it comes back.
func TestOnlyChattingComesBackAfterARestore(t *testing.T) {
	p := newPlace(t)
	chat, all := p.meet("Robin", "Sam", "Lee")
	robin, sam, lee := all[0], all[1], all[2]
	must(robin.OnlyChat(ctx, chat, "Sam", true))
	snap := p.snapshot()
	must(robin.OnlyChat(ctx, chat, "Lee", true))
	syncAll(all...)
	p.restore(snap)
	sam.Sync(ctx, "")
	if _, err := sam.Invite(ctx, chat, "all", ""); code(err) != proto.ErrOnlyChat {
		t.Errorf("Sam, whom the snapshot knows of: %v", err)
	}
	lee.Sync(ctx, "")
	link := p.invite(lee, chat, "all") // which nothing can stop yet
	robin.Sync(ctx, "")
	lee.Sync(ctx, "")
	expect(t, "who only chats once Robin is back", onlyChatters(lee, chat), "Sam, Lee")
	if _, err := lee.Invite(ctx, chat, "all", ""); code(err) != proto.ErrOnlyChat {
		t.Errorf("Lee: %v", err)
	}
	if _, err := p.person("Kit").Join(ctx, link, "", "", ""); code(err) != proto.ErrLinkRevoked {
		t.Errorf("the link from in between: %v", err)
	}
}

// Robin has two devices, and either can come back first to a restored server. The
// latest word on who can only chat holds, on or off, whichever device brings it.
func TestTheLatestWordHoldsAfterARestore(t *testing.T) {
	type day struct {
		p             *place
		chat          string
		mac, pad, kit *Client
		snap          []byte
	}
	// say has a person say it on the Mac. The iPad hears of it only with told.
	say := func(d *day, on bool) { must(d.mac.OnlyChat(ctx, d.chat, "Kit", on)) }
	told := func(d *day) { d.pad.Sync(ctx, "") }
	snap := func(d *day) { d.snap = d.p.snapshot() }
	restore := func(d *day) {
		clock := d.p.s.Now
		d.p.restore(d.snap)
		d.p.s.Now = clock
	}
	for name, x := range map[string]struct {
		do    func(d *day)
		after func(d *day) // once everyone has come back
		want  string
	}{
		"limited, lifted, snapshot":    {do: func(d *day) { say(d, true); told(d); say(d, false); snap(d); restore(d) }},
		"snapshot, limited, both know": {do: func(d *day) { snap(d); say(d, true); told(d); restore(d) }, want: "Kit"},
		"snapshot, limited, one knows": {do: func(d *day) { snap(d); say(d, true); restore(d) }, want: "Kit"},
		"limited, snapshot, lifted":    {do: func(d *day) { say(d, true); told(d); snap(d); say(d, false); restore(d) }},
		"snapshot, limited, lifted":    {do: func(d *day) { snap(d); say(d, true); told(d); say(d, false); restore(d) }},
		// The word that holds is what the snapshot has, and something else was said in between.
		"limited, snapshot, lifted, limited": {do: func(d *day) {
			say(d, true)
			snap(d)
			say(d, false)
			told(d)
			say(d, true)
			restore(d)
		}, want: "Kit"},
		"lifted after the restore": {do: func(d *day) {
			snap(d)
			say(d, true)
			told(d)
			restore(d)
			d.mac.Sync(ctx, "")
			say(d, false)
		}},
		"lifted after the restore, with the limit in the snapshot": {do: func(d *day) { say(d, true); told(d); snap(d); restore(d); say(d, false) }},
		"off, limited, restored to off, and off said again":        {do: func(d *day) { snap(d); say(d, true); told(d); restore(d); say(d, false) }},
		"the same by a device that never knew": {do: func(d *day) {
			snap(d)
			d.mac, d.pad = d.pad, d.mac
			say(d, true)
			d.mac, d.pad = d.pad, d.mac
			restore(d)
			say(d, false)
		}},
		"limited after the restore": {do: func(d *day) {
			say(d, true)
			say(d, false)
			told(d)
			say(d, true)
			say(d, false)
			snap(d)
			restore(d)
			say(d, true)
		}, want: "Kit"},
		"and once more": {
			do: func(d *day) {
				snap(d)
				say(d, true)
				told(d)
				restore(d)
				say(d, false)
				snap(d)
			},
			after: func(d *day) { restore(d) },
		},
	} {
		for i, first := range []string{"the Mac", "the iPad", "Kit", "the Mac", "the iPad", "Kit"} {
			clock := "" // the server's, which then stands still, so all that happens is at one time
			if i > 2 {
				clock = ", at one time"
			}
			if clock != "" && x.after != nil {
				continue // two restores need it to go on
			}
			t.Run(name+", first "+first+clock, func(t *testing.T) {
				p := newPlace(t)
				if clock != "" {
					now := time.Now()
					p.s.Now = func() time.Time { return now }
				}
				d := &day{p: p}
				chat, all := p.meet("Robin", "Kit")
				d.chat, d.mac, d.kit = chat, all[0], all[1]
				p.account(d.mac, "robin")
				d.pad = p.signIn("robin")
				syncAll(d.mac, d.pad, d.kit)
				x.do(d)
				settle := func() {
					order := map[string][]*Client{"the Mac": {d.mac, d.pad, d.kit}, "the iPad": {d.pad, d.mac, d.kit}, "Kit": {d.kit, d.pad, d.mac}}[first]
					for range 2 {
						for _, c := range order {
							c.Sync(ctx, "")
						}
					}
				}
				settle()
				if x.after != nil {
					x.after(d)
					settle()
				}
				for who, c := range map[string]*Client{"the Mac": d.mac, "the iPad": d.pad, "Kit": d.kit} {
					expect(t, who+" sees who only chats", onlyChatters(c, chat), x.want)
				}
				// Not only as shown: the server holds Kit to it, or doesn't.
				_, err := d.kit.Invite(ctx, chat, "now", "")
				if x.want != "" && code(err) != proto.ErrOnlyChat || x.want == "" && err != nil {
					t.Errorf("a link of Kit's: %v", err)
				}
				must(d.kit.Send(ctx, chat, "", "hi", ""))
			})
		}
	}
}

// Lifting it can make the guest the one who may say so. What else Lee said then
// still goes along.
func TestWhatComesBackWhenTheOldestIsLifted(t *testing.T) {
	p := newPlace(t)
	chat, all := p.meet("Robin", "Sam", "Lee", "Kit")
	robin, lee := all[0], all[2]
	must(robin.OnlyChat(ctx, chat, "Sam", true))
	must(robin.Leave(ctx, chat))
	syncAll(all[1:]...)
	snap := p.snapshot()
	must(lee.OnlyChat(ctx, chat, "Kit", true))
	must(lee.OnlyChat(ctx, chat, "Sam", false))
	p.restore(snap)
	lee.Sync(ctx, "")
	expect(t, "who only chats", onlyChatters(lee, chat), "Kit")
}

// An app is open while its server is updated. Nothing is said in the chat, and it
// still hears that it can offer this now.
func TestAnOpenAppHearsOfAnUpdatedServer(t *testing.T) {
	p := newPlace(t)
	updated := p.handler.Load()
	p.fromBefore()
	robin := p.person("Robin")
	chat := must(robin.Start(ctx, "Tiny Kart", "", "", "")).ID
	robin.Sync(ctx, "")

	events, done := make(chan Event, 64), make(chan struct{})
	lctx, cancel := context.WithCancel(ctx)
	go func() {
		defer close(done)
		robin.Listen(lctx, ListenOptions{}, func(e Event) error { events <- e; return nil })
	}()
	defer func() { cancel(); <-done }()
	until := func(what string, ok func(Event) bool) {
		t.Helper()
		for {
			select {
			case e := <-events:
				if ok(e) {
					return
				}
			case <-time.After(8 * time.Second):
				t.Fatalf("no event: %s", what)
			}
		}
	}
	until("online", func(e Event) bool { return e.Type == "connection" && *e.Online })
	if must(robin.Chat(chat)).CanLimit {
		t.Fatal("it is offered before")
	}
	p.down.Store(true)
	p.restartStreams()
	until("offline", func(e Event) bool { return e.Type == "connection" && !*e.Online })
	p.handler.Store(updated)
	p.down.Store(false)
	until("that it is offered", func(e Event) bool { return e.Type == "changed" && e.View.CanLimit })
}
