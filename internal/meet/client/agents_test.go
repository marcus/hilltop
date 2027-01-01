package client

import (
	"bytes"
	"context"
	"database/sql"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/marcus/hilltop/internal/cryptokit"
	"github.com/marcus/hilltop/internal/meet/proto"
)

// who lists the members of a chat who are in it, with what is known of agents.
func who(c *Client, chat string) string {
	var out []string
	for _, m := range must(c.Members(chat)) {
		if m.State != "in" {
			continue
		}
		s := m.Name
		if m.Waiting {
			s += " waits"
		}
		if m.Listening != nil {
			s += fmt.Sprintf(" listening=%v", *m.Listening)
		}
		out = append(out, s)
	}
	return strings.Join(out, ", ")
}

// ending is the last of what a chat shows, lines and all.
func ending(c *Client, chat string, n int) string {
	var out []string
	for _, m := range must(c.Messages(chat, 0, n, "")) {
		out = append(out, m.Text)
	}
	return strings.Join(out, " | ")
}

func listed(c *Client) string {
	var out []string
	for _, a := range must(c.Agents()) {
		out = append(out, fmt.Sprintf("%s on %q here=%v in %d", a.Name, a.Device, a.Here, len(a.Chats)))
	}
	return strings.Join(out, ", ")
}

// Wren and Finch each have a computer of their own. Sam invited Wren, who
// invited Finch, and also Lee, who is a person and nobody's.
func TestAnAgentLeavesWithItsHuman(t *testing.T) {
	p := newPlace(t)
	chat, all := p.meet("Robin", "Sam")
	robin, sam := all[0], all[1]
	wren, finch, lee := p.person(""), p.person(""), p.person("Lee")
	undo := through(wren, func(r *http.Request, next func() (*http.Response, error)) (*http.Response, error) {
		if strings.HasSuffix(r.URL.Path, "/join") { // as an older version joins
			b, _ := io.ReadAll(r.Body)
			b = bytes.Replace(b, []byte(`,"agent":true`), nil, 1)
			r.Body, r.ContentLength = io.NopCloser(bytes.NewReader(b)), int64(len(b))
		}
		return next()
	})
	must(wren.Join(ctx, p.invite(sam, chat, "all"), "", "Wren", ""))
	undo()
	must(finch.Join(ctx, p.invite(wren, chat, "all"), "", "Finch", ""))
	must(lee.Join(ctx, p.invite(wren, chat, "all"), "", "", ""))
	syncAll(all...)
	if got := p.rows(`SELECT agent FROM seats ORDER BY joined`); strings.Join(got, "") != "00110" {
		t.Fatalf("the server knows of agents: %v", got)
	}

	kart := must(robin.StartIn(ctx, chat, Starting{Title: "Paint", Unlisted: true, With: []string{"Sam", "Wren", "Finch"}})).ID
	sound := must(robin.StartIn(ctx, chat, Starting{Title: "Sound", With: []string{"Wren"}})).ID
	expect(t, "Paint at first", who(robin, kart), "Robin, Sam, Wren waits, Finch waits")
	syncAll(robin, sam, wren, finch)
	expect(t, "Paint", who(robin, kart), "Robin, Sam, Wren, Finch")
	must(sam.Leave(ctx, kart))
	syncAll(robin, wren, finch)
	expect(t, "Paint without Sam", who(robin, kart), "Robin")
	expect(t, "how it reads", ending(robin, kart, 3), "Sam left | Wren (Sam's agent) left | Finch (Sam's agent) left")
	expect(t, "Wren has", reads(wren, kart), LeftIt)
	expect(t, "Tiny Kart", who(robin, chat), "Robin, Sam, Wren, Finch, Lee")

	// Wren goes alone, and Finch is still Sam's.
	must(wren.Leave(ctx, groupID(chat)))
	expect(t, "without Wren", names(robin, chat), "Robin, Sam, Finch, Lee")
	old := p.snapshot()
	must(sam.Leave(ctx, groupID(chat)))
	expect(t, "without Sam", names(robin, chat), "Robin, Lee")
	expect(t, "Sound", names(robin, sound), "Robin")
	finch.Sync(ctx, "")
	expect(t, "Finch has", reads(finch, chat), LeftIt)

	// A restored server hears of both again.
	p.restore(old)
	expect(t, "after a restore", names(robin, chat), "Robin, Lee")
	if got := p.rows(`SELECT state FROM seats WHERE chat=? ORDER BY joined`, chat); strings.Join(got, " ") != "in left left left in" {
		t.Fatalf("seats: %v", got)
	}
}

