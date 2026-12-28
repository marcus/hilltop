package client

import (
	"database/sql"
	"errors"
	"net/http"
	"slices"
	"strings"
	"testing"
	"time"
)

// Someone who joined a group twice, on their own and with an account, has one
// seat after signing in. It is in every chat that either of the two was in.
// Where signing in is cut off, both seats stay until a later sync goes on.
func TestSigningInKeepsEveryChatOfAGroup(t *testing.T) {
	type cut struct {
		name, at    string // the request that fails
		after, lost bool   // only its answer is lost, and so is the connection
	}
	for _, x := range []struct {
		kept string
		cut
	}{
		{"account", cut{}},
		{"profile", cut{}},
		{"account", cut{"the hand-over fails", "/places", false, false}},
		{"profile", cut{"the hand-over fails", "/places", false, false}},
		{"account", cut{"the connection is lost at the hand-over", "/places", false, true}},
		{"profile", cut{"the connection is lost at the hand-over", "/places", false, true}},
		{"account", cut{"the connection is lost before the other seat ends", "/end", false, true}},
		{"profile", cut{"the connection is lost before the other seat ends", "/end", false, true}},
		{"account", cut{"the connection is lost once the other seat has ended", "/end", true, true}},
		{"profile", cut{"the connection is lost once the other seat has ended", "/end", true, true}},
	} {
		kept := x.kept
		t.Run(strings.TrimSuffix("the seat of the "+kept+", "+x.name, ", "), func(t *testing.T) {
			t.Parallel()
			p := newPlace(t)
			general, all := p.meet("Robin")
			robin, mac, laptop := all[0], p.person("Sam"), p.person("Sam")
			join := func(c *Client) { must(c.Join(ctx, p.invite(robin, general, "all"), "", "", "")) }
			first, second := mac, laptop
			if kept == "profile" {
				first, second = laptop, mac
			}
			join(first)
			join(second)
			p.account(mac, "sam")
			must(laptop.Bring(ctx, general, "Wren", ""))
			chats := map[string]string{}
			for name, c := range map[string]*Client{"Mac": mac, "Laptop": laptop} {
				ideas := must(c.StartIn(ctx, general, Starting{Title: name + " ideas", Unlisted: true})).ID
				must(c.Send(ctx, ideas, "", "Only on the "+name, ""))
				sound := must(c.StartIn(ctx, general, Starting{Title: name + " sound"})).ID
				chats[ideas], chats[sound] = "Only on the "+name, ""
			}
			robin.Sync(ctx, "")
			with := must(robin.StartIn(ctx, general, Starting{Title: "Later", Unlisted: true})).ID
			must(robin.Send(ctx, with, "", "Before Sam", ""))
			mine := must(laptop.Store.Chat(general)).Seat
			robin.Add(ctx, with, []string{mine[:12]}, false)
			must(robin.Send(ctx, with, "", "With Sam", ""))
			chats[with] = "With Sam"
			macs := must(robin.StartIn(ctx, general, Starting{Title: "Colours", Unlisted: true})).ID
			robin.Add(ctx, macs, []string{must(mac.Store.Chat(general)).Seat[:12]}, false)
			chats[macs] = ""
			mac.Sync(ctx, "")
			must(mac.Bring(ctx, macs, "Finch", ""))
			laptop.Sync(ctx, "")
			must(laptop.Bring(ctx, with, "Wren", ""))

			// Whose seat is kept doesn't depend on whose clock is right.
			must(0, laptop.Store.Update(func(tx *sql.Tx) error {
				_, err := tx.Exec(`UPDATE chats SET created=created+3600000 WHERE id=?`, general)
				return err
			}))
			had := map[*Client][]string{}
			for _, c := range []*Client{mac, laptop} {
				c.Sync(ctx, "")
				for id := range chats {
					if _, err := c.Chat(id); err == nil {
						had[c] = append(had[c], id)
					}
				}
			}
			online, lost := http.DefaultTransport, false
			if x.at != "" {
				laptop.HTTP.Transport = roundTripFunc(func(r *http.Request) (*http.Response, error) {
					if lost {
						return nil, errors.New("offline")
					}
					if r.Method != "POST" || !strings.HasSuffix(r.URL.Path, x.at) {
						return online.RoundTrip(r)
					}
					if lost = x.lost; x.after {
						if res, err := online.RoundTrip(r); err == nil {
							res.Body.Close()
						}
					}
					return nil, errors.New("offline")
				})
			}
			res := must(laptop.SignIn(ctx, SignInOptions{Username: "sam", Password: "pw", Server: p.url, DeviceName: "Laptop"}))
			if (res.MergedChats == 1) != (x.at == "") {
				t.Errorf("%d merged", res.MergedChats)
			}
			if x.at != "" {
				syncAll(laptop, mac)
				for c, ids := range had {
					for _, id := range ids {
						if v, err := c.Chat(id); !x.after && (err != nil || v.State != Active) {
							t.Errorf("%s: a chat is gone meanwhile: %v %+v", c.Account().DeviceName, err, v)
						}
					}
				}
				laptop.HTTP.Transport = online
			}
			syncAll(laptop, mac, robin)
			for _, c := range []*Client{mac, laptop} {
				for id, want := range chats {
					if v, err := c.Chat(id); err != nil || v.State != Active {
						t.Errorf("%s: a chat is gone: %v %+v", c.Account().DeviceName, err, v)
					} else if want != "" {
						expect(t, v.Title, reads(c, id), want)
					}
				}
			}
			n := 0
			for _, m := range must(robin.Members(general)) {
				if m.Name == "Sam" && m.State == "in" {
					n++
				}
			}
			if n != 1 {
				t.Errorf("Sam is in it %d times", n)
			}
			for id, want := range map[string]string{with: "Robin, Sam, Wren (Sam's agent)", macs: "Robin, Sam, Finch (Sam's agent)"} {
				if got := people(must(robin.Chat(id))); got != want {
					t.Errorf("in another chat there is %s", got)
				}
			}
		})
	}
}

