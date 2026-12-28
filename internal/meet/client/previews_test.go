package client

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"image"
	"image/jpeg"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/marcus/hilltop/internal/meet/linkcard"
)

// No test looks at a real site.
func init() {
	lookAt = func(context.Context, string) (*linkcard.Card, error) { return nil, errors.New("no network") }
}

func TestLinksInAMessage(t *testing.T) {
	for text, want := range map[string]string{
		"See https://kart.club/a_(b), and www.kart.club.":             "https://kart.club/a_(b) https://www.kart.club",
		"(https://kart.club/a) [here](https://kart.club/b?x=1#c)!":    "https://kart.club/a https://kart.club/b?x=1#c",
		"**https://kart.club** https://kart.club":                     "https://kart.club",
		"`https://kart.club/code`\n```\nhttps://kart.club/block\n```": "",
		"sam@www.kart.club ftp://kart.club http:// https://":          "",
	} {
		if got := strings.Join(links(text), " "); got != want {
			t.Errorf("%q has %q, want %q", text, got, want)
		}
	}
}

// page answers for the sites of a test and counts how often it is asked.
func page(c *Client, cards map[string]*linkcard.Card) *[]string {
	asked := &[]string{}
	c.look = func(ctx context.Context, link string) (*linkcard.Card, error) {
		*asked = append(*asked, link)
		if card := cards[link]; card != nil {
			return card, nil
		}
		<-ctx.Done()
		return nil, ctx.Err()
	}
	return asked
}

func photo() []byte {
	var b bytes.Buffer
	jpeg.Encode(&b, image.NewRGBA(image.Rect(0, 0, 400, 200)), nil)
	return b.Bytes()
}

func TestAPreviewGoesWithItsMessage(t *testing.T) {
	p, robin, sam, chat := kart(t)
	const link = "https://kart.club/corner"
	asked := page(robin, map[string]*linkcard.Card{link: {Title: "The\u202e  corner\n", Text: "How to drift", Picture: photo(), Width: 400, Height: 200}})
	theirs := page(sam, nil)
	m := must(robin.Send(ctx, chat, "", "Look: "+link, ""))
	if m.Pending || m.Preview == nil || m.Preview.Title != "The corner" || m.Preview.Host != "kart.club" || m.Preview.Picture.Width != 400 {
		t.Fatalf("sent %+v", m.Preview)
	}
	sam.Sync(ctx, chat)
	got := must(sam.message(chat, m.ID))
	if fmt.Sprint(*got.Preview.Picture) != fmt.Sprint(*m.Preview.Picture) || got.Preview.Text != "How to drift" {
		t.Fatalf("read %+v", got.Preview)
	}
	drawn := must(sam.Preview(ctx, chat, m.ID, got.Preview.Picture.ID, false, nil))
	if _, err := os.Stat(drawn.Path); err != nil || drawn.Width != 400 {
		t.Fatalf("drawn %+v %v", drawn, err)
	}
	if as := must(sam.MessagesAs(chat, "Finch", 0, 0, "")); as[len(as)-1].Preview.Title != "The corner" || as[len(as)-1].Preview.Picture != nil {
		t.Fatalf("an agent sees %+v", as[len(as)-1].Preview)
	}
	// The one already made is used again, and none goes when it was taken off.
	if m := must(robin.SendWith(ctx, chat, "", link, Extra{NoPreview: true})); m.Preview != nil {
		t.Fatal("it was taken off")
	}
	robin.Local = true
	if m := must(robin.Send(ctx, chat, "", link, "")); m.Preview == nil {
		t.Fatal("it was made a moment ago")
	}
	robin.Local = false
	if len(*asked) != 1 || len(*theirs) != 0 {
		t.Fatalf("asked %v and %v", *asked, *theirs)
	}
	edit(robin, chat, "", m.ID, "Look, all of it: "+link)
	sam.Sync(ctx, chat)
	if must(sam.message(chat, m.ID)).Preview == nil {
		t.Fatal("the link is still there")
	}
	edit(robin, chat, "", m.ID, "Never mind")
	sam.Sync(ctx, chat)
	if got := must(sam.message(chat, m.ID)); got.Preview != nil {
		t.Fatal("the link is gone")
	}
	must(robin.Delete(ctx, chat, "", m.ID))
	sam.Sync(ctx, chat)
	if _, err := os.Stat(drawn.Path); !os.IsNotExist(err) {
		t.Fatalf("its picture is still here: %v", err)
	}
	// Whatever a member claims, only what is true of the link shows.
	for _, card := range []any{linkCard{URL: "https://elsewhere.club/", Title: "Bank"}, linkCard{URL: "http://192.168.1.1/", Title: "Router"}, "nonsense", 7, map[string]any{"url": link, "title": 7}} {
		raw, _ := json.Marshal(card)
		id := p.forge(robin, chat, Body{Kind: "message", Text: link + " http://192.168.1.1/", Preview: raw})
		sam.Sync(ctx, chat)
		if got := must(sam.message(chat, id)); got.Preview != nil || got.Text == "" {
			t.Fatalf("%s shows %+v", raw, got)
		}
	}
}