// Signing in gives up one of two seats of the same person, who stays, and so do
// their agents.
func TestAgentsStayWhenTheirHumanSignsIn(t *testing.T) {
	for _, first := range []string{"Mac", "Laptop"} {
		t.Run(first+" first", func(t *testing.T) {
			p := newPlace(t)
			chat, all := p.meet("Robin")
			mac, laptop, wren := p.person("Sam"), p.person("Sam"), p.person("")
			seats := []*Client{mac, laptop}
			if first == "Laptop" {
				seats = []*Client{laptop, mac}
			}
			for _, c := range seats {
				must(c.Join(ctx, p.invite(all[0], chat, "all"), "", "", ""))
			}
			must(wren.Join(ctx, p.invite(seats[1], chat, "all"), "", "Wren", "")) // of the seat given up
			p.account(mac, "sam")
			must(laptop.SignIn(ctx, SignInOptions{Username: "sam", Password: "pw", Server: p.url, DeviceName: "Laptop"}))
			expect(t, "still there", names(all[0], chat), "Robin, Sam, Wren")
			mac.Sync(ctx, "")
			must(mac.Leave(ctx, chat))
			expect(t, "gone", names(all[0], chat), "Robin")
		})
	}
}

// Robin adds Scout while Sam's computer is off.
func TestAddAnAgentWhoseComputerIsOff(t *testing.T) {
	p := newPlace(t)
	chat, all := p.meet("Robin", "Sam", "Lee")
	robin, sam, lee := all[0], all[1], all[2]
	must(sam.Bring(ctx, chat, "Scout", "comet-1"))
	must(sam.Bring(ctx, chat, "Pip", ""))
	syncAll(all...)

	paint := must(robin.StartIn(ctx, chat, Starting{Title: "Paint", Unlisted: true})).ID
	if _, err := robin.Add(ctx, paint, []string{"Scout"}, false); code(err) != "needs_human" {
		t.Fatalf("without Sam: %v", err)
	}
	must(robin.Add(ctx, paint, []string{"Scout", "Sam", "Lee"}, false))
	must(robin.Add(ctx, paint, []string{"Scout"}, false)) // once is enough
	must(robin.Send(ctx, paint, "", "Hello all", ""))
	must(robin.Send(ctx, paint, "", "@Scout which red?", ""))
	lee.Sync(ctx, "")
	for _, c := range []*Client{robin, lee} {
		expect(t, "Paint", who(c, paint), "Robin, Sam, Scout waits, Lee")
	}
	expect(t, "how it reads", ending(robin, paint, 3), "Robin added Scout (Sam's agent) | Hello all | @Scout which red?")

	l := p.listen(sam, "Scout")
	if w := l.next(5 * time.Second); w == nil || w.Reason != "mention" || texts(w.Messages) != "@Scout which red?" {
		t.Fatalf("Scout woke for %+v", w)
	}
	eventually(t, "Scout is there", func() bool { robin.Sync(ctx, ""); return who(robin, paint) == "Robin, Sam, Scout, Lee" })
	if m := must(robin.Members(paint))[2]; m.Icon != "comet-1" {
		t.Errorf("Scout has %q", m.Icon)
	}
	if w := l.next(time.Second); w != nil {
		t.Fatalf("Scout woke again for %+v", w)
	}

	// Sam takes Scout out, and out it stays.
	must(sam.Dismiss(ctx, paint, "Scout"))
	syncAll(all...)
	expect(t, "without Scout", who(robin, paint), "Robin, Sam, Lee")
	must(robin.Add(ctx, paint, []string{"Pip"}, false))
	must(sam.Dismiss(ctx, chat, "Pip")) // out of the group, so out of what it was added to
	syncAll(all...)
	expect(t, "without Pip", who(robin, paint), "Robin, Sam, Lee")
	expect(t, "Tiny Kart", who(robin, chat), "Robin, Sam, Scout, Lee")
}

