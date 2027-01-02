package client

import (
	"bytes"
	"database/sql"
	"encoding/json"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/marcus/hilltop/internal/meet/proto"
	"github.com/marcus/hilltop/internal/meet/server"
)

// face is a member's picture as c shows it, after fetching what is new. It is
// the file, or empty for the drawn icon.
func face(t *testing.T, c *Client, chat, name string) string {
	t.Helper()
	c.Sync(ctx, "")
	c.FetchPictures(ctx, chat)
	for _, m := range must(c.Members(chat)) {
		if m.Name == name && m.State == "in" {
			if m.Picture == nil {
				return ""
			}
			return string(read2(*m.Picture))
		}
	}
	t.Fatalf("no %s in the chat", name)
	return ""
}

func read2(path string) []byte { b, _ := os.ReadFile(path); return b }

func (p *place) onServer(chat string) int {
	found, _ := filepath.Glob(filepath.Join(p.dir, "files", chat, "*", "0"))
	return len(found)
}

func TestAPictureGoesWhereItsPersonDoes(t *testing.T) {
	p := newPlace(t)
	robin, sam, chat := p.two()
	photo, other := p.file("me.png", aPicture(900, 600)), p.file("other.png", aPicture(30, 30))
	if err := robin.SetUsualPicture(photo); err != nil {
		t.Fatal(err)
	}
	own := face(t, robin, chat, "Robin")
	sam.Sync(ctx, "")
	for _, m := range must(sam.Members(chat)) {
		if m.Name == "Robin" && (m.Picture == nil || *m.Picture != "") || m.Name == "Sam" && m.Picture != nil {
			t.Error("Sam can't tell that a picture is on its way")
		}
	}
	if own == "" || face(t, sam, chat, "Robin") != own || face(t, sam, chat, "Sam") != "" {
		t.Fatal("Sam doesn't see Robin's picture, or sees one on himself")
	}
	if robin.Profile().Picture == "" {
		t.Error("Robin's profile doesn't have it")
	}

	// Someone who joins later, a chat started later, and one in a group.
	lee := p.person("Lee")
	must(lee.Join(ctx, p.invite(robin, chat, "now"), "", "", ""))
	if face(t, lee, chat, "Robin") != own {
		t.Error("Lee, who came later, doesn't see it")
	}
	second := must(robin.Start(ctx, "Orbit Notes", "", "", "")).ID
	must(sam.Join(ctx, p.invite(robin, second, "now"), "", "", ""))
	if face(t, sam, second, "Robin") != own {
		t.Error("a chat started later doesn't have it")
	}
	beside := must(robin.StartIn(ctx, chat, Starting{Title: "Sound", GroupTitle: "Tiny Kart"})).ID
	sam.Sync(ctx, "")
	must(sam.Enter(ctx, beside, ""))
	if face(t, sam, beside, "Robin") != own {
		t.Error("a chat in the group doesn't have it")
	}

	// An agent has its own, and takes it along.
	must(robin.Bring(ctx, chat, "Wren", "sky-3"))
	must(robin.SetPicture(ctx, chat, "Wren", other))
	wren := face(t, sam, chat, "Wren")
	if wren == "" || wren == own || face(t, sam, chat, "Robin") != own {
		t.Error("Wren's picture is missing, or changed Robin's")
	}
	must(robin.BringMine(ctx, second, "Wren"))
	if face(t, sam, second, "Wren") != wren {
		t.Error("Wren left its picture behind")
	}

	// Each chat has a copy of its own, and nothing is left of one that was replaced.
	if n := p.onServer(chat); n != 2 {
		t.Errorf("%d pictures on the server for the chat", n)
	}
	must(robin.SetPicture(ctx, chat, "", other))
	if n := p.onServer(chat); n != 2 || face(t, sam, chat, "Robin") != wren || face(t, sam, second, "Robin") != own {
		t.Errorf("another one in one chat: %d on the server", n)
	}

	// A drawn icon takes its place, also the one that was under it all along.
	must(robin.SetIcon(ctx, chat, "Wren", "sky-3"))
	if face(t, sam, chat, "Wren") != "" {
		t.Error("Wren still has a picture")
	}
	if _, err := robin.SetUsualIcon("bird-4"); err != nil {
		t.Fatal(err)
	}
	robin.Sync(ctx, "")
	for _, id := range []string{chat, second, beside} {
		if face(t, sam, id, "Robin") != "" {
			t.Error("Robin still has a picture somewhere")
		}
	}
	if n := p.onServer(chat) + p.onServer(beside); n != 0 || robin.Profile().Picture != "" {
		t.Errorf("%d left on the server", n)
	}
	if err := robin.SetUsualPicture(p.file("notes.txt", []byte("words"))); code(err) != "no_picture" {
		t.Errorf("a file that is no picture: %v", err)
	}
}

