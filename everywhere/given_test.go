package main

import (
	"os"
	"path/filepath"
	"runtime"
	"slices"
	"testing"
)

func TestFilesAreFilesAndNothingElseIs(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("Open With is only on Linux so far, and these are its paths")
	}
	dir := t.TempDir()
	for _, name := range []string{"-odd.png", "a.png"} {
		os.WriteFile(filepath.Join(dir, name), nil, 0600)
	}
	in := func(name string) string { return filepath.Join(dir, name) }
	const join = "https://chat.example.org/join#abc"
	for _, c := range []struct{ args, want []string }{
		{[]string{"file:///tmp/two%20words%20%23%3F%25.png", "/tmp/b.png"}, []string{"/tmp/two words #?%.png", "/tmp/b.png"}},
		// Names that look like something else.
		{[]string{"/tmp/--in-bar", "/tmp/https:/x/join#a", "file:///tmp/hilltop%3Ahttps%3A%2F%2Fx%2Fjoin", "file:///join"}, []string{"/tmp/--in-bar", "/tmp/https:/x/join#a", "/tmp/hilltop:https://x/join", "/join"}},
		{[]string{join, "hilltop:" + join, "hilltop:///https:/chat.example.org/join#abc", inBar, "--help", "", "hilltop:"}, []string{}},
		// Typed in a terminal.
		{[]string{"a.png", "-odd.png", "gone.png"}, []string{in("a.png"), in("-odd.png"), in("gone.png")}},
		{[]string{"--", inBar, join}, []string{in(inBar), in(join)}},
	} {
		if got := filesIn(c.args, dir); !slices.Equal(got, c.want) {
			t.Errorf("%q gave %q", c.args, got)
		}
		for _, a := range c.want {
			if link := linkIn([]string{a}); link != "" {
				t.Errorf("the file %q was taken for the invitation %q", a, link)
			}
		}
	}
	if link := linkIn([]string{"file:///tmp/https%3A%2F%2Fx%2Fjoin", "--", join}); link != "" {
		t.Errorf("a file was taken for the invitation %q", link)
	}
}