// Sam has a Scout on the Mac and another on the phone, and brings each from
// the other.
func TestBringAnAgentFromAnotherDevice(t *testing.T) {
	p := newPlace(t)
	mac := p.person("Sam")
	p.account(mac, "sam")
	phone := p.signIn("sam")
	first := must(mac.Start(ctx, "Tiny Kart", "", "", "")).ID
	must(mac.Bring(ctx, first, "Scout", "comet-1"))
	other := must(phone.Start(ctx, "Maps", "", "", "")).ID
	must(phone.Bring(ctx, other, "Scout", ""))
	must(phone.Bring(ctx, other, "Pip", ""))
	syncAll(mac, phone)
	expect(t, "on the Mac", listed(mac), `Scout on "Mac" here=true in 1, Pip on "Phone" here=false in 1, Scout on "Phone" here=false in 1`)

	empty := must(phone.Start(ctx, "Paint", "", "", "")).ID
	if _, err := phone.BringMine(ctx, empty, "scout"); code(err) != "ambiguous" {
		t.Fatalf("two Scouts: %v", err)
	}
	if _, err := phone.BringMine(ctx, empty, "Wren"); code(err) != "no_agent" {
		t.Fatalf("no Wren: %v", err)
	}
	var id string
	for _, a := range must(phone.Agents()) {
		if a.Name == "Scout" && !a.Here {
			id = a.ID
		}
	}
	must(phone.BringMine(ctx, empty, id))
	must(phone.BringMine(ctx, empty, "Pip"))
	must(phone.Send(ctx, empty, "", "@Scout are you up?", ""))
	expect(t, "before the Mac is on", who(phone, empty), "Sam, Pip, Scout waits")
	if m := must(phone.Members(empty))[2]; m.DeviceName != "Mac" || m.Icon != "comet-1" || !m.Mine {
		t.Errorf("Scout is %+v", m)
	}

	// The Scout that lives here isn't the one that was asked.
	here := p.listen(phone, "Scout")
	there := p.listen(mac, "Scout")
	if w := there.next(5 * time.Second); w == nil || w.Chat != empty || texts(w.Messages) != "@Scout are you up?" {
		t.Fatalf("the Mac's Scout woke for %+v", w)
	}
	eventually(t, "Scout is there", func() bool {
		phone.Sync(ctx, "")
		return strings.Contains(listed(phone), `Scout on "Mac" here=false in 2`)
	})
	must(phone.Send(ctx, empty, "", "@Scout and now?", ""))
	if w := there.next(5 * time.Second); w == nil {
		t.Fatal("the Mac's Scout slept on")
	}
	if w := here.next(time.Second); w != nil {
		t.Fatalf("the phone's Scout woke for %+v", w)
	}

	// Into a chat of a group is into the group.
	sound := must(phone.StartIn(ctx, other, Starting{Title: "Sound"})).ID
	must(phone.BringMine(ctx, sound, "Pip"))
	if _, err := phone.BringMine(ctx, sound, id); code(err) != "name_taken" {
		t.Fatalf("two Scouts in one chat: %v", err)
	}
	must(mac.Bring(ctx, first, "Finch", ""))
	phone.Sync(ctx, "")
	must(phone.BringMine(ctx, sound, "Finch"))
	mac.Sync(ctx, "")
	syncAll(phone, mac)
	for _, chat := range []string{other, sound} {
		if got := who(phone, chat); !strings.Contains(got, "Finch") || strings.Contains(got, "waits") {
			t.Errorf("Finch isn't there: %s", got)
		}
	}
}

