//go:build !server

package main

import (
	"html"
	"strings"
	"testing"
)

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
