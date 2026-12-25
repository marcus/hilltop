package main

import "testing"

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
