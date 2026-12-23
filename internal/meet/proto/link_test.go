package proto

import (
	"bytes"
	"strings"
	"testing"
)

func TestALinkSurvivesABrowser(t *testing.T) {
	secret := bytes.Repeat([]byte{7}, SecretSize)
	link := FormatLink("https://chat.example.com", secret)

	// A browser that has loaded the join page shows /join/#… and that is what people copy.
	for _, l := range []string{link, strings.Replace(link, "/join#", "/join/#", 1), "  " + link + "\n"} {
		server, got, err := ParseLink(l)
		if err != nil || server != "https://chat.example.com" || !bytes.Equal(got, secret) {
			t.Fatalf("%q: %q %v", l, server, err)
		}
	}
	// A server under a path keeps its path.
	under := FormatLink("https://example.com/hilltop", secret)
	if server, _, err := ParseLink(strings.Replace(under, "/join#", "/join/#", 1)); err != nil || server != "https://example.com/hilltop" {
		t.Fatalf("under a path: %q %v", server, err)
	}
	for _, l := range []string{
		strings.Replace(link, "/join#", "/joined/#", 1),
		strings.Replace(link, "/join#", "/join//#", 1),
		strings.Replace(link, "/join#", "/join/?x=1#", 1),
		strings.Replace(link, "/join#", "/#", 1),
		link[:len(link)-2],
	} {
		if _, _, err := ParseLink(l); err == nil {
			t.Fatalf("%q was taken as a link", l)
		}
	}
}