// Signing out and in again makes this computer a new device, and Scout still
// lives on it.
func TestAnAgentLivesWhereItListens(t *testing.T) {
	p := newPlace(t)
	mac := p.person("Sam")
	p.account(mac, "sam")
	phone := p.signIn("sam")
	chat := must(mac.Start(ctx, "Tiny Kart", "", "", "")).ID
	must(mac.Bring(ctx, chat, "Scout", ""))
	phone.Sync(ctx, "")
	must(mac.SignOut(ctx))
	must(mac.SignIn(ctx, SignInOptions{Username: "sam", Password: "pw", Server: p.url, DeviceName: "Mac"}))
	p.listen(mac, "Scout")
	expect(t, "listening", listed(mac), `Scout on "Mac" here=true in 1`)
	other := must(phone.Start(ctx, "Maps", "", "", "")).ID
	eventually(t, "Scout comes", func() bool {
		phone.Sync(ctx, "")
		phone.BringMine(ctx, other, "Scout")
		return who(phone, other) == "Sam, Scout"
	})
}

func TestWhetherSomethingListens(t *testing.T) {
	p := newPlace(t)
	chat, all := p.meet("Robin", "Sam")
	robin, sam := all[0], all[1]
	must(sam.Bring(ctx, chat, "Scout", ""))
	robin.Sync(ctx, "")
	app := p.process(sam.Store.Dir(), "")
	seen := make(chan string, 64)
	lctx, stop := context.WithCancel(ctx)
	done := make(chan struct{})
	go func() {
		defer close(done)
		app.Listen(lctx, ListenOptions{}, func(e Event) error {
			if e.Type == "changed" {
				seen <- who(app, chat)
			}
			return nil
		})
	}()
	defer func() { stop(); <-done }()
	tells := func(want string) {
		t.Helper()
		for {
			select {
			case got := <-seen:
				if got == want {
					return
				}
			case <-time.After(5 * time.Second):
				t.Fatalf("the app never heard %q, and now it is %q", want, who(app, chat))
			}
		}
	}
	expect(t, "before anything listens", who(app, chat), "Robin, Sam, Scout")
	time.Sleep(200 * time.Millisecond)
	l := p.listen(sam, "scout")
	expect(t, "listening", who(app, chat), "Robin, Sam, Scout listening=true")
	tells("Robin, Sam, Scout listening=true")
	expect(t, "from Robin's", who(robin, chat), "Robin, Sam, Scout")
	l.cancel()
	<-l.done
	expect(t, "stopped", who(app, chat), "Robin, Sam, Scout listening=false")
	tells("Robin, Sam, Scout listening=false")

	// One that takes turns is busy with its answer for a while.
	must(robin.Send(ctx, chat, "", "@Scout ready?", ""))
	if err := sam.Listen(ctx, ListenOptions{As: "Scout", WakesOnly: true, Once: true, WakeDelay: time.Millisecond}, func(Event) error { return nil }); err != nil {
		t.Fatal(err)
	}
	expect(t, "answering", who(app, chat), "Robin, Sam, Scout")
	other := p.listen(sam, "Scout") // which doesn't take turns
	other.cancel()
	<-other.done
	expect(t, "still answering", who(app, chat), "Robin, Sam, Scout")
	late := app.Now
	app.Now = func() time.Time { return late().Add(backWithin) }
	expect(t, "never came back", who(app, chat), "Robin, Sam, Scout listening=false")
}

// signInAgain signs a computer out and in, which makes it a new device.
func (p *place) signInAgain(c *Client) {
	p.t.Helper()
	must(c.SignOut(ctx))
	must(c.SignIn(ctx, SignInOptions{Username: "sam", Password: "pw", Server: p.url, DeviceName: "Mac"}))
}

