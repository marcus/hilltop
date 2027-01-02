package client

import (
	"bytes"
	"image/jpeg"
	"net/http"
	"os"
	"testing"
	"time"

	"github.com/marcus/hilltop/internal/meet/proto"
)

func TestArtworkBelongsToTheGroup(t *testing.T) {
	p, robin, sam, first := kart(t)
	chat := must(robin.StartIn(ctx, first, Starting{Title: "Artwork", With: []string{"Sam"}})).ID
	fox := p.file("fox.png", aPicture(400, 250))
	m := must(robin.SendFiles(ctx, chat, "", "The bell rings.", "", []string{fox}))
	sam.Sync(ctx, "")
	for _, name := range []string{" ", "👍", "--", "1"} {
		if _, err := sam.MakeReaction(ctx, chat, "", m.ID, name, fox); code(err) != "bad_reaction_name" {
			t.Fatalf("%q: %v", name, err)
		}
	}
	for range 2 {
		must(sam.MakeReaction(ctx, chat, "", m.ID, " fox laugh ", fox))
	}
	if p.reacts(sam, chat) != 1 {
		t.Fatal("retry posted twice")
	}
	art := must(robin.Reactions(ctx, first))
	if len(art) != 1 || art[0].Pending || art[0].Name != "fox laugh" {
		t.Fatalf("first chat: %+v", art)
	}
	pic := must(os.ReadFile(art[0].Picture))
	if b := must(jpeg.DecodeConfig(bytes.NewReader(pic))); b.Height != 96 || b.Width != 96 {
		t.Fatal(b)
	}
	if _, err := robin.MakeReaction(ctx, chat, "", m.ID, "FOX LAUGH", p.file("bell.png", aPicture(200, 250))); code(err) != "reaction_taken" {
		t.Fatal(err)
	}
	must(robin.React(ctx, chat, "", m.ID, "FOX LAUGH", false))
	sam.Sync(ctx, chat)
	shows(t, sam, chat, "", m.ID, "fox laugh Sam,Robin*", "shared")
	must(sam.React(ctx, chat, "", m.ID, ":"+art[0].ID, true))
	shows(t, sam, chat, "", m.ID, "fox laugh Robin", "taken off")
	other := must(sam.Start(ctx, "Elsewhere", "", "", "")).ID
	elsewhere := must(sam.Send(ctx, other, "", "Other team", ""))
	if _, err := sam.React(ctx, other, "", elsewhere.ID, "fox laugh", false); code(err) != "bad_emoji" {
		t.Fatal(err)
	}
	must(robin.SetGroupPicture(ctx, first, "", fox))
	must(robin.SetGroupColor(ctx, first, "", "teal"))
	later := func() time.Time { return time.Now().Add((proto.FileDays + 1) * 24 * time.Hour) }
	p.s.Now, robin.Now = later, later
	if gone := must(p.db.DropFiles(later().UnixMilli())); len(gone) != 1 {
		t.Fatal(gone)
	}
	p.db.Blobs().Delete(chat, m.Files[0].ID)
	lee := p.person("Lee")
	lee.Now = later
	must(lee.Join(ctx, p.invite(robin, first, "now"), "", "", ""))
	if a := must(lee.Reactions(ctx, first)); len(a) != 1 || !bytes.Equal(pic, read2(a[0].Picture)) {
		t.Fatal("a new member without history lost the square")
	}
	next := must(lee.Send(ctx, first, "", "One thousand downloads", ""))
	must(sam.React(ctx, first, "Finch", next.ID, "fox laugh", false))
	lee.Sync(ctx, first)
	shows(t, lee, first, "", next.ID, "fox laugh Finch", "agent")
}

func TestArtworkAddedOffline(t *testing.T) {
	p := newPlace(t)
	robin, sam, chat := p.two()
	m := must(robin.Send(ctx, chat, "", "First flight", ""))
	sam.Sync(ctx, chat)
	p.down.Store(true)
	for i, c := range []*Client{robin, sam} {
		path := p.file("face.png", aPicture(200+i*100, 200))
		for range 2 {
			got := must(c.MakeReaction(ctx, chat, "", m.ID, "laugh", path))
			if !got.ReactionsPending || len(got.Reactions) != 1 {
				t.Fatal(got.Reactions)
			}
		}
	}
	p.down.Store(false)
	again := p.process(p.dirs[sam], "")
	again.Sync(ctx, "")
	robin.Sync(ctx, "")
	again.Sync(ctx, "")
	for _, c := range []*Client{robin, again} {
		art := must(c.Reactions(ctx, chat))
		if len(art) != 2 || art[0].Name != "laugh" || art[1].Name != "laugh-2" || art[0].Pending || art[1].Pending {
			t.Fatalf("%+v", art)
		}
		for _, r := range must(c.message(chat, m.ID)).Reactions {
			if (r.Emoji == "laugh") != (r.By[0].Name == "Sam") {
				t.Fatal(r)
			}
		}
	}
	must(again.React(ctx, chat, "", m.ID, "laugh-2", false))
	shows(t, again, chat, "", m.ID, "laugh Sam* | laugh-2 Robin,Sam*", "both")
}

