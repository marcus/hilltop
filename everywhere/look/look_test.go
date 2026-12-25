package look

import (
	"context"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
	"time"
)

// Every theme that comes with Omarchy 4.6 stays readable.
func TestThemesKeepTheContrast(t *testing.T) {
	all, err := os.ReadFile("testdata/themes.txt")
	if err != nil {
		t.Fatal(err)
	}
	themes := strings.Split(string(all), "@@ ")[1:]
	if len(themes) < 20 {
		t.Fatalf("only %d themes", len(themes))
	}
	for _, theme := range themes {
		name, toml, _ := strings.Cut(theme, "\n")
		c, dark, ok := palette(toml)
		if !ok {
			t.Errorf("%s: no colors", name)
			continue
		}
		if want := strings.Contains(toml, `mode = "dark"`); dark != want {
			t.Errorf("%s: dark is %v", name, dark)
		}
		small := 4.5
		if !dark {
			small = 5.5
		}
		for _, pair := range []struct {
			text, on string
			least    float64
		}{
			{"ink", "page sidebar code codeAdded", 7}, {"selectionInk", "selection", 7},
			{"secondary", "page sidebar code control codeRemoved", small}, {"selectionSecondary", "selection", small},
			{"accent", "page sidebar code", 4.5}, {"selectionAccent", "selection", 4.5}, {"onButton", "button", 4.5}, {"alert", "page sidebar", 4.5},
			{"codeString", "code codeAdded page", 4.5}, {"codeNumber", "code codeRemoved page", 4.5}, {"codeWord", "code page", 4.5}, {"outline", "page sidebar", 3},
		} {
			for _, on := range strings.Fields(pair.on) {
				a, _ := parse(c[pair.text])
				b, okB := parse(c[on])
				if got := contrast(a, b); !okB || got < pair.least {
					t.Errorf("%s: %s %s on %s %s is %.2f, want %.1f", name, pair.text, c[pair.text], on, c[on], got, pair.least)
				}
			}
		}
	}
}

func TestAThemeThatIsReadableKeepsItsColors(t *testing.T) {
	c, _, _ := palette("background = \"#1a1b26\"\nforeground = \"#c0caf5\"\naccent = \"#7aa2f7\"\n")
	if c["page"] != "#1a1b26" || c["ink"] != "#c0caf5" || c["accent"] != "#7aa2f7" {
		t.Fatalf("changed: %v", c)
	}
	if _, _, ok := palette("[general]\nimport = []\n"); ok {
		t.Fatal("made colors out of nothing")
	}
}

func TestAnimationsTurnedOffInOmarchy(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("the stand-in for hyprctl is a shell script")
	}
	dir := t.TempDir()
	t.Setenv("PATH", dir)
	for _, x := range []struct {
		says  string
		round float64
		still bool
	}{
		{`{"option": "decoration:rounding", "int": 6, "set": true }{"option": "animations:enabled", "bool": false, "set": true }`, 0.5, true},
		{`{"option": "decoration:rounding", "int": 0, "set": true }{"option": "animations:enabled", "bool": true, "set": true }`, 0, false},
		// Before Hyprland had true and false.
		{`{"option": "decoration:rounding", "int": 0}{"option": "animations:enabled", "int": 1}`, 0, false},
		{`{"option": "decoration:rounding", "int": 0}{"option": "animations:enabled", "int": 0}`, 0, true},
		{"", 0, false},
	} {
		os.WriteFile(filepath.Join(dir, "hyprctl"), []byte("#!/bin/sh\necho '"+x.says+"'\n"), 0700)
		if round, still := windows(); round != x.round || still != x.still {
			t.Errorf("%s: %v %v", x.says, round, still)
		}
	}
}

func TestANewThemeIsNoticed(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("HILLTOP_THEME", dir)
	t.Setenv("HILLTOP_CORNERS", "6")
	put := func(name, page string) {
		// The way omarchy-theme-set does it: a new folder is moved into place.
		next := filepath.Join(dir, "next-theme")
		os.MkdirAll(next, 0700)
		os.WriteFile(filepath.Join(next, "colors.toml"), []byte("background = \""+page+"\"\nforeground = \"#ffffff\"\n"), 0600)
		os.RemoveAll(filepath.Join(dir, "theme"))
		os.Rename(next, filepath.Join(dir, "theme"))
		os.WriteFile(filepath.Join(dir, "theme.name"), []byte(name+"\n"), 0600)
	}
	put("one", "#101010")
	if l := Now(); l.Theme != "one" || l.Round != 0.5 || !l.Dark {
		t.Fatalf("%+v", l)
	}
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	seen := make(chan Look, 10)
	Watch(ctx, func(l Look) { seen <- l })
	time.Sleep(20 * time.Millisecond)
	put("two", "#202020")
	for late := time.After(5 * time.Second); ; {
		select {
		case l := <-seen:
			if l.Theme == "two" && l.Colors["page"] == "#202020" {
				return
			}
		case <-late:
			t.Fatal("the new theme was never noticed")
		}
	}
}
