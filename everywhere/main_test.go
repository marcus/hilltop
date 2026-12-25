package main

import (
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
	system := application.NewRGB(255, 255, 255)
	if systemDark() {
		system = application.NewRGB(21, 25, 31)
	}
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
		{`{"appearance":"auto"}`, look.Look{}, system},
	} {
		h := Hilltop{appearance: appearanceIn([]byte(c.kept))}
		if got := h.behind(c.look); got != c.want {
			t.Errorf("%s: %v, not %v", c.kept, got, c.want)
		}
	}
}
