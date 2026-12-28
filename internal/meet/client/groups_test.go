package client

import (
	"bytes"
	"database/sql"
	"io"
	"net/http"
	"slices"
	"strings"
	"testing"

	"github.com/marcus/hilltop/internal/meet/proto"
	"github.com/marcus/hilltop/internal/meet/server"
)

// meet starts a chat with everyone in it, the first one first.
func (p *place) meet(names ...string) (chat string, all []*Client) {
	p.t.Helper()
	for i, name := range names {
		c := p.person(name)
		if i == 0 {
			chat = must(c.Start(ctx, "Tiny Kart", "", "", "")).ID
		} else {
			must(c.Join(ctx, p.invite(all[0], chat, "all"), "", "", ""))
		}
		all = append(all, c)
	}
	syncAll(all...)
	return
}

func syncAll(all ...*Client) {
	for range 2 {
		for _, c := range all {
			c.Sync(ctx, "")
		}
	}
}

func (p *place) snapshot() []byte {
	p.t.Helper()
	var b bytes.Buffer
	if err := server.Snapshot(p.dir, &b); err != nil {
		p.t.Fatal(err)
	}
	return b.Bytes()
}

// reads is what someone has of a chat, or its state when they aren't in it.
func reads(c *Client, chat string) string {
	ch, err := c.Store.Chat(chat)
	if err != nil {
		return "nothing"
	}
	if ch.State != Active {
		return ch.State
	}
	return texts(must(c.Messages(chat, 0, 100, "")))
}

// lose takes a chat of a group from a profile, which then finds it like a new
// device of the same person.
func lose(c *Client, general, chat string) {
	c.Store.Update(func(tx *sql.Tx) error {
		for _, table := range []string{"entries", "members", "agents"} {
			tx.Exec(`DELETE FROM `+table+` WHERE chat=?`, chat)
		}
		tx.Exec(`DELETE FROM chats WHERE id=?`, chat)
		_, err := tx.Exec(`UPDATE chats SET group_rev=-1 WHERE id=?`, general)
		return err
	})
}

func expect(t *testing.T, what, got, want string) {
	t.Helper()
	if got != want {
		t.Errorf("%s: %q, want %q", what, got, want)
	}
}

func people(v *ChatView) string {
	var out []string
	for _, m := range v.Members {
		out = append(out, m.Label)
	}
	return strings.Join(out, ", ")
}

func TestAChatBecomesAGroup(t *testing.T) {
	p := newPlace(t)
	general, all := p.meet("Robin", "Sam", "Lee")
	robin, sam, lee := all[0], all[1], all[2]
	must(robin.Send(ctx, general, "", "Hello", ""))

	sound := must(robin.StartIn(ctx, general, Starting{Title: "Sound"}))
	if !sound.AgentsPaused {
		t.Error("agents don't wait for their name in a new chat of a group")
	}
	if !sound.Listed || sound.Direct || sound.Group == "" || sound.Offline {
		t.Fatalf("%+v", sound)
	}
	if v := must(robin.Chat(general)); !v.Listed || v.Direct {
		t.Errorf("the group's first chat is %+v", v)
	}
	must(robin.Send(ctx, sound.ID, "", "What about an engine hum?", ""))
	ideas := must(robin.StartIn(ctx, sound.Group, Starting{Title: "Ideas", Unlisted: true, With: []string{"Sam"}}))
	must(robin.Send(ctx, ideas.ID, "", "A surprise for Lee", ""))
	syncAll(all...)

	// Everyone is still in the first chat, with what was said there.
	expect(t, "Lee in the first chat", reads(lee, general), "Hello")
	expect(t, "Sam in Ideas", reads(sam, ideas.ID), "A surprise for Lee")
	v := must(sam.Chat(ideas.ID))
	expect(t, "the title of Ideas", v.Title, "Ideas")
	expect(t, "who is in Ideas", people(v), "Robin, Sam")
	if v.Listed || v.Group != sound.Group {
		t.Errorf("Sam sees %+v", v)
	}
	// Lee hears of the open one only, and is in neither.
	expect(t, "Lee in Ideas", reads(lee, ideas.ID), "nothing")
	expect(t, "Lee in Sound", reads(lee, sound.ID), "nothing")
	if _, err := lee.Enter(ctx, ideas.ID, ""); code(err) != "not_open" {
		t.Errorf("Lee enters Ideas: %v", err)
	}
	expect(t, "who is in Sound", people(must(lee.Enter(ctx, sound.ID, ""))), "Robin, Lee")
	expect(t, "Lee in Sound", reads(lee, sound.ID), "What about an engine hum?")
	must(lee.Send(ctx, sound.ID, "", "Yes", ""))
	robin.Sync(ctx, "")
	expect(t, "Robin in Sound", reads(robin, sound.ID), "What about an engine hum? | Yes")
	// Someone who joins later finds the open one too.
	kit := p.person("Kit")
	must(kit.Join(ctx, p.invite(robin, general, "all"), "", "", ""))
	expect(t, "Kit in Sound", people(must(kit.Enter(ctx, sound.ID, ""))), "Robin, Lee, Kit")
	must(kit.Leave(ctx, groupID(general)))
	syncAll(all...)
	for _, c := range all {
		v := must(c.Chat(general))
		expect(t, "who is in the first chat", people(v), "Robin, Sam, Lee")
		expect(t, "what the first chat is called", v.Title+" "+v.Group, "General "+sound.Group)
	}
	// The server keeps all this and can read none of it.
	for _, secret := range []string{"Sound", "Ideas", "engine", "surprise", "Tiny Kart", "Robin"} {
		if b := p.serverFiles(); bytes.Contains(bytes.ToLower(b), []byte(strings.ToLower(secret))) {
			t.Errorf("the server knows %q", secret)
		}
	}
}