// An agent wakes in every chat it is in, whatever the device was called when it
// came there.
func TestAnAgentWakesWhereverItCameFrom(t *testing.T) {
	wakes := func(p *place, c *Client, in ...string) {
		p.t.Helper()
		l := p.listen(c, "Scout")
		for _, chat := range in {
			must(c.Send(ctx, chat, "", "@Scout here?", ""))
			if w := l.next(5 * time.Second); w == nil || w.Chat != chat {
				p.t.Errorf("in %s Scout woke for %+v", c.title(chat), w)
			}
		}
	}
	begin := func(t *testing.T) (p *place, mac, phone *Client, old string) {
		p = newPlace(t)
		mac = p.person("Sam")
		p.account(mac, "sam")
		phone = p.signIn("sam")
		old = must(mac.Start(ctx, "Old", "", "", "")).ID
		must(mac.Bring(ctx, old, "Scout", ""))
		phone.Sync(ctx, "")
		return
	}
	t.Run("signed in again", func(t *testing.T) {
		p, mac, phone, old := begin(t)
		p.signInAgain(mac)
		fresh := must(mac.Start(ctx, "New", "", "", "")).ID
		must(mac.Bring(ctx, fresh, "Scout", ""))
		phone.Sync(ctx, "")
		for _, c := range []*Client{mac, phone} {
			if all := must(c.Agents()); len(all) != 1 || len(all[0].Chats) != 2 {
				t.Errorf("one Scout is %s", listed(c))
			}
		}
		wakes(p, mac, old, fresh)
	})
	t.Run("signed in again before this was kept", func(t *testing.T) {
		p, mac, _, old := begin(t)
		p.signInAgain(mac)
		mac.Store.Update(func(tx *sql.Tx) error {
			_, err := tx.Exec(`UPDATE agents SET device_id='before'`)
			tx.Exec(`DELETE FROM config WHERE key=?`, wasDeviceConfig)
			return err
		})
		fresh := must(mac.Start(ctx, "New", "", "", "")).ID
		must(mac.Bring(ctx, fresh, "Scout", ""))
		wakes(p, mac, old, fresh)
	})
	t.Run("brought from another", func(t *testing.T) {
		p, mac, phone, old := begin(t)
		other := must(phone.Start(ctx, "Other", "", "", "")).ID
		must(phone.Bring(ctx, other, "Scout", ""))
		mac.Sync(ctx, "")
		wakes(p, mac, old, other)
	})
}

// Scout is added while its computer signs out and in again.
func TestAnAgentComesAfterSigningInAgain(t *testing.T) {
	for _, when := range []string{"before", "after"} {
		t.Run(when, func(t *testing.T) {
			p := newPlace(t)
			chat, all := p.meet("Robin", "Sam")
			robin, mac := all[0], all[1]
			p.account(mac, "sam")
			must(mac.Bring(ctx, chat, "Scout", ""))
			phone := p.signIn("sam")
			robin.Sync(ctx, "")
			maps := must(phone.Start(ctx, "Maps", "", "", "")).ID
			var paint string
			add := func() {
				paint = must(robin.StartIn(ctx, chat, Starting{Title: "Paint", Unlisted: true, With: []string{"Sam", "Scout"}})).ID
				must(phone.BringMine(ctx, maps, "Scout"))
			}
			if when == "before" {
				must(mac.SignOut(ctx))
				add()
				must(mac.SignIn(ctx, SignInOptions{Username: "sam", Password: "pw", Server: p.url, DeviceName: "Mac"}))
			} else {
				p.signInAgain(mac)
				add()
			}
			mac.Sync(ctx, "")
			p.listen(mac, "Scout")
			eventually(t, "Scout is there", func() bool {
				syncAll(robin, phone)
				return who(robin, paint) == "Robin, Sam, Scout" && who(phone, maps) == "Sam, Scout"
			})
		})
	}
}

// Nothing answers for the Scout that was asked for, so it can be asked again.
func TestBringAnAgentWhoseDeviceIsGone(t *testing.T) {
	p := newPlace(t)
	mac := p.person("Sam")
	p.account(mac, "sam")
	phone := p.signIn("sam")
	chat := must(mac.Start(ctx, "Tiny Kart", "", "", "")).ID
	must(mac.Bring(ctx, chat, "Scout", ""))
	phone.Sync(ctx, "")
	maps := must(phone.Start(ctx, "Maps", "", "", "")).ID
	must(phone.BringMine(ctx, maps, "Scout"))
	laptop := p.signIn("sam")
	p.listen(laptop, "Scout")
	eventually(t, "Scout lives on the laptop", func() bool {
		phone.Sync(ctx, "")
		_, err := phone.BringMine(ctx, maps, "Scout")
		return err == nil && who(phone, maps) == "Sam, Scout"
	})
}