func TestTheServerCannotReadPictures(t *testing.T) {
	p := newPlace(t)
	robin, _, chat := p.two()
	if err := robin.SetUsualPicture(p.file("me.png", aPicture(200, 200))); err != nil {
		t.Fatal(err)
	}
	robin.Sync(ctx, "")
	found, _ := filepath.Glob(filepath.Join(p.dir, "files", chat, "*", "0"))
	if len(found) != 1 || bytes.Contains(read(found[0]), []byte("JFIF")) || bytes.HasPrefix(read(found[0]), []byte{0xff, 0xd8}) {
		t.Errorf("%d on the server, or one in the clear", len(found))
	}
}

// Without a connection it shows here at once, and goes later.
func TestAPictureWaitsForAConnection(t *testing.T) {
	p := newPlace(t)
	robin, sam, chat := p.two()
	p.down.Store(true)
	if err := robin.SetUsualPicture(p.file("me.png", aPicture(200, 200))); err != nil {
		t.Fatal(err)
	}
	own := face(t, robin, chat, "Robin")
	if own == "" {
		t.Error("Robin doesn't see it")
	}
	p.down.Store(false)
	p.watch(robin)
	p.watch(sam)
	eventually(t, "Sam's app has it", func() bool {
		ms := must(sam.Members(chat))
		i := slices.IndexFunc(ms, func(m Member) bool { return m.Name == "Robin" })
		return i >= 0 && ms[i].Picture != nil && *ms[i].Picture != "" && string(read(*ms[i].Picture)) == own
	})
}

// The devices of an account share the seat and so the picture.
func TestAPictureOnEveryDevice(t *testing.T) {
	p := newPlace(t)
	mac, sam, chat := p.two()
	if err := mac.SetUsualPicture(p.file("me.png", aPicture(200, 200))); err != nil {
		t.Fatal(err)
	}
	must(mac.CreateAccount(ctx, CreateAccountOptions{Username: "robin", Password: "pw", Server: p.url, DeviceName: "Mac", KDF: &fastKDF}))
	phone := p.person("")
	must(phone.SignIn(ctx, SignInOptions{Username: "robin", Password: "pw", Server: p.url, DeviceName: "Phone"}))
	own := face(t, mac, chat, "Robin")
	if own == "" || face(t, phone, chat, "Robin") != own || string(read2(phone.Profile().Picture)) != own {
		t.Fatal("the phone doesn't have it")
	}
	if n := p.onServer(chat); n != 1 {
		t.Errorf("the phone sent it again: %d on the server", n)
	}
	started := must(phone.Start(ctx, "Orbit Notes", "", "", "")).ID
	must(sam.Join(ctx, p.invite(phone, started, "now"), "", "", ""))
	if face(t, sam, started, "Robin") != own || face(t, mac, started, "Robin") != own {
		t.Error("a chat started on the phone doesn't have it")
	}

	// A name chosen on the phone leaves the picture alone, and a new picture
	// there is the one everywhere.
	phone.SetName("Robin K")
	if face(t, phone, chat, "Robin K") != own || face(t, sam, chat, "Robin K") != own {
		t.Error("a new name took the picture off")
	}
	if err := phone.SetUsualPicture(p.file("new.png", aPicture(50, 50))); err != nil {
		t.Fatal(err)
	}
	fresh := face(t, phone, chat, "Robin K")
	if fresh == own || face(t, mac, chat, "Robin K") != fresh || face(t, sam, chat, "Robin K") != fresh {
		t.Error("the new one isn't everywhere")
	}
	mac.SetUsualIcon("bird-7")
	mac.Sync(ctx, "")
	if face(t, phone, chat, "Robin K") != "" || phone.Profile().Picture != "" || face(t, sam, chat, "Robin K") != "" {
		t.Error("the phone or Sam still has a picture")
	}
}

