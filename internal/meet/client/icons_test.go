package client

import (
	"database/sql"
	"net/http"
	"testing"
	"time"

	"github.com/marcus/hilltop/internal/meet/proto"
)

// tile is a group's icon as c shows it, after fetching what is new: the picture's
// file, or the color, or empty for the usual letters.
func tile(t *testing.T, c *Client, chat string) string {
	t.Helper()
	c.Sync(ctx, "")
	c.FetchPictures(ctx, chat)
	v := must(c.Chat(chat)).Icon
	switch {
	case v == nil:
		return ""
	case v.Picture == nil:
		return v.Color
	case *v.Picture == "":
		return "on its way"
	}
	return string(read2(*v.Picture))
}

func TestAnyoneChangesAGroupsIcon(t *testing.T) {
	p := newPlace(t)
	robin, sam, chat := p.two()
	must(robin.StartIn(ctx, chat, Starting{Title: "Sound", GroupTitle: "Tiny Kart"}))
	must(robin.SetGroupPicture(ctx, "Tiny Kart", "", p.file("kart.png", aPicture(900, 600))))
	own := tile(t, robin, chat)
	if sam.Sync(ctx, ""); *must(sam.Group("Tiny Kart")).Icon.Picture != "" {
		t.Error("Sam can't tell that a picture is on its way")
	}
	if own == "" || tile(t, sam, chat) != own || string(read2(*must(sam.Group("Tiny Kart")).Icon.Picture)) != own {
		t.Fatal("Sam doesn't see it")
	}
	if len(must(sam.Messages(chat, 0, 50, ""))) != len(must(robin.Messages(chat, 0, 50, ""))) || last(sam, chat).Kind == "unknown" {
		t.Error("it left a line in the chat")
	}

	// Someone who comes later has it, also when whoever chose it has left.
	lee := p.person("Lee")
	must(lee.Join(ctx, p.invite(sam, chat, "now"), "", "", ""))
	if tile(t, lee, chat) != own {
		t.Error("Lee, who came later, doesn't see it")
	}
	if _, err := robin.Leave(ctx, "Tiny Kart"); err != nil {
		t.Fatal(err)
	}
	mika := p.person("Mika")
	must(mika.Join(ctx, p.invite(sam, chat, "now"), "", "", ""))
	if tile(t, mika, chat) != own || p.onServer(chat) != 1 {
		t.Error("it went with Robin")
	}

	// The last choice holds, whoever makes it, and nothing is left of the others.
	must(lee.SetGroupPicture(ctx, chat, "", p.file("other.png", aPicture(30, 30))))
	next := tile(t, sam, chat)
	if next == own || next != tile(t, lee, chat) || next != tile(t, mika, chat) || p.onServer(chat) != 1 {
		t.Error("Lee's isn't the one")
	}
	must(sam.Bring(ctx, chat, "Wren", ""))
	must(sam.SetGroupColor(ctx, chat, "Wren", "Teal"))
	if tile(t, lee, chat) != "teal" || tile(t, sam, chat) != "teal" || p.onServer(chat) != 0 {
		t.Error("the letters aren't on teal, or the picture is still there")
	}
	must(mika.SetGroupColor(ctx, chat, "", ""))
	if tile(t, lee, chat) != "" {
		t.Error("the letters aren't on their own color")
	}
	if _, err := sam.SetGroupColor(ctx, chat, "", "mauve"); code(err) != "bad_color" {
		t.Errorf("mauve: %v", err)
	}
	if _, err := sam.SetGroupPicture(ctx, chat, "", p.file("notes.txt", []byte("words"))); code(err) != "no_picture" {
		t.Errorf("a file that is no picture: %v", err)
	}
}

// Without a connection it shows here at once, and goes later by itself.
func TestAGroupsIconWaitsForAConnection(t *testing.T) {
	p := newPlace(t)
	robin, sam, chat := p.two()
	p.down.Store(true)
	must(robin.SetGroupPicture(ctx, chat, "", p.file("kart.png", aPicture(200, 200))))
	own := tile(t, robin, chat)
	if own == "" {
		t.Error("Robin doesn't see it")
	}
	p.down.Store(false)
	p.watch(robin)
	p.watch(sam)
	eventually(t, "Sam's app has it", func() bool {
		v := must(sam.Chat(chat)).Icon
		return v != nil && v.Picture != nil && *v.Picture != "" && string(read(*v.Picture)) == own
	})
}