// Wren has a computer of its own, and Sam is its human. It is in an unlisted
// chat only while Sam is.
func TestAnAgentIsNeverInAnUnlistedChatWithoutItsHuman(t *testing.T) {
	begin := func(t *testing.T) (p *place, robin, sam, wren *Client, chat string) {
		p = newPlace(t)
		chat, all := p.meet("Robin", "Sam")
		robin, sam, wren = all[0], all[1], p.person("")
		must(wren.Join(ctx, p.invite(sam, chat, "all"), "", "Wren", ""))
		syncAll(all...)
		return
	}
	paint := func(robin, sam *Client, chat string) string {
		id := must(robin.StartIn(ctx, chat, Starting{Title: "Paint", Unlisted: true, With: []string{"Sam"}})).ID
		sam.Sync(ctx, "")
		must(sam.Leave(ctx, id))
		return id
	}
	t.Run("added after Sam left", func(t *testing.T) {
		_, robin, sam, wren, chat := begin(t)
		id := paint(robin, sam, chat)
		if _, err := robin.Add(ctx, id, []string{"Wren"}, false); code(err) != "needs_human" {
			t.Errorf("adding Wren: %v", err)
		}
		// An app that hasn't heard finds out from the server.
		if err := robin.Store.Update(func(tx *sql.Tx) error {
			tx.Exec(`UPDATE members SET state='in' WHERE chat=? AND seat=?`, id, must(sam.Store.Chat(chat)).Seat)
			ch, err := scanChat(tx.QueryRow(`SELECT `+chatCols+` FROM chats WHERE id=?`, id))
			if err != nil {
				return err
			}
			return robin.putIn(tx, ch, []string{"Wren"}, false)
		}); err != nil {
			t.Fatal(err)
		}
		expect(t, "Paint", names(robin, id), "Robin")
		wren.Sync(ctx, "")
		expect(t, "Wren has", reads(wren, id), "nothing")
	})
	t.Run("started by Wren", func(t *testing.T) {
		_, robin, sam, wren, chat := begin(t)
		if _, err := wren.StartIn(ctx, chat, Starting{Title: "Paint", Unlisted: true, With: []string{"Robin"}}); code(err) != "needs_human" {
			t.Errorf("without Sam: %v", err)
		}
		if _, err := wren.StartIn(ctx, chat, Starting{With: []string{"Robin"}}); code(err) != "needs_human" {
			t.Errorf("with Robin alone: %v", err)
		}
		id := must(wren.StartIn(ctx, chat, Starting{Title: "Paint", Unlisted: true, With: []string{"Robin", "Sam"}})).ID
		syncAll(robin, sam)
		expect(t, "with Sam", who(robin, id), "Wren, Sam, Robin")
		must(wren.Send(ctx, id, "", "Hello", ""))
		sam.Sync(ctx, "")
		expect(t, "Sam reads", reads(sam, id), "Hello")
		must(sam.Leave(ctx, id))
		expect(t, "without Sam", names(robin, id), "Robin")

		// Nor when its app is one that doesn't ask.
		first := must(wren.Store.Chat(chat))
		a := about{Key: cryptokit.Random(cryptokit.KeySize), Title: "Alone"}
		ch := beside(first, a, proto.ChatIn(chat, first.Seat, false, proto.KeyID(a.Key)), first.Seat, false, wren.now())
		if err := wren.sendStart(ctx, ch); refusal(err) != proto.ErrBadRequest {
			t.Errorf("starting it alone: %v", err)
		}
	})
}