// olderApp sends what an app from before pictures would: a card and nothing
// about pictures or files.
func olderApp(t *testing.T, c *Client, chat, icon string) {
	t.Helper()
	ch := must(c.Store.Chat(chat))
	var card map[string]any
	c.Store.View(func(tx *sql.Tx) error {
		b, _ := json.Marshal(ownCard(tx, ch))
		return json.Unmarshal(b, &card)
	})
	delete(card, "pictures")
	card["icons"] = map[string]string{"": icon}
	b, _ := json.Marshal(card)
	sealed := must(c.seal(ch, proto.ForCard, "", b))
	if err := c.in(ctx, ch, "PUT", "/seat", proto.PutSeat{Card: &sealed}, nil); err != nil {
		t.Fatal(err)
	}
}

func TestAnOlderAppOnTheSameAccount(t *testing.T) {
	p := newPlace(t)
	robin, sam, chat := p.two()
	if err := robin.SetUsualPicture(p.file("me.png", aPicture(200, 200))); err != nil {
		t.Fatal(err)
	}
	own := face(t, robin, chat, "Robin")
	olderApp(t, robin, chat, "bird-9")
	robin.Sync(ctx, "")
	if face(t, sam, chat, "Robin") != own || face(t, robin, chat, "Robin") != own {
		t.Error("the picture didn't come back")
	}
	if ms := must(sam.Members(chat)); ms[0].Icon != "bird-9" {
		t.Errorf("the icon under it is %s", ms[0].Icon)
	}
}

// olderServer answers like one from before pictures.
type olderServer struct{ on bool }

func (o *olderServer) RoundTrip(r *http.Request) (*http.Response, error) {
	if o.on && strings.Contains(r.URL.Path, "/files") {
		panic("a picture went to a server that would lose it")
	}
	res, err := http.DefaultTransport.RoundTrip(r)
	if err == nil && o.on && r.URL.Path == "/v1/health" {
		b, _ := io.ReadAll(res.Body)
		res.Body.Close()
		b = bytes.Replace(b, []byte(`"pictures":1,"icons":1,"art":1`), []byte(`"other":1`), 1)
		res.Body, res.ContentLength = io.NopCloser(bytes.NewReader(b)), int64(len(b))
	}
	return res, err
}

func TestAnOlderServer(t *testing.T) {
	p := newPlace(t)
	robin, sam, chat := p.two()
	old := &olderServer{on: true}
	robin.HTTP = &http.Client{Transport: old, Timeout: 5 * time.Second}
	robin.takes = map[string]proto.Health{}
	if err := robin.SetUsualPicture(p.file("me.png", aPicture(200, 200))); err != nil {
		t.Fatal(err)
	}
	own := face(t, robin, chat, "Robin")
	must(robin.Send(ctx, chat, "", "Still talking", ""))
	if own == "" || face(t, sam, chat, "Robin") != "" || last(sam, chat).Text != "Still talking" {
		t.Error("the picture should wait, and nothing else")
	}
	old.on = false // it was updated
	robin.Sync(ctx, "")
	if face(t, sam, chat, "Robin") != own {
		t.Error("it didn't go once the server could keep it")
	}
}

// busy refuses uploads, as a server does after a lot of them.
type busy struct{ on bool }

func (b *busy) RoundTrip(r *http.Request) (*http.Response, error) {
	if b.on && r.Method == "POST" && strings.HasSuffix(r.URL.Path, "/files") {
		return &http.Response{StatusCode: http.StatusTooManyRequests, Header: http.Header{}, Body: io.NopCloser(strings.NewReader(`{"error":"` + proto.ErrLimited + `"}`)), Request: r}, nil
	}
	return http.DefaultTransport.RoundTrip(r)
}