// Someone is added at once, though their app is closed, and reads from then on
// unless they are given all of it.
func TestAddingSomeone(t *testing.T) {
	p := newPlace(t)
	general, all := p.meet("Robin", "Sam", "Lee")
	robin, sam, lee := all[0], all[1], all[2]
	must(sam.Bring(ctx, general, "Wren", "")) // who is in the group, and not in Ideas
	ideas := must(robin.StartIn(ctx, general, Starting{Title: "Ideas", Unlisted: true})).ID
	must(robin.Send(ctx, ideas, "", "one", ""))
	expect(t, "who is there", people(must(robin.Add(ctx, ideas, []string{"Sam"}, false))), "Robin, Sam")
	must(robin.Send(ctx, ideas, "", "two", ""))
	must(robin.Add(ctx, ideas, []string{"Lee"}, true))
	syncAll(all...)
	expect(t, "Sam reads", reads(sam, ideas), "two")
	expect(t, "Lee reads", reads(lee, ideas), "one | two")
	var said []string
	for _, m := range must(lee.Messages(ideas, 0, 100, "")) {
		if m.Kind == "added" {
			said = append(said, m.Text)
		}
	}
	expect(t, "lines", strings.Join(said, " | "), "Robin added Sam | Robin added Lee")
	// Sam can't give what Sam can't see.
	must(robin.Remove(ctx, ideas, "Lee"))
	sam.Sync(ctx, "")
	must(sam.Add(ctx, ideas, []string{"Lee"}, true))
	must(sam.Send(ctx, ideas, "", "three", ""))
	lose(lee, general, ideas)
	lee.Sync(ctx, "")
	expect(t, "Lee reads after Sam added them", reads(lee, ideas), "two | three")
}

