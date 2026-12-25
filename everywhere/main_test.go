package main

import (
	"html"
	"strings"
	"testing"

	"github.com/marcus/hilltop/everywhere/look"
	"github.com/wailsapp/wails/v3/pkg/application"
)

func TestTheLinkItWasOpenedWith(t *testing.T) {
	const link = "https://chat.example.org/join#abc_DEF-123"
	for _, arg := range []string{link, "hilltop:" + link, "hilltop:///https:/chat.example.org/join#abc_DEF-123"} {
		if got := linkIn([]string{"hilltop-desktop", arg}); got != link {
			t.Errorf("%s gave %q", arg, got)
		}
	}
	for _, arg := range []string{"--help", "hilltop:", "file:///join", "https://example.org/"} {
		if got := linkIn([]string{arg}); got != "" {
			t.Errorf("%s gave %q", arg, got)
		}
	}
}

// A light window that opens on a dark theme would flash, and the other way round.
func TestWhatShowsBeforeTheFirstPicture(t *testing.T) {
	theme := look.Look{Theme: "x", Dark: true, Colors: map[string]string{"page": "#102030"}}
	for _, c := range []struct {
		kept string
		look look.Look
		want application.RGBA
	}{
		{`{}`, theme, application.NewRGB(16, 32, 48)},
		{`{"appearance":"auto"}`, theme, application.NewRGB(16, 32, 48)},
		{`{"appearance":"light"}`, theme, application.NewRGB(255, 255, 255)},
		{`{"appearance":"dark"}`, look.Look{}, application.NewRGB(21, 25, 31)},
		{`{"appearance":"auto"}`, look.Look{}, application.NewRGB(255, 255, 255)},
	} {
		h := Hilltop{appearance: appearanceIn([]byte(c.kept))}
		if got := h.behind(c.look); got != c.want {
			t.Errorf("%s: %v, not %v", c.kept, got, c.want)
		}
	}
}

// Omarchy's notification service takes escapes off more than once, and then lets bold and links through.
func TestANotificationShowsOnlyWords(t *testing.T) {
	for _, said := range []string{
		"Tom & Jerry <3, 5 > 4", "<b>Now</b>", `<a href="https://example.com">tinykart.example</a>`, "one<br/>two",
		"&lt;b&gt;Now&lt;/b&gt;", "&amp;lt;b&amp;gt;", "&#60;b&#x3e;",
	} {
		body := plain(said)
		read := html.UnescapeString(body)
		if strings.ContainsAny(body, "<>") || html.UnescapeString(read) != read || markup.MatchString(read) {
			t.Errorf("%q can be read as markup: %q", said, body)
		}
		if words := strings.ReplaceAll(read, "\u2060", ""); words != said {
			t.Errorf("%q became %q", said, words)
		}
	}
	// An address goes on working.
	if link := "https://example.com/?a=1&b=2"; html.UnescapeString(plain(link)) != link {
		t.Errorf("%q became %q", link, plain(link))
	}
}