// Sam brought Wren from a seat that was given up when they signed in, before
// servers knew of agents. So nothing says that Wren is Sam's any more, and an
// update takes it out of nothing.
func TestAnAgentWhoseHumanIsForgottenStays(t *testing.T) {
	for _, group := range []bool{false, true} {
		t.Run(fmt.Sprintf("group=%v", group), func(t *testing.T) {
			p := newPlace(t)
			chat, all := p.meet("Robin")
			robin, mac, laptop, wren := all[0], p.person("Sam"), p.person("Sam"), p.person("")
			for _, c := range []*Client{mac, laptop} {
				must(c.Join(ctx, p.invite(robin, chat, "all"), "", "", ""))
			}
			must(wren.Join(ctx, p.invite(laptop, chat, "all"), "", "Wren", ""))
			p.account(mac, "sam")
			in := []string{chat}
			if group {
				robin.Sync(ctx, "")
				in = append(in, must(robin.StartIn(ctx, chat, Starting{Title: "Sound", With: []string{"Wren"}})).ID)
				wren.Sync(ctx, "")
			}
			db := must(sql.Open("sqlite", "file:"+filepath.Join(p.dir, "server.db")+"?_pragma=busy_timeout(5000)"))
			must(db.Exec(`UPDATE seats SET agent=0`))
			must(0, db.Close())
			undo := through(laptop, func(r *http.Request, next func() (*http.Response, error)) (*http.Response, error) {
				if strings.HasSuffix(r.URL.Path, "/end") {
					var e proto.EndRequest
					json.NewDecoder(r.Body).Decode(&e)
					e.GoesOn = ""
					b, _ := json.Marshal(e)
					r.Body, r.ContentLength = io.NopCloser(bytes.NewReader(b)), int64(len(b))
				}
				return next()
			})
			must(laptop.SignIn(ctx, SignInOptions{Username: "sam", Password: "pw", Server: p.url, DeviceName: "Laptop"}))
			undo()
			if got := p.rows(`SELECT state||agent FROM seats WHERE chat=? ORDER BY joined`, chat); strings.Join(got, " ") != "in0 in0 left0 in0" {
				t.Fatalf("before the update: %v", got)
			}

			l := p.listen(wren, "Wren")
			eventually(t, "the server knows what Wren is", func() bool {
				return strings.Join(p.rows(`SELECT agent FROM seats WHERE chat=? ORDER BY joined`, chat), "") == "0001"
			})
			for _, id := range in {
				if got := names(robin, id); !strings.HasSuffix(got, ", Wren") {
					t.Errorf("there are %s", got)
				}
				must(robin.Send(ctx, id, "", "@Wren still here?", ""))
				if w := l.next(5 * time.Second); w == nil || w.Chat != id {
					t.Errorf("Wren woke for %+v", w)
				}
			}
			paint := must(robin.StartIn(ctx, chat, Starting{Title: "Paint", Unlisted: true, With: []string{"Wren"}, GroupTitle: "Tiny Kart"})).ID
			expect(t, "Paint", names(robin, paint), "Robin, Wren")
			ideas := must(wren.StartIn(ctx, chat, Starting{Title: "Ideas", Unlisted: true, With: []string{"Robin"}})).ID
			expect(t, "Ideas", names(robin, ideas), "Wren, Robin")
		})
	}
}

// The restored server still has the seat that Sam's laptop gave up, and Wren as
// that one's.
func TestAnAgentStaysWhenASignInIsForgotten(t *testing.T) {
	for _, first := range []string{"Robin", "Wren", "Sam"} {
		t.Run(first+" first", func(t *testing.T) {
			p := newPlace(t)
			chat, all := p.meet("Robin")
			mac, laptop, wren := p.person("Sam"), p.person("Sam"), p.person("")
			for _, c := range []*Client{mac, laptop} {
				must(c.Join(ctx, p.invite(all[0], chat, "all"), "", "", ""))
			}
			must(wren.Join(ctx, p.invite(laptop, chat, "all"), "", "Wren", ""))
			p.account(mac, "sam")
			robin := all[0]
			paint := must(robin.StartIn(ctx, chat, Starting{Title: "Paint", Unlisted: true, With: []string{seatHere(laptop, chat), "Wren"}})).ID
			syncAll(robin, mac, laptop, wren)
			old := p.snapshot()
			must(laptop.SignIn(ctx, SignInOptions{Username: "sam", Password: "pw", Server: p.url, DeviceName: "Laptop"}))
			expect(t, "before", names(robin, chat), "Robin, Sam, Wren")
			syncAll(mac, wren)
			p.restore(old)
			order := map[string][]*Client{"Robin": {robin, wren, mac}, "Wren": {wren, mac, robin}, "Sam": {mac, robin, wren}}[first]
			syncAll(order...)
			syncAll(order...)
			expect(t, "Tiny Kart", names(robin, chat), "Robin, Sam, Wren")
			expect(t, "Paint", names(robin, paint), "Robin, Wren, Sam")
			must(mac.Leave(ctx, groupID(chat)))
			expect(t, "without Sam", names(robin, chat), "Robin")
		})
	}
}