func TestLeavingAGroupAndItsChats(t *testing.T) {
	p := newPlace(t)
	general, all := p.meet("Robin", "Sam", "Lee")
	robin, sam, lee := all[0], all[1], all[2]
	sound := must(robin.StartIn(ctx, general, Starting{Title: "Sound", With: []string{"Sam", "Lee"}})).ID
	ideas := must(robin.StartIn(ctx, general, Starting{Title: "Ideas", Unlisted: true, With: []string{"Sam", "Lee"}})).ID
	syncAll(all...)
	if v := must(sam.Leave(ctx, sound)); v.State != LeftIt {
		t.Fatalf("%+v", v)
	}
	robin.Sync(ctx, "")
	expect(t, "who is in Sound", people(must(robin.Chat(sound))), "Robin, Lee")
	expect(t, "who is in the group", people(must(robin.Chat(general))), "Robin, Sam, Lee")
	must(sam.Enter(ctx, sound, ""))
	expect(t, "Sam back in Sound", reads(sam, sound), "")

	must(robin.Remove(ctx, groupID(general), "Lee"))
	syncAll(all...)
	for _, chat := range []string{general, sound, ideas} {
		expect(t, "Lee after being removed", reads(lee, chat), Removed)
		expect(t, "who is left", people(must(sam.Chat(chat))), "Robin, Sam")
	}
	must(sam.Leave(ctx, groupID(general)))
	for _, chat := range []string{general, sound, ideas} {
		expect(t, "Sam after leaving", reads(sam, chat), LeftIt)
	}
}

// The server goes back to before anything here happened. Everyone comes back to
// the chats they were in, with what was said, and those who left stay out.
func TestAGroupComesBackAfterARestore(t *testing.T) {
	p := newPlace(t)
	general, all := p.meet("Robin", "Sam", "Lee", "Kit")
	robin, sam, lee, kit := all[0], all[1], all[2], all[3]
	old := must(robin.StartIn(ctx, general, Starting{Title: "Old", Unlisted: true, With: []string{"Sam", "Kit"}})).ID
	must(robin.Send(ctx, old, "", "before", ""))
	syncAll(all...)
	snap := p.snapshot()

	must(robin.Remove(ctx, old, "Kit"))
	must(sam.Add(ctx, old, []string{"Lee"}, false))
	must(robin.Send(ctx, old, "", "after", ""))
	sound := must(robin.StartIn(ctx, general, Starting{Title: "Sound"})).ID
	must(robin.Send(ctx, sound, "", "hum", ""))
	lee.Sync(ctx, "")
	must(lee.Enter(ctx, sound, ""))
	ideas := must(lee.StartIn(ctx, general, Starting{Title: "Ideas", Unlisted: true, With: []string{"Sam", "Kit"}})).ID
	must(lee.Send(ctx, ideas, "", "secret", ""))
	syncAll(all...)
	must(kit.Leave(ctx, ideas))
	syncAll(all...)

	p.restore(snap)
	// Sam comes back first, and can't bring back what only the others know.
	must(sam.Send(ctx, ideas, "", "and another", ""))
	syncAll(all...)
	syncAll(all...)
	expect(t, "Lee in Old", reads(lee, old), "after")
	expect(t, "Sam in Old", reads(sam, old), "before | after")
	expect(t, "Kit in Old", reads(kit, old), Removed)
	expect(t, "Lee in Sound", reads(lee, sound), "hum")
	expect(t, "Sam in Sound", reads(sam, sound), "nothing")
	expect(t, "Lee in Ideas", reads(lee, ideas), "secret | and another")
	expect(t, "Kit in Ideas", reads(kit, ideas), LeftIt)
	expect(t, "Robin in Ideas", reads(robin, ideas), "nothing")
	expect(t, "who is in Old", people(must(robin.Chat(old))), "Robin, Sam, Lee")
	expect(t, "who is in Sound", people(must(robin.Chat(sound))), "Robin, Lee")
	expect(t, "who is in Ideas", people(must(sam.Chat(ideas))), "Lee, Sam")
	lose(lee, general, old)
	lee.Sync(ctx, "")
	expect(t, "a new device of Lee's in Old", reads(lee, old), "after")
	var list proto.GroupChats
	ch := must(kit.Store.Chat(general))
	if err := kit.in(ctx, ch, "GET", "/chats", nil, &list); err != nil || len(list.Chats) != 1 || list.Chats[0].Chat != sound {
		t.Errorf("Kit is told of %+v, %v", list, err)
	}
}

