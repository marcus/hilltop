package client

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestSharedIsWhatWasSharedNewestFirst(t *testing.T) {
	p := newPlace(t)
	robin, sam, chat := p.two()
	names := map[string]string{}
	send := func(c *Client, name, text, reply string, files ...string) string {
		t.Helper()
		m := must(c.SendWith(ctx, chat, "", text, Extra{Reply: reply, Files: files}))
		names[m.ID] = name
		return m.ID
	}
	csv := filepath.Join(t.TempDir(), "laps.csv")
	os.WriteFile(csv, []byte("1,2"), 0600)
	picture := p.file("corner.png", aPicture(40, 30))

	first := send(robin, "picture", "The corner", "", picture)
	send(robin, "words", `No "attachments": here, nor a "width":`, "")
	send(robin, "both", "", "", picture, csv)
	send(robin, "link", "See https://example.org/plan", "")
	send(robin, "reply", "And www.example.org", first)
	had := send(robin, "had a link", "See https://example.org/old", "")
	gets := send(robin, "gets a link", "See the plan", "")
	edit(robin, chat, "", had, "Never mind")
	edit(robin, chat, "", gets, "See https://example.org/new")
	p.forge(robin, chat, map[string]any{"kind": "message", "text": "odd", "attachments": []any{"laps", 7}})
	sam.Sync(ctx, chat)

	list := func(ms []Message) string {
		var out []string
		for _, m := range ms {
			if name := names[m.ID]; name != "" {
				out = append(out, name)
			}
		}
		return strings.Join(out, ", ")
	}
	s := must(sam.Shared(chat, "", "", 0, 0))
	for _, x := range []struct{ kind, got, want string }{
		{"pictures", list(s.Pictures), "both, picture"},
		{"files", list(s.Files), "both"},
		{"links", list(s.Links), "gets a link, reply, link"},
	} {
		if x.got != x.want {
			t.Errorf("%s: %q, want %q", x.kind, x.got, x.want)
		}
	}
	if m := s.Links[1]; m.InChat || m.Thread != first {
		t.Errorf("a reply that shows only in its thread: %+v", m)
	}

	page := must(sam.Shared(chat, "", "links", 0, 2))
	next := must(sam.Shared(chat, "", "links", page.Links[1].Pos, 2))
	if list(page.Links) != "gets a link, reply" || list(next.Links) != "link" || len(page.Pictures)+len(page.Files) != 0 {
		t.Errorf("a page of links: %q, then %q", list(page.Links), list(next.Links))
	}
	if _, err := sam.Shared(chat, "", "songs", 0, 0); refusalCode(err) != "usage" {
		t.Errorf("an unknown kind: %v", err)
	}
}