// It stays when the seats of a chat move to an account, on every device.
func TestAGroupsIconAndAnAccount(t *testing.T) {
	p := newPlace(t)
	mac, sam, chat := p.two()
	must(mac.SetGroupPicture(ctx, chat, "", p.file("kart.png", aPicture(200, 200))))
	own := tile(t, mac, chat)
	must(mac.CreateAccount(ctx, CreateAccountOptions{Username: "robin", Password: "pw", Server: p.url, DeviceName: "Mac", KDF: &fastKDF}))
	phone := p.person("")
	must(phone.SignIn(ctx, SignInOptions{Username: "robin", Password: "pw", Server: p.url, DeviceName: "Phone"}))
	if own == "" || tile(t, phone, chat) != own || tile(t, mac, chat) != own {
		t.Fatal("the phone doesn't have it")
	}
	must(phone.SetGroupColor(ctx, chat, "", "pink"))
	if tile(t, mac, chat) != "pink" || tile(t, sam, chat) != "pink" {
		t.Error("the phone's choice isn't everywhere")
	}
}

// An older version on the same profile reads the chat's state and leaves the icon
// out. The next newer one looks again.
func TestAGroupsIconAfterAnOlderVersion(t *testing.T) {
	p := newPlace(t)
	robin, sam, chat := p.two()
	must(robin.SetGroupColor(ctx, chat, "", "brown"))
	sam.Sync(ctx, "")
	sam.Store.Update(func(tx *sql.Tx) error { _, err := tx.Exec(`DELETE FROM group_icons`); return err })
	if tile(t, sam, chat) != "brown" {
		t.Error("it isn't looked for again")
	}
	// Its own card says nothing about the group's icon.
	olderApp(t, sam, chat, "bird-9")
	if tile(t, robin, chat) != "brown" || tile(t, sam, chat) != "brown" {
		t.Error("an older app took it off")
	}
}

func TestAnOlderServerHasNoGroupIcons(t *testing.T) {
	p := newPlace(t)
	robin, sam, chat := p.two()
	old := &olderServer{on: true}
	robin.HTTP = &http.Client{Transport: old, Timeout: 5 * time.Second}
	robin.takes = map[string]proto.Health{}
	must(robin.SetGroupPicture(ctx, chat, "", p.file("kart.png", aPicture(200, 200))))
	own := tile(t, robin, chat)
	must(robin.Send(ctx, chat, "", "Still talking", ""))
	if own == "" || tile(t, sam, chat) != "" || last(sam, chat).Text != "Still talking" {
		t.Error("the icon should wait, and nothing else")
	}
	old.on = false // it was updated
	robin.Sync(ctx, "")
	if tile(t, sam, chat) != own {
		t.Error("it didn't go once the server could keep it")
	}
}

func TestAGroupsIconAfterARestore(t *testing.T) {
	p := newPlace(t)
	robin, sam, chat := p.two()
	must(robin.SetGroupPicture(ctx, chat, "", p.file("one.png", aPicture(200, 200))))
	one := tile(t, sam, chat)
	robin.Leave(ctx, chat)
	snap := p.snapshot()

	// The snapshot has the note and not the file. Sam, who didn't choose it, has it.
	p.restore(snap)
	sam.Sync(ctx, "")
	lee := p.person("Lee")
	must(lee.Join(ctx, p.invite(sam, chat, "now"), "", "", ""))
	if one == "" || tile(t, lee, chat) != one {
		t.Fatal("someone new doesn't see it")
	}

	// One chosen since the snapshot comes back, whoever is here first.
	snap = p.snapshot()
	must(lee.SetGroupPicture(ctx, chat, "", p.file("two.png", aPicture(50, 50))))
	two := tile(t, sam, chat)
	p.restore(snap)
	if tile(t, sam, chat) != two || two == one {
		t.Error("the restored server went back to the one before")
	}
	kit := p.person("Kit")
	must(kit.Join(ctx, p.invite(sam, chat, "now"), "", "", ""))
	// And one chosen since the restore isn't undone by someone who was away.
	must(kit.SetGroupColor(ctx, chat, "", "green"))
	if tile(t, lee, chat) != "green" || tile(t, sam, chat) != "green" || tile(t, kit, chat) != "green" {
		t.Error("Lee, back from before the restore, put the old one back")
	}
	if n := p.onServer(chat); n != 0 {
		t.Errorf("%d pictures left on the server", n)
	}
}