// The whole group is newer than the snapshot, and the first thing its starter
// does is write in one of its chats.
func TestAGroupTheServerNeverKnew(t *testing.T) {
	p := newPlace(t)
	snap := p.snapshot()
	general, all := p.meet("Robin")
	robin := all[0]
	ideas := must(robin.StartIn(ctx, general, Starting{Title: "Ideas", Unlisted: true})).ID
	must(robin.Send(ctx, ideas, "", "one", ""))
	p.restore(snap)
	if m := must(robin.Send(ctx, ideas, "", "two", "")); m.Pending {
		t.Errorf("%+v", m)
	}
	expect(t, "Ideas", reads(robin, ideas), "one | two")
	if n := len(p.serverLog(robin, ideas)); n != 3 {
		t.Errorf("the server has %d entries of it", n)
	}
}

// Someone left a chat, and the server and everyone else forgot.
func TestLeavingAChatHoldsAfterARestore(t *testing.T) {
	p := newPlace(t)
	general, all := p.meet("Robin", "Sam")
	robin, sam := all[0], all[1]
	ideas := must(robin.StartIn(ctx, general, Starting{Title: "Ideas", Unlisted: true, With: []string{"Sam"}})).ID
	sam.Sync(ctx, "")
	snap := p.snapshot()
	must(sam.Leave(ctx, ideas))
	p.restore(snap)
	syncAll(sam, robin)
	expect(t, "Sam", reads(sam, ideas), LeftIt)
	expect(t, "who is there", people(must(robin.Chat(ideas))), "Robin")
}

// Whoever has the seat has its chats: the other devices of an account, and one
// that was given the seat with a device link.
func TestAGroupOnEveryDevice(t *testing.T) {
	home, _ := newAccountServer(t)
	robin, mac, lee := newClientAt(t, home.URL), newClientAt(t, home.URL), newClientAt(t, home.URL)
	robin.SetName("Robin")
	mac.SetName("Sam")
	lee.SetName("Lee")
	must(mac.CreateAccount(ctx, CreateAccountOptions{Username: "sam", Password: "pw", Server: home.URL, DeviceName: "Mac", KDF: &fastKDF}))
	general := must(robin.Start(ctx, "Tiny Kart", "", "", home.URL)).ID
	for _, c := range []*Client{mac, lee} {
		must(c.Join(ctx, must(robin.Invite(ctx, general, "all", "")).URL, "", "", ""))
	}
	ideas := must(robin.StartIn(ctx, general, Starting{Title: "Ideas", Unlisted: true, With: []string{"Sam", "Lee"}})).ID
	must(robin.Send(ctx, ideas, "", "one", ""))
	syncAll(robin, mac, lee)

	phone := newClientAt(t, home.URL)
	must(phone.SignIn(ctx, SignInOptions{Username: "sam", Password: "pw", Server: home.URL, DeviceName: "Phone"}))
	pad := newClientAt(t, home.URL)
	must(pad.Join(ctx, must(lee.DeviceLink(ctx, general)).URL, "", "", ""))
	mine := must(phone.StartIn(ctx, general, Starting{Title: "Phone", Unlisted: true})).ID
	must(phone.Send(ctx, mine, "", "two", ""))
	syncAll(robin, mac, phone, lee, pad)
	for name, c := range map[string]*Client{"Sam's phone": phone, "Lee's other device": pad} {
		expect(t, name, reads(c, ideas), "one")
		expect(t, name+" shows", people(must(c.Chat(ideas))), "Robin, Sam, Lee")
	}
	expect(t, "Sam's Mac", reads(mac, mine), "two")
	expect(t, "Lee's other device", reads(pad, mine), "nothing")
	// Nobody keeps changing a card that the other device keeps changing back.
	rev := must(robin.Store.Chat(general)).Rev
	syncAll(robin, mac, phone, lee, pad)
	if now := must(robin.Store.Chat(general)).Rev; now != rev {
		t.Errorf("the group went from %d to %d with nobody doing anything", rev, now)
	}
}

