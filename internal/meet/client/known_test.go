package client

import (
	"strings"
	"testing"
)

// asksIn is the invitation at the end of a chat, as an app would show it.
func asksIn(t *testing.T, c *Client, chat string) *GroupInvitation {
	t.Helper()
	c.Sync(ctx, "")
	ms := must(c.Messages(chat, 0, 100, ""))
	if len(ms) == 0 || ms[len(ms)-1].Invitation == nil || ms[len(ms)-1].Announcement != nil {
		t.Fatalf("no invitation at the end of %+v", ms)
	}
	return ms[len(ms)-1].Invitation
}

// Sam starts a group with Kit, whom he knows from another one. Kit has it as a
// message from Sam, and is in the group only after pressing Join.
func TestInviteSomeoneYouKnow(t *testing.T) {
	p := newPlace(t)
	kart, all := p.meet("Sam", "Kit", "Lee")
	sam, kit, lee := all[0], all[1], all[2]
	comic := must(sam.Start(ctx, "Comic Reader", "", "", "")).ID

	v := must(sam.InvitePerson(ctx, comic, "kit", ""))
	if v.State != "sent" || v.Name != "Kit" || v.Contact == "" {
		t.Fatalf("sent: %+v", v)
	}
	again := must(sam.InvitePerson(ctx, comic, v.Contact, ""))
	if *again != *v {
		t.Fatalf("again: %+v, want %+v", again, v)
	}
	direct := must(sam.Chat(v.Chat))
	if !direct.Direct || direct.Group != groupID(kart) || people(direct) != "Sam, Kit" {
		t.Fatalf("where it went: %+v", direct)
	}
	if ls := must(sam.Links(comic)); len(ls) != 1 || ls[0].State != "open" || ls[0].ForPerson == nil || ls[0].ForPerson.Name != "Kit" {
		t.Fatalf("Sam's links: %+v", ls)
	}

	i := asksIn(t, kit, v.Chat)
	if i.Title != "Comic Reader" || i.Group != groupID(comic) || i.Chat != "" {
		t.Fatalf("what Kit sees: %+v", i)
	}
	n := 0
	for _, m := range must(kit.Messages(v.Chat, 0, 100, "")) {
		if m.Invitation != nil {
			n++
		}
	}
	if n != 1 {
		t.Fatalf("Kit was asked %d times", n)
	}
	if reads(kit, comic) != "nothing" {
		t.Fatal("Kit is in the group without having joined")
	}
	lee.Sync(ctx, "")
	if _, err := lee.Chat(v.Chat); code(err) != "no_chat" {
		t.Fatalf("Lee knows of the chat between the two: %v", err)
	}
	// An older version shows the same as an announcement or in words.
	ms := must(kit.Messages(v.Chat, 0, 100, ""))
	if text := ms[len(ms)-1].Text; !strings.HasPrefix(text, "**Join Comic Reader**") || !strings.Contains(text, "[Join]("+i.URL+")") {
		t.Fatalf("in words: %q", text)
	}

	joined := must(kit.Join(ctx, i.URL, "", "", ""))
	if joined.ID != comic || people(joined) != "Sam, Kit" {
		t.Fatalf("joined: %+v", joined)
	}
	if i = asksIn(t, kit, v.Chat); i.Chat != comic {
		t.Fatalf("afterwards: %+v", i)
	}
	sam.Sync(ctx, "")
	if ls := must(sam.Links(comic)); ls[0].State != "used" {
		t.Fatalf("afterwards Sam's links: %+v", ls)
	}
	if _, err := sam.InvitePerson(ctx, comic, "Kit", ""); code(err) != "already_in" {
		t.Fatalf("someone who is there: %v", err)
	}
	if _, err := sam.InvitePerson(ctx, comic, "Noor", ""); code(err) != "not_known" {
		t.Fatalf("a stranger: %v", err)
	}
}

// A chat that only the two are in is theirs already, and nothing is started.
// One with more in it stays what it is for the others.
func TestInvitationsStartNoMoreThanTheyNeed(t *testing.T) {
	p := newPlace(t)
	synth, two := p.meet("Sam", "Noor")
	sam, noor := two[0], two[1]
	comic := must(sam.Start(ctx, "Comic Reader", "", "", "")).ID
	if v := must(sam.InvitePerson(ctx, comic, "Noor", "")); v.Chat != synth {
		t.Fatalf("it went to %s, not to the chat of the two", v.Chat)
	}
	if gs := must(sam.Groups()); len(gs) != 0 {
		t.Fatalf("groups: %+v", gs)
	}

	unnamed := must(sam.Start(ctx, "", "", "", "")).ID
	mika, lee := p.person("Mika"), p.person("Lee")
	must(mika.Join(ctx, p.invite(sam, unnamed, "now"), "", "", ""))
	must(lee.Join(ctx, p.invite(sam, unnamed, "now"), "", "", ""))
	syncAll(sam, mika, lee, noor)
	v := must(sam.InvitePerson(ctx, comic, "Mika", ""))
	if d := must(sam.Chat(v.Chat)); !d.Direct {
		t.Fatalf("Mika's went to %+v", d)
	}
	lee.Sync(ctx, "")
	if gs := must(lee.Groups()); len(gs) != 0 || must(lee.Chat(unnamed)).Title != "Sam and Mika" {
		t.Fatalf("Lee sees a change: %+v", gs)
	}
	p.down.Store(true)
	if _, err := sam.InvitePerson(ctx, comic, "Lee", ""); code(err) != "offline" {
		t.Fatalf("offline: %v", err)
	}
}

// What the list says under a group: how many open chats there are to join.
func TestHowManyChatsThereAreToJoin(t *testing.T) {
	p := newPlace(t)
	general, all := p.meet("Robin", "Sam")
	robin, sam := all[0], all[1]
	sound := must(robin.StartIn(ctx, general, Starting{Title: "Sound"})).ID
	must(robin.StartIn(ctx, general, Starting{Title: "Trailer"}))
	must(robin.StartIn(ctx, general, Starting{Title: "Just us", With: []string{"Sam"}, Unlisted: true}))
	syncAll(sam)
	if g := must(sam.Group(general)); g.Joinable != 2 || g.AutomaticTitle {
		t.Fatalf("before: %+v", g)
	}
	must(sam.Enter(ctx, sound, ""))
	if g := must(sam.Group(general)); g.Joinable != 1 {
		t.Fatalf("after joining one: %+v", g)
	}
	if g := must(robin.Group(general)); g.Joinable != 0 {
		t.Fatalf("whoever started them: %+v", g)
	}
}