// What someone chooses for a chat of a group on one device holds on the others,
// also on one that hears of the chat only afterwards.
func TestChoicesForAChatInAGroupOnEveryDevice(t *testing.T) {
	p := newPlace(t)
	general, all := p.meet("Robin")
	robin := all[0]
	p.account(robin, "robin")
	early := p.signIn("robin")
	sound := must(robin.StartIn(ctx, general, Starting{Title: "Sound"}))
	must(robin.Wake(sound.ID, "", "everything", 0))
	must(robin.Pin(sound.ID, true))
	must(robin.Pin(sound.Group, true))
	must(robin.Bring(ctx, sound.ID, "Wren", ""))
	robin.Sync(ctx, "")
	late := p.signIn("robin")
	for name, c := range map[string]*Client{"a device from before": early, "a new device": late} {
		syncAll(c)
		v, g := must(c.Chat(sound.ID)), must(c.Group(general))
		if mode := must(c.Wake(sound.ID, "", "", 0)).Mode; mode != "everything" || v.PinnedAt == 0 || g.PinnedAt == 0 || !slices.Contains(v.Agents, "Wren") {
			t.Errorf("%s: %s, pinned %d and %d, agents %v", name, mode, v.PinnedAt, g.PinnedAt, v.Agents)
		}
	}
	must(late.Pin(sound.Group, false))
	must(late.Wake(sound.ID, "", "nothing", 0))
	syncAll(late, robin)
	if mode := must(robin.Wake(sound.ID, "", "", 0)).Mode; mode != "nothing" || must(robin.Group(general)).PinnedAt != 0 {
		t.Errorf("%s, and the group is still pinned", mode)
	}
}

// A chat or a group forgotten on one device is gone from the others too, and can
// come back.
func TestForgettingOnEveryDevice(t *testing.T) {
	p := newPlace(t)
	general, all := p.meet("Robin", "Sam")
	robin, sam := all[0], all[1]
	p.account(sam, "sam")
	phone := p.signIn("sam")
	sound := must(robin.StartIn(ctx, general, Starting{Title: "Sound", With: []string{"Sam"}})).ID
	must(robin.StartIn(ctx, general, Starting{Title: "Ideas", Unlisted: true, With: []string{"Sam"}}))
	syncAll(sam, phone)
	has := func(want string) {
		t.Helper()
		syncAll(sam, phone)
		for _, c := range []*Client{sam, phone} {
			var got []string
			for _, v := range must(c.Chats()) {
				got = append(got, v.Title+" "+v.State)
			}
			expect(t, c.Account().DeviceName, strings.Join(got, ", "), want)
		}
	}
	has("General active, Sound active, Ideas active")
	must(sam.Leave(ctx, sound))
	if err := sam.Forget(sound); err != nil {
		t.Fatal(err)
	}
	has("General active, Ideas active")
	// A phone whose clock is behind still gets it back.
	phone.Now = func() time.Time { return time.Now().Add(-time.Hour) }
	must(sam.Enter(ctx, sound, ""))
	has("General active, Ideas active, Sound active")

	must(sam.Leave(ctx, groupID(general)))
	syncAll(phone)
	if err := sam.Forget(groupID(general)); err != nil {
		t.Fatal(err)
	}
	has("")
}

