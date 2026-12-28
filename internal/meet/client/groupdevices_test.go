package client

import (
	"slices"
	"strings"
	"testing"
	"time"
)

// Someone who joined a group twice, on their own and with an account, has one
// seat after signing in. It is in every chat that either of the two was in.
func TestSigningInKeepsEveryChatOfAGroup(t *testing.T) {
	for _, kept := range []string{"account", "profile"} {
		t.Run("the seat of the "+kept, func(t *testing.T) {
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
			laptop.Sync(ctx, "")
			must(laptop.Bring(ctx, with, "Wren", ""))

			res := must(laptop.SignIn(ctx, SignInOptions{Username: "sam", Password: "pw", Server: p.url, DeviceName: "Laptop"}))
			if res.MergedChats != 1 {
				t.Fatalf("%+v", res)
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
			if later := must(robin.Chat(with)); n != 1 || people(later) != "Robin, Sam, Wren (Sam's agent)" {
				t.Errorf("Sam is in it %d times, and in the other chat %s", n, people(later))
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