func TestReactionThroughAnOlderServer(t *testing.T) {
	p := newPlace(t)
	robin, sam, first := p.two()
	chat := must(robin.StartIn(ctx, first, Starting{Title: "Sprites"})).ID
	m := must(robin.Send(ctx, chat, "", "First flight", ""))
	old := &olderServer{on: true}
	robin.HTTP = &http.Client{Transport: old, Timeout: 5 * time.Second}
	robin.takes = map[string]proto.Health{}
	must(robin.MakeReaction(ctx, chat, "", m.ID, "Flying", p.file("kite.png", aPicture(100, 100))))
	sam.Sync(ctx, "")
	if len(must(sam.Chat(first)).Art) != 0 {
		t.Fatal("an older server has the picture")
	}
	if sam.nearby(chat) == nil {
		t.Fatal("expected an unjoined chat")
	}
	must(sam.React(ctx, chat, "", m.ID, "Flying", false))
	shows(t, sam, chat, "", m.ID, "Flying Robin,Sam*", "text pill works")
	old.on = false
	robin.Sync(ctx, chat)
	if a := must(sam.Reactions(ctx, chat)); len(a) != 1 || a[0].Pending {
		t.Fatal(a)
	}
}

func TestListenerCarriesGroupArt(t *testing.T) {
	p := newPlace(t)
	robin, sam, chat := p.two()
	beside := must(robin.StartIn(ctx, chat, Starting{Title: "Sprites"})).ID
	m := must(robin.Send(ctx, beside, "", "Jump", ""))
	p.watch(p.process(p.dirs[robin], ""))
	p.watch(sam)
	robin.Local = true
	must(robin.MakeReaction(ctx, beside, "", m.ID, "Flying", p.file("kite.png", aPicture(100, 100))))
	eventually(t, "the other chat has it without being in Sprites", func() bool {
		a := must(sam.Chat(chat)).Art
		return len(a) == 1 && a[0].Name == "Flying" && !a[0].Pending
	})
}

func TestGroupReactionBeforeJoining(t *testing.T) {
	p, robin, sam, first := kart(t)
	start := must(robin.Send(ctx, first, "", "First flight", ""))
	chat := must(robin.StartIn(ctx, first, Starting{Title: "Sprites"})).ID
	m := must(robin.Send(ctx, chat, "", "Look at the jump.", ""))
	// Robin's post carries the original name. Its group name now has a number.
	robin.Local = true
	must(robin.MakeReaction(ctx, chat, "", m.ID, "Flying", p.file("kite.png", aPicture(100, 100))))
	must(sam.MakeReaction(ctx, first, "", start.ID, "Flying", p.file("bird.png", aPicture(120, 130))))
	robin.Local = false
	robin.Sync(ctx, "")
	sam.Sync(ctx, "")
	read, done, err := sam.Reading(ctx, chat)
	if err != nil {
		t.Fatal(err)
	}
	v := must(read.Chat(chat))
	shows(t, read, chat, "", m.ID, "Flying-2 Robin", "name from the group")
	done()
	if v.State != Open || len(v.Art) != 2 || v.Art[1].ID != v.Last.Reactions[0].Art || len(read2(v.Art[1].Picture)) == 0 {
		t.Fatal(v.Art)
	}
	wrong := func() {
		t.Helper()
		if _, err := sam.React(ctx, chat, "Finch", m.ID, "wrong name", false); code(err) != "bad_emoji" {
			t.Fatal(err)
		}
		if _, err := sam.MakeReaction(ctx, chat, "Finch", m.ID, "Flying", p.file("third.png", aPicture(64, 64))); code(err) != "reaction_taken" {
			t.Fatal(err)
		}
	}
	wrong()
	if sam.nearby(chat) == nil {
		t.Fatal("an invalid name joined the chat")
	}
	must(sam.React(ctx, chat, "", m.ID, "Flying-2", false))
	wrong()
	if len(must(sam.Chat(chat)).Agents) != 0 {
		t.Fatal("an invalid name brought the agent")
	}
	must(sam.React(ctx, chat, "Finch", m.ID, "Flying-2", false))
	shows(t, sam, chat, "Finch", m.ID, "Flying-2 Robin,Sam,Finch*", "valid reactions join")
}