// The group is on another server than Sam's account. Sam's other devices are in
// it and in its chats all the same.
func TestAGroupOnAnotherServer(t *testing.T) {
	home, _ := newAccountServer(t)
	p := newPlace(t)
	general, all := p.meet("Robin")
	robin := all[0]
	mac, phone := newClientAt(t, home.URL), newClientAt(t, home.URL)
	mac.SetName("Sam")
	must(mac.CreateAccount(ctx, CreateAccountOptions{Username: "sam", Password: "pw", Server: home.URL, DeviceName: "Mac", KDF: &fastKDF}))
	must(phone.SignIn(ctx, SignInOptions{Username: "sam", Password: "pw", Server: home.URL, DeviceName: "Phone"}))
	must(mac.Join(ctx, p.invite(robin, general, "all"), "", "", ""))
	ideas := must(robin.StartIn(ctx, general, Starting{Title: "Ideas", Unlisted: true, With: []string{"Sam"}})).ID
	must(robin.Send(ctx, ideas, "", "one", ""))
	syncAll(mac, phone, robin)
	expect(t, "Sam's phone in Ideas", reads(phone, ideas), "one")
	sound := must(phone.StartIn(ctx, general, Starting{Title: "Sound"})).ID
	must(phone.Send(ctx, sound, "", "hum", ""))
	must(phone.Send(ctx, ideas, "", "two", ""))
	syncAll(mac, phone, robin)
	expect(t, "Sam's Mac in Ideas", reads(mac, ideas), "one | two")
	expect(t, "Sam's Mac in Sound", reads(mac, sound), "hum")
	// A device that is taken off the account is out of all of it, and the
	// others stay in.
	must(mac.RemoveDevice(ctx, RemoveDeviceOptions{DeviceID: phone.Account().DeviceID, Password: "pw"}))
	was := must(phone.Store.Chat(ideas))
	if err := phone.call(ctx, "GET", was.Server, "/v1/chats/"+ideas+"/log?after=0", was.Credential, nil, nil); refusal(err) == "" {
		t.Errorf("the removed phone still reads Ideas: %v", err)
	}
	must(mac.Send(ctx, ideas, "", "three", ""))
	robin.Sync(ctx, "")
	expect(t, "Robin in Ideas", reads(robin, ideas), "one | two | three")
}

// A new name reaches every chat of a group. What someone has read, looks for
// and was sent is the same in each as in any chat.
func TestAChatInAGroupIsLikeAnyOther(t *testing.T) {
	p := newPlace(t)
	p.enablePush() // devices tell each other what was read only where a phone can hear it
	general, all := p.meet("Robin", "Sam")
	robin, sam := all[0], all[1]
	p.account(sam, "sam")
	ideas := must(robin.StartIn(ctx, general, Starting{Title: "Ideas", Unlisted: true, With: []string{"Sam"}})).ID
	path, sum := p.huge("engine.wav")
	m := must(robin.SendFiles(ctx, ideas, "", "A hum for later", "", []string{path}))
	must(robin.Send(ctx, ideas, "", "And a squeak", ""))
	sam.Sync(ctx, "")
	phone := p.signIn("sam")
	phone.Sync(ctx, "")

	found := must(sam.Search(ctx, "squeak", "", 0))
	if len(found.Messages) != 1 || found.Messages[0].Chat != ideas || found.Messages[0].Group != "Tiny Kart" {
		t.Errorf("found %+v", found)
	}
	if s := must(sam.Shared(ideas, "", "", 0, 0)); len(s.Files) != 1 {
		t.Errorf("shared: %+v", s)
	}
	p.listen(robin, "")
	files, err := sam.Fetch(ctx, ideas, m.ID, "", "", nil)
	same(t, files, err, sum)

	if v := must(phone.Chat(ideas)); v.Unread != 2 {
		t.Errorf("the phone has %d unread", v.Unread)
	}
	must(sam.CatchUp(ctx, ideas, "", false, 0))
	must(sam.PublishReadMark(ctx))
	must(phone.SyncReadMarks(ctx))
	if v := must(phone.Chat(ideas)); v.Unread != 0 {
		t.Errorf("read on the Mac, and the phone has %d unread", v.Unread)
	}

	must(robin.SetName("Robin B"))
	must(robin.SetUsualIcon("fox-2"))
	syncAll(robin, sam)
	for _, id := range []string{general, ideas} {
		v := must(sam.Chat(id))
		expect(t, "who is in "+v.Title, people(v), "Robin B, Sam")
		expect(t, "Robin's icon in "+v.Title, v.Members[0].Icon, "fox-2")
	}
}