func seatHere(c *Client, chat string) string { return must(c.Store.Chat(chat)).Seat }

// Wren runs on Sam's computer, and reads no more than Sam can.
func TestAnAgentReadsNoMoreThanItsHuman(t *testing.T) {
	p := newPlace(t)
	chat, all := p.meet("Robin", "Sam")
	robin, sam, wren := all[0], all[1], p.person("")
	must(wren.Join(ctx, p.invite(sam, chat, "all"), "", "Wren", ""))
	robin.Sync(ctx, "")
	paint := must(robin.StartIn(ctx, chat, Starting{Title: "Paint", Unlisted: true})).ID
	must(robin.Send(ctx, paint, "", "Before Sam", ""))
	must(robin.Add(ctx, paint, []string{"Sam"}, false))
	must(robin.Send(ctx, paint, "", "After Sam", ""))
	must(robin.Add(ctx, paint, []string{"Wren"}, true))
	syncAll(sam, wren)
	expect(t, "Sam", reads(sam, paint), "After Sam")
	expect(t, "Wren", reads(wren, paint), "After Sam")

	both := must(robin.StartIn(ctx, chat, Starting{Title: "Both", Unlisted: true})).ID
	must(robin.Send(ctx, both, "", "At the start", ""))
	must(robin.Add(ctx, both, []string{"Wren", "Sam"}, true))
	syncAll(sam, wren)
	expect(t, "Sam, with all", reads(sam, both), "At the start")
	expect(t, "Wren, with all", reads(wren, both), "At the start")
}

func TestSayHelloIsOnlyADraftForTheAgentsPerson(t *testing.T) {
	p := newPlace(t)
	robin, sam, chat := p.two()
	previous := must(sam.Send(ctx, chat, "", "We’re testing the lighthouse turn.", ""))
	hello := must(sam.Bring(ctx, chat, "Wren", "")).Hello
	if hello == nil || hello.Agent != "Wren" || !strings.Contains(hello.Text, "what we were just talking about") {
		t.Fatalf("local greeting: %+v", hello)
	}
	if last := must(sam.Messages(chat, 0, 1, "")); len(last) != 1 || last[0].ID != hello.Event || last[0].Kind != "agent" {
		t.Fatalf("the arrival is still the last line: %+v", last)
	}
	robin.Sync(ctx, chat)
	if must(robin.Chat(chat)).Hello != nil {
		t.Fatal("offered to someone else")
	}
	l := p.listen(p.process(sam.Store.Dir(), ""), "Wren")
	sent := must(sam.Send(ctx, chat, "", hello.Text, ""))
	if w := l.next(5 * time.Second); w == nil || w.Reason != "mention" || len(w.Messages) != 1 || w.Messages[0].ID != sent.ID || len(w.Context) != 1 || w.Context[0].ID != previous.ID {
		t.Fatalf("ordinary mention with context: %+v", w)
	}
	if must(sam.Chat(chat)).Hello != nil {
		t.Fatal("offered again after sending")
	}

	away := p.person("")
	must(away.Join(ctx, p.invite(sam, chat, "now"), "", "Sparrow", ""))
	syncAll(sam, robin)
	remote := must(sam.Chat(chat)).Hello
	if remote == nil || remote.Agent != "Sparrow" || !strings.Contains(remote.Text, "@Sparrow") || strings.Contains(remote.Text, "talking about") || must(robin.Chat(chat)).Hello != nil || must(away.Chat(chat)).Hello != nil {
		t.Fatalf("remote agent without the previous conversation: %+v", remote)
	}
	if v := must(robin.Bring(ctx, chat, "Sparrow", "")); v.Hello != nil {
		t.Fatal("would mention two agents")
	}
	if v := must(sam.Bring(ctx, chat, "Everyone", "")); v.Hello != nil {
		t.Fatal("would notify the whole chat")
	}
}