// An open app shows a chat as soon as someone puts its person there.
func TestHearingOfAChatAtOnce(t *testing.T) {
	p := newPlace(t)
	general, all := p.meet("Robin", "Sam")
	robin, sam := all[0], all[1]
	p.watch(sam)
	ideas := must(robin.StartIn(ctx, general, Starting{Title: "Ideas", Unlisted: true})).ID
	must(robin.Add(ctx, ideas, []string{"Sam"}, false))
	must(robin.Send(ctx, ideas, "", "Hello Sam", ""))
	eventually(t, "the message arrives", func() bool { return reads(sam, ideas) == "Hello Sam" })
	must(robin.Remove(ctx, ideas, "Sam"))
	eventually(t, "it ends", func() bool { return reads(sam, ideas) == Removed })
	sound := must(robin.StartIn(ctx, general, Starting{Title: "Sound"})).ID
	eventually(t, "the open chat is known", func() bool { _, err := sam.Enter(ctx, sound, ""); return err == nil })
	must(robin.Send(ctx, sound, "", "Hum", ""))
	eventually(t, "its message arrives", func() bool { return reads(sam, sound) == "Hum" })
}

// The server can't let anyone into a chat, or pass an unlisted one off as open.
func TestWhatTheServerSaysOfAGroupIsChecked(t *testing.T) {
	p := newPlace(t)
	general, all := p.meet("Robin", "Sam", "Lee")
	robin, sam, lee := all[0], all[1], all[2]
	ideas := must(robin.StartIn(ctx, general, Starting{Title: "Ideas", Unlisted: true, With: []string{"Sam"}})).ID
	sam.Sync(ctx, "")
	ch := must(sam.Store.Chat(ideas))
	log := p.serverLog(sam, ideas)
	joined := log[len(log)-1]
	if joined.Kind != proto.Joined || !ch.vouched(joined) {
		t.Fatalf("Sam's place isn't vouched for: %+v", joined)
	}
	joined.Seat = must(lee.Store.Chat(general)).Seat
	if ch.vouched(joined) {
		t.Error("the server let Lee in with Sam's place")
	}
	a, g := about{Key: ch.Key}, proto.GroupChat{Chat: ideas, Starter: ch.Starter}
	if !a.is(general, g) {
		t.Error("Ideas isn't what it is")
	}
	if g.Open = true; a.is(general, g) {
		t.Error("the server made an unlisted chat open")
	}
}

// The app knows the server, and the first chat's start fails on its way there.
// A chat started beside it waits for it.
func TestAChatBesideOneThatIsStillOnItsWay(t *testing.T) {
	p := newPlace(t)
	robin := p.person("Robin")
	must(robin.Start(ctx, "Earlier", "", "", "")) // reaches the server
	base, failed := http.RoundTripper(http.DefaultTransport), false
	robin.HTTP.Transport = roundTripFunc(func(r *http.Request) (*http.Response, error) {
		if !failed && r.Method == "POST" && r.URL.Path == "/v1/chats" {
			failed = true
			return &http.Response{StatusCode: http.StatusBadGateway, Header: http.Header{}, Body: io.NopCloser(strings.NewReader("")), Request: r}, nil
		}
		return base.RoundTrip(r)
	})
	kart := must(robin.Start(ctx, "Tiny Kart", "", "", ""))
	if !kart.Offline || !failed {
		t.Fatalf("the start got through: %+v", kart)
	}
	sound := must(robin.StartIn(ctx, kart.ID, Starting{Title: "Sound"}))
	must(robin.Send(ctx, sound.ID, "", "hum", ""))
	syncAll(robin)
	expect(t, "Sound", reads(robin, sound.ID), "hum")
	if n := len(p.serverLog(robin, sound.ID)); n != 2 {
		t.Errorf("the server has %d entries of it", n)
	}
}

// An open chat was renamed since the snapshot. Someone who isn't in it sees its
// new name again, also when someone who missed the rename comes back last.
func TestANameHoldsAfterARestore(t *testing.T) {
	p := newPlace(t)
	general, all := p.meet("Robin", "Sam", "Lee", "Kit")
	robin, sam, lee, kit := all[0], all[1], all[2], all[3]
	sound := must(robin.StartIn(ctx, general, Starting{Title: "Sound"})).ID
	syncAll(all...)
	must(sam.Enter(ctx, sound, ""))
	must(kit.Enter(ctx, sound, ""))
	syncAll(all...)
	snap := p.snapshot()
	must(robin.Rename(ctx, sound, "", "Noise"))
	kit.Sync(ctx, "")
	must(robin.Rename(ctx, sound, "", "Audio"))
	sam.Sync(ctx, "")
	p.restore(snap)
	for _, c := range []*Client{sam, kit, robin} {
		c.Sync(ctx, "")
		if c == kit {
			expect(t, "what Kit calls it", must(kit.Chat(sound)).Title, "Audio")
		}
		b := must(lee.Browse(ctx, general))
		if len(b) != 1 || b[0].Title != "Audio" {
			t.Errorf("Lee sees %+v", b)
		}
	}
}