func TestAPictureTheServerPutsOffHoldsNothingUp(t *testing.T) {
	p := newPlace(t)
	robin, sam, chat := p.two()
	limit := &busy{on: true}
	robin.HTTP = &http.Client{Transport: limit, Timeout: 5 * time.Second}
	if err := robin.SetUsualPicture(p.file("me.png", aPicture(200, 200))); err != nil {
		t.Fatal(err)
	}
	if m := must(robin.Send(ctx, chat, "", "Still talking", "")); m.Pending || last(sam, chat).Text != "Still talking" {
		t.Error("the message waits for the picture")
	}
	limit.on = false
	if own := face(t, robin, chat, "Robin"); own == "" || face(t, sam, chat, "Robin") != own {
		t.Error("the picture didn't go later")
	}
}

// The files aren't in a snapshot and the cards are.
func TestPicturesAfterARestore(t *testing.T) {
	p := newPlace(t)
	robin, sam, chat := p.two()
	if err := robin.SetUsualPicture(p.file("me.png", aPicture(200, 200))); err != nil {
		t.Fatal(err)
	}
	robin.Sync(ctx, "")
	snap := p.snapshot()
	if err := sam.SetUsualPicture(p.file("sam.png", aPicture(60, 60))); err != nil {
		t.Fatal(err)
	}
	robins, sams := face(t, robin, chat, "Robin"), face(t, sam, chat, "Sam")
	restored := filepath.Join(t.TempDir(), "restored")
	if _, err := server.Restore(restored, bytes.NewReader(snap)); err != nil {
		t.Fatal(err)
	}
	p.open(restored)
	robin.Sync(ctx, "")
	sam.Sync(ctx, "")
	lee := p.person("Lee")
	must(lee.Join(ctx, p.invite(robin, chat, "now"), "", "", ""))
	if face(t, lee, chat, "Robin") != robins || face(t, lee, chat, "Sam") != sams {
		t.Error("someone new doesn't see them")
	}
}

func TestOldCopiesGo(t *testing.T) {
	p := newPlace(t)
	robin, sam, chat := p.two()
	one, two := p.file("one.png", aPicture(200, 200)), p.file("two.png", aPicture(50, 50))
	robin.SetUsualPicture(one)
	robin.Sync(ctx, "")
	face(t, sam, chat, "Robin")
	robin.SetUsualPicture(two)
	robin.Sync(ctx, "")
	now := face(t, sam, chat, "Robin")
	for _, c := range []*Client{robin, sam} {
		found, _ := os.ReadDir(c.pictureFolder())
		if len(found) != 4 {
			t.Errorf("%d files before", len(found))
		}
		for _, f := range found {
			old := time.Now().Add(-2 * time.Hour)
			os.Chtimes(filepath.Join(c.pictureFolder(), f.Name()), old, old)
		}
		c.dropPictures()
		if found, _ = os.ReadDir(c.pictureFolder()); len(found) != 2 {
			t.Errorf("%d files after", len(found))
		}
	}
	if now == "" || face(t, sam, chat, "Robin") != now {
		t.Error("the one in use went too")
	}
}

func TestANotificationHasTheirPicture(t *testing.T) {
	p := newPlace(t)
	robin, sam, chat := p.two()
	robin.SetUsualPicture(p.file("me.png", aPicture(60, 60)))
	own := face(t, robin, chat, "Robin")
	face(t, sam, chat, "Robin")
	must(sam.Read(ctx, chat, "", 0))
	must(robin.Send(ctx, chat, "", "Hello", ""))
	var got string
	err := sam.Listen(ctx, ListenOptions{Me: true, WakesOnly: true, Once: true, WakeDelay: time.Millisecond}, func(e Event) error {
		if e.Wake != nil {
			got = string(read2(e.Wake.Messages[0].From.Picture))
		}
		return nil
	})
	if err != nil || got != own {
		t.Errorf("%v, and a picture of %d bytes", err, len(got))
	}
}