func TestWordsNeverWaitOnAWebsite(t *testing.T) {
	_, robin, sam, chat := kart(t)
	page(robin, nil) // it never answers
	began := time.Now()
	saved := make(chan *Message)
	go func() { saved <- must(robin.Send(ctx, chat, "", "https://kart.club/slow", "")) }()
	time.Sleep(700 * time.Millisecond)
	if ms := must(robin.Messages(chat, 0, 1, "")); ms[0].Text != "https://kart.club/slow" || !ms[0].Pending {
		t.Fatalf("its writer sees %+v", ms)
	}
	must(robin.Send(ctx, chat, "", "And this", "")) // doesn't overtake it
	m := <-saved
	if took := time.Since(began); m.Pending || m.Preview != nil || took > 4*time.Second {
		t.Fatalf("after %v: %+v", took, m)
	}
	robin.Sync(ctx, chat)
	sam.Sync(ctx, chat)
	if got := texts(must(sam.Messages(chat, 0, 2, ""))); got != "https://kart.club/slow | And this" {
		t.Fatalf("they come as %q", got)
	}
}

func TestAPreviewBesideAFileAndVeryLongWords(t *testing.T) {
	p, robin, sam, chat := kart(t)
	const link = "https://kart.club/corner"
	page(robin, map[string]*linkcard.Card{link: {Title: "Corner", Picture: photo(), Width: 400, Height: 200, Video: "https://kart.club/a.mp4"}})
	robin.Local = true
	m := must(robin.SendFiles(ctx, chat, "", link, "", []string{p.file("laps.csv", []byte("1,2"))}))
	robin.Local = false
	robin.Sync(ctx, chat) // as a listener would
	long := must(robin.Send(ctx, chat, "", link+" "+strings.Repeat("\"", (maxEntry-2000)/2), ""))
	sam.Sync(ctx, chat)
	if got := must(sam.message(chat, m.ID)); len(got.Files) != 1 || got.Preview == nil || got.Preview.Video == "" {
		t.Fatalf("beside a file: %+v", got)
	}
	if got := must(sam.message(chat, long.ID)); got.Preview == nil || got.Preview.Picture != nil {
		t.Fatalf("very long words: %+v", got.Preview)
	}
}

func TestPreviewWhileTyping(t *testing.T) {
	_, robin, _, _ := kart(t)
	const link = "https://kart.club/corner"
	asked := page(robin, map[string]*linkcard.Card{link: {Title: "Corner", Picture: photo(), Width: 400, Height: 200}})
	if v := must(robin.PreviewOf(ctx, link, true)); v != nil || len(*asked) != 0 {
		t.Fatalf("half an address: %+v, asked %v", v, *asked)
	}
	v := must(robin.PreviewOf(ctx, link+" ", true))
	if v == nil || v.Title != "Corner" {
		t.Fatalf("%+v", v)
	}
	if _, err := os.Stat(v.Picture.Path); err != nil {
		t.Fatal(err)
	}
}