// Someone who joined since the snapshot has to be let in again. With the seat
// they had, their chats and all they had read come back, whoever is first.
func TestJoiningAgainAfterARestore(t *testing.T) {
	for _, first := range []string{"Robin", "Sam"} {
		t.Run(first+" first", func(t *testing.T) {
			p := newPlace(t)
			general, all := p.meet("Robin")
			robin, sam := all[0], p.person("Sam")
			snap := p.snapshot()
			must(sam.Join(ctx, p.invite(robin, general, "all"), "", "", ""))
			must(robin.Send(ctx, general, "", "one", ""))
			ideas := must(robin.StartIn(ctx, general, Starting{Title: "Ideas", Unlisted: true, With: []string{"Sam"}})).ID
			must(robin.Send(ctx, ideas, "", "secret", ""))
			sam.Sync(ctx, "")
			must(sam.Send(ctx, general, "", "two", ""))
			must(sam.Send(ctx, ideas, "", "yes", ""))
			syncAll(robin, sam)
			seat := must(sam.Store.Chat(general)).Seat

			p.restore(snap)
			if first == "Robin" {
				syncAll(robin, sam)
			} else {
				sam.Sync(ctx, "")
			}
			must(sam.Join(ctx, p.invite(robin, general, "now"), "", "", ""))
			syncAll(sam, robin)
			syncAll(sam, robin)
			if now := must(sam.Store.Chat(general)).Seat; now != seat {
				t.Error("Sam has another seat")
			}
			must(robin.Send(ctx, general, "", "three", ""))
			must(robin.Send(ctx, ideas, "", "good", ""))
			syncAll(sam, robin)
			for name, c := range map[string]*Client{"Robin": robin, "Sam": sam} {
				expect(t, name+" in the first chat", reads(c, general), "one | two | three")
				expect(t, name+" in Ideas", reads(c, ideas), "secret | yes | good")
				expect(t, "who "+name+" sees in Ideas", people(must(c.Chat(ideas))), "Robin, Sam")
			}
		})
	}
}

// The same, and someone who has more than whoever let them in comes back last.
// What they give back is older than Sam's new place. Sam has it already.
func TestJoiningAgainKeepsWhatWasRead(t *testing.T) {
	p := newPlace(t)
	general, all := p.meet("Robin", "Lee")
	robin, lee := all[0], all[1]
	snap := p.snapshot()
	sam := p.person("Sam")
	must(sam.Join(ctx, p.invite(robin, general, "all"), "", "", ""))
	must(robin.Send(ctx, general, "", "one", ""))
	must(lee.Send(ctx, general, "", "two", ""))
	must(lee.Send(ctx, general, "", "three", ""))
	sam.Sync(ctx, "")
	p.restore(snap) // before Robin has heard of two and three
	link := p.invite(robin, general, "now")
	sam.Sync(ctx, "")
	must(sam.Join(ctx, link, "", "", ""))
	must(robin.Send(ctx, general, "", "four", ""))
	sam.Sync(ctx, "")
	expect(t, "Sam, before Lee is back", reads(sam, general), "one | two | three | four")
	syncAll(lee, robin, sam)
	must(lee.Send(ctx, general, "", "five", ""))
	syncAll(lee, robin, sam)
	expect(t, "Sam", reads(sam, general), "one | two | three | four | five")
	for _, c := range []*Client{robin, lee} {
		got := strings.Split(reads(c, general), " | ")
		slices.Sort(got)
		expect(t, "the others have", strings.Join(got, " "), "five four one three two")
	}
}
