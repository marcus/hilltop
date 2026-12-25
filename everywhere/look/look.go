// Package look finds out how this computer wants an app to look. On Omarchy
// that is the theme in use and the corners of its windows.
package look

import (
	"math"
	"os"
	"regexp"
	"strconv"
	"strings"
)

// Look is what the screens are drawn with.
type Look struct {
	// Theme is empty where there is none to follow. The screens then use
	// Hilltop's own colors.
	Theme  string            `json:"theme"`
	Dark   bool              `json:"dark"`
	Colors map[string]string `json:"colors,omitempty"`
	// Round is how round corners are, from 0 for square to 1 for Hilltop's own.
	Round float64 `json:"round"`
	// Still is true when someone turned movement off.
	Still bool `json:"still,omitempty"`
}

type rgb [3]float64

func parse(s string) (rgb, bool) {
	s = strings.TrimPrefix(s, "#")
	n, err := strconv.ParseUint(s, 16, 32)
	if err != nil || len(s) != 6 {
		return rgb{}, false
	}
	return rgb{float64(n >> 16), float64(n >> 8 & 255), float64(n & 255)}, true
}

func (c rgb) String() string {
	const digits = "0123456789abcdef"
	out := []byte("#")
	for _, v := range c {
		n := int(v)
		out = append(out, digits[n>>4], digits[n&15])
	}
	return string(out)
}

// mix gives whole numbers, because those are what is shown and measured.
func (c rgb) mix(with rgb, much float64) rgb {
	for i := range c {
		c[i] = math.Round(c[i] + (with[i]-c[i])*much)
	}
	return c
}

func (c rgb) light() float64 {
	var l [3]float64
	for i, v := range c {
		if v /= 255; v <= 0.04045 {
			l[i] = v / 12.92
		} else {
			l[i] = math.Pow((v+0.055)/1.055, 2.4)
		}
	}
	return 0.2126*l[0] + 0.7152*l[1] + 0.0722*l[2]
}

// contrast is the ratio WCAG uses, from 1 to 21.
func contrast(a, b rgb) float64 {
	x, y := a.light(), b.light()
	return (max(x, y) + 0.05) / (min(x, y) + 0.05)
}

// near is true for two colors that can hardly be told apart in a line of text.
func near(a, b rgb) bool {
	return math.Abs(a[0]-b[0])+math.Abs(a[1]-b[1])+math.Abs(a[2]-b[2]) < 60
}

var black, white = rgb{}, rgb{255, 255, 255}

// readable moves a text color away from everything it is written on, and only
// as far as it takes. A theme that already has the contrast keeps its color.
func readable(c rgb, least float64, on ...rgb) rgb {
	worst := func(c rgb) float64 {
		w := math.Inf(1)
		for _, o := range on {
			w = min(w, contrast(c, o))
		}
		return w
	}
	if worst(c) >= least {
		return c
	}
	to := white
	if worst(black) > worst(white) {
		to = black
	}
	for much := 0.02; much < 1; much += 0.02 {
		if m := c.mix(to, much); worst(m) >= least {
			return m
		}
	}
	return to
}

var line = regexp.MustCompile(`(?m)^\s*([A-Za-z0-9_]+)\s*=\s*["']([^"'\n]*)["']`)

// palette turns a theme's colors into the ones Hilltop's design has names for.
// The theme chooses. Text that would be hard to read is moved until it isn't.
func palette(toml string) (colors map[string]string, dark, ok bool) {
	has := map[string]string{}
	for _, m := range line.FindAllStringSubmatch(toml, -1) {
		has[m[1]] = m[2]
	}
	// Themes made before Omarchy named its colors number them like a terminal.
	pick := func(or rgb, names ...string) rgb {
		for _, n := range names {
			if c, ok := parse(has[n]); ok {
				return c
			}
		}
		return or
	}
	page, okPage := parse(has["background"])
	ink, okInk := parse(has["foreground"])
	if !okPage || !okInk {
		return nil, false, false
	}
	dark = contrast(page, white) > contrast(page, black)
	accent := pick(ink, "accent", "blue", "color4")
	sidebar := pick(page.mix(black, 0.05), "dark_background")
	code, control := page.mix(ink, 0.06), page.mix(ink, 0.11)
	// A field is the page showing through in a light theme, and a lift in a dark one.
	field := page
	if dark || contrast(page, sidebar) < 1.05 {
		field = sidebar.mix(ink, 0.08)
	}
	green := pick(accent, "green", "color2")
	amber := pick(accent, "yellow", "color3")
	added, removed := page.mix(green, 0.16), page.mix(amber, 0.16)
	selection := pick(sidebar.mix(accent, 0.25), "selection", "selection_background")
	// In some themes the selection can hardly be told from what is around it.
	if contrast(selection, sidebar) < 1.15 {
		selection = sidebar.mix(ink, 0.16)
	}
	ink = readable(ink, 7, page, sidebar, code, added)
	// Times are small. On a light page they need more than the least, as in Hilltop's own colors.
	small := 4.5
	if !dark {
		small = 5.5
	}
	secondary := readable(pick(ink.mix(page, 0.4), "dark_foreground", "color8"), small, page, sidebar, field, code, control, removed)
	button := accent
	on := page
	if contrast(ink, button) > contrast(page, button) {
		on = ink
	}
	// Some themes use the color of the text as their accent. A link has to look like one.
	if near(accent, ink) {
		accent = pick(accent, "blue", "color4")
	}
	// In gray, what matters would be fainter than the words around it. The screens draw a line under links then.
	if max(accent[0], accent[1], accent[2])-min(accent[0], accent[1], accent[2]) < 16 {
		accent = ink
	}
	accent = readable(accent, 4.5, page, sidebar, code)
	colors = map[string]string{}
	for name, c := range map[string]rgb{
		"page": page, "sidebar": sidebar, "field": field, "selection": selection, "hover": sidebar.mix(ink, 0.06),
		"ink": ink, "secondary": secondary, "accent": accent, "button": button, "onButton": readable(on, 4.5, button),
		"code": code, "divider": page.mix(ink, 0.14), "outline": readable(page.mix(ink, 0.4), 3, page, sidebar), "control": control,
		"alert":      readable(pick(accent, "red", "color1"), 4.5, page, sidebar),
		"codeString": readable(green, 4.5, code, added), "codeNumber": readable(pick(amber, "orange"), 4.5, code, removed),
		"codeWord": readable(pick(accent, "magenta", "color5"), 4.5, code, page), "codeAdded": added, "codeRemoved": removed,
		"selectionInk": readable(ink, 7, selection), "selectionSecondary": readable(secondary, small, selection), "selectionAccent": readable(accent, 4.5, selection),
	} {
		colors[name] = c.String()
	}
	return colors, dark, true
}

// read makes a look from a theme file, or none if it isn't one.
func read(file, name string) (Look, bool) {
	b, err := os.ReadFile(file)
	if err != nil || len(b) > 1<<20 {
		return Look{}, false
	}
	colors, dark, ok := palette(string(b))
	return Look{Theme: name, Dark: dark, Colors: colors, Round: 1}, ok
}
